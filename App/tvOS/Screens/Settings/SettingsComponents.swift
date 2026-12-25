import SwiftUI
import UIKit
import DokiCore
import DokiUI
import DokiAppCore

/// Shared metrics for the settings destination. The left-top account chip is a
/// 72pt overlay; left captions clear just past it. Right-column panels sit at
/// the top because they already clear the chip horizontally.
enum SettingsChrome {
    static let avatarClearance: CGFloat = 104
    static let rowHeight: CGFloat = 60
    static let rowRadius: CGFloat = 16
    static let rowGap: CGFloat = 10
    static let groupGap: CGFloat = 30
}

/// Shared layout: short explanation on the left, custom settings panel on the right.
/// Interactive rows are self-drawn; navigation, keyboard and confirmations stay system.
struct SettingsPage<PanelContent: View>: View {
    let title: String
    var subtitle: String?
    var footnote: String?
    private let content: PanelContent

    init(
        title: String,
        subtitle: String? = nil,
        footnote: String? = nil,
        @ViewBuilder content: () -> PanelContent
    ) {
        self.title = title
        self.subtitle = subtitle
        self.footnote = footnote
        self.content = content()
    }

    var body: some View {
        HStack(alignment: .top, spacing: 56) {
            VStack(alignment: .leading, spacing: 12) {
                Text(title)
                    .font(.system(size: 44, weight: .bold))
                    .foregroundStyle(.primary)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
                if let subtitle {
                    Text(subtitle)
                        .font(DokiType.body)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let footnote {
                    Text(footnote)
                        .font(DokiType.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .frame(width: 430, alignment: .topLeading)
            .padding(.top, SettingsChrome.avatarClearance)
            .accessibilityElement(children: .contain)

            content
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .padding(.top, 8)
        }
        .padding(.leading, 64)
        .padding(.trailing, 24)
        .padding(.bottom, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(DokiBackground())
        .toolbar(.hidden, for: .navigationBar)
    }
}

/// Scrollable stack of settings groups. Replaces `Form` so rows are not system capsules.
struct SettingsPanel<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: SettingsChrome.groupGap) {
                content()
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .padding(.bottom, 32)
        }
        .scrollClipDisabled()
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

/// One labeled group of custom rows with an optional footer.
struct SettingsGroup<Content: View>: View {
    var title: String?
    var footer: String?
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let title {
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.leading, 4)
            }
            VStack(alignment: .leading, spacing: SettingsChrome.rowGap) {
                content()
            }
            if let footer {
                Text(footer)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 4)
                    .padding(.top, 2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Focus chrome for settings rows: rounded rect, not a stadium capsule.
struct SettingsRowButtonStyle: ButtonStyle {
    var destructive = false
    @Environment(\.isFocused) private var focused
    @Environment(\.isEnabled) private var enabled
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @Environment(\.dokiReduceTransparency) private var reduceTransparency

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(labelColor)
            .frame(maxWidth: .infinity, minHeight: SettingsChrome.rowHeight, alignment: .leading)
            .padding(.horizontal, 22)
            .background { background }
            .overlay { border }
            .shadow(
                color: TVDesignTokens.focusShadow(for: scheme, focused: focused),
                radius: focused ? 18 : 4,
                y: focused ? 7 : 2
            )
            .scaleEffect(configuration.isPressed ? 0.985 : (focused ? 1.018 : 1))
            .opacity(enabled ? 1 : 0.45)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: focused)
    }

    private var labelColor: Color {
        if focused { return TVDesignTokens.focusText(for: scheme) }
        return destructive ? TVDesignTokens.accent(for: scheme) : .primary
    }

    @ViewBuilder
    private var background: some View {
        let shape = RoundedRectangle(cornerRadius: SettingsChrome.rowRadius, style: .continuous)
        if focused {
            shape.fill(TVDesignTokens.focusFill(for: scheme))
        } else {
            shape.fill(TVDesignTokens.surface1(for: scheme, reduceTransparency: reduceTransparency))
        }
    }

    @ViewBuilder
    private var border: some View {
        if !focused {
            RoundedRectangle(cornerRadius: SettingsChrome.rowRadius, style: .continuous)
                .strokeBorder(TVDesignTokens.specularRim(for: scheme), lineWidth: 1)
        }
    }
}

/// Static chrome used by text fields and read-only value rows (no Button scale).
struct SettingsRowChrome<Content: View>: View {
    var focused = false
    @ViewBuilder var content: () -> Content
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiReduceTransparency) private var reduceTransparency

    var body: some View {
        content()
            .frame(maxWidth: .infinity, minHeight: SettingsChrome.rowHeight, alignment: .leading)
            .padding(.horizontal, 22)
            .background {
                let shape = RoundedRectangle(cornerRadius: SettingsChrome.rowRadius, style: .continuous)
                if focused {
                    shape.fill(Color.white)
                } else {
                    shape.fill(TVDesignTokens.surface1(for: scheme, reduceTransparency: reduceTransparency))
                }
            }
            .overlay {
                if !focused {
                    RoundedRectangle(cornerRadius: SettingsChrome.rowRadius, style: .continuous)
                        .strokeBorder(TVDesignTokens.specularRim(for: scheme), lineWidth: 1)
                }
            }
            .foregroundStyle(focused ? Color.black : Color.primary)
    }
}

struct SettingsLinkRow: View {
    let title: String
    var value: String? = nil
    var detail: String? = nil
    var symbol: String? = nil
    let route: AppRoute

    var body: some View {
        NavigationLink(value: route) {
            SettingsRowLabel(title: title, value: value, detail: detail, symbol: symbol, showsChevron: true)
        }
        .buttonStyle(SettingsRowButtonStyle())
        .focusEffectDisabled()
        .accessibilityIdentifier("settings-row-\(title)")
    }
}

struct SettingsNavRow: View {
    let title: String
    var value: String? = nil
    var detail: String? = nil
    var symbol: String? = nil
    var identifier: String? = nil
    let route: AppRoute

    var body: some View {
        NavigationLink(value: route) {
            SettingsRowLabel(title: title, value: value, detail: detail, symbol: symbol, showsChevron: true)
        }
        .buttonStyle(SettingsRowButtonStyle())
        .focusEffectDisabled()
        .dokiAccessibilityIdentifier(identifier)
    }
}

struct SettingsDestinationRow<Destination: View>: View {
    let title: String
    var value: String? = nil
    var detail: String? = nil
    var identifier: String? = nil
    @ViewBuilder var destination: () -> Destination

    var body: some View {
        NavigationLink {
            destination()
        } label: {
            SettingsRowLabel(title: title, value: value, detail: detail, showsChevron: true)
        }
        .buttonStyle(SettingsRowButtonStyle())
        .focusEffectDisabled()
        .dokiAccessibilityIdentifier(identifier)
    }
}

struct SettingsActionRow: View {
    let title: String
    var detail: String? = nil
    var symbol: String? = nil
    var destructive = false
    var identifier: String? = nil
    var enabled = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            SettingsRowLabel(title: title, detail: detail, symbol: symbol, showsChevron: false)
        }
        .buttonStyle(SettingsRowButtonStyle(destructive: destructive))
        .focusEffectDisabled()
        .disabled(!enabled)
        .dokiAccessibilityIdentifier(identifier)
    }
}

struct SettingsChoiceRowButton: View {
    let title: String
    var detail: String? = nil
    var selected = false
    var identifier: String? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                    if let detail, !detail.isEmpty {
                        Text(detail)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 20)
                if selected {
                    Image(systemName: "checkmark")
                        .font(.body.weight(.semibold))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(SettingsRowButtonStyle())
        .focusEffectDisabled()
        .dokiAccessibilityIdentifier(identifier)
    }
}

/// On/off as a normal settings row. Avoids tvOS `Toggle` capsule/pink focus.
struct SettingsToggleRow: View {
    let title: String
    @Binding var isOn: Bool
    var identifier: String? = nil

    var body: some View {
        Button {
            isOn.toggle()
        } label: {
            SettingsRowLabel(title: title, value: isOn ? "打开" : "关闭", showsChevron: false)
        }
        .buttonStyle(SettingsRowButtonStyle())
        .focusEffectDisabled()
        .dokiAccessibilityIdentifier(identifier)
        .accessibilityValue(isOn ? "打开" : "关闭")
        .accessibilityAddTraits(isOn ? [.isSelected] : [])
    }
}

struct SettingsValueRow: View {
    let title: String
    let value: String
    var isWarning = false

    var body: some View {
        SettingsRowChrome {
            HStack(spacing: 16) {
                Text(title)
                Spacer(minLength: 20)
                Text(value)
                    .foregroundStyle(isWarning ? Color.orange : Color.secondary)
                    .multilineTextAlignment(.trailing)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(title)
        .accessibilityValue(value)
    }
}

struct SettingsField: View {
    let title: String?
    let placeholder: String
    @Binding var text: String
    var identifier: String? = nil
    var isSecure = false
    var autocapitalization: UITextAutocapitalizationType = .sentences
    var disableAutocorrection = false
    var onSubmit: (() -> Void)? = nil

    @State private var focused = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title {
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.leading, 4)
            }
            // UIKit field strips the tvOS capsule; SwiftUI only draws the shell.
            SettingsTVPlainField(
                text: $text,
                placeholder: placeholder,
                isSecure: isSecure,
                identifier: identifier,
                autocapitalization: autocapitalization,
                disableAutocorrection: disableAutocorrection,
                onFocusChange: { next in
                    // Snap the white shell — animated fade left two whites while moving.
                    var transaction = Transaction()
                    transaction.disablesAnimations = true
                    withTransaction(transaction) { focused = next }
                },
                onSubmit: onSubmit
            )
            .padding(.horizontal, 20)
            .frame(maxWidth: .infinity, minHeight: SettingsChrome.rowHeight, alignment: .leading)
            .background { fieldBackground }
            .overlay { fieldBorder }
            .clipShape(RoundedRectangle(cornerRadius: SettingsChrome.rowRadius, style: .continuous))
            // No scale / no implicit focus animation on the shell.
            .animation(nil, value: focused)
            .transaction { $0.disablesAnimations = true }
            .accessibilityLabel(title ?? placeholder)
        }
    }

    @ViewBuilder
    private var fieldBackground: some View {
        let shape = RoundedRectangle(cornerRadius: SettingsChrome.rowRadius, style: .continuous)
        if focused {
            shape.fill(Color.white)
        } else {
            shape.fill(.thinMaterial)
            shape.fill(Color.primary.opacity(0.06))
        }
    }

    private var fieldBorder: some View {
        RoundedRectangle(cornerRadius: SettingsChrome.rowRadius, style: .continuous)
            .strokeBorder(Color.primary.opacity(focused ? 0 : 0.12), lineWidth: 1)
    }
}

struct SettingsSecureField: View {
    let title: String?
    let placeholder: String
    @Binding var text: String
    var identifier: String? = nil

    var body: some View {
        SettingsField(
            title: title,
            placeholder: placeholder,
            text: $text,
            identifier: identifier,
            isSecure: true
        )
    }
}

struct SettingsRowLabel: View {
    let title: String
    var value: String? = nil
    var detail: String? = nil
    var symbol: String? = nil
    var showsChevron = false

    var body: some View {
        HStack(spacing: 14) {
            if let symbol {
                Image(systemName: symbol)
                    .font(.body.weight(.semibold))
                    .frame(width: 26)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                if let detail, !detail.isEmpty {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 20)
            if let value {
                Text(value)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            if showsChevron {
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
}

/// One selectable value in an option list.
struct SettingsChoice<Value: Hashable>: Identifiable {
    let title: String
    var detail: String?
    let value: Value

    var id: Value { value }
}

/// A row that shows the current value and opens the custom option list.
struct SettingsChoiceLink<Value: Hashable>: View {
    let title: String
    let valueText: String
    let options: [SettingsChoice<Value>]
    @Binding var selection: Value
    var footer: String?

    var body: some View {
        NavigationLink {
            SettingsChoiceList(title: title, options: options, selection: $selection, footer: footer)
        } label: {
            SettingsRowLabel(title: title, value: valueText, showsChevron: true)
        }
        .buttonStyle(SettingsRowButtonStyle())
        .focusEffectDisabled()
        .accessibilityIdentifier("settings-choice-\(title)")
    }
}

private struct SettingsChoiceList<Value: Hashable>: View {
    let title: String
    let options: [SettingsChoice<Value>]
    @Binding var selection: Value
    var footer: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        SettingsPage(title: title, footnote: footer) {
            SettingsPanel {
                SettingsGroup {
                    ForEach(options) { option in
                        SettingsChoiceRowButton(
                            title: option.title,
                            detail: option.detail,
                            selected: option.value == selection,
                            identifier: "settings-option-\(option.title)"
                        ) {
                            selection = option.value
                            dismiss()
                        }
                    }
                }
            }
        }
        .dokiSubmenuEscapePop(isActive: true)
    }
}

/// A short paragraph note inside a settings panel.
struct SettingsNote: View {
    let text: String
    var isWarning = false
    var identifier: String?

    init(_ text: String, isWarning: Bool = false, identifier: String? = nil) {
        self.text = text
        self.isWarning = isWarning
        self.identifier = identifier
    }

    var body: some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(isWarning ? Color.orange : Color.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 4)
            .accessibilityLabel(text)
            .dokiAccessibilityIdentifier(identifier)
    }
}

extension View {
    @ViewBuilder
    func dokiAccessibilityIdentifier(_ identifier: String?) -> some View {
        if let identifier, !identifier.isEmpty {
            accessibilityIdentifier(identifier)
        } else {
            self
        }
    }

    /// Kept for call sites that still tag fields; chrome is now the custom row.
    func dokiSettingsFieldStyle() -> some View {
        textFieldStyle(.plain)
    }

    /// Intercepts hardware-keyboard Escape inside pushed submenus so UIKit modal
    /// sheets pop one navigation level instead of dismissing the entire sheet.
    func dokiSubmenuEscapePop(isActive: Bool, onBack: (@MainActor () -> Void)? = nil) -> some View {
        background {
            SubmenuEscapePopBridge(isActive: isActive, onBack: onBack)
                .frame(width: 0, height: 0)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

extension UIViewController {
    @objc func dokiHandleSubmenuEscape(_ sender: Any?) {
        MainActor.assumeIsolated {
            if SubmenuEscapeDispatcher.perform(for: self) {
                return
            }
            if let nav = (self as? UINavigationController) ?? navigationController,
               nav.viewControllers.count > 1 {
                nav.popViewController(animated: true)
            }
        }
    }
}

@MainActor
private enum SubmenuEscapeDispatcher {
    private final class WeakBox {
        weak var controller: UIViewController?
        let handler: @MainActor () -> Void

        init(controller: UIViewController, handler: @escaping @MainActor () -> Void) {
            self.controller = controller
            self.handler = handler
        }
    }

    private static var entries: [ObjectIdentifier: WeakBox] = [:]

    static func register(_ controller: UIViewController, handler: @escaping @MainActor () -> Void) {
        sweep()
        entries[ObjectIdentifier(controller)] = WeakBox(controller: controller, handler: handler)
    }

    static func unregister(_ controller: UIViewController) {
        entries.removeValue(forKey: ObjectIdentifier(controller))
        sweep()
    }

    static func perform(for controller: UIViewController) -> Bool {
        sweep()
        let key = ObjectIdentifier(controller)
        guard let box = entries[key], box.controller != nil else {
            return false
        }
        box.handler()
        return true
    }

    private static func sweep() {
        entries = entries.filter { $0.value.controller != nil }
    }
}

private struct SubmenuEscapePopBridge: UIViewControllerRepresentable {
    let isActive: Bool
    let onBack: (@MainActor () -> Void)?

    func makeUIViewController(context: Context) -> BridgeViewController {
        let controller = BridgeViewController()
        controller.isActive = isActive
        controller.onBack = onBack
        return controller
    }

    func updateUIViewController(_ controller: BridgeViewController, context: Context) {
        controller.isActive = isActive
        controller.onBack = onBack
        controller.sync()
    }

    static func dismantleUIViewController(_ controller: BridgeViewController, coordinator: ()) {
        controller.unregister()
    }

    final class BridgeViewController: UIViewController {
        var isActive = false
        var onBack: (@MainActor () -> Void)?

        private weak var registeredTopController: UIViewController?
        private weak var registeredNavigationController: UINavigationController?
        private weak var registeredModalRoot: UIViewController?

        private lazy var escapeCommand: UIKeyCommand = {
            let command = UIKeyCommand(
                input: UIKeyCommand.inputEscape,
                modifierFlags: [],
                action: #selector(UIViewController.dokiHandleSubmenuEscape(_:))
            )
            command.wantsPriorityOverSystemBehavior = true
            return command
        }()

        override func viewDidLoad() {
            super.viewDidLoad()
            view.backgroundColor = .clear
            view.isUserInteractionEnabled = false
            view.accessibilityElementsHidden = true
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            sync()
        }

        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            unregister()
        }

        override func willMove(toParent parent: UIViewController?) {
            super.willMove(toParent: parent)
            if parent == nil {
                unregister()
            }
        }

        func sync() {
            guard isActive, view.window != nil, let nav = navigationController else {
                unregister()
                return
            }
            let topVC = nav.topViewController ?? parent
            let modalRoot = Self.modalRootViewController(from: self)

            if registeredTopController !== topVC || registeredNavigationController !== nav || registeredModalRoot !== modalRoot {
                unregister()
            }

            if let modalRoot {
                modalRoot.isModalInPresentation = true
                registeredModalRoot = modalRoot
            }
            if nav.presentingViewController != nil {
                nav.isModalInPresentation = true
            }

            if let topVC {
                if topVC.keyCommands?.contains(where: { $0 === escapeCommand }) != true {
                    topVC.addKeyCommand(escapeCommand)
                }
                if let onBack {
                    SubmenuEscapeDispatcher.register(topVC, handler: onBack)
                } else {
                    SubmenuEscapeDispatcher.unregister(topVC)
                }
                registeredTopController = topVC
            }

            if nav !== topVC {
                if nav.keyCommands?.contains(where: { $0 === escapeCommand }) != true {
                    nav.addKeyCommand(escapeCommand)
                }
                if let onBack {
                    SubmenuEscapeDispatcher.register(nav, handler: onBack)
                } else {
                    SubmenuEscapeDispatcher.unregister(nav)
                }
            }
            registeredNavigationController = nav
        }

        func unregister() {
            Self.detach(
                top: registeredTopController,
                nav: registeredNavigationController,
                modalRoot: registeredModalRoot,
                command: escapeCommand
            )
            registeredTopController = nil
            registeredNavigationController = nil
            registeredModalRoot = nil
        }

        private static func detach(
            top: UIViewController?,
            nav: UINavigationController?,
            modalRoot: UIViewController?,
            command: UIKeyCommand
        ) {
            if let top {
                top.removeKeyCommand(command)
                SubmenuEscapeDispatcher.unregister(top)
            }
            if let nav {
                nav.removeKeyCommand(command)
                SubmenuEscapeDispatcher.unregister(nav)
                if nav.presentingViewController != nil {
                    nav.isModalInPresentation = false
                }
            }
            modalRoot?.isModalInPresentation = false
        }

        private static func modalRootViewController(from start: UIViewController?) -> UIViewController? {
            var current = start
            while let vc = current {
                if vc.presentingViewController != nil {
                    return vc
                }
                current = vc.parent
            }
            return nil
        }
    }
}
