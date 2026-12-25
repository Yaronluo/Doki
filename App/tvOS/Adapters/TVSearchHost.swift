import SwiftUI
import UIKit
import DokiCore
import DokiUI

/// Public tvOS search chrome with a persistent content controller. Network and
/// search state stay in the caller; this adapter only owns native containment.
struct TVSearchHost<Content: View>: UIViewControllerRepresentable {
    var query: String
    var preview: Bool
    var restoresFocus: Bool
    var onQuery: (String) -> Void
    var onSubmit: () -> Void
    var content: (CGFloat) -> Content

    func makeUIViewController(context: Context) -> TVSearchHostController {
        TVSearchHostController()
    }

    func updateUIViewController(_ controller: TVSearchHostController, context: Context) {
        let environment = context.environment
        controller.configure(query: query, preview: preview, restoresFocus: restoresFocus,
            focusRouter: environment.tvFocusRouter, onQuery: onQuery, onSubmit: onSubmit,
            content: { top in
                AnyView(content(top)
                    .environment(\.tvFocusRouter, environment.tvFocusRouter)
                    .environment(\.colorScheme, environment.colorScheme)
                    .environment(\.isEnabled, environment.isEnabled)
                    .environment(\.dokiSharedBackground, true))
            })
    }
}

@MainActor
final class TVSearchHostController: UIViewController, UISearchResultsUpdating, UISearchControllerDelegate, UISearchBarDelegate {
    private var results = SearchResultsContainerController()
    private lazy var search = UISearchController(searchResultsController: results)
    private lazy var input = UISearchContainerViewController(searchController: search)
    private let content = UIHostingController(rootView: AnyView(EmptyView()))
    private var makeContent: ((CGFloat) -> AnyView)?
    private var onQuery: ((String) -> Void)?
    private var onSubmit: (() -> Void)?
    private var query = ""
    private var restoresFocus = false
    private weak var focusRouter: TVFocusRouter?
    private var preview = false
    private var inputTop: CGFloat = 0
    private var preservesInputTop = false
    private var viewportSize: CGSize = .zero
    private var layingOut = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        definesPresentationContext = true
        content.safeAreaRegions = []
        content.view.backgroundColor = .clear
        installInput()
        attachContent(to: results)
    }

    private func installInput() {
        search.searchResultsUpdater = self
        search.delegate = self
        search.searchBar.delegate = self
        search.searchBar.placeholder = SearchScope.searchPrompt
        search.obscuresBackgroundDuringPresentation = false
        search.searchBar.text = query
        results.onLayout = { [weak self] in self?.layoutContent() }
        addChild(input)
        input.view.frame = view.bounds
        input.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(input.view); input.didMove(toParent: self)
        input.view.backgroundColor = .clear
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if !preview { search.isActive = true }
        layoutContent()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        if viewportSize != view.bounds.size {
            viewportSize = view.bounds.size
            preservesInputTop = false
        }
        input.view.frame = view.bounds
        layoutContent()
    }

    func configure(query: String, preview: Bool, restoresFocus: Bool, focusRouter: TVFocusRouter?,
                   onQuery: @escaping (String) -> Void, onSubmit: @escaping () -> Void,
                   content: @escaping (CGFloat) -> AnyView) {
        loadViewIfNeeded()
        self.makeContent = content
        self.onQuery = onQuery
        self.onSubmit = onSubmit
        if self.query != query { preservesInputTop = false }
        self.query = query
        self.restoresFocus = restoresFocus
        self.focusRouter = focusRouter
        if search.searchBar.text != query { search.searchBar.text = query }
        let changed = self.preview != preview
        self.preview = preview
        if changed {
            // Own only our live child; UIKit continues to own the search bar,
            // keyboard, results container and their native presentation.
            if preview {
                preservesInputTop = true
                attachContent(to: self)
                search.isActive = false
                input.dismiss(animated: false)
                input.willMove(toParent: nil)
                input.view.removeFromSuperview(); input.removeFromParent()
            } else {
                // The OS input presentation gets a fresh lifetime; only our
                // result wall survives. Re-activating a dismissed container
                // can leave tvOS without its keyboard/results presentation.
                results = SearchResultsContainerController()
                search = UISearchController(searchResultsController: results)
                input = UISearchContainerViewController(searchController: search)
                installInput()
                // Keep the live wall visible in this window while UIKit
                // presents its input. Reparent only at the presentation event;
                // an offscreen results container would briefly hide posters.
                search.isActive = true
            }
        }
        self.content.rootView = content(inputTop)
        layoutContent()
    }

    private func attachContent(to parent: UIViewController) {
        guard content.parent !== parent else { return }
        if content.parent != nil {
            content.willMove(toParent: nil)
            content.view.removeFromSuperview(); content.removeFromParent()
        }
        parent.addChild(content); parent.view.addSubview(content.view)
        content.didMove(toParent: parent)
    }

    private func layoutContent() {
        guard !layingOut, isViewLoaded, let parent = content.parent,
              view.bounds.width > 0 else { return }
        layingOut = true
        defer { layingOut = false }
        // Keep a stable full viewport even while the native results container
        // changes its keyboard safe area. The wall owns the content inset.
        content.view.frame = view.convert(view.bounds, to: parent.view)
        if !preview, results.view.window != nil {
            let measuredTop = max(0, results.view.convert(results.view.bounds, to: view).minY
                                  + results.view.safeAreaInsets.top)
            // A freshly presented keyboard can initially report its compact
            // results area. Keep the saved content origin across Menu instead
            // of dragging the returning wall upward under the input controls.
            let top = preservesInputTop ? max(inputTop, measuredTop) : measuredTop
            if abs(inputTop - top) > 0.5 {
                inputTop = top
                if let makeContent { content.rootView = makeContent(top) }
            }
        }
    }

    func updateSearchResults(for searchController: UISearchController) {
        // Deactivating the native search controller can emit an empty text
        // update. That is presentation teardown, not a user clearing a query.
        guard searchController === search, !preview, searchController.isActive else { return }
        let text = searchController.searchBar.text ?? ""
        guard text != query else { return }
        query = text
        preservesInputTop = false
        onQuery?(text)
    }

    func searchBarSearchButtonClicked(_ searchBar: UISearchBar) {
        guard searchBar === search.searchBar else { return }
        onSubmit?()
    }

    func didPresentSearchController(_ searchController: UISearchController) {
        guard searchController === search, !preview else { return }
        attachContent(to: results)
        layoutContent()
        if restoresFocus { focusRouter?.restoreContentFocus() }
    }
}

@MainActor
private final class SearchResultsContainerController: UIViewController {
    var onLayout: (() -> Void)?
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        view.clipsToBounds = false
    }
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        onLayout?()
    }
    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        onLayout?()
    }
}

