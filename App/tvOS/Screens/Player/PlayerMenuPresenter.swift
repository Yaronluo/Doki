import AVKit
import UIKit

/// AVKit still owns the transport action; a transparent non-focusable button
/// only supplies a public UIButton.menu anchor so we keep the compact system
/// popup and can refresh it in place (same path as preparation).
@MainActor
final class PlayerMenuPresenter {
    /// Minimum spacing between in-place `updateVisibleMenu` calls when background
    /// source probes settle in quick succession, preventing UIKit crossfade ghosting.
    static let sourceUpdateCoalesceInterval: TimeInterval = 0.40

    #if os(tvOS)
    private var button: AnchorButton?
    private(set) var presentingName: String?
    private var presentedContentRevision: Int?
    private var presentationToken = UUID()
    private var lastVisibleUpdateAt: Date = .distantPast
    private var deferredUpdate: (menu: UIMenu, name: String, revision: Int)?
    private var deferredUpdateTask: Task<Void, Never>?
    private var pendingDisplayTimeoutTask: Task<Void, Never>?
    var onMenuDismissed: ((String) -> Void)?

    deinit {
        deferredUpdateTask?.cancel()
        pendingDisplayTimeoutTask?.cancel()
    }

    func present(_ menu: UIMenu, named name: String, revision: Int, in player: AVPlayerViewController,
                 from source: UIView? = nil) {
        guard let host = player.contentOverlayView else { return }
        if let existing = button, existing.isHeld, (presentingName != name || existing.isDismissing) {
            retireCurrentButton()
        }
        let anchor = ensureButton(in: host)
        if !anchor.isHeld {
            // The action sender / public focus system supplies the toolbar
            // control. Never search AVKit's private view hierarchy.
            let focused = UIFocusSystem.focusSystem(for: host)?.focusedItem as? UIView
            let rect = [source, focused].compactMap { view -> CGRect? in
                guard let view, view.window === host.window else { return nil }
                let rect = view.convert(view.bounds, to: host)
                guard rect.width > 0, rect.width < 300, rect.height > 0, rect.height < 200,
                      host.bounds.contains(CGPoint(x: rect.midX, y: rect.midY)) else { return nil }
                return rect
            }.first
            anchor.frame = CGRect(x: rect?.midX ?? max(0, host.bounds.width - 80),
                                  y: rect?.minY ?? max(0, host.bounds.height - host.safeAreaInsets.bottom - 140),
                                  width: 1, height: 1)
        }
        presentingName = name
        presentedContentRevision = revision
        deferredUpdateTask?.cancel()
        deferredUpdateTask = nil
        deferredUpdate = nil
        lastVisibleUpdateAt = Date()
        if anchor.isHeld {
            anchor.contextMenuInteraction?.updateVisibleMenu { Self.refreshedMenu($0, from: menu) }
        } else {
            let token = UUID()
            presentationToken = token
            anchor.presentationToken = token
            anchor.isDismissing = false
            anchor.isPendingDisplay = true
            anchor.menu = menu
            pendingDisplayTimeoutTask?.cancel()
            pendingDisplayTimeoutTask = Task { @MainActor [weak self, weak anchor] in
                try? await Task.sleep(for: .seconds(1.0))
                guard let self, let anchor, self.presentationToken == token, anchor.isPendingDisplay else { return }
                anchor.isPendingDisplay = false
                self.clearIfDismissed()
            }
            anchor.performPrimaryAction()
        }
    }

    /// Replace the open popup only when this menu's content revision changed.
    /// Background source probe completions are coalesced so rapid updates do not
    /// stack overlapping UIKit menu crossfades, while explicit user menu actions
    /// still apply immediately.
    func updateVisible(_ menu: UIMenu, named name: String, revision: Int, immediate: Bool = false) {
        guard presentingName == name, let button, button.isHeld, !button.isDismissing else { return }
        guard presentedContentRevision != revision else { return }
        if !immediate, let delay = Self.coalesceDelay(for: name, lastAppliedAt: lastVisibleUpdateAt, now: Date()) {
            deferredUpdate = (menu, name, revision)
            if deferredUpdateTask == nil {
                deferredUpdateTask = Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .seconds(delay))
                    guard let self, !Task.isCancelled else { return }
                    self.flushDeferredUpdate()
                }
            }
            return
        }
        applyVisibleUpdate(menu, named: name, revision: revision, on: button)
    }
    #endif

    static func coalesceDelay(for name: String, lastAppliedAt: Date, now: Date) -> TimeInterval? {
        guard name == "source" else { return nil }
        let elapsed = now.timeIntervalSince(lastAppliedAt)
        guard elapsed < sourceUpdateCoalesceInterval else { return nil }
        return max(0.01, sourceUpdateCoalesceInterval - elapsed)
    }

    #if os(tvOS)
    private func flushDeferredUpdate() {
        deferredUpdateTask = nil
        guard let pending = deferredUpdate else { return }
        deferredUpdate = nil
        guard presentingName == pending.name, let button, button.isHeld, !button.isDismissing else { return }
        guard presentedContentRevision != pending.revision else { return }
        applyVisibleUpdate(pending.menu, named: pending.name, revision: pending.revision, on: button)
    }

    private func applyVisibleUpdate(_ menu: UIMenu, named name: String, revision: Int, on button: AnchorButton) {
        deferredUpdateTask?.cancel()
        deferredUpdateTask = nil
        deferredUpdate = nil
        presentedContentRevision = revision
        lastVisibleUpdateAt = Date()
        // Assigning UIButton.menu while it is open replaces the presentation
        // and pops its submenu stack even when all identifiers are stable.
        button.contextMenuInteraction?.updateVisibleMenu { Self.refreshedMenu($0, from: menu) }
    }
    #endif

    /// UIKit calls its updater for the root AND each visible submenu. Returning
    /// the root for all of them collapses a choice menu and resets its focus.
    static func refreshedMenu(_ visible: UIMenu, from root: UIMenu) -> UIMenu {
        if visible.identifier == root.identifier { return root }
        func find(in menu: UIMenu) -> UIMenu? {
            for child in menu.children.compactMap({ $0 as? UIMenu }) {
                if child.identifier == visible.identifier { return child }
                if let found = find(in: child) { return found }
            }
            return nil
        }
        // A removed submenu must not keep stale matching / source actions.
        return find(in: root) ?? visible.replacingChildren([])
    }

    #if os(tvOS)
    func dismiss() {
        retireCurrentButton()
    }

    func clearIfDismissed() {
        guard let button, !button.isHeld, !button.isPendingDisplay else { return }
        cancelDeferredUpdate()
        presentingName = nil
        presentedContentRevision = nil
    }

    private func cancelDeferredUpdate() {
        deferredUpdateTask?.cancel()
        deferredUpdateTask = nil
        deferredUpdate = nil
    }

    private func retireCurrentButton() {
        let closedName = presentingName
        cancelDeferredUpdate()
        pendingDisplayTimeoutTask?.cancel()
        pendingDisplayTimeoutTask = nil
        presentationToken = UUID()
        button?.onMenuEnded = nil
        button?.contextMenuInteraction?.dismissMenu()
        button?.removeFromSuperview()
        button = nil
        presentingName = nil
        presentedContentRevision = nil
        if let closedName {
            onMenuDismissed?(closedName)
        }
    }

    private func ensureButton(in host: UIView) -> AnchorButton {
        if let button {
            if button.superview !== host { host.addSubview(button) }
            return button
        }
        let anchor = AnchorButton(type: .custom)
        anchor.backgroundColor = .clear
        anchor.tintColor = .clear
        anchor.isAccessibilityElement = false
        anchor.showsMenuAsPrimaryAction = true
        anchor.preferredMenuElementOrder = .fixed
        anchor.frame = CGRect(x: max(0, host.bounds.width - 80),
                              y: max(0, host.bounds.height - host.safeAreaInsets.bottom - 140),
                              width: 1, height: 1)
        anchor.autoresizingMask = [.flexibleLeftMargin, .flexibleTopMargin]
        anchor.onMenuEnded = { [weak self] endedToken in
            guard let self, self.presentationToken == endedToken else { return }
            self.cancelDeferredUpdate()
            let closedName = self.presentingName
            self.presentingName = nil
            self.presentedContentRevision = nil
            if let closedName {
                self.onMenuDismissed?(closedName)
            }
        }
        host.addSubview(anchor)
        button = anchor
        return anchor
    }

    private final class AnchorButton: UIButton {
        var presentationToken = UUID()
        var isDismissing = false
        var isPendingDisplay = false
        var onMenuEnded: ((UUID) -> Void)?

        override var canBecomeFocused: Bool { false }

        override func contextMenuInteraction(
            _ interaction: UIContextMenuInteraction,
            willDisplayMenuFor configuration: UIContextMenuConfiguration,
            animator: (any UIContextMenuInteractionAnimating)?
        ) {
            isDismissing = false
            isPendingDisplay = false
            super.contextMenuInteraction(interaction, willDisplayMenuFor: configuration, animator: animator)
        }

        override func contextMenuInteraction(
            _ interaction: UIContextMenuInteraction,
            willEndFor configuration: UIContextMenuConfiguration,
            animator: (any UIContextMenuInteractionAnimating)?
        ) {
            isDismissing = true
            isPendingDisplay = false
            let endedToken = presentationToken
            super.contextMenuInteraction(interaction, willEndFor: configuration, animator: animator)
            if let animator {
                animator.addCompletion { [weak self] in self?.onMenuEnded?(endedToken) }
            } else { onMenuEnded?(endedToken) }
        }
    }
    #endif
}
