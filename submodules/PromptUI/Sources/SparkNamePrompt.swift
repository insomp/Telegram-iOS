import Foundation
import UIKit
import SwiftSignalKit
import Display
import TelegramCore
import AccountContext
import AlertComponent

/// Asks for a Spark Name and finds the person who signed up with it. This is how one adds a contact here, where nobody
/// has a phone number.
public func presentSparkNamePrompt(context: AccountContext, present: @escaping (ViewController) -> Void, found: @escaping (EnginePeer) -> Void) {
    let strings = context.sharedContext.currentPresentationData.with { $0 }.strings
    
    let showError: (String) -> Void = { text in
        present(AlertScreen(context: context, title: nil, text: text, actions: [
            AlertScreen.Action(title: strings.Common_OK, type: .default)
        ]))
    }
    
    present(promptController(
        context: context,
        text: strings.SparkContact_Title,
        titleFont: .bold,
        subtitle: strings.SparkContact_Text,
        value: nil,
        placeholder: strings.SparkLogin_Name,
        characterLimit: 21,
        apply: { value in
            guard let value else {
                return
            }
            guard let name = SparkNetwork.parseName(value) else {
                showError(strings.SparkLogin_ErrorNameInvalid)
                return
            }
            let _ = (context.engine.peers.resolvePeerByName(name: name, referrer: nil)
            |> mapToSignal { result -> Signal<EnginePeer?, NoError> in
                switch result {
                case .progress:
                    return .complete()
                case let .result(peer):
                    return .single(peer)
                }
            }
            |> take(1)
            |> deliverOnMainQueue).startStandalone(next: { peer in
                if let peer {
                    found(peer)
                } else {
                    showError(strings.SparkContact_NotFound("@\(name)").string)
                }
            })
        }
    ))
}
