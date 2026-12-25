import SwiftUI
import UIKit
import DokiUI
import DokiAppCore

/// tvOS counterpart to izuko's native wall: a single owner of input, logical
/// selection and viewport. There is deliberately no nested scrolling view or
/// SwiftUI FocusState inside this container. UIKit still owns actual focus.
struct TVWallCommand {
    let title: String
    let action: () -> Void
}

struct TVWallItem {
    let id: String
    let label: String
    var poster = false
    var previewSubjectID: String? = nil
    var isAction = true
    var menu: [TVWallCommand] = []
    var revision: AnyHashable? = nil
    /// Non-poster content can opt into the same native, coordinated focus lift.
    var focusScale: CGFloat = 1
    /// Optional intrinsic width for fitting rows (for example the detail hero
    /// actions). Rows without custom widths keep the existing uniform layout.
    var width: CGFloat? = nil
    let content: (Bool) -> AnyView
    let select: () -> Void
}

struct TVWallSection {
    let id: String
    var background: AnyView? = nil
    var backgroundRevision: AnyHashable? = nil
    var backgroundAccessible = false
    var header: AnyView? = nil
    var headerRevision: AnyHashable? = nil
    var headerHeight: CGFloat = 0
    var size = CGSize(width: 230, height: 411)
    var gap: CGFloat = 30
    var spacing: CGFloat = 52
    var grid = false
    var resetsColumnOnExit = false
    /// A tab/date rail can restore its selected entry when entered vertically.
    var focusEntryID: String? = nil
    /// Gap inserted between a poster section header and its first row.
    /// Existing pages keep the historical 40; search manages its own rhythm.
    var posterTopGap: CGFloat = 40
    /// Layout alignment within the shared viewport; nil retains wall centering.
    var focusTop: CGFloat? = nil
    /// Opt-in for content rows: keep the row at its natural position when it
    /// already fits, and scroll only enough to reveal the whole row (instead of
    /// centering it and pushing a compact page header off screen).
    var revealsWholeRow = false
    /// Opt-in: lay this section's single row from the right edge instead of the
    /// left inset. Existing pages keep the historical leading layout.
    var alignsTrailing = false
    /// Opt-in: center a short fitting row, such as a single status action.
    var centersItems = false
    var items: [TVWallItem] = []
    var trailingAction: TVWallCommand? = nil
    func columns(in width: CGFloat, inset: CGFloat = 64) -> Int {
        grid ? max(1, Int((max(1, width - inset * 2) + gap) / (size.width + gap))) : max(1, items.count)
    }
}

struct TVContentWall: View {
    var sections: [TVWallSection]
    var active: Bool
    var focusID: String?
    var preview = false
    var systemUp = false
    var prefersInitialFocus = true
    var horizontalInset: CGFloat = 64
    var bottomReserve: CGFloat = 50
    var normalTopInset: CGFloat = 0
    var fixedViewport = false
    var navigationOverlay = false
    var onFocus: (String) -> Void
    var onBoundary: (TVWallNavigation.Direction) -> Void
    var onViewport: (Bool) -> Void = { _ in }
    @State private var contextItem: TVWallItem?
    var body: some View {
        TVContentWallAdapter(sections: sections, active: active && contextItem == nil,
            focusID: focusID, preview: preview, systemUp: systemUp, prefersInitialFocus: prefersInitialFocus,
            horizontalInset: horizontalInset, bottomReserve: bottomReserve, normalTopInset: normalTopInset, fixedViewport: fixedViewport, navigationOverlay: navigationOverlay,
            onFocus: onFocus, onBoundary: onBoundary, onViewport: onViewport,
            onContextMenu: { contextItem = $0 })
        .sheet(isPresented: Binding(
            get: { contextItem != nil }, set: { if !$0 { contextItem = nil } })) {
            DokiActionPanel(title: contextItem?.label ?? "选集") {
                ForEach(Array((contextItem?.menu ?? []).enumerated()), id: \.offset) { _, command in
                    Button(command.title) { contextItem = nil; command.action() }
                }
            }
        }
    }
}

struct TVContentWallAdapter: UIViewControllerRepresentable {
    var sections: [TVWallSection]
    var active: Bool
    var focusID: String?
    var preview = false
    var systemUp = false
    var prefersInitialFocus = true
    var horizontalInset: CGFloat = 64
    var bottomReserve: CGFloat = 50
    var normalTopInset: CGFloat = 0
    var fixedViewport = false
    var navigationOverlay = false
    var onFocus: (String) -> Void
    var onBoundary: (TVWallNavigation.Direction) -> Void
    var onViewport: (Bool) -> Void = { _ in }
    var onContextMenu: (TVWallItem) -> Void
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @Environment(\.tvFocusRouter) private var focusRouter
    @Environment(\.isEnabled) private var isEnabled

    func makeUIViewController(context: Context) -> TVWallController { TVWallController() }
    func updateUIViewController(_ controller: TVWallController, context: Context) {
        controller.focusRouter = focusRouter
        controller.isNavigationOverlay = navigationOverlay
        var configuration = self
        configuration.active = active && isEnabled
        controller.configure(configuration, dark: colorScheme == .dark, reduceMotion: reduceMotion)
    }
}

@MainActor
final class TVWallController: UIViewController {
    weak var focusRouter: TVFocusRouter?
    var isNavigationOverlay = false
    private var navigationDismissed = false
    var isFocusActive: Bool { !navigationDismissed && configuration?.active == true && viewIfLoaded?.window != nil }
    var hasPendingFocus: Bool { configuration?.active == true && requestedID != nil }
    var selectedFocusIdentity: String? { selectedID }
    private struct Row {
        let key: String
        let section: String
        let ids: [String]
        let y: CGFloat
        let size: CGSize
        let gap: CGFloat
        let columnAligned: Bool
        let resetsColumnOnExit: Bool
        let focusTop: CGFloat?
        let revealsWholeRow: Bool
        let alignsTrailing: Bool
        let itemWidths: [String: CGFloat]
    }
    private struct LayoutSection: Equatable {
        struct Item: Equatable {
            let id: String
            let poster: Bool
            let width: CGFloat?
        }
        let id: String
        let items: [Item]
        let metrics: [CGFloat]
        let flags: [Bool]
        let focusEntryID: String?
        init(_ section: TVWallSection) {
            id = section.id
            items = section.items.map { Item(id: $0.id, poster: $0.poster, width: $0.width) }
            metrics = [section.size.width, section.size.height, section.headerHeight, section.gap, section.spacing,
                       section.posterTopGap, section.focusTop ?? -.infinity]
            flags = [section.grid, section.resetsColumnOnExit, section.revealsWholeRow, section.alignsTrailing,
                     section.centersItems, section.trailingAction != nil]
            focusEntryID = section.focusEntryID
        }
    }
    private var configuration: TVContentWallAdapter?
    private var cells: [String: TVWallCell] = [:]
    private var itemsByID: [String: TVWallItem] = [:]
    private var sectionsByID: [String: String] = [:]
    private var trailingCommandsByItemID: [String: TVWallCommand] = [:]
    private var containers: [String: UIView] = [:]
    private var headers: [String: UIHostingController<AnyView>] = [:]
    private var headerRevisions: [String: AnyHashable] = [:]
    private var backgrounds: [String: UIHostingController<AnyView>] = [:]
    private var backgroundRevisions: [String: AnyHashable] = [:]
    private var rows: [Row] = []
    private var rowIndexByID: [String: Int] = [:]
    private var navigation = TVWallNavigation()
    private var selectedID: String?
    private var requestedID: String?
    private var animator: UIViewPropertyAnimator?
    private var deferredArrange = false
    private var reduceMotion = false
    private var focusedCell: TVWallCell?
    private var lastHeaderVisible: Bool?
    private var needsRestore = true
    private var redirectScheduled = false
    private var isLayingOut = false
    private var arrangedFrames: [String: CGRect] = [:]
    private var arrangedHeaders: [String: CGRect] = [:]
    private var edgeIndicator: TVWallEdgeIndicator?
    private var edgeHold = TVWallEdgeHold()
    private var edgeDisplayLink: CADisplayLink?
    private var edgeGeneration = 0
    private var arrangedPreview: Bool?
    private var arrangedBounds: CGRect?
    private var arrangedRow: Int?
    private var layoutSections: [LayoutSection] = []
    private var layoutInvalidated = true
    override func loadView() {
        view = UIView()
        view.backgroundColor = .clear
        view.clipsToBounds = true
        NotificationCenter.default.addObserver(self, selector: #selector(suspendEdgeHold), name: UIApplication.willResignActiveNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(movementFailed(_:)),
            name: UIFocusSystem.movementDidFailNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(focusSystemUpdated(_:)),
            name: UIFocusSystem.didUpdateNotification, object: nil)
    }

    deinit { NotificationCenter.default.removeObserver(self) }

    @objc private func focusSystemUpdated(_ notification: Notification) {
        // The enclosing SwiftUI scene may finish its initial focus pass after
        // this child appears. A focus event, not an elapsed delay, completes
        // the pending initial/return handoff.
        if needsRestore && configuration?.active == true { scheduleRestore() }
    }

    @objc private func movementFailed(_ notification: Notification) {
        guard configuration?.active == true, requestedID == nil,
              let context = notification.userInfo?[UIFocusSystem.focusUpdateContextUserInfoKey] as? UIFocusUpdateContext,
              let cell = context.previouslyFocusedView as? TVWallCell, cell.owner === self,
              let direction = Self.direction(context.focusHeading) else { return }
        move(direction)
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        cancelTrailingHold()
        if isNavigationOverlay { deactivateNavigation() }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if needsRestore { restore() }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        guard !isLayingOut else { return }
        if layoutInvalidated || arrangedBounds != view.bounds { arrange(animated: false) }
        if needsRestore { restore() }
    }

    override var preferredFocusEnvironments: [any UIFocusEnvironment] {
        if configuration?.active == true, let id = requestedID ?? selectedID,
           let cell = cells[id] { return [cell] }
        return super.preferredFocusEnvironments
    }

    func deactivateNavigation() {
        guard isNavigationOverlay else { return }
        navigationDismissed = true
        configuration?.active = false
        requestedID = nil
        needsRestore = false
    }

    /// Freeze the remembered target before the sidebar leaves the hierarchy.
    /// Otherwise UIKit can first select a geometrically nearby card and its
    /// didUpdateFocus callback overwrites the original return target. Locking
    /// is allowed while inactive so close can freeze the ID before the page
    /// wall reactivates. Unknown ids (e.g. another tab's card) are rejected so
    /// a pending restore cannot permanently block every focus update.
    func prepareFocusRestoration(to identity: String? = nil) {
        let preferred = identity ?? selectedID ?? configuration?.focusID
        guard let preferred else { return }
        let id: String
        if cells.isEmpty || cells[preferred] != nil {
            id = preferred
        } else if let selectedID, cells[selectedID] != nil {
            id = selectedID
        } else if let focusID = configuration?.focusID, cells[focusID] != nil {
            id = focusID
        } else if let first = configuration?.sections.flatMap(\.items).first?.id {
            id = first
        } else {
            return
        }
        selectedID = id
        requestedID = id
        needsRestore = true
    }

    func configure(_ incoming: TVContentWallAdapter, dark: Bool, reduceMotion: Bool) {
        var configuration = incoming
        if isNavigationOverlay && navigationDismissed { configuration.active = false }
        loadViewIfNeeded()
        let previous = self.configuration
        let wasActive = previous?.active == true
        let previewChanged = previous?.preview != configuration.preview
        let previousSelection = selectedID
        let sections = configuration.sections.map(LayoutSection.init)
        if layoutSections != sections || previewChanged || previous?.horizontalInset != configuration.horizontalInset
            || previous?.normalTopInset != configuration.normalTopInset || previous?.bottomReserve != configuration.bottomReserve
            || previous?.fixedViewport != configuration.fixedViewport {
            layoutSections = sections
            layoutInvalidated = true
        }
        self.configuration = configuration
        self.reduceMotion = reduceMotion
        if !configuration.active { cancelTrailingHold() }
        overrideUserInterfaceStyle = dark ? .dark : .light
        let items = configuration.sections.flatMap(\.items)
        let sectionIDs = Set(configuration.sections.map(\.id))
        for id in Set(containers.keys).subtracting(sectionIDs) { containers.removeValue(forKey: id)?.removeFromSuperview() }
        for section in configuration.sections where containers[section.id] == nil {
            let container = UIView()
            container.backgroundColor = .clear
            container.isOpaque = false
            container.isHidden = true
            container.accessibilityIdentifier = section.id
            container.accessibilityContainerType = .semanticGroup
            containers[section.id] = container
            view.addSubview(container)
        }
        let backgroundIDs = Set(configuration.sections.filter { $0.background != nil }.map(\.id))
        for id in Set(backgrounds.keys).subtracting(backgroundIDs) {
            let host = backgrounds.removeValue(forKey: id)!
            backgroundRevisions.removeValue(forKey: id)
            host.willMove(toParent: nil); host.view.removeFromSuperview(); host.removeFromParent()
        }
        for section in configuration.sections {
            guard let background = section.background else { continue }
            if let host = backgrounds[section.id] {
                if section.backgroundRevision == nil || backgroundRevisions[section.id] != section.backgroundRevision {
                    host.rootView = background
                    backgroundRevisions[section.id] = section.backgroundRevision
                }
                host.view.accessibilityElementsHidden = !section.backgroundAccessible
            } else {
                let host = UIHostingController(rootView: background)
                host.safeAreaRegions = []
                addChild(host); view.insertSubview(host.view, at: 0); host.didMove(toParent: self)
                host.view.backgroundColor = .clear
                host.view.isUserInteractionEnabled = false
                host.view.accessibilityElementsHidden = !section.backgroundAccessible
                backgrounds[section.id] = host
                backgroundRevisions[section.id] = section.backgroundRevision
            }
        }
        let ids = Set(items.map(\.id))
        for id in Set(cells.keys).subtracting(ids) {
            cells.removeValue(forKey: id)?.detach()
        }
        itemsByID = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        sectionsByID = Dictionary(configuration.sections.flatMap { section in section.items.map { ($0.id, section.id) } }, uniquingKeysWith: { first, _ in first })
        var nextTrailing: [String: TVWallCommand] = [:]
        for section in configuration.sections where !section.grid {
            if let command = section.trailingAction, let lastID = section.items.last?.id {
                nextTrailing[lastID] = command
            }
        }
        trailingCommandsByItemID = nextTrailing
        for (id, cell) in cells {
            if let item = itemsByID[id] { update(cell, item: item, active: configuration.active) }
        }
        let headerIDs = Set(configuration.sections.filter { $0.header != nil }.map(\.id))
        for id in Set(headers.keys).subtracting(headerIDs) {
            let host = headers.removeValue(forKey: id)!
            headerRevisions.removeValue(forKey: id)
            host.willMove(toParent: nil); host.view.removeFromSuperview(); host.removeFromParent()
        }
        for section in configuration.sections {
            guard let header = section.header else { continue }
            if let host = headers[section.id] {
                if section.headerRevision == nil || headerRevisions[section.id] != section.headerRevision {
                    host.rootView = header
                    headerRevisions[section.id] = section.headerRevision
                }
            } else {
                let host = UIHostingController(rootView: header)
                host.safeAreaRegions = []
                addChild(host); view.addSubview(host.view); host.didMove(toParent: self)
                host.view.backgroundColor = .clear
                host.view.isUserInteractionEnabled = false
                host.view.isHidden = true
                headers[section.id] = host
                headerRevisions[section.id] = section.headerRevision
            }
        }
        if selectedID == nil || !ids.contains(selectedID!) {
            selectedID = configuration.focusID.flatMap { ids.contains($0) ? $0 : nil } ?? items.first?.id
            needsRestore = configuration.prefersInitialFocus || configuration.focusID != nil
        }
        if configuration.active && !wasActive {
            selectedID = configuration.focusID.flatMap { ids.contains($0) ? $0 : nil } ?? selectedID
            needsRestore = configuration.prefersInitialFocus || configuration.focusID != nil
        }
        if configuration.active, let id = configuration.focusID, id != previous?.focusID,
           id != selectedID, ids.contains(id) {
            selectedID = id
            requestedID = id
            needsRestore = true
        }
        if previous?.preview == true, !configuration.preview,
           let id = previous?.focusID ?? selectedID, ids.contains(id) {
            selectedID = id
            requestedID = id
            needsRestore = true
        }
        if !configuration.active {
            // Keep the last viewport under the rail. Re-arranging while inactive
            // (or while focus is leaving for the rail) is what made the page
            // scroll up and then spring back on close.
            for (id, cell) in cells {
                if let item = itemsByID[id] { update(cell, item: item, active: false) }
            }
            if needsRestore { scheduleRestore() }
            return
        }
        if layoutInvalidated || arrangedBounds != view.bounds || !wasActive || previewChanged {
            arrange(animated: previewChanged && wasActive)
        } else if previousSelection != selectedID {
            arrangeSelection(animated: false)
        }
        if !wasActive && !isNavigationOverlay {
            focusRouter?.noteContentFocus(self)
        }
        if needsRestore { scheduleRestore() }
    }

    /// The destination host is laid out. Resolve focus only after its bounds and
    /// final model frames are known, rather than guessing a transition delay.
    private func restore() {
        guard configuration?.active == true, view.window != nil, view.bounds.width > 0 else { return }
        if let selectedID, cells[selectedID] == nil {
            // Drop a cross-page lock that no longer resolves on this wall.
            let fallback = configuration?.focusID.flatMap { cells[$0] != nil ? $0 : nil }
                ?? configuration?.sections.flatMap(\.items).first?.id
            self.selectedID = fallback
            requestedID = fallback
            if fallback == nil {
                needsRestore = false
                return
            }
        }
        guard let id = selectedID, let cell = cells[id] else { return }
        requestedID = id
        if let focusRouter { focusRouter.request(self) }
        else { setNeedsFocusUpdate(); updateFocusIfNeeded() }
        if cell.isFocused { requestedID = nil; needsRestore = false }
    }

    private func scheduleRestore() {
        guard !redirectScheduled else { return }
        redirectScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.redirectScheduled = false
            self.restore()
        }
    }

    @discardableResult func move(_ direction: TVWallNavigation.Direction) -> Bool {
        if direction != .right { cancelTrailingHold() }
        guard configuration?.active == true, let id = requestedID ?? selectedID,
              let destination = navigation.destination(from: id, direction: direction) else { return false }
        switch destination {
        case .boundary(let direction):
            if direction == .up && configuration?.systemUp == true { return false }
            configuration?.onBoundary(direction)
        case .item(let target):
            selectedID = target
            requestedID = target
            arrangeSelection(animated: true)
            scheduleRestore()
        }
        return true
    }

    func showContextMenu(_ cell: TVWallCell) {
        guard configuration?.active == true, let item = cell.item, !item.menu.isEmpty else { return }
        configuration?.onContextMenu(item)
    }

    func activate(_ cell: TVWallCell) {
        guard configuration?.active == true, cell.item?.id == selectedID else { return }
        cancelTrailingHold()
        cell.item?.select()
    }

    override func shouldUpdateFocus(in context: UIFocusUpdateContext) -> Bool {
        // UIKit owns arrows/swipes before responder presses are delivered.
        // Redirect a proposal here, never move a second time in pressesBegan.
        guard configuration?.active == true else { return true }
        if let requestedID {
            return (context.nextFocusedView as? TVWallCell)?.item?.id == requestedID
        }
        guard let from = context.previouslyFocusedView as? TVWallCell,
              from.owner === self, let id = from.item?.id,
              let direction = Self.direction(context.focusHeading),
              let destination = navigation.destination(from: id, direction: direction) else { return true }
        if direction != .right { cancelTrailingHold() }
        switch destination {
        case .boundary(let direction):
            if direction == .up && configuration?.systemUp == true { return true }
            configuration?.onBoundary(direction)
            return false
        case .item(let target):
            if (context.nextFocusedView as? TVWallCell)?.item?.id == target { return true }
            selectedID = target; requestedID = target
            arrangeSelection(animated: true); scheduleRestore()
            return false
        }
    }

    override func didUpdateFocus(in context: UIFocusUpdateContext, with coordinator: UIFocusAnimationCoordinator) {
        super.didUpdateFocus(in: context, with: coordinator)
        guard let cell = context.nextFocusedView as? TVWallCell, cell.owner === self,
              let id = cell.item?.id else {
            // Focus left this wall for the rail/detail. Drop the stale focus
            // chrome so the page does not keep a second white ring under the
            // sidebar, but do not rearrange — viewport stays put.
            if let old = focusedCell,
               (context.previouslyFocusedView as? TVWallCell)?.owner === self {
                focusedCell = nil
                old.render(focused: false)
                let clear = { old.transform = .identity }
                if reduceMotion { clear() }
                else { coordinator.addCoordinatedAnimations(clear) }
            }
            return
        }
        if let requestedID, id != requestedID {
            if cells[requestedID] == nil {
                // Stale lock from another page — accept this focus instead of
                // rejecting every move forever.
                self.requestedID = nil
                needsRestore = false
            } else {
                // A geometric candidate arrived while a sidebar/page return is
                // pending. Keep the locked target and ask the root to redirect.
                scheduleRestore()
                return
            }
        }
        let selectionChanged = id != selectedID
        if selectionChanged { cancelTrailingHold() }
        if !isNavigationOverlay { focusRouter?.noteContentFocus(self) }
        requestedID = nil; selectedID = id; needsRestore = false
        let old = focusedCell
        focusedCell = cell
        old?.render(focused: old === cell)
        cell.render(focused: true)
        let scale = cell.item?.poster == true ? DokiTheme.posterFocusScale : (cell.item?.focusScale ?? 1)
        let focusAppearance = {
            if old !== cell { old?.transform = .identity }
            cell.transform = CGAffineTransform(scaleX: scale, y: scale)
        }
        if reduceMotion { focusAppearance() }
        else { coordinator.addCoordinatedAnimations(focusAppearance) }
        cell.superview?.bringSubviewToFront(cell)
        if let container = cell.superview { view.bringSubviewToFront(container) }
        // Rail return: selection is already locked and focusedCell was cleared.
        // Do not re-spring the frozen viewport. Only real moves rearrange.
        if selectionChanged || (old != nil && old !== cell) {
            arrangeSelection(animated: true)
        }
        configuration?.onFocus(id)
    }

    private func arrangeSelection(animated: Bool) {
        if let configuration, !layoutInvalidated, !deferredArrange, arrangedBounds == view.bounds,
           let id = selectedID, let rowIndex = rowIndexByID[id], rowIndex == arrangedRow,
           cells[id] != nil, let column = rows[rowIndex].ids.firstIndex(of: id),
           let section = configuration.sections.first(where: { $0.id == rows[rowIndex].section }),
           section.trailingAction == nil {
            let row = rows[rowIndex]
            let width = max(1, view.bounds.width - configuration.horizontalInset * 2)
            let visible = max(1, Int((width + row.gap) / (row.size.width + row.gap)))
            let left = navigation.leftColumns[rowIndex] ?? 0
            if row.alignsTrailing || (column >= left && column < left + visible) {
                navigation.rememberedColumns[rowIndex] = column
                return
            }
        }
        arrange(animated: animated)
    }

    private func arrange(animated: Bool) {
        guard let configuration, view.bounds.width > 0 else { return }
        let interval = DokiPerformance.signposter.beginInterval("Arrange TV content wall", id: DokiPerformance.signposter.makeSignpostID())
        defer { DokiPerformance.signposter.endInterval("Arrange TV content wall", interval) }
        let previewChanged = arrangedPreview != nil && arrangedPreview != configuration.preview
        isLayingOut = true
        defer { isLayingOut = false }
        let inset = configuration.horizontalInset
        let width = max(1, view.bounds.width - inset * 2)
        let leftByRow = Dictionary(rows.enumerated().map { ($0.element.key, navigation.leftColumns[$0.offset] ?? 0) }, uniquingKeysWith: { first, _ in first })
        let columnByRow = Dictionary(rows.enumerated().map { ($0.element.key, navigation.rememberedColumns[$0.offset] ?? 0) }, uniquingKeysWith: { first, _ in first })
        rows = []
        var headerFrames: [String: CGRect] = [:]
        var backgroundFrames: [String: CGRect] = [:]
        // Keep the host viewport stable while entering/leaving preview. Moving
        // SwiftUI padding resizes the UIKit host mid-spring and snaps the row.
        let topInset = configuration.preview ? 0 : configuration.normalTopInset
        var y: CGFloat = topInset
        for section in configuration.sections {
            let sectionTop = y
            headerFrames[section.id] = CGRect(x: 0, y: y, width: view.bounds.width, height: section.headerHeight)
            y += section.headerHeight + (section.items.first?.poster == true ? section.posterTopGap : 0)
            let columns = section.columns(in: view.bounds.width, inset: inset)
            for start in stride(from: 0, to: section.items.count, by: columns) {
                let widths = section.grid ? [:] : Dictionary(section.items.compactMap { item in
                    item.width.map { (item.id, $0) }
                }, uniquingKeysWith: { first, _ in first })
                rows.append(Row(key: "\(section.id)-row-\(start / columns)", section: section.id, ids: Array(section.items.dropFirst(start).prefix(columns).map(\.id)), y: y, size: section.size, gap: section.gap,
                                columnAligned: section.grid || section.items.first?.poster == true, resetsColumnOnExit: section.resetsColumnOnExit, focusTop: section.focusTop,
                                revealsWholeRow: section.revealsWholeRow,
                                alignsTrailing: section.alignsTrailing, itemWidths: widths))
                y += section.size.height + section.spacing
            }
            backgroundFrames[section.id] = CGRect(x: 0, y: sectionTop, width: view.bounds.width, height: y - sectionTop)
        }
        navigation.rows = rows.map(\.ids)
        rowIndexByID = Dictionary(rows.enumerated().flatMap { index, row in row.ids.map { ($0, index) } },
                                  uniquingKeysWith: { first, _ in first })
        navigation.leftColumns = Dictionary(uniqueKeysWithValues: rows.enumerated().map { ($0.offset, leftByRow[$0.element.key] ?? 0) })
        navigation.rememberedColumns = Dictionary(uniqueKeysWithValues: rows.enumerated().map { ($0.offset, columnByRow[$0.element.key] ?? 0) })
        navigation.columnRows = Set(rows.indices.filter { rows[$0].columnAligned })
        navigation.resetEntryRows = Set(rows.indices.filter { rows[$0].resetsColumnOnExit })
        for (index, row) in rows.enumerated() {
            if let entry = configuration.sections.first(where: { $0.id == row.section })?.focusEntryID,
               let column = row.ids.firstIndex(of: entry) {
                navigation.rememberedColumns[index] = column
            }
        }
        for (index, row) in rows.enumerated() {
            if let column = row.ids.firstIndex(of: selectedID ?? "") { navigation.rememberedColumns[index] = column }
        }
        let activeRow = selectedID.flatMap { rowIndexByID[$0] } ?? 0
        let row = rows.indices.contains(activeRow) ? rows[activeRow] : nil
        let rowHeight = row?.size.height ?? 0
        let revealLimit = max(40, view.bounds.height - rowHeight - configuration.bottomReserve)
        let targetLine = configuration.preview ? max(40, view.bounds.height - rowHeight * (1 + (DokiTheme.posterFocusScale - 1) / 2) - 34)
            : (activeRow == 0 ? min(row?.y ?? 0, view.bounds.height - rowHeight - configuration.bottomReserve)
               : (row?.focusTop ?? (row?.revealsWholeRow == true ? min(row?.y ?? 0, revealLimit)
                                    : max(40, topInset + (view.bounds.height - topInset - rowHeight) / 2))))
        // In the preview state the active row is pinned to the bottom line even
        // when its natural position is above it (a page whose only section is
        // the poster grid). A negative offset moves the content down instead of
        // leaving the stage row at the top of the viewport.
        let offset = configuration.fixedViewport ? 0
            : (configuration.preview ? (row?.y ?? 0) - targetLine
               : max(0, (row?.y ?? 0) - targetLine))
        var frames: [String: CGRect] = [:]
        var alphas: [String: CGFloat] = [:]
        for (index, row) in rows.enumerated() {
            if row.alignsTrailing {
                // A trailing row is a small, fixed action cluster (for example
                // the catalogue's 筛选/排序 entries or a page-footer action).
                // It never scrolls horizontally: position it from the right
                // inset and keep the shared navigation tables untouched.
                navigation.leftColumns[index] = 0
                let widths = row.ids.map { row.itemWidths[$0] ?? row.size.width }
                let total = widths.reduce(CGFloat.zero, +) + CGFloat(max(0, row.ids.count - 1)) * row.gap
                var x = max(inset, view.bounds.width - inset - total)
                for (column, id) in row.ids.enumerated() {
                    frames[id] = CGRect(x: x, y: row.y - offset, width: widths[column], height: row.size.height)
                    cells[id]?.isEnabled = configuration.active && (!configuration.preview || index == activeRow)
                    alphas[id] = configuration.preview && index != activeRow ? 0 : 1
                    x += widths[column] + row.gap
                }
                continue
            }
            let visible = max(1, Int((width + row.gap) / (row.size.width + row.gap)))
            var left = min(navigation.leftColumns[index] ?? 0, max(0, row.ids.count - visible))
            if let column = row.ids.firstIndex(of: selectedID ?? "") {
                if column < left { left = column }
                if column >= left + visible { left = column - visible + 1 }
            }
            navigation.leftColumns[index] = left
            let customTotal = row.itemWidths.values.reduce(CGFloat.zero, +) + CGFloat(max(0, row.ids.count - 1)) * row.gap
            if !row.itemWidths.isEmpty, customTotal <= width - inset * 2 {
                let centers = configuration.sections.first { $0.id == row.section }?.centersItems == true
                var x = centers ? max(inset, (view.bounds.width - customTotal) / 2) : inset
                for id in row.ids {
                    let itemWidth = row.itemWidths[id] ?? row.size.width
                    frames[id] = CGRect(x: x, y: row.y - offset, width: itemWidth, height: row.size.height)
                    cells[id]?.isEnabled = configuration.active && (!configuration.preview || index == activeRow)
                    alphas[id] = configuration.preview && index != activeRow ? 0 : 1
                    x += itemWidth + row.gap
                }
                continue
            }
            let isTrailingRow = configuration.sections.first(where: { $0.id == row.section })?.trailingAction != nil
            if !row.itemWidths.isEmpty {
                let widths = row.ids.map { row.itemWidths[$0] ?? row.size.width }
                var origins: [CGFloat] = []
                origins.reserveCapacity(widths.count)
                var cursor: CGFloat = 0
                for itemWidth in widths {
                    origins.append(cursor)
                    cursor += itemWidth + row.gap
                }
                let scrollOrigin = origins.indices.contains(left) ? origins[left] : 0
                let selectedOverflow: CGFloat
                if let column = row.ids.firstIndex(of: selectedID ?? ""), origins.indices.contains(column) {
                    let selectedRight = inset + (origins[column] - scrollOrigin) + widths[column]
                    selectedOverflow = max(0, selectedRight - (view.bounds.width - inset))
                } else {
                    selectedOverflow = 0
                }
                let lastRight = (origins.last ?? 0) - scrollOrigin + (widths.last ?? row.size.width) + inset
                let edgeInset = max(
                    selectedOverflow,
                    isTrailingRow && row.ids.last == selectedID ? max(0, lastRight - (view.bounds.width - 136)) : 0
                )
                for (column, id) in row.ids.enumerated() {
                    frames[id] = CGRect(
                        x: inset - edgeInset + origins[column] - scrollOrigin,
                        y: row.y - offset,
                        width: widths[column],
                        height: row.size.height
                    )
                    cells[id]?.isEnabled = configuration.active && (!configuration.preview || index == activeRow)
                    alphas[id] = configuration.preview && index != activeRow ? 0 : 1
                }
            } else {
                let lastRight = inset + CGFloat(row.ids.count - 1 - left) * (row.size.width + row.gap) + row.size.width
                let edgeInset = isTrailingRow && row.ids.last == selectedID ? max(0, lastRight - (view.bounds.width - 136)) : 0
                for (column, id) in row.ids.enumerated() {
                    frames[id] = CGRect(x: inset - edgeInset + CGFloat(column - left) * (row.size.width + row.gap), y: row.y - offset, width: row.size.width, height: row.size.height)
                    cells[id]?.isEnabled = configuration.active && (!configuration.preview || index == activeRow)
                    alphas[id] = configuration.preview && index != activeRow ? 0 : 1
                }
            }
        }
        let shiftedHeaders = headerFrames.mapValues { $0.offsetBy(dx: 0, dy: -offset) }
        guard frames != arrangedFrames || shiftedHeaders != arrangedHeaders || arrangedPreview != configuration.preview else {
            arrangedBounds = view.bounds
            arrangedRow = activeRow
            layoutInvalidated = false
            deferredArrange = false
            return
        }
        if animator?.isRunning == true, !animated, arrangedPreview == configuration.preview,
           let selectedID, frames[selectedID] == arrangedFrames[selectedID] {
            // Appending a source page or settling lower sections must not snap an
            // existing viewport spring or mount brand-new containers at (0, 0).
            deferredArrange = true
            return
        }
        // Keep native hosts near the viewport and the focus handoff. Narrower
        // preload avoids mounting dozens of offscreen poster cells on cold start.
        let preload = view.bounds.insetBy(dx: -view.bounds.width * 0.45, dy: -view.bounds.height * 0.5)
        let resident = Set(frames.compactMap { id, frame in
            frame.intersects(preload) || id == selectedID || id == focusedCell?.item?.id ? id : nil
        })
        let sectionTops = frames.reduce(into: [String: CGFloat]()) { tops, pair in
            guard let section = sectionsByID[pair.key] else { return }
            tops[section] = min(tops[section] ?? .infinity, pair.value.minY)
        }
        for id in Set(cells.keys).subtracting(resident) {
            if let removed = cells.removeValue(forKey: id) {
                removed.detachForReuse(owner: self)
                recycleCell(removed)
            }
        }
        for id in resident where cells[id] == nil {
            guard let item = itemsByID[id], let section = sectionsByID[id] else { continue }
            let cell = dequeueCell()
            cells[id] = cell
            containers[section]?.addSubview(cell)
            update(cell, item: item, active: configuration.active)
            if let frame = frames[id] {
                let top = sectionTops[section] ?? 0
                cell.bounds = CGRect(origin: .zero, size: frame.size)
                cell.center = CGPoint(x: frame.midX, y: frame.midY - top)
            }
            cell.isEnabled = configuration.active && (alphas[id] ?? 1) > 0
        }
        for section in configuration.sections {
            containers[section.id]?.accessibilityElements = section.items.compactMap { cells[$0.id] }
        }
        updateEdgeIndicator(frames: frames)
        arrangedBounds = view.bounds
        arrangedRow = activeRow
        layoutInvalidated = false
        deferredArrange = false
        arrangedPreview = configuration.preview
        arrangedFrames = frames
        arrangedHeaders = shiftedHeaders
        // Sample actual presentation geometry before cancelling an in-flight
        // viewport spring. Rapid reversals start here, not at the old endpoint.
        let containerSamples = containers.mapValues { $0.layer.presentation()?.frame ?? $0.frame }
        let headerSamples = headers.mapValues { $0.view.layer.presentation()?.frame ?? $0.view.frame }
        let backgroundSamples = backgrounds.mapValues { $0.view.layer.presentation()?.frame ?? $0.view.frame }
        let cellSamples = cells.mapValues { ($0.layer.presentation()?.position ?? $0.layer.position, $0.layer.presentation()?.opacity ?? $0.layer.opacity) }
        let interrupted = animator?.isRunning == true
        animator?.stopAnimation(true)
        let shouldAnimate = animated && !reduceMotion && view.window != nil
        if shouldAnimate {
            UIView.performWithoutAnimation {
                if interrupted {
                    for (id, frame) in containerSamples { containers[id]?.frame = frame }
                    for (id, frame) in headerSamples { headers[id]?.view.frame = frame }
                    for (id, frame) in backgroundSamples { backgrounds[id]?.view.frame = frame }
                    for (id, sample) in cellSamples { cells[id]?.layer.position = sample.0; cells[id]?.alpha = CGFloat(sample.1) }
                }
                // Newly added containers & headers start at CGRect.zero; place them at
                // their real coordinates immediately so they fade in place instead of
                // sweeping down across upper sections from (0, 0).
                for section in configuration.sections {
                    guard let container = containers[section.id], container.isHidden else { continue }
                    let sectionFrames = section.items.compactMap { frames[$0.id] }
                    let top = sectionFrames.map(\.minY).min() ?? 0
                    let bottom = sectionFrames.map(\.maxY).max() ?? top
                    container.frame = CGRect(x: 0, y: top, width: view.bounds.width, height: bottom - top)
                    container.alpha = 0
                    container.isHidden = false
                }
                for (id, frame) in headerFrames {
                    guard let headerView = headers[id]?.view, headerView.isHidden else { continue }
                    headerView.frame = frame.offsetBy(dx: 0, dy: -offset)
                    headerView.alpha = 0
                    headerView.isHidden = false
                }
            }
        }
        let changes = { [self] in
            for section in configuration.sections {
                let sectionFrames = section.items.compactMap { frames[$0.id] }
                let top = sectionFrames.map(\.minY).min() ?? 0
                let bottom = sectionFrames.map(\.maxY).max() ?? top
                containers[section.id]?.frame = CGRect(x: 0, y: top, width: view.bounds.width, height: bottom - top)
                containers[section.id]?.alpha = 1
                containers[section.id]?.isHidden = false
            }
            for (id, frame) in frames {
                // Bounds/center avoid corrupting scaled cell frames.
                cells[id]?.bounds = CGRect(origin: .zero, size: frame.size)
                let top = cells[id]?.superview?.frame.minY ?? 0
                cells[id]?.center = CGPoint(x: frame.midX, y: frame.midY - top)
                cells[id]?.alpha = alphas[id] ?? 1
            }
            for (id, frame) in headerFrames {
                headers[id]?.view.frame = frame.offsetBy(dx: 0, dy: -offset)
                headers[id]?.view.alpha = configuration.preview ? 0 : 1
                headers[id]?.view.isHidden = false
            }
            for (id, frame) in backgroundFrames { backgrounds[id]?.view.frame = frame.offsetBy(dx: 0, dy: -offset) }
        }
        if shouldAnimate {
            let animation = UIViewPropertyAnimator(
                duration: previewChanged ? PosterPreviewMotion.duration : 0.30,
                dampingRatio: previewChanged ? PosterPreviewMotion.damping : 0.94,
                animations: changes)
            animation.addCompletion { [weak self, weak animation] _ in
                guard let self, self.animator === animation else { return }
                if self.deferredArrange {
                    self.deferredArrange = false
                    self.arrange(animated: false)
                    if self.needsRestore { self.restore() }
                }
            }
            animator = animation; animation.startAnimation()
        } else { changes() }
        let headerVisible = offset < 40
        if lastHeaderVisible != headerVisible {
            lastHeaderVisible = headerVisible
            DispatchQueue.main.async { configuration.onViewport(headerVisible) }
        }
    }

    private func trailingCommand(for id: String) -> TVWallCommand? {
        trailingCommandsByItemID[id]
    }
    func canBeginTrailingHold(_ cell: TVWallCell) -> Bool {
        configuration?.active == true && cell.isFocused && cell.item?.id == selectedID
            && cell.item.flatMap { trailingCommand(for: $0.id) } != nil
    }
    func beginTrailingHold(_ cell: TVWallCell) {
        guard canBeginTrailingHold(cell), let id = cell.item?.id, edgeHold.itemID == nil else { return }
        edgeGeneration += 1
        edgeHold.begin(id, at: CACurrentMediaTime())
        edgeIndicator?.isAccessibilityElement = true
        edgeIndicator?.accessibilityIdentifier = "discovery-edge-progress"
        let target = TVWallEdgeDisplayTarget(owner: self)
        let link = CADisplayLink(target: target, selector: #selector(TVWallEdgeDisplayTarget.tick(_:)))
        edgeDisplayLink = link
        link.add(to: .main, forMode: .common)
    }
    func releaseTrailingHold(for id: String) {
        guard !edgeHold.completed else { return }
        cancelTrailingHold(for: id)
    }
    @objc private func suspendEdgeHold() { cancelTrailingHold() }
    func cancelTrailingHold(for id: String? = nil) {
        if let id, edgeHold.itemID != id { return }
        edgeGeneration += 1
        edgeHold.cancel()
        edgeDisplayLink?.invalidate(); edgeDisplayLink = nil
        edgeIndicator?.reset(animated: !reduceMotion)
    }
    func advanceTrailingHold(_ time: CFTimeInterval) {
        guard let id = edgeHold.itemID, !edgeHold.completed else { return }
        guard configuration?.active == true, selectedID == id, let action = trailingCommand(for: id) else {
            cancelTrailingHold(); return
        }
        let progress = edgeHold.advance(at: time)
        edgeIndicator?.setProgress(progress)
        guard edgeHold.completed else { return }
        edgeDisplayLink?.invalidate(); edgeDisplayLink = nil
        let generation = edgeGeneration
        let enter = { [weak self] in
            guard let self, self.edgeGeneration == generation, self.configuration?.active == true,
                  self.selectedID == id, self.edgeHold.itemID == id, self.edgeHold.completed, self.trailingCommand(for: id) != nil else { return }
            self.edgeHold.cancel()
            self.configuration?.onFocus(id)
            action.action()
        }
        if reduceMotion { enter() }
        else {
            UIView.animate(withDuration: 0.16, delay: 0, options: [.beginFromCurrentState, .curveEaseIn], animations: { [weak self] in
                self?.edgeIndicator?.transform = CGAffineTransform(translationX: 12, y: 0).scaledBy(x: 1.12, y: 1.12)
                self?.edgeIndicator?.alpha = 0
            }, completion: { _ in enter() })
        }
    }
    func accessibilityShowAll(_ cell: TVWallCell) -> Bool {
        guard configuration?.active == true, let id = cell.item?.id, let action = trailingCommand(for: id) else { return false }
        cancelTrailingHold()
        selectedID = id; configuration?.onFocus(id)
        action.action()
        return true
    }
    private func updateEdgeIndicator(frames: [String: CGRect]) {
        guard let id = selectedID, trailingCommand(for: id) != nil, let frame = frames[id], configuration?.active == true else {
            cancelTrailingHold()
            edgeIndicator?.isHidden = true
            return
        }
        if edgeIndicator == nil {
            let indicator = TVWallEdgeIndicator()
            view.addSubview(indicator); edgeIndicator = indicator
        }
        guard let indicator = edgeIndicator else { return }
        indicator.isHidden = false
        indicator.frame = CGRect(x: min(view.bounds.width - 102, frame.maxX + 22), y: frame.midY - 50, width: 100, height: 100)
        indicator.reduceMotion = reduceMotion
        indicator.updateColors()
        view.bringSubviewToFront(indicator)
    }

    private func update(_ cell: TVWallCell, item: TVWallItem, active: Bool) {
        cell.item = item
        cell.isEnabled = active
        cell.accessibilityIdentifier = item.id
        cell.accessibilityLabel = item.label
        cell.accessibilityTraits = item.isAction ? [.button] : [.staticText]
        var accessibilityActions = item.menu.map { command in
            UIAccessibilityCustomAction(name: command.title) { _ in command.action(); return true }
        }
        if trailingCommand(for: item.id) != nil {
            accessibilityActions.append(UIAccessibilityCustomAction(name: "查看全部", target: cell, selector: #selector(TVWallCell.accessibilityShowAll)))
        }
        cell.accessibilityCustomActions = accessibilityActions.isEmpty ? nil : accessibilityActions
        cell.accessibilityHint = trailingCommand(for: item.id) == nil ? nil : "按住右键查看全部，也可使用辅助功能操作。"
        cell.render(focused: cell === focusedCell)
        if let section = sectionsByID[item.id], cell.superview !== containers[section] { containers[section]?.addSubview(cell) }
    }

    static func direction(_ heading: UIFocusHeading) -> TVWallNavigation.Direction? {
        if heading.contains(.up) { return .up }
        if heading.contains(.down) { return .down }
        if heading.contains(.left) { return .left }
        if heading.contains(.right) { return .right }
        return nil
    }

    private var reusePool: [TVWallCell] = []

    private func dequeueCell() -> TVWallCell {
        if let cell = reusePool.popLast() {
            cell.prepareForReuse(owner: self)
            return cell
        }
        return TVWallCell(owner: self)
    }

    private func recycleCell(_ cell: TVWallCell) {
        guard reusePool.count < 48 else {
            cell.detach()
            return
        }
        reusePool.append(cell)
    }
}

@MainActor
final class TVWallCell: UIControl, UIGestureRecognizerDelegate {
    weak var owner: TVWallController?
    var item: TVWallItem?
    private let host = UIHostingController(rootView: AnyView(EmptyView()))
    private var renderedRevision: AnyHashable?
    private var renderedFocus: Bool?
    override var canBecomeFocused: Bool { isEnabled && alpha > 0.01 }
    init(owner: TVWallController) {
        self.owner = owner
        super.init(frame: .zero)
        host.safeAreaRegions = []
        backgroundColor = .clear
        isOpaque = false
        clipsToBounds = false
        isAccessibilityElement = true
        accessibilityTraits = [.button]
        owner.addChild(host)
        addSubview(host.view)
        host.didMove(toParent: owner)
        host.view.backgroundColor = .clear
        host.view.isOpaque = false
        host.view.isUserInteractionEnabled = false
        host.view.accessibilityElementsHidden = true
        let hold = UILongPressGestureRecognizer(target: self, action: #selector(held(_:)))
        hold.allowedPressTypes = [NSNumber(value: UIPress.PressType.select.rawValue)]
        hold.minimumPressDuration = 0.6
        addGestureRecognizer(hold)
        let edge = UILongPressGestureRecognizer(target: self, action: #selector(heldRight(_:)))
        edge.allowedPressTypes = [NSNumber(value: UIPress.PressType.rightArrow.rawValue)]
        edge.minimumPressDuration = 0.12
        edge.cancelsTouchesInView = false
        edge.delegate = self
        addGestureRecognizer(edge)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func detachForReuse(owner: TVWallController) {
        if let id = item?.id { owner.cancelTrailingHold(for: id) }
        item = nil
        renderedRevision = nil
        renderedFocus = nil
        removeFromSuperview()
    }

    func prepareForReuse(owner: TVWallController) {
        self.owner = owner
        isEnabled = true
        alpha = 1
        transform = .identity
    }

    func detach() {
        if let id = item?.id { owner?.cancelTrailingHold(for: id) }
        host.willMove(toParent: nil)
        host.view.removeFromSuperview()
        host.removeFromParent()
        removeFromSuperview()
    }
    override func layoutSubviews() { super.layoutSubviews(); host.view.frame = bounds }
    func render(focused: Bool) {
        guard let item else { return }
        if let revision = item.revision, renderedRevision == revision, renderedFocus == focused { return }
        renderedRevision = item.revision; renderedFocus = focused
        host.rootView = AnyView(item.content(focused).environment(\.dokiManagedFocus, true).environment(\.dokiCardFocused, focused))
    }
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive press: UIPress) -> Bool {
        press.type != .rightArrow || owner?.canBeginTrailingHold(self) == true
    }
    @objc private func heldRight(_ gesture: UILongPressGestureRecognizer) {
        switch gesture.state {
        case .began: owner?.beginTrailingHold(self)
        case .ended:
            // Completion has already handed off to the next page. Releasing
            // an earlier/short press must never start or complete another hold.
            if let id = item?.id { owner?.releaseTrailingHold(for: id) }
        case .cancelled, .failed:
            if let id = item?.id { owner?.cancelTrailingHold(for: id) }
        default: break
        }
    }
    @objc func accessibilityShowAll() -> Bool { owner?.accessibilityShowAll(self) ?? false }
    private var heldSelect = false
    @objc private func held(_ gesture: UILongPressGestureRecognizer) {
        if gesture.state == .began, item?.menu.isEmpty == false {
            heldSelect = true
            owner?.showContextMenu(self)
        }
    }
    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        if presses.contains(where: { $0.type != .rightArrow }) { owner?.cancelTrailingHold() }
        if presses.contains(where: { $0.type == .select }) { heldSelect = false }
        super.pressesBegan(presses, with: event)
    }
    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        if presses.contains(where: { $0.type == .select }) { if !heldSelect { owner?.activate(self) }; return }
        if presses.contains(where: { $0.type == .playPause }),
           let quickPlay = item?.menu.first(where: { ["继续播放", "从头播放", "播放"].contains($0.title) }) {
            quickPlay.action()
            return
        }
        super.pressesEnded(presses, with: event)
    }
    override func accessibilityActivate() -> Bool { owner?.activate(self); return true }
}
