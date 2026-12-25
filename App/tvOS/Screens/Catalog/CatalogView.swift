import SwiftUI
import UIKit
import DokiCore
import DokiUI
import DokiAppCore

/// 「番剧库」: browse Bangumi's anime directory without a keyword.
///
/// The page has two browse states on one wall:
/// - **poster wall**: one compact header line (title, catalogue note, 筛选 and a
///   quick sort entry) plus applied-condition chips, then a six-column 2:3 wall
///   whose cards keep only the cover and a two-line name;
/// - **work preview**: the same wall row moves to the bottom of the page and a
///   full-bleed backdrop stage shows the focused work's reported details.
///   Confirming a card opens the stage, confirming again opens the detail page,
///   and Menu collapses the stage without touching the conditions.
///
/// Filtering and sorting open native tvOS menus with grouped submenus and
/// checkmarks; condition changes apply immediately and stay removable as chips
/// below the header. The page never promises that a listed work has a playable
/// source.
struct CatalogView: View {
    @Bindable var model: AppModel
    @State private var menuRequest: CatalogMenuRequest?
    @State private var lastToolID = "catalog-tool-filter"
    @State private var lastCardID: String?
    @State private var preheatTask: Task<Void, Never>?
    @Environment(\.dokiReduceMotion) private var reduceMotion

    /// Compact six-column wall. The width is chosen so six 2:3 posters fit the
    /// real tvOS safe width instead of five oversized ones.
    static let cardWidth: CGFloat = 240
    static let cardGap: CGFloat = 34
    /// 2:3 cover + the tile's two-line title block (10 + 56).
    static let cardHeight: CGFloat = cardWidth * 1.5 + 66
    /// The catalogue's content surface is light in light mode, so the shared
    /// white focus ring would disappear there. Other walls keep the default.
    static let posterFocusRing = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .light
            ? UIColor.black.withAlphaComponent(0.82)
            : UIColor.white
    })

    private var browser: CatalogLibraryModel { model.catalogBrowser }
    private var currentYear: Int { Calendar.current.component(.year, from: .now) }
    /// Subject id of the work whose stage is open (`bgm-…`), not the wall
    /// item id. Focus identity stays on the item id.
    private var previewID: String? { model.catalogPreviewID }
    private var isActive: Bool {
        model.selectedTab == .catalog && model.catalogPath.isEmpty
            && model.playerRoute == nil && !model.navigationExpanded
    }

    /// The stage needs the work to still be part of the shown result set.
    private var previewSubject: Subject? {
        guard let id = previewID,
              browser.subjects.contains(where: { $0.id == id }),
              let subject = model.subject(id: id)
        else { return nil }
        return subject
    }
    private var showsStage: Bool { previewSubject != nil }

    private var focusedWallSubject: Subject? {
        guard let focusID = model.catalogFocusID,
              focusID.hasPrefix("catalog-") else {
            return browser.subjects.first
        }
        let subjectID = String(focusID.dropFirst("catalog-".count))
        return browser.subjects.first(where: { $0.id == subjectID }) ?? browser.subjects.first
    }

    private var scopeCaption: String {
        CatalogScopeCaption.make(
            query: browser.query,
            loadedCount: browser.subjects.count,
            reportedTotal: browser.reportedTotal
        )
    }

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .topLeading) {
                if !showsStage, let focused = focusedWallSubject {
                    TVAmbientHeaderBackdrop(tint: Color(dokiHex: focused.accentHex))
                }

                TVContentWall(
                    sections: sections,
                    active: isActive,
                    focusID: model.catalogFocusID,
                    preview: showsStage,
                    normalTopInset: 114,
                    onFocus: focusChanged,
                    onBoundary: boundary,
                    onViewport: { visible in
                        // The avatar belongs to the wall's real header state.
                        // Forcing it on for the preview used to leave it over
                        // the posters after Menu returned to a scrolled row.
                        model.rootHeaderVisible[.catalog] = visible
                    }
                )
                if showsStage {
                    previewOverlay
                        .transition(PosterPreviewMotion.transition)
                        .allowsHitTesting(false)
                }
            }
            .onChange(of: geometry.size.width, initial: true) { _, width in
                let section = TVWallSection(id: "columns",
                                            size: CGSize(width: Self.cardWidth, height: Self.cardHeight),
                                            gap: Self.cardGap, grid: true)
                browser.setColumns(section.columns(in: width))
            }
        }
        .ignoresSafeArea(.container, edges: .bottom)
        .toolbar(.hidden, for: .navigationBar)
        .onExitCommand(perform: previewID != nil && !model.navigationExpanded ? { setPreview(nil) } : nil)
        .onPlayPauseCommand {
            guard isActive, let focused = focusedWallSubject,
                  model.externalPlayIntent(for: focused).isPlayable else { return }
            model.playSubjectExternally(focused)
        }
        .overlay {
            CatalogMenuAnchor(
                request: menuRequest,
                makeMenu: { kind in
                    CatalogMenuBuilder(
                        query: model.catalogBrowser.query,
                        currentYear: currentYear,
                        onApply: { next in model.catalogBrowser.apply(next) }
                    ).menu(for: kind)
                },
                onDismiss: {
                    menuRequest = nil
                    restoreToolFocus()
                }
            )
        }
        .task(id: isActive) {
            if isActive { browser.resume() } else { browser.pause() }
        }
        .task(id: "\(previewImplID)|\(model.hubURLString)") {
            guard previewID != nil, let subject = previewSubject, subject.isRealCatalog else { return }
            // Same path as other walls: metadata/artwork/chapters + TMDB stills
            // (overview feeds Bangumi-empty synopsis fallback on this stage).
            await model.preparePosterPreview(subject.id)
        }
        .task(id: "\(previewID ?? "")|\(model.tmdbLanguage)|\(model.serviceConfigurationRevision)") {
            guard let subject = previewSubject, model.needsChineseSynopsis(for: subject) else { return }
            await model.enrichSubjectMetadataIfNeeded(subject.id)
        }
        .onChange(of: browser.subjects.count) { _, _ in
            guard menuRequest == nil else { return }
            #if DEBUG
            if let index = model.pendingCatalogPreviewIndex, !browser.subjects.isEmpty {
                // Deterministic screenshot route; the stage still renders the
                // real (fixture or live) entry and its reported fields.
                model.pendingCatalogPreviewIndex = nil
                let subject = browser.subjects[min(max(0, index), browser.subjects.count - 1)]
                model.catalogFocusID = "catalog-\(subject.id)"
                model.catalogPreviewID = subject.id
            }
            #endif
            guard let first = browser.subjects.first else { return }
            let current = model.catalogFocusID
            if current == nil || current.map(Self.stateIDs.contains) == true {
                model.catalogFocusID = "catalog-\(first.id)"
            }
        }
        .onChange(of: stateAnchor, initial: true) { _, anchor in
            guard menuRequest == nil, let anchor else { return }
            model.catalogFocusID = anchor
        }
        .onChange(of: browser.subjects.map(\.id)) { _, ids in
            guard let id = model.catalogPreviewID else { return }
            if !ids.contains(id) { setPreview(nil) }
        }
        .onChange(of: model.catalogPreviewID) { _, id in
            if let id { lastCardID = "catalog-\(id)" }
        }
    }

    /// Changes whenever the page swaps between a stage and a focused card, so
    /// the metadata refresh follows the real target and a previous response can
    /// never decorate the next work (the merge is keyed by subject id as well).
    private var previewImplID: String { model.catalogPreviewID ?? "" }

    // MARK: Focus

    private static let stateIDs: Set<String> = [
        "catalog-load-cancel", "catalog-retry", "catalog-empty-primary",
        "catalog-cancel-reload", "catalog-more-retry", "catalog-window-adjust"
    ]

    /// The single primary action of the current short state. `nil` while the
    /// poster wall owns the content.
    private var stateAnchor: String? {
        guard browser.subjects.isEmpty else { return nil }
        if browser.didCancel { return "catalog-cancel-reload" }
        if browser.error != nil { return "catalog-retry" }
        if browser.isLoading || !browser.didLoad { return "catalog-load-cancel" }
        return "catalog-empty-primary"
    }

    private func focusChanged(_ id: String) {
        model.catalogFocusID = id
        guard id.hasPrefix("catalog-bgm-") else {
            // Moving off the wall into the header or an applied chip leaves the
            // stage: it is a browsing state, not a modal.
            if previewID != nil { setPreview(nil) }
            return
        }
        lastCardID = id
        browser.nearing(id)
        let subjectID = String(id.dropFirst("catalog-".count))
        // Debounce and cancel previous preheat so holding D-pad across 20 cards
        // does not launch 60 concurrent artwork tasks.
        preheatTask?.cancel()
        let wall = browser.subjects
        preheatTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled else { return }
            await model.preheatCatalogTitleArtwork(centerID: subjectID, wall: wall)
        }
        guard let previewID, previewID != subjectID else { return }
        setPreview(subjectID)
    }

    private func boundary(_ direction: TVWallNavigation.Direction) {
        if showsStage && direction == .up { return }
        if direction == .down { browser.loadMore(); return }
        model.wallBoundary(direction)
    }

    private func setPreview(_ id: String?) {
        guard model.catalogPreviewID != id else { return }
        withAnimation(PosterPreviewMotion.animation(reduced: reduceMotion)) {
            model.catalogPreviewID = id
        }
    }

    private func presentMenu(_ kind: CatalogMenuKind, from toolID: String) {
        lastToolID = toolID
        model.catalogFocusID = toolID
        menuRequest = CatalogMenuRequest(kind: kind)
    }

    /// The native menu collapses back to the page; hand focus to the entry that
    /// started it instead of letting the wall pick a neighbour.
    private func restoreToolFocus() {
        let target = lastToolID
        model.catalogFocusID = nil
        Task { @MainActor in
            model.catalogFocusID = target
        }
    }

    // MARK: Sections

    private var sections: [TVWallSection] {
        if showsStage { return stageSections }
        var result: [TVWallSection] = [toolsSection]
        if let chips = chipsSection { result.append(chips) }
        if let notice = browser.notice { result.append(noticeSection(notice)) }
        guard !browser.subjects.isEmpty else {
            result.append(contentsOf: stateSections)
            return result
        }
        result.append(gridSection)
        if let footer = footerSection { result.append(footer) }
        return result
    }

    /// Retain the full logical grid while the native wall pins its focused row
    /// below the hero. Page tools/chips/footer do not exist in preview mode.
    private var stageSections: [TVWallSection] { [gridSection].posterPreviewSections }

    private var toolsSection: TVWallSection {
        TVWallSection(
            id: "catalog-tools",
            background: AnyView(
                VStack(spacing: 0) {
                    CatalogLibraryTitleLine(subtitle: scopeCaption)
                    Spacer(minLength: 0)
                }
            ),
            headerHeight: 0,
            size: CGSize(width: 168, height: 72),
            gap: 16,
            spacing: 32,
            alignsTrailing: true,
            items: [filterTool, sortTool]
        )
    }

    private var filterTool: TVWallItem {
        let applied = browser.query.appliedConditionCount
        return TVWallItem(
            id: "catalog-tool-filter",
            label: applied > 0 ? "筛选，已应用 \(applied) 项条件" : "筛选",
            focusScale: 1,
            width: 168,
            content: { focused in
                AnyView(CatalogToolPill(title: "筛选", symbol: "line.3.horizontal.decrease",
                                        badge: applied > 0, focused: focused))
            },
            select: { presentMenu(.filter, from: "catalog-tool-filter") }
        )
    }

    private var sortTool: TVWallItem {
        TVWallItem(
            id: "catalog-tool-sort",
            label: "排序，\(browser.query.sort.title)",
            focusScale: 1,
            width: 172,
            content: { focused in
                AnyView(CatalogToolPill(title: browser.query.sort.title,
                                        symbol: "arrow.up.arrow.down",
                                        badge: false, focused: focused))
            },
            select: { presentMenu(.sort, from: "catalog-tool-sort") }
        )
    }

    private var chipsSection: TVWallSection? {
        let query = browser.query
        var items: [TVWallItem] = []
        if let year = query.year {
            items.append(chip(id: "catalog-chip-year", title: "\(year)", width: 128,
                              label: "年份 \(year)，移除") {
                var next = browser.query
                // A quarter belongs to a year: removing the year clears both.
                next.year = nil
                next.season = nil
                applyChip(next)
            })
        }
        if let season = query.season {
            items.append(chip(id: "catalog-chip-season", title: season.title, width: 136,
                              label: "季度 \(season.title)，移除") {
                var next = browser.query
                next.season = nil
                applyChip(next)
            })
        }
        if let form = query.form {
            items.append(chip(id: "catalog-chip-form", title: form.title, width: 136,
                              label: "形式 \(form.title)，移除") {
                var next = browser.query
                next.form = nil
                applyChip(next)
            })
        }
        if let tag = query.tag {
            items.append(chip(id: "catalog-chip-tag", title: tag, width: 140,
                              label: "题材 \(tag)，移除") {
                var next = browser.query
                next.tag = nil
                applyChip(next)
            })
        }
        if query.sort != .heat {
            items.append(chip(id: "catalog-chip-sort", title: query.sort.title, width: 140,
                              label: "排序 \(query.sort.title)，移除") {
                var next = browser.query
                next.sort = .heat
                applyChip(next)
            })
        }
        if let minRating = query.minimumRating, minRating > 0 {
            items.append(chip(id: "catalog-chip-rating",
                              title: String(format: "%.1f+", minRating),
                              width: 126,
                              label: String(format: "最低评分 %.1f，移除", minRating)) {
                var next = browser.query
                next.minimumRating = nil
                applyChip(next)
            })
        }
        if let minVotes = query.minimumVotes, minVotes > 0 {
            items.append(chip(id: "catalog-chip-votes",
                              title: "\(minVotes)人+",
                              width: minVotes >= 1000 ? 164 : 150,
                              label: "最少人数 \(minVotes)，移除") {
                var next = browser.query
                next.minimumVotes = nil
                applyChip(next)
            })
        }
        if query.excludeFollowed {
            items.append(chip(id: "catalog-chip-unfollowed",
                              title: "未追番",
                              width: 136,
                              label: "隐藏已追番，移除") {
                var next = browser.query
                next.excludeFollowed = false
                applyChip(next)
            })
        }
        guard !items.isEmpty else { return nil }
        items.append(TVWallItem(
            id: "catalog-chip-clear",
            label: "全部清除，恢复默认条件与热度排序",
            focusScale: 1,
            width: 168,
            content: { focused in AnyView(CatalogClearChip(focused: focused)) },
            select: {
                lastToolID = "catalog-tool-filter"
                browser.clearConditions()
                model.catalogFocusID = "catalog-tool-filter"
            }
        ))
        return TVWallSection(
            id: "catalog-chips",
            header: nil,
            headerHeight: 0,
            size: CGSize(width: 140, height: 56),
            gap: 14,
            spacing: 18,
            items: items
        )
    }

    private func chip(id: String, title: String, width: CGFloat, label: String,
                      remove: @escaping () -> Void) -> TVWallItem {
        TVWallItem(
            id: id,
            label: label,
            focusScale: 1,
            width: width,
            content: { focused in
                AnyView(CatalogConditionChip(title: title, focused: focused))
            },
            select: remove
        )
    }

    /// Applying a chip edit is immediate: chips only ever show conditions that
    /// are already in effect. Focus lands on the nearest remaining chip or on
    /// the wall, never on an item that just disappeared.
    private func applyChip(_ next: CatalogLibraryQuery) {
        browser.apply(next)
        if next.year != nil {
            model.catalogFocusID = "catalog-chip-year"
        } else if next.season != nil {
            model.catalogFocusID = "catalog-chip-season"
        } else if next.form != nil {
            model.catalogFocusID = "catalog-chip-form"
        } else if next.tag != nil {
            model.catalogFocusID = "catalog-chip-tag"
        } else if next.sort != .heat {
            model.catalogFocusID = "catalog-chip-sort"
        } else if next.minimumRating != nil {
            model.catalogFocusID = "catalog-chip-rating"
        } else if next.minimumVotes != nil {
            model.catalogFocusID = "catalog-chip-votes"
        } else if next.excludeFollowed {
            model.catalogFocusID = "catalog-chip-unfollowed"
        } else if next.hasConditions {
            model.catalogFocusID = "catalog-chip-clear"
        } else if let first = browser.subjects.first {
            model.catalogFocusID = "catalog-\(first.id)"
        } else {
            model.catalogFocusID = "catalog-tool-filter"
        }
    }

    private var gridSection: TVWallSection {
        TVWallSection(
            id: "catalog-grid",
            header: nil,
            headerHeight: 0,
            size: CGSize(width: Self.cardWidth, height: Self.cardHeight),
            gap: Self.cardGap,
            spacing: 56,
            grid: true,
            posterTopGap: 0,
            items: browser.subjects.map { posterItem($0) }
        )
    }

    private func posterItem(_ subject: Subject) -> TVWallItem {
        TVWallItem.poster(subject, prefix: "catalog", width: Self.cardWidth,
                          focusRing: Self.posterFocusRing) {
            model.catalogFocusID = "catalog-\(subject.id)"
            if model.catalogPreviewID == nil {
                setPreview(subject.id)
            } else {
                model.catalogPreviewID = subject.id
                model.transitionSourceID = nil
                var transaction = Transaction(); transaction.disablesAnimations = true
                withTransaction(transaction) { model.catalogPath.append(.subject(subject.id)) }
            }
        }
    }

    private func noticeSection(_ text: String) -> TVWallSection {
        TVWallSection(
            id: "catalog-notice",
            header: AnyView(Text(text)
                .font(.system(size: 19, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .padding(.horizontal, 64)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)),
            headerHeight: 34
        )
    }

    // MARK: Short states

    private var stateSections: [TVWallSection] {
        if browser.didCancel {
            return [statePanel(symbol: "pause.circle", loading: false,
                               title: "已取消加载",
                               message: "重新载入会从当前条件的第一页开始。"),
                    actionSection(id: "catalog-cancel-reload", title: "重新加载",
                                  label: "重新加载已取消的目录") { browser.retry() }]
        }
        if let error = browser.error {
            return [statePanel(symbol: "wifi.exclamationmark", loading: false,
                               title: "目录暂时无法载入",
                               message: error),
                    actionSection(id: "catalog-retry", title: "重试",
                                  label: "重试载入目录") { browser.retry() }]
        }
        if browser.isLoading || !browser.didLoad {
            return [statePanel(symbol: nil, loading: true,
                               title: "正在寻找符合条件的作品",
                               message: "正在从 Bangumi 读取目录。"),
                    actionSection(id: "catalog-load-cancel", title: "取消",
                                  label: "取消加载目录") { browser.cancelFirstLoad() }]
        }
        if browser.hasMore {
            return [statePanel(symbol: "arrow.down.circle", loading: false,
                               title: "当前页已被筛选清空",
                               message: "后续还有作品，可以继续载入下一批。"),
                    actionSection(id: "catalog-empty-continue", title: "继续加载",
                                  label: "继续加载后续目录") { browser.loadMore() }]
        }
        let hasConditions = browser.query.hasConditions
        return [statePanel(symbol: "magnifyingglass", loading: false,
                           title: "没有找到符合条件的番剧",
                           message: hasConditions
                               ? "放宽年份、形式或题材，再看看。"
                               : "当前目录没有返回作品，可以重新载入。"),
                actionSection(id: "catalog-empty-primary",
                              title: hasConditions ? "清除条件" : "重新加载",
                              label: hasConditions ? "清除条件，恢复默认条件与热度排序"
                                                  : "重新加载目录") {
            if hasConditions {
                browser.clearConditions()
                model.catalogFocusID = "catalog-tool-filter"
            } else {
                browser.retry()
            }
        }]
    }

    private func statePanel(symbol: String?, loading: Bool, title: String, message: String) -> TVWallSection {
        TVWallSection(
            id: "catalog-state",
            header: AnyView(CatalogStateStage(symbol: symbol, loading: loading,
                                              title: title, message: message)),
            headerHeight: 360,
            focusTop: 900
        )
    }

    /// One short pill. The cell is only as wide as the label, so the focus
    /// treatment stays on the action instead of a wide rectangle around the
    /// status copy above it.
    private func actionSection(id: String, title: String, label: String,
                               action: @escaping () -> Void) -> TVWallSection {
        let width = Self.stateActionWidth(title)
        return TVWallSection(
            id: "\(id)-row",
            header: nil,
            headerHeight: 0,
            size: CGSize(width: width, height: 64),
            spacing: 28,
            focusTop: 900,
            centersItems: true,
            items: [TVWallItem(
                id: id,
                label: label,
                focusScale: 1,
                width: width,
                content: { focused in AnyView(CatalogActionPill(title: title, focused: focused)) },
                select: action
            )]
        )
    }

    private static func stateActionWidth(_ title: String) -> CGFloat {
        let font = UIFont.systemFont(ofSize: 23, weight: .semibold)
        let text = ceil((title as NSString).size(withAttributes: [.font: font]).width)
        return min(480, max(168, text + 88))
    }

    // MARK: Footer

    private var footerSection: TVWallSection? {
        if let pageError = browser.pageError {
            return footer(id: "catalog-paging-error",
                          text: "下一页加载失败，已载入作品仍可浏览。",
                          actionID: "catalog-more-retry", actionTitle: "重试这一页",
                          actionLabel: "重试这一页，\(pageError)") {
                if let lastCardID { model.catalogFocusID = lastCardID }
                browser.loadMore()
            }
        }
        if browser.isLoadingMore {
            return TVWallSection(
                id: "catalog-paging",
                header: AnyView(HStack(spacing: 14) {
                    ProgressView().controlSize(.small)
                    Text("正在载入下一页…").font(.system(size: 19, weight: .medium)).foregroundStyle(.secondary)
                    Spacer(minLength: 24)
                }
                .padding(.horizontal, 64)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .accessibilityIdentifier("catalog-spinner")),
                headerHeight: 70
            )
        }
        if browser.isSoftRefreshing {
            return TVWallSection(
                id: "catalog-soft-refresh",
                header: AnyView(HStack(spacing: 14) {
                    ProgressView().controlSize(.small)
                    Text("正在更新目录…").font(.system(size: 19, weight: .medium)).foregroundStyle(.secondary)
                    Spacer(minLength: 24)
                }
                .padding(.horizontal, 64)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .accessibilityIdentifier("catalog-soft-refresh")),
                headerHeight: 70
            )
        }
        if let refreshNotice = browser.refreshNotice {
            return footer(id: "catalog-refresh-notice", text: refreshNotice,
                          actionID: "catalog-refresh-retry", actionTitle: "再试一次",
                          actionLabel: "再试一次更新目录") {
                browser.retry()
            }
        }
        if let notice = browser.endReason?.notice {
            return footer(id: "catalog-window-notice", text: notice,
                          actionID: "catalog-window-adjust", actionTitle: "调整条件",
                          actionLabel: "调整条件，\(notice)") {
                presentMenu(.filter, from: "catalog-tool-filter")
            }
        }
        guard browser.didLoad, !browser.hasMore else { return nil }
        let count = browser.subjects.count
        return TVWallSection(
            id: "catalog-end",
            header: AnyView(Text("已载入 \(count) 部 · 已显示本次条件的全部结果")
                .font(.system(size: 19, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .padding(.horizontal, 64)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .accessibilityIdentifier("catalog-end-footer")),
            headerHeight: 70
        )
    }

    private func footer(id: String, text: String, actionID: String, actionTitle: String,
                        actionLabel: String, action: @escaping () -> Void) -> TVWallSection {
        TVWallSection(
            id: id,
            header: AnyView(Text(text)
                .font(.system(size: 19, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .padding(.horizontal, 64)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)),
            headerHeight: 46,
            size: CGSize(width: 236, height: 56),
            spacing: 26,
            alignsTrailing: true,
            items: [TVWallItem(
                id: actionID,
                label: actionLabel,
                focusScale: 1,
                width: 236,
                content: { focused in AnyView(CatalogFooterAction(title: actionTitle, focused: focused)) },
                select: action
            )]
        )
    }

    // MARK: Stage overlay

    private var previewOverlay: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let subject = previewSubject {
                PosterPreviewStage(
                    subject: subject,
                    synopsis: model.displaySynopsis(for: subject),
                    isSynopsisLoading: model.isSynopsisResolving(for: subject),
                    identifierPrefix: "catalog-preview"
                )
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

// MARK: - Header pieces

/// The one-line page header. Drawn by the wall section's non-interactive
/// background in the normal wall state.
struct CatalogLibraryTitleLine: View {
    var subtitle: String = "Bangumi 动画目录"

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 18) {
            Text("番剧库")
                .font(.system(size: 29, weight: .bold))
                .foregroundStyle(.primary)
            Text(subtitle)
                .font(.system(size: 18, weight: .medium).monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer(minLength: 16)
        }
        .padding(.horizontal, 64)
        .frame(height: 72)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("番剧库，\(subtitle)")
        .accessibilityAddTraits(.isHeader)
    }
}

struct CatalogToolPill: View {
    let title: String
    let symbol: String
    var badge = false
    let focused: Bool
    var interactive = true

    var body: some View {
        TVSurfacePill(
            title: title,
            symbol: symbol,
            badgeDot: badge,
            selected: false,
            focused: focused,
            fillsWidth: true
        )
        .padding(.vertical, 8)
        .accessibilityHidden(!interactive)
    }
}

// MARK: - Chips

private struct CatalogConditionChip: View {
    let title: String
    let focused: Bool
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @Environment(\.dokiReduceTransparency) private var reduceTransparency

    var body: some View {
        HStack(spacing: 10) {
            Text(title)
                .font(.system(size: 20, weight: .semibold))
                .lineLimit(1)
            Image(systemName: "xmark")
                .font(.system(size: 13, weight: .bold))
                .opacity(focused ? 0.78 : 0.55)
        }
        .foregroundStyle(focused ? TVDesignTokens.focusText(for: scheme) : Color.primary)
        .padding(.horizontal, 20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            Capsule().fill(
                focused
                    ? TVDesignTokens.focusFill(for: scheme)
                    : TVDesignTokens.surface1(for: scheme, reduceTransparency: reduceTransparency)
            )
        }
        .overlay {
            if !focused {
                Capsule().strokeBorder(TVDesignTokens.specularRim(for: scheme), lineWidth: 1)
            }
        }
        .shadow(color: TVDesignTokens.focusShadow(for: scheme, focused: focused), radius: focused ? 14 : 4, y: focused ? 5 : 2)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: focused)
    }
}

private struct CatalogClearChip: View {
    let focused: Bool
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiReduceMotion) private var reduceMotion

    var body: some View {
        Text("全部清除")
            .font(.system(size: 20, weight: .semibold))
            .foregroundStyle(focused ? TVDesignTokens.focusText(for: scheme) : Color.secondary)
            .padding(.horizontal, 18)
            .frame(maxHeight: .infinity)
            .background {
                if focused { Capsule().fill(TVDesignTokens.focusFill(for: scheme)) }
            }
            .shadow(color: TVDesignTokens.focusShadow(for: scheme, focused: focused), radius: focused ? 14 : 0, y: focused ? 5 : 0)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: focused)
    }
}

// MARK: - State pieces

private struct CatalogStateStage: View {
    let symbol: String?
    let loading: Bool
    let title: String
    let message: String
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(spacing: 16) {
            if loading {
                ProgressView()
                    .controlSize(.large)
                    .tint(TVDesignTokens.accent(for: scheme))
                    .frame(height: 44)
            } else if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: 40, weight: .light))
                    .foregroundStyle(TVDesignTokens.accent(for: scheme).opacity(0.85))
                    .frame(height: 44)
            }
            Text(title)
                .font(.system(size: 32, weight: .semibold))
                .foregroundStyle(.primary)
                .multilineTextAlignment(.center)
            Text(message)
                .font(.system(size: 20, weight: .regular))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 640)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .padding(.bottom, 8)
        .padding(.horizontal, 80)
        .accessibilityElement(children: .combine)
    }
}

private struct CatalogActionPill: View {
    let title: String
    let focused: Bool

    var body: some View {
        HStack {
            Spacer(minLength: 0)
            TVSurfacePill(title: title, focused: focused, fillsWidth: true)
                .focusEffectDisabled()
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct CatalogFooterAction: View {
    let title: String
    let focused: Bool

    var body: some View {
        TVSurfacePill(title: title, focused: focused, compact: true, fillsWidth: true)
            .padding(.vertical, 4)
    }
}
