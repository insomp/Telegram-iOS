import Foundation
import UIKit
import TelegramPresentationData

/// A scrolling column of texts, fields and one button: what both Spark Name login screens are made of.
///
/// It is plain UIKit, so that little of it depends on the rest of the app.
final class SparkLoginView: UIView {
    private let theme: PresentationTheme
    private let scrollView = UIScrollView()
    private let column = UIStackView()
    
    private let button = UIButton(type: .system)
    private let activity = UIActivityIndicatorView(style: .medium)
    private let errorLabel = UILabel()
    private var buttonTitle = ""
    
    var buttonPressed: (() -> Void)?
    
    var inProgress: Bool = false {
        didSet {
            self.button.isEnabled = !self.inProgress
            self.button.setTitle(self.inProgress ? "" : self.buttonTitle, for: .normal)
            self.button.alpha = self.inProgress ? 0.6 : 1.0
            if self.inProgress {
                self.activity.startAnimating()
            } else {
                self.activity.stopAnimating()
            }
        }
    }
    
    init(theme: PresentationTheme) {
        self.theme = theme
        
        super.init(frame: CGRect())
        
        self.backgroundColor = theme.list.plainBackgroundColor
        
        self.scrollView.alwaysBounceVertical = true
        self.scrollView.keyboardDismissMode = .interactive
        self.scrollView.contentInsetAdjustmentBehavior = .never
        self.addSubview(self.scrollView)
        
        self.column.axis = .vertical
        self.column.spacing = 12.0
        self.column.translatesAutoresizingMaskIntoConstraints = false
        self.scrollView.addSubview(self.column)
        
        let width = self.column.widthAnchor.constraint(equalTo: self.scrollView.frameLayoutGuide.widthAnchor, constant: -48.0)
        // Above the priority with which a long text keeps its width; otherwise the text would push the column over its margins.
        width.priority = UILayoutPriority(999.0)
        NSLayoutConstraint.activate([
            self.column.topAnchor.constraint(equalTo: self.scrollView.contentLayoutGuide.topAnchor, constant: 24.0),
            self.column.bottomAnchor.constraint(equalTo: self.scrollView.contentLayoutGuide.bottomAnchor, constant: -24.0),
            self.column.centerXAnchor.constraint(equalTo: self.scrollView.frameLayoutGuide.centerXAnchor),
            self.column.widthAnchor.constraint(lessThanOrEqualToConstant: 430.0),
            width
        ])
        
        self.errorLabel.font = UIFont.systemFont(ofSize: 15.0)
        self.errorLabel.textColor = theme.list.itemDestructiveColor
        self.errorLabel.numberOfLines = 0
        self.errorLabel.isHidden = true
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    func update(size: CGSize, insets: UIEdgeInsets) {
        self.scrollView.frame = CGRect(x: insets.left, y: 0.0, width: max(1.0, size.width - insets.left - insets.right), height: size.height)
        let contentInset = UIEdgeInsets(top: insets.top, left: 0.0, bottom: insets.bottom, right: 0.0)
        if self.scrollView.contentInset != contentInset {
            let wasAtTop = self.scrollView.contentOffset.y <= -self.scrollView.contentInset.top
            self.scrollView.contentInset = contentInset
            self.scrollView.verticalScrollIndicatorInsets = contentInset
            if wasAtTop {
                self.scrollView.contentOffset = CGPoint(x: 0.0, y: -contentInset.top)
            }
            self.showActiveField()
        }
    }
    
    /// Moves the field that is being edited out from under the keyboard, with the button if there is room for both.
    private func showActiveField() {
        guard let field = self.column.arrangedSubviews.first(where: { $0.isFirstResponder }) else {
            return
        }
        self.layoutIfNeeded()
        let visibleHeight = self.scrollView.bounds.height - self.scrollView.contentInset.top - self.scrollView.contentInset.bottom
        var rect = self.column.convert(field.frame, to: self.scrollView)
        let withButton = rect.union(self.column.convert(self.button.frame, to: self.scrollView))
        if self.button.superview === self.column && withButton.height + 24.0 <= visibleHeight {
            rect = withButton
        }
        self.scrollView.scrollRectToVisible(rect.insetBy(dx: 0.0, dy: -12.0), animated: false)
    }
    
    func addLogo(_ image: UIImage?) {
        guard let image else {
            return
        }
        let view = UIImageView(image: image)
        view.contentMode = .scaleAspectFit
        view.heightAnchor.constraint(equalToConstant: 96.0).isActive = true
        self.column.addArrangedSubview(view)
        self.column.setCustomSpacing(20.0, after: view)
    }
    
    func addTitle(_ text: String) {
        let label = self.makeLabel(text, font: UIFont.systemFont(ofSize: 28.0, weight: .semibold), color: self.theme.list.itemPrimaryTextColor)
        label.textAlignment = .center
        label.accessibilityTraits = [.staticText, .header]
        self.column.addArrangedSubview(label)
    }
    
    func addHeader(_ text: String) {
        let label = self.makeLabel(text, font: UIFont.systemFont(ofSize: 17.0, weight: .semibold), color: self.theme.list.itemPrimaryTextColor)
        label.accessibilityTraits = [.staticText, .header]
        if let previous = self.column.arrangedSubviews.last {
            self.column.setCustomSpacing(28.0, after: previous)
        }
        self.column.addArrangedSubview(label)
        self.column.setCustomSpacing(6.0, after: label)
    }
    
    func addText(_ text: String, centered: Bool = false) {
        let label = self.makeLabel(text, font: UIFont.systemFont(ofSize: 16.0), color: self.theme.list.itemSecondaryTextColor)
        label.textAlignment = centered ? .center : .natural
        self.column.addArrangedSubview(label)
    }
    
    /// A box with something to copy; a tap copies `value` and shows `copied` for a moment.
    func addCopyable(_ text: String, value: String, copied: String, large: Bool) {
        let label = self.makeLabel(text, font: UIFont.monospacedSystemFont(ofSize: large ? 26.0 : 14.0, weight: large ? .semibold : .regular), color: self.theme.list.itemPrimaryTextColor)
        label.textAlignment = large ? .center : .natural
        label.isAccessibilityElement = false
        label.translatesAutoresizingMaskIntoConstraints = false
        
        // Not the title of a UIButton, which places it itself and without these margins.
        let button = SparkCopyBox()
        button.backgroundColor = self.theme.list.itemInputField.backgroundColor
        button.layer.cornerRadius = 11.0
        button.isAccessibilityElement = true
        button.accessibilityTraits = .button
        button.accessibilityLabel = text
        button.addSubview(label)
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: button.topAnchor, constant: 14.0),
            label.bottomAnchor.constraint(equalTo: button.bottomAnchor, constant: -14.0),
            label.leadingAnchor.constraint(equalTo: button.leadingAnchor, constant: 14.0),
            label.trailingAnchor.constraint(equalTo: button.trailingAnchor, constant: -14.0)
        ])
        button.addAction(UIAction(handler: { [weak self] _ in
            UIPasteboard.general.string = value
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            UIAccessibility.post(notification: .announcement, argument: copied)
            self?.showToast(copied)
        }), for: .touchUpInside)
        self.column.addArrangedSubview(button)
    }
    
    func addTextField(placeholder: String) -> UITextField {
        let field = UITextField()
        field.placeholder = placeholder
        field.attributedPlaceholder = NSAttributedString(string: placeholder, attributes: [.foregroundColor: self.theme.list.itemPlaceholderTextColor])
        field.font = UIFont.systemFont(ofSize: 20.0)
        field.textColor = self.theme.list.itemPrimaryTextColor
        field.tintColor = self.theme.list.itemAccentColor
        field.backgroundColor = self.theme.list.itemInputField.backgroundColor
        field.layer.cornerRadius = 11.0
        field.autocapitalizationType = .none
        field.autocorrectionType = .no
        field.spellCheckingType = .no
        field.smartDashesType = .no
        field.smartQuotesType = .no
        field.keyboardAppearance = self.theme.rootController.keyboardColor.keyboardAppearance
        field.accessibilityLabel = placeholder
        field.leftView = UIView(frame: CGRect(x: 0.0, y: 0.0, width: 14.0, height: 1.0))
        field.leftViewMode = .always
        field.rightView = UIView(frame: CGRect(x: 0.0, y: 0.0, width: 14.0, height: 1.0))
        field.rightViewMode = .always
        field.heightAnchor.constraint(equalToConstant: 52.0).isActive = true
        self.column.addArrangedSubview(field)
        return field
    }
    
    func addTextView(label: String) -> UITextView {
        let view = UITextView()
        view.font = UIFont.monospacedSystemFont(ofSize: 14.0, weight: .regular)
        view.textColor = self.theme.list.itemPrimaryTextColor
        view.tintColor = self.theme.list.itemAccentColor
        view.backgroundColor = self.theme.list.itemInputField.backgroundColor
        view.layer.cornerRadius = 11.0
        view.textContainerInset = UIEdgeInsets(top: 12.0, left: 9.0, bottom: 12.0, right: 9.0)
        view.autocapitalizationType = .none
        view.autocorrectionType = .no
        view.spellCheckingType = .no
        view.smartDashesType = .no
        view.smartQuotesType = .no
        view.keyboardAppearance = self.theme.rootController.keyboardColor.keyboardAppearance
        view.accessibilityLabel = label
        view.heightAnchor.constraint(equalToConstant: 112.0).isActive = true
        self.column.addArrangedSubview(view)
        return view
    }
    
    func addErrorAndButton(title: String) {
        self.column.addArrangedSubview(self.errorLabel)
        
        self.buttonTitle = title
        self.button.setTitle(title, for: .normal)
        self.button.titleLabel?.font = UIFont.systemFont(ofSize: 17.0, weight: .semibold)
        self.button.setTitleColor(self.theme.list.itemCheckColors.foregroundColor, for: .normal)
        self.button.backgroundColor = self.theme.list.itemCheckColors.fillColor
        self.button.layer.cornerRadius = 25.0
        self.button.accessibilityLabel = title
        self.button.heightAnchor.constraint(equalToConstant: 50.0).isActive = true
        self.button.addAction(UIAction(handler: { [weak self] _ in
            self?.buttonPressed?()
        }), for: .touchUpInside)
        
        self.activity.color = self.theme.list.itemCheckColors.foregroundColor
        self.activity.translatesAutoresizingMaskIntoConstraints = false
        self.button.addSubview(self.activity)
        NSLayoutConstraint.activate([
            self.activity.centerXAnchor.constraint(equalTo: self.button.centerXAnchor),
            self.activity.centerYAnchor.constraint(equalTo: self.button.centerYAnchor)
        ])
        self.column.addArrangedSubview(self.button)
        self.column.setCustomSpacing(20.0, after: self.button)
    }
    
    func showError(_ text: String?) {
        self.errorLabel.text = text
        self.errorLabel.isHidden = text == nil
        if let text {
            UINotificationFeedbackGenerator().notificationOccurred(.error)
            UIAccessibility.post(notification: .announcement, argument: text)
        }
    }
    
    private func makeLabel(_ text: String, font: UIFont, color: UIColor) -> UILabel {
        let label = UILabel()
        label.text = text
        label.font = font
        label.textColor = color
        label.numberOfLines = 0
        return label
    }
    
    private func showToast(_ text: String) {
        let label = UILabel()
        label.text = text
        label.font = UIFont.systemFont(ofSize: 15.0, weight: .medium)
        label.textColor = .white
        label.textAlignment = .center
        label.backgroundColor = UIColor(white: 0.0, alpha: 0.75)
        label.layer.cornerRadius = 18.0
        label.clipsToBounds = true
        let size = label.sizeThatFits(CGSize(width: self.bounds.width - 80.0, height: 36.0))
        let width = min(self.bounds.width - 40.0, size.width + 32.0)
        label.frame = CGRect(x: (self.bounds.width - width) / 2.0, y: self.bounds.height - self.scrollView.contentInset.bottom - 60.0, width: width, height: 36.0)
        label.isAccessibilityElement = false
        self.addSubview(label)
        UIView.animate(withDuration: 0.25, delay: 1.2, options: [], animations: {
            label.alpha = 0.0
        }, completion: { _ in
            label.removeFromSuperview()
        })
    }
}

private final class SparkCopyBox: UIControl {
    override var isHighlighted: Bool {
        didSet {
            self.alpha = self.isHighlighted ? 0.5 : 1.0
        }
    }
}
