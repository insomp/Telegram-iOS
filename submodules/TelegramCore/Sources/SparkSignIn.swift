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
    case server(String)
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
            case "PHONE_CODE_EXPIRED":
                return .codeExpired
            default:
                return .server(text)
            }
        }
        |> mapToSignal { result -> Signal<AuthorizeWithCodeResult, SparkSignInError> in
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
