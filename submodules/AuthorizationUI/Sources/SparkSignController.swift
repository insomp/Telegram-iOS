import Foundation
import UIKit
import AsyncDisplayKit
import Display
import TelegramCore
import TelegramPresentationData

/// The second login screen: the message to sign, and the signature.
final class SparkSignController: ViewController {
    private static let pollInterval: Double = 2.5
    
    private let presentationData: PresentationData
    let name: String
    let phoneCodeHash: String
    private let code: String
    
    private var loginView: SparkLoginView?
    private var signatureView: UITextView?
    private var pollTimer: Foundation.Timer?
    
    /// A signature was pasted.
    var signed: ((String) -> Void)?
    /// Time to ask whether the sign-in was approved on the server's page.
    var poll: (() -> Void)?
    
    var inProgress: Bool = false {
        didSet {
            self.loginView?.inProgress = self.inProgress
        }
    }
    
    init(presentationData: PresentationData, name: String, code: String, phoneCodeHash: String, back: @escaping () -> Void) {
        self.presentationData = presentationData
        self.name = name
        self.code = code
        self.phoneCodeHash = phoneCodeHash
        
        super.init(navigationBarPresentationData: NavigationBarPresentationData(theme: AuthorizationSequenceController.navigationBarTheme(presentationData.theme), strings: NavigationBarStrings(presentationStrings: presentationData.strings)))
        
        self.supportedOrientations = ViewControllerSupportedOrientations(regularSize: .all, compactSize: .portrait)
        self.statusBar.statusBarStyle = presentationData.theme.intro.statusBarStyle.style
        
        self.attemptNavigation = { _ in
            return false
        }
        self.navigationBar?.backPressed = {
            back()
        }
    }
    
    required init(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    deinit {
        self.pollTimer?.invalidate()
    }
    
    override func loadDisplayNode() {
        self.displayNode = ASDisplayNode()
        self.displayNode.backgroundColor = self.presentationData.theme.list.plainBackgroundColor
        
        let strings = self.presentationData.strings
        let page = SparkNetwork.webUrl.replacingOccurrences(of: "https://", with: "")
        let message = SparkNetwork.signMessage(name: self.name, code: self.code)
        
        let view = SparkLoginView(theme: self.presentationData.theme)
        view.addTitle("@" + self.name)
        view.addHeader(strings.SparkLogin_OnComputer)
        view.addText(strings.SparkLogin_OnComputerInfo(page).string)
        view.addCopyable(self.code, value: "\(SparkNetwork.webUrl)/sign?c=\(self.code)", copied: strings.Conversation_LinkCopied, large: true)
        view.addHeader(strings.SparkLogin_Here)
        view.addText(strings.SparkLogin_HereInfo)
        view.addCopyable(message, value: message, copied: strings.Conversation_TextCopied, large: false)
        let signatureView = view.addTextView(label: strings.SparkLogin_Signature)
        view.addErrorAndButton(title: strings.SparkLogin_SignIn)
        view.buttonPressed = { [weak self] in
            self?.submit()
        }
        view.inProgress = self.inProgress
        self.loginView = view
        self.signatureView = signatureView
        
        self.displayNode.view.addSubview(view)
        self.displayNode.view.disableAutomaticKeyboardHandling = [.forward, .backward]
        self.displayNodeDidLoad()
    }
    
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        
        if self.pollTimer == nil {
            self.pollTimer = Foundation.Timer.scheduledTimer(withTimeInterval: SparkSignController.pollInterval, repeats: true, block: { [weak self] _ in
                guard let self, !self.inProgress else {
                    return
                }
                self.poll?()
            })
        }
    }
    
    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        
        self.stopPolling()
    }
    
    func stopPolling() {
        self.pollTimer?.invalidate()
        self.pollTimer = nil
    }
    
    override func containerLayoutUpdated(_ layout: ContainerViewLayout, transition: ContainedViewLayoutTransition) {
        super.containerLayoutUpdated(layout, transition: transition)
        
        guard let view = self.loginView else {
            return
        }
        view.frame = CGRect(origin: CGPoint(), size: layout.size)
        let bottom = max(layout.intrinsicInsets.bottom, layout.inputHeight ?? 0.0)
        view.update(size: layout.size, insets: UIEdgeInsets(top: self.navigationLayout(layout: layout).navigationFrame.maxY, left: layout.safeInsets.left, bottom: bottom, right: layout.safeInsets.right))
    }
    
    func showError(_ text: String) {
        self.loginView?.showError(text)
    }
    
    private func submit() {
        guard !self.inProgress else {
            return
        }
        guard let signature = SparkNetwork.parseSignature(self.signatureView?.text ?? "") else {
            self.showError(self.presentationData.strings.SparkLogin_ErrorSignatureFormat)
            return
        }
        self.loginView?.showError(nil)
        self.view.endEditing(true)
        self.signed?(signature)
    }
}
