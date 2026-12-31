import Foundation
import Postbox
import SwiftSignalKit
internal import TelegramApi
import MtProtoKit

public enum SparkSignInError: Equatable {
    /// Nobody has signed yet, neither here nor on the server's page.
    case pending
    case invalidSignature
    case limitExceeded
    case codeExpired
    case registrationClosed
    case banned
    case server(String)
}

private enum SparkSignInAnswer {
    case answer(Api.auth.Authorization)
    case passwordNeeded(hint: String)
}

/// Asks the server to remove a two-step password that was forgotten. It does so after a week, in which the devices
/// that are signed in can cancel it.
public func removeForgottenPassword(account: UnauthorizedAccount) -> Signal<RequestTwoStepPasswordResetResult, NoError> {
    return _internal_requestTwoStepPasswordReset(network: account.network)
}

/// Finishes the sign-in that `sendAuthorizationCode` started with a Spark Name.
///
/// With a signature it is checked now. Without one, this asks whether the sign-in was approved on the server's page.
public func signInWithSparkName(accountManager: AccountManager<TelegramAccountManagerTypes>, account: UnauthorizedAccount, signature: String?) -> Signal<AuthorizeWithCodeResult, SparkSignInError> {
    return account.postbox.transaction { transaction -> Signal<AuthorizeWithCodeResult, SparkSignInError> in
        guard let state = transaction.getState() as? UnauthorizedAccountState, case let .confirmationCodeEntry(number, _, hash, _, _, syncContacts, _, _) = state.contents else {
            return .fail(.codeExpired)
        }
        
        return account.network.request(Api.functions.auth.signIn(flags: 1 << 0, phoneNumber: number, phoneCodeHash: hash, phoneCode: signature ?? "", emailVerification: nil), automaticFloodWait: false)
        |> map { result -> SparkSignInAnswer in
            return .answer(result)
        }
        |> `catch` { error -> Signal<SparkSignInAnswer, MTRpcError> in
            guard error.errorDescription == "SESSION_PASSWORD_NEEDED" else {
                return .fail(error)
            }
            return account.network.request(Api.functions.account.getPassword(), automaticFloodWait: false)
            |> map { result -> SparkSignInAnswer in
                switch result {
                case let .password(passwordData):
                    return .passwordNeeded(hint: passwordData.hint ?? "")
                }
            }
        }
        |> mapError { error -> SparkSignInError in
            let text = error.errorDescription ?? ""
            if text.hasPrefix("FLOOD_WAIT") {
                return .limitExceeded
            }
            switch text {
            case "SPARK_SIGNATURE_PENDING":
                return .pending
            case "SPARK_SIGNATURE_INVALID":
                return .invalidSignature
            case "SPARK_JOIN_CLOSED":
                return .registrationClosed
            case "SPARK_BANNED":
                return .banned
            case "PHONE_CODE_EXPIRED":
                return .codeExpired
            default:
                return .server(text)
            }
        }
        |> mapToSignal { answer -> Signal<AuthorizeWithCodeResult, SparkSignInError> in
            let result: Api.auth.Authorization
            switch answer {
            case let .passwordNeeded(hint):
                return account.postbox.transaction { transaction -> AuthorizeWithCodeResult in
                    // The sign-in goes on with authorizeWithPassword, on the screen that this state shows.
                    transaction.setState(UnauthorizedAccountState(isTestingEnvironment: account.testingEnvironment, masterDatacenterId: account.masterDatacenterId, contents: .passwordEntry(hint: hint, number: number, code: nil, suggestReset: false, syncContacts: syncContacts)))
                    return .loggedIn
                }
                |> castError(SparkSignInError.self)
            case let .answer(value):
                result = value
            }
            return account.postbox.transaction { transaction -> Signal<AuthorizeWithCodeResult, NoError> in
                switch result {
                case let .authorization(authorizationData):
                    let user = TelegramUser(user: authorizationData.user)
                    let state = AuthorizedAccountState(isTestingEnvironment: account.testingEnvironment, masterDatacenterId: account.masterDatacenterId, peerId: user.id, state: nil, invalidatedChannels: [])
                    initializedAppSettingsAfterLogin(transaction: transaction, appVersion: account.networkArguments.appVersion, syncContacts: syncContacts)
                    transaction.setState(state)
                    return accountManager.transaction { transaction -> AuthorizeWithCodeResult in
                        switchToAuthorizedAccount(transaction: transaction, account: account, isSupportUser: false)
                        return .loggedIn
                    }
                case .authorizationSignUpRequired:
                    return .single(.signUp(AuthorizationSignUpData(number: number, codeHash: hash, code: .phoneCode(""), termsOfService: nil, syncContacts: syncContacts)))
                }
            }
            |> switchToLatest
            |> castError(SparkSignInError.self)
        }
    }
    |> castError(SparkSignInError.self)
    |> switchToLatest
}
