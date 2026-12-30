import Foundation
import UIKit
import AsyncDisplayKit
import Display
import TelegramCore
import TelegramPresentationData
import AppBundle

/// The first login screen: the Spark Name.
final class SparkNameController: ViewController, UITextFieldDelegate {
    private let presentationData: PresentationData
    private var loginView: SparkLoginView?
    private var nameField: UITextField?
    private let back: (() -> Void)?
    
    /// Called with the name as it was typed, without the @.
    var proceed: ((String) -> Void)?
    
    var inProgress: Bool = false {
        didSet {
            self.loginView?.inProgress = self.inProgress
        }
    }
    
    /// `back` is there when another account is signed in, to return to it.
    init(presentationData: PresentationData, back: (() -> Void)?) {
        self.presentationData = presentationData
        self.back = back
        
        super.init(navigationBarPresentationData: NavigationBarPresentationData(theme: AuthorizationSequenceController.navigationBarTheme(presentationData.theme), strings: NavigationBarStrings(presentationStrings: presentationData.strings)))
        
        self.supportedOrientations = ViewControllerSupportedOrientations(regularSize: .all, compactSize: .portrait)
        self.statusBar.statusBarStyle = presentationData.theme.intro.statusBarStyle.style
        
        self.attemptNavigation = { _ in
            return false
        }
        if back != nil {
            self.navigationItem.leftBarButtonItem = UIBarButtonItem(title: presentationData.strings.Common_Cancel, style: .plain, target: self, action: #selector(self.cancelPressed))
        }
    }
    
    required init(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    override func loadDisplayNode() {
        self.displayNode = ASDisplayNode()
        self.displayNode.backgroundColor = self.presentationData.theme.list.plainBackgroundColor
        
        let strings = self.presentationData.strings
        let view = SparkLoginView(theme: self.presentationData.theme)
        view.addLogo(UIImage(bundleImageName: "Spark/Logo"))
        view.addTitle(SparkNetwork.appName)
        view.addText(strings.SparkLogin_About, centered: true)
        let field = view.addTextField(placeholder: strings.SparkLogin_Name)
        field.returnKeyType = .continue
        field.textContentType = .username
        field.delegate = self
        view.addErrorAndButton(title: strings.Login_Continue)
        view.addText(strings.SparkLogin_NoName, centered: true)
        view.buttonPressed = { [weak self] in
            self?.submit()
        }
        view.inProgress = self.inProgress
        self.loginView = view
        self.nameField = field
        
        self.displayNode.view.addSubview(view)
        self.displayNode.view.disableAutomaticKeyboardHandling = [.forward, .backward]
        self.displayNodeDidLoad()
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
    
    @objc private func cancelPressed() {
        self.back?()
    }
    
    private func submit() {
        guard !self.inProgress else {
            return
        }
        guard let name = SparkNetwork.parseName(self.nameField?.text ?? "") else {
            self.showError(self.presentationData.strings.SparkLogin_ErrorNameInvalid)
            return
        }
        self.loginView?.showError(nil)
        self.view.endEditing(true)
        self.proceed?(name)
    }
    
    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        self.submit()
        return false
    }
}
