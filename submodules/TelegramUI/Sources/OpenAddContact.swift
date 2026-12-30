import Foundation
import SwiftSignalKit
import TelegramCore
import Display
import AccountContext
import ShareController
import PeerInfoUI
import PromptUI
import PhoneNumberFormat

func openAddContactImpl(context: AccountContext, peer: EnginePeer?, firstName: String = "", lastName: String = "", phoneNumber: String, label: String = "_$!<Mobile>!$_", present: @escaping (ViewController, Any?) -> Void, pushController: @escaping (ViewController) -> Void, completed: @escaping () -> Void = {}) {
    guard peer != nil else {
        presentSparkNamePrompt(context: context, present: { controller in
            present(controller, nil)
        }, found: { peer in
            Task { @MainActor in
                context.sharedContext.pushPeerInfoController(context: context, peer: peer, push: { infoController in
                    pushController(infoController)
                    completed()
                })
            }
        })
        return
    }
    let controller = context.sharedContext.makeNewContactScreen(
        context: context,
        peer: peer,
        firstName: firstName.isEmpty ? nil : firstName,
        lastName: lastName.isEmpty ? nil : lastName,
        phoneNumber: cleanPhoneNumber(phoneNumber, removePlus: true),
        shareViaException: false,
        completion: { peer, stableId, contactData in
            if let peer = peer {
                // `completed` follows the push, which follows the profile's local data.
                Task { @MainActor in
                    context.sharedContext.pushPeerInfoController(context: context, peer: peer, push: { infoController in
                        pushController(infoController)
                        completed()
                    })
                }
                return
            } else if let stableId, let contactData {
                pushController(deviceContactInfoController(context: ShareControllerAppAccountContext(context: context), environment: ShareControllerAppEnvironment(sharedContext: context.sharedContext), subject: .vcard(nil, stableId, contactData), completed: nil, cancelled: nil))
            }
            completed()
        }
    )
    pushController(controller)
}
