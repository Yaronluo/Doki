import SwiftUI
import UIKit

/// tvOS SwiftUI `TextField`/`SecureField` always draw a system capsule + lift.
/// This UIKit field keeps the keyboard/focus engine but strips floating chrome
/// so SwiftUI owns the rounded-rect shell.
struct SettingsTVPlainField: UIViewRepresentable {
    @Binding var text: String
    var placeholder: String
    var isSecure = false
    var identifier: String?
    var autocapitalization: UITextAutocapitalizationType = .sentences
    var disableAutocorrection = false
    var onFocusChange: ((Bool) -> Void)?
    var onSubmit: (() -> Void)?

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeUIView(context: Context) -> ChromeFreeTextField {
        let field = ChromeFreeTextField()
        field.delegate = context.coordinator
        field.isSecureTextEntry = isSecure
        field.autocapitalizationType = autocapitalization
        field.autocorrectionType = disableAutocorrection ? .no : .default
        field.returnKeyType = .done
        field.font = .preferredFont(forTextStyle: .body)
        field.adjustsFontForContentSizeCategory = true
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.accessibilityIdentifier = identifier
        field.isAccessibilityElement = true
        field.accessibilityLabel = placeholder
        field.onFocusChange = { [weak coordinator = context.coordinator] focused in
            coordinator?.handleFocus(focused)
        }
        field.addTarget(
            context.coordinator,
            action: #selector(Coordinator.editingChanged(_:)),
            for: .editingChanged
        )
        field.addTarget(
            context.coordinator,
            action: #selector(Coordinator.editingDidEnd(_:)),
            for: .editingDidEnd
        )
        field.onTextMutation = { [weak coordinator = context.coordinator] value in
            coordinator?.pushTextToBinding(value)
        }
        context.coordinator.field = field
        field.applyChromeFreeDefaults()
        return field
    }

    func updateUIView(_ field: ChromeFreeTextField, context: Context) {
        context.coordinator.parent = self
        field.onFocusChange = { [weak coordinator = context.coordinator] focused in
            coordinator?.handleFocus(focused)
        }
        field.onTextMutation = { [weak coordinator = context.coordinator] value in
            coordinator?.pushTextToBinding(value)
        }
        // tvOS system keyboard often mutates `field.text` before the binding
        // catches up. Never push an empty/stale binding into an active or
        // still-dirty field — that was wiping drafts when captcha/focus refreshed.
        let fieldText = field.text ?? ""
        if context.coordinator.isEditing || field.isFirstResponder {
            if !fieldText.isEmpty {
                context.coordinator.pushTextToBinding(fieldText)
            }
        } else if fieldText != text {
            if text.isEmpty, !fieldText.isEmpty {
                context.coordinator.pushTextToBinding(fieldText)
            } else if fieldText.isEmpty, !text.isEmpty {
                field.text = text
            } else if context.coordinator.preferFieldOverBinding(fieldText: fieldText, binding: text) {
                let draft = context.coordinator.sessionDraftValue
                field.text = draft
                context.coordinator.pushTextToBinding(draft)
            } else {
                field.text = text
            }
        }
        field.isSecureTextEntry = isSecure
        field.autocapitalizationType = autocapitalization
        field.autocorrectionType = disableAutocorrection ? .no : .default
        field.accessibilityIdentifier = identifier
        field.accessibilityLabel = placeholder
        context.coordinator.applyAppearance(focused: field.isFocused)
        field.applyChromeFreeDefaults()
        field.transform = .identity
    }

    final class Coordinator: NSObject, UITextFieldDelegate {
        var parent: SettingsTVPlainField
        weak var field: ChromeFreeTextField?
        /// True while the system keyboard / first-responder session is open.
        private(set) var isEditing = false
        /// Last non-empty draft seen in the current keyboard session.
        private var sessionDraft: String = ""
        var sessionDraftValue: String { sessionDraft }

        init(_ parent: SettingsTVPlainField) {
            self.parent = parent
        }

        func handleFocus(_ focused: Bool) {
            applyAppearance(focused: focused)
            parent.onFocusChange?(focused)
        }

        func applyAppearance(focused: Bool) {
            guard let field else { return }
            field.textColor = focused ? .black : .label
            field.tintColor = focused ? .black : .label
            let placeholderColor: UIColor = focused
                ? UIColor.black.withAlphaComponent(0.45)
                : .secondaryLabel
            field.attributedPlaceholder = NSAttributedString(
                string: parent.placeholder,
                attributes: [
                    .foregroundColor: placeholderColor,
                    .font: UIFont.preferredFont(forTextStyle: .body)
                ]
            )
            field.applyChromeFreeDefaults()
            field.transform = .identity
        }

        @objc func editingChanged(_ textField: UITextField) {
            commitFromField(textField)
        }

        @objc func editingDidEnd(_ textField: UITextField) {
            finishEditing(textField)
        }

        func preferFieldOverBinding(fieldText: String, binding: String) -> Bool {
            if fieldText == binding { return false }
            // Protect a just-committed draft against a still-empty binding /
            // Menu-cancel clear.
            if binding.isEmpty, !fieldText.isEmpty { return true }
            if binding.isEmpty, fieldText.isEmpty, !sessionDraft.isEmpty { return true }
            return false
        }

        func pushTextToBinding(_ value: String) {
            if !value.isEmpty {
                sessionDraft = value
                if parent.text != value { parent.text = value }
                return
            }
            // Ignore transient "" while the keyboard session is open (Menu cancel
            // clears UIKit text before didEndEditing). finishEditing restores.
            if isEditing { return }
            if parent.text != value { parent.text = value }
        }

        /// tvOS Menu cancels the system keyboard and clears `text` before
        /// `didEndEditing`. Keep the session draft so login fields do not look
        /// empty after the user already typed.
        private func finishEditing(_ textField: UITextField) {
            let value = textField.text ?? ""
            if value.isEmpty, !sessionDraft.isEmpty {
                textField.text = sessionDraft
                pushTextToBinding(sessionDraft)
            } else {
                pushTextToBinding(value)
            }
            isEditing = false
            handleFocus(false)
        }

        private func commitFromField(_ textField: UITextField) {
            pushTextToBinding(textField.text ?? "")
        }

        func textFieldDidChangeSelection(_ textField: UITextField) {
            commitFromField(textField)
        }

        func textFieldShouldReturn(_ textField: UITextField) -> Bool {
            finishEditing(textField)
            parent.onSubmit?()
            return true
        }

        func textFieldDidBeginEditing(_ textField: UITextField) {
            isEditing = true
            let existing = textField.text ?? ""
            sessionDraft = existing.isEmpty ? parent.text : existing
            handleFocus(true)
        }

        func textFieldDidEndEditing(_ textField: UITextField) {
            finishEditing(textField)
        }
    }
}

final class ChromeFreeTextField: UITextField {
    var onFocusChange: ((Bool) -> Void)?
    /// Called whenever text is inserted/deleted so the representable can keep a draft
    /// even when the system keyboard only commits on Done.
    var onTextMutation: ((String) -> Void)?
    private var isStripping = false

    /// 1×1 clear image — `UIImage()` is opaque white and was painting the blank blocks.
    private static let clearFill: UIImage = {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 1, height: 1))
        return renderer.image { context in
            UIColor.clear.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 1, height: 1))
        }
    }()

    override var canBecomeFocused: Bool { true }

    override func insertText(_ text: String) {
        super.insertText(text)
        onTextMutation?(self.text ?? "")
    }

    override func deleteBackward() {
        super.deleteBackward()
        onTextMutation?(self.text ?? "")
    }

    override var text: String? {
        get { super.text }
        set {
            let next = newValue ?? ""
            guard (super.text ?? "") != next else { return }
            super.text = newValue
            onTextMutation?(next)
        }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        applyChromeFreeDefaults()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        applyChromeFreeDefaults()
    }

    func applyChromeFreeDefaults() {
        guard !isStripping else { return }
        isStripping = true
        defer { isStripping = false }

        borderStyle = .none
        isOpaque = false
        backgroundColor = .clear
        background = Self.clearFill
        disabledBackground = Self.clearFill
        clipsToBounds = true
        layer.backgroundColor = UIColor.clear.cgColor
        layer.shadowOpacity = 0
        layer.shadowRadius = 0
        layer.shadowOffset = .zero
        layer.borderWidth = 0

        for subview in subviews {
            clearChromeView(subview)
        }
    }

    private func clearChromeView(_ view: UIView) {
        // Never hide labels or the field's own text container — only floating chrome.
        if view is UILabel { return }
        let name = String(describing: type(of: view))
        if name.contains("ContentView") || name.contains("TextLayout") || name.contains("FieldEditor") {
            return
        }
        view.isOpaque = false
        view.backgroundColor = .clear
        view.layer.backgroundColor = UIColor.clear.cgColor
        view.layer.shadowOpacity = 0
        let looksLikeChrome = name.contains("Floating")
            || name.contains("Background")
            || name.contains("Focus")
            || name.contains("Chrome")
            || name.contains("Material")
            || name.contains("Rounded")
            || name.contains("Hover")
            || name.contains("Platter")
            || name.contains("Fill")
        if looksLikeChrome {
            view.isHidden = true
            view.alpha = 0
            view.isUserInteractionEnabled = false
            (view as? UIImageView)?.image = nil
        } else if view is UIImageView {
            (view as? UIImageView)?.image = nil
            view.isHidden = true
        }
        for child in view.subviews {
            clearChromeView(child)
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        backgroundColor = .clear
        layer.backgroundColor = UIColor.clear.cgColor
        transform = .identity
    }

    override func didUpdateFocus(
        in context: UIFocusUpdateContext,
        with coordinator: UIFocusAnimationCoordinator
    ) {
        let focused = isFocused
        // Notify SwiftUI *before* UIKit's focus animation runs, otherwise the
        // previous field's white shell fades out late and overlaps the next one.
        UIView.performWithoutAnimation {
            self.applyChromeFreeDefaults()
            self.transform = .identity
            self.onFocusChange?(focused)
        }
        super.didUpdateFocus(in: context, with: coordinator)
        coordinator.addCoordinatedAnimations {
            UIView.performWithoutAnimation {
                self.applyChromeFreeDefaults()
                self.transform = .identity
            }
        } completion: {
            UIView.performWithoutAnimation {
                self.applyChromeFreeDefaults()
                self.transform = .identity
            }
        }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        applyChromeFreeDefaults()
    }
}
