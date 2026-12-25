import SwiftUI
import UIKit
import DokiUI

/// The common native ancestor can hand focus between the SwiftUI sidebar,
/// native search field and content wall. UIKit ignores focus-update requests
/// made by a destination that does not yet contain the focused item.
@MainActor final class TVFocusRouter {
    weak var root: TVFocusRootController?
    private weak var navigationReturnWall: TVWallController?
    private var navigationReturnID: String?
    func dismissNavigation() {
        root?.navigationDestination?.deactivateNavigation()
        root?.navigationDestination = nil
        if root?.destination?.isNavigationOverlay == true { root?.destination = root?.contentDestination }
    }
    /// Freeze the remembered content cell before the rail leaves the hierarchy.
    /// Closing Right removes the focused rail row; without a locked target UIKit
    /// redistributes from that top-left geometry onto a nearby upper content
    /// cell (often the hero), which scrolls the viewport up before restore
    /// pulls it back down.
    func lockContentFocusRestoration() {
        guard let root else { return }
        let content = root.contentDestination ?? navigationReturnWall
        guard let content else { return }
        // Only the wall that owned focus when the rail opened may reuse the
        // saved card id. A tab switch replaces contentDestination; applying the
        // previous page's id there leaves requestedID pointing at a missing cell.
        let lockedID = content === navigationReturnWall
            ? (navigationReturnID ?? content.selectedFocusIdentity)
            : content.selectedFocusIdentity
        content.prepareFocusRestoration(to: lockedID)
        root.destination = content
    }
    /// Hand focus back to the page after the sidebar collapses. The avatar
    /// button appears at that moment and SwiftUI may give it focus; a page that
    /// just opened (or a wall that was inactive while the sidebar was up) must
    /// get the focus back before the user moves again.
    func restoreContentFocus() {
        guard let root else { return }
        let content = root.contentDestination ?? navigationReturnWall
        guard let content else {
            navigationReturnWall = nil
            navigationReturnID = nil
            return
        }
        // Same-page close: restore the locked card. Tab switch: the new wall
        // already has its own selectedID/focusID — never feed it the prior
        // page's navigationReturnID.
        let lockedID = content === navigationReturnWall ? navigationReturnID : nil
        content.prepareFocusRestoration(to: lockedID)
        root.destination = content
        if content.isFocusActive {
            root.setNeedsFocusUpdate()
            root.updateFocusIfNeeded()
            navigationReturnWall = nil
            navigationReturnID = nil
        } else if content !== navigationReturnWall {
            navigationReturnWall = nil
            navigationReturnID = nil
        }
    }

    /// A page wall receives focus through UIKit (arrow/touch) without asking
    /// the router first. Remember it as the content destination so closing the
    /// sidebar can hand focus back to the page the user was actually using.
    func noteContentFocus(_ wall: TVWallController) {
        guard let root, !wall.isNavigationOverlay, wall.isFocusActive else { return }
        root.contentDestination = wall
        if root.navigationDestination?.isFocusActive != true { root.destination = wall }
    }

    func request(_ wall: TVWallController) {
        guard wall.isFocusActive else { return }
        if wall.isNavigationOverlay {
            if root?.navigationDestination !== wall {
                navigationReturnWall = root?.contentDestination
                navigationReturnID = root?.contentDestination?.selectedFocusIdentity
            }
            root?.navigationDestination = wall
        }
        else { root?.contentDestination = wall }
        if root?.navigationDestination?.isFocusActive == true, !wall.isNavigationOverlay { return }
        root?.destination = wall
        root?.setNeedsFocusUpdate()
        root?.updateFocusIfNeeded()
    }
}

private struct TVFocusRouterKey: EnvironmentKey {
    static let defaultValue: TVFocusRouter? = nil
}
extension EnvironmentValues {
    var tvFocusRouter: TVFocusRouter? {
        get { self[TVFocusRouterKey.self] }
        set { self[TVFocusRouterKey.self] = newValue }
    }
}

struct TVFocusRoot<Content: View>: UIViewControllerRepresentable {
    let content: Content
    @Environment(\.colorScheme) private var colorScheme
    init(@ViewBuilder content: () -> Content) { self.content = content() }
    func makeUIViewController(context: Context) -> TVFocusRootController { TVFocusRootController() }
    func updateUIViewController(_ controller: TVFocusRootController, context: Context) {
        controller.host.rootView = AnyView(content
            .environment(\.tvFocusRouter, controller.router)
            .environment(\.colorScheme, colorScheme))
    }
}

@MainActor final class TVFocusRootController: UIViewController {
    let router = TVFocusRouter()
    let host = UIHostingController(rootView: AnyView(EmptyView()))
    weak var destination: TVWallController?
    weak var navigationDestination: TVWallController?
    weak var contentDestination: TVWallController?
    override func loadView() {
        view = UIView()
        view.backgroundColor = .clear
        router.root = self
        addChild(host)
        host.view.backgroundColor = .clear
        host.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(host.view)
        NSLayoutConstraint.activate([
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            host.view.topAnchor.constraint(equalTo: view.topAnchor),
            host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
        host.didMove(toParent: self)
    }
    override var preferredFocusEnvironments: [any UIFocusEnvironment] {
        if let navigationDestination, navigationDestination.isFocusActive { return [navigationDestination] }
        if let destination, destination.isFocusActive { return [destination] }
        if let contentDestination, contentDestination.isFocusActive { return [contentDestination] }
        return [host]
    }
}
