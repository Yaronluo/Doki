import SwiftUI
import UIKit
import DokiCore
import DokiUI
import DokiAI
import DokiAppCore

/// Search is a three-state stage rather than a form:
/// - system search layer expanded: results or idle shelves sit cleanly under the native bar & keyboard
/// - work preview active: system search collapses while the selected row moves to the bottom preview stage
/// - empty query: intrinsic-width recent search capsules, currently airing 6-column row, and this season's picks
struct SearchView: View {
    @Bindable var model: AppModel
    var isActive = true
    @State private var submission = 0
    @State private var handledSubmission = 0
    @State private var handledAISubmission = 0
    @State private var lastScope: SearchScope = .all
    @State private var lastAIScope: SearchScope = .all
    var body: some View {
        let preview = model.posterPreviewIDs[.search] != nil
        TVSearchHost(query: model.searchQuery, preview: preview,
                     restoresFocus: model.searchRestoresPosterFocus,
                     onQuery: { model.searchQuery = $0 }, onSubmit: {
                         model.commitSearchTypingSession()
                         submission += 1
                     }) { top in
            SearchScreen(model: model, isActive: isActive,
                         isSearchPresented: !preview,
                         normalTopInset: top > 0 ? top + 24 : 90)
        }
        .ignoresSafeArea(.container, edges: .bottom)
        .task(id: [model.hubURLString, model.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines), model.searchScope.rawValue, String(submission)]) {
            let submitted = submission != handledSubmission
            handledSubmission = submission
            let scopeChanged = model.searchScope != lastScope
            lastScope = model.searchScope
            await model.searchForCurrentScope(
                loadMore: false,
                revalidate: submitted,
                debounce: !submitted && !scopeChanged
            )
        }
        .task(id: [model.hubURLString, model.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines), model.searchScope.rawValue, String(model.ai.aiSearchEnabled), String(submission)]) {
            let query = model.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
            let submitted = submission != handledAISubmission
            handledAISubmission = submission
            let scopeChanged = model.searchScope != lastAIScope
            lastAIScope = model.searchScope
            guard model.ai.aiSearchEnabled, !query.isEmpty else {
                model.resetAISearchState()
                return
            }
            await model.searchWithAI(
                scope: model.searchScope,
                revalidate: submitted,
                debounce: !submitted && !scopeChanged
            )
        }
    }
}

private struct SearchScreen: View {
    @Bindable var model: AppModel
    var isActive: Bool
    var isSearchPresented: Bool
    var normalTopInset: CGFloat

    @State private var manageHistory = false

    private static let cardWidth: CGFloat = 240
    private static let cardHeight: CGFloat = 452
    private static let cardGap: CGFloat = 38
    private static let rowGap: CGFloat = 38
    private static let posterFocusRing = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .light
            ? UIColor.black.withAlphaComponent(0.82)
            : UIColor.white
    })

    private var trimmedQuery: String {
        model.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    private var hasQuery: Bool { !trimmedQuery.isEmpty }
    private var searchOpen: Bool { isActive && isSearchPresented }
    private var results: [Subject] { model.searchResults }
    private var entityResults: [SearchEntityResult] { model.displayedEntitySearchResults }
    private var spotlightEntities: [SearchEntityResult] { model.spotlightEntityResults }
    private var currentEntityKey: String {
        AppModel.entitySearchKey(scope: model.searchScope, query: trimmedQuery)
    }
    private var isWaiting: Bool {
        guard hasQuery else { return false }
        if model.usesFixtures { return false }
        if model.isSearching { return true }
        if model.searchError != nil { return false }
        return model.completedSearchQuery != trimmedQuery
    }
    private var isWaitingEntities: Bool {
        guard hasQuery else { return false }
        if model.usesFixtures { return false }
        if model.isSearchingEntities { return true }
        if model.entitySearchError != nil { return false }
        return model.completedEntitySearchKey != currentEntityKey
    }
    private var total: Int { model.searchDisplayTotal }
    private var showsFirstLoad: Bool { hasQuery && results.isEmpty && isWaiting }
    private var showsError: Bool { hasQuery && results.isEmpty && !isWaiting && model.searchError != nil }
    private var showsEmpty: Bool {
        hasQuery && results.isEmpty && !isWaiting && model.searchError == nil
            && (model.usesFixtures || model.completedSearchQuery == trimmedQuery)
    }
    private var showsEntityFirstLoad: Bool { hasQuery && entityResults.isEmpty && isWaitingEntities }
    private var showsEntityError: Bool { hasQuery && entityResults.isEmpty && !isWaitingEntities && model.entitySearchError != nil }
    private var showsEntityEmpty: Bool {
        hasQuery && entityResults.isEmpty && !isWaitingEntities && model.entitySearchError == nil
            && (model.usesFixtures || model.completedEntitySearchKey == currentEntityKey)
    }

    var body: some View {
        PosterPreviewWall(model: model, tab: .search,
            sections: sections,
            active: isActive && model.searchPath.isEmpty && model.playerRoute == nil && !manageHistory,
            focusID: model.searchFocusID,
            systemUp: true,
            prefersInitialFocus: model.searchRestoresPosterFocus,
            bottomReserve: 42,
            normalTopInset: normalTopInset,
            onFocus: { id in
                model.searchFocusID = id
                if id.hasPrefix("search-") {
                    model.commitSearchTypingSession()
                }
            },
            onBoundary: model.wallBoundary,
            onViewport: { model.rootHeaderVisible[.search] = $0 }
        )
        .background(DokiBackground())
        .sheet(isPresented: $manageHistory, onDismiss: restoreFocusAfterHistorySheet) {
            SearchHistorySheet(model: model)
        }
        .onAppear { model.searchUIIsActive = isSearchPresented }
        .onDisappear {
            model.searchUIIsActive = false
            model.commitSearchTypingSession()
        }
        .onChange(of: isSearchPresented) { _, presented in
            model.searchUIIsActive = presented && isActive
            guard !presented, isActive, model.posterPreviewIDs[.search] == nil,
                  !model.searchRestoresPosterFocus else { return }
            focusFirstContent()
        }
        .onChange(of: model.searchResults.map(\.id)) { _, _ in
            guard isActive, hasQuery, let first = results.first else { return }
            let recoveringFromError = model.searchFocusID == "search-error-retry"
            let needsInitialFocus = !searchOpen && model.searchFocusID == nil
            if recoveringFromError || needsInitialFocus {
                model.searchFocusID = "search-\(first.id)"
            }
        }
        .onChange(of: model.searchQuery) { _, _ in
            model.setPosterPreview(nil, in: .search)
            model.searchRestoresPosterFocus = false
            model.searchFocusID = nil
        }
        .task(id: "\(model.hubURLString)|\(model.searchFocusID ?? "")") {
            let target = focusedWallSubject
            await model.scheduleFocusArtworkPreheat(centerID: target?.id, wall: target?.wall ?? [])
        }
    }

    private var focusedWallSubject: (id: String, wall: [Subject])? {
        guard let focus = model.searchFocusID else { return nil }
        if hasQuery {
            guard focus.hasPrefix("search-") else { return nil }
            let id = String(focus.dropFirst("search-".count))
            guard results.contains(where: { $0.id == id }) else { return nil }
            return (id, results)
        }
        if focus.hasPrefix("popular-") {
            let id = String(focus.dropFirst("popular-".count))
            guard hotSubjects.contains(where: { $0.id == id }) else { return nil }
            return (id, hotSubjects)
        }
        if focus.hasPrefix("season-") {
            let id = String(focus.dropFirst("season-".count))
            guard seasonSubjects.contains(where: { $0.id == id }) else { return nil }
            return (id, seasonSubjects)
        }
        return nil
    }

    private func focusFirstContent() {
        if hasQuery {
            if model.searchScope == .all || model.searchScope == .subjects {
                if let first = results.first {
                    model.searchFocusID = "search-\(first.id)"
                } else if let firstEntity = spotlightEntities.first {
                    model.searchFocusID = "entity-\(firstEntity.id)"
                } else {
                    model.searchFocusID = "scope-\(model.searchScope.rawValue)"
                }
            } else if let firstEntity = entityResults.first {
                model.searchFocusID = "entity-\(firstEntity.id)"
            } else {
                model.searchFocusID = "scope-\(model.searchScope.rawValue)"
            }
        } else if let first = packedHistoryQueries.first {
            model.searchFocusID = "history-\(first)"
        } else if let first = hotSubjects.first {
            model.searchFocusID = "popular-\(first.id)"
        } else if let first = seasonSubjects.first {
            model.searchFocusID = "season-\(first.id)"
        }
    }

    private func restoreFocusAfterHistorySheet() {
        if !packedHistoryQueries.isEmpty {
            model.searchFocusID = nil
            Task { @MainActor in
                model.searchFocusID = "history-manage"
            }
        } else {
            focusFirstContent()
        }
    }

    // MARK: Sections

    private var sections: [TVWallSection] {
        guard hasQuery else { return idleSections }
        let aiSections = aiSearchTopSections
        switch model.searchScope {
        case .all:
            return [scopeSection] + aiSections + allScopeSections.dropFirst()
        case .subjects:
            return [scopeSection] + aiSections + subjectResultSections
        case .studios, .voiceActors, .staff, .characters:
            return [scopeSection] + aiSections + entityScopeSections
        }
    }

    private var scopeSection: TVWallSection {
        let activeTotal: Int? = (!model.isSearchingCurrentScope && hasQuery)
            ? model.combinedSearchDisplayTotal
            : nil
        var items: [TVWallItem] = SearchScope.allCases.map { scope in
            let selected = model.searchScope == scope
            let badgeCount = selected ? activeTotal : nil
            let labelWithCount = badgeCount.map { "\(scope.title) \($0)" } ?? scope.title
            let width = SearchScopeMetrics.width(for: labelWithCount) + (selected ? 20 : 0)
            return TVWallItem(
                id: "scope-\(scope.rawValue)",
                label: labelWithCount,
                revision: AnyHashable("scope|\(scope.rawValue)|\(selected)|\(badgeCount ?? -1)"),
                focusScale: 1,
                width: width,
                content: { focused in
                    AnyView(SearchScopePill(
                        title: scope.title,
                        count: badgeCount,
                        selected: selected,
                        focused: focused
                    ))
                },
                select: {
                    model.searchScope = scope
                    model.setPosterPreview(nil, in: .search)
                }
            )
        }
        let aiEnabled = model.ai.aiSearchEnabled
        items.append(TVWallItem(
            id: "scope-ai-toggle",
            label: aiEnabled ? "AI 联想：已开启" : "AI 联想：已关闭",
            focusScale: 1,
            width: SearchScopeMetrics.width(for: aiEnabled ? "AI 联想 ✓" : "AI 联想") + 22,
            content: { focused in
                AnyView(SearchScopePill(
                    title: aiEnabled ? "✦ AI 联想" : "AI 联想",
                    selected: aiEnabled,
                    focused: focused
                ))
            },
            select: {
                let next = !model.ai.aiSearchEnabled
                model.ai.aiSearchEnabled = next
                if !next {
                    model.resetAISearchState()
                }
            }
        ))
        return TVWallSection(
            id: "search-scope",
            headerHeight: 6,
            size: CGSize(width: 140, height: SearchHistoryMetrics.pillHeight),
            gap: 14,
            spacing: 24,
            revealsWholeRow: true,
            items: items
        )
    }

    private var aiSearchTopSections: [TVWallSection] {
        guard model.ai.aiSearchEnabled, hasQuery else { return [] }
        let expectedKey = AppModel.aiSearchKey(scope: model.searchScope, query: trimmedQuery)
        let isLoadingAI = model.isSearchingAI || (model.aiSearchError == nil && model.completedAISearchKey != expectedKey)
        let items = model.displayedAISearchResults

        if isLoadingAI && items.isEmpty {
            return [TVWallSection(
                id: "search-ai-loading",
                header: AnyView(SearchSectionHeader(title: "✦ AI 搜索结果", count: "正在联想并核验站内条目…")),
                headerHeight: 42,
                size: CGSize(width: 520, height: 84),
                gap: 20,
                spacing: 28,
                revealsWholeRow: true,
                items: [TVWallItem(
                    id: "search-ai-loading-card",
                    label: "AI 正在联想",
                    focusScale: 1,
                    width: 520,
                    content: { _ in
                        AnyView(
                            HStack(spacing: 14) {
                                ProgressView()
                                Text("AI 正在联想并核验站内真实条目…")
                                    .font(.system(size: 21, weight: .medium))
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 22)
                            .frame(width: 520, height: 84, alignment: .leading)
                            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        )
                    },
                    select: {}
                )]
            )]
        }

        if let error = model.aiSearchError, items.isEmpty {
            return [TVWallSection(
                id: "search-ai-error",
                header: AnyView(SearchSectionHeader(title: "✦ AI 搜索结果", count: error)),
                headerHeight: 42,
                size: CGSize(width: 300, height: 74),
                gap: 20,
                spacing: 28,
                revealsWholeRow: true,
                items: [TVWallItem(
                    id: "search-ai-retry",
                    label: model.ai.isActiveProviderReady ? "重试 AI 联想" : "前往设置配置 AI",
                    focusScale: 1.03,
                    width: 300,
                    content: { focused in
                        AnyView(
                            Text(model.ai.isActiveProviderReady ? "重试 AI 联想" : "前往设置 → AI 助手")
                                .font(.system(size: 22, weight: .semibold))
                                .foregroundStyle(focused ? .black : .primary)
                                .frame(width: 300, height: 74)
                                .background(
                                    focused ? Color.white : Color.primary.opacity(0.12),
                                    in: RoundedRectangle(cornerRadius: 18, style: .continuous)
                                )
                        )
                    },
                    select: {
                        if model.ai.isActiveProviderReady {
                            Task {
                                await model.searchWithAI(scope: model.searchScope, revalidate: true, debounce: false, preferThinking: true)
                            }
                        } else {
                            model.selectedTab = .settings
                        }
                    }
                )]
            )]
        }

        guard !items.isEmpty else { return [] }

        let subtitle = model.aiSearchSummary?.trimmingCharacters(in: .whitespacesAndNewlines)
        let headerCount = (subtitle?.isEmpty == false) ? subtitle : "\(items.count) 项实名核验"

        return [TVWallSection(
            id: "search-ai-results",
            header: AnyView(SearchSectionHeader(title: "✦ AI 搜索结果", count: headerCount)),
            headerHeight: 44,
            size: CGSize(width: 380, height: 132),
            gap: 24,
            spacing: 34,
            revealsWholeRow: true,
            items: items.map { item in
                switch item.payload {
                case .subject(let subject):
                    return TVWallItem(
                        id: "ai-subject-\(subject.id)",
                        label: subject.title,
                        focusScale: 1.04,
                        width: 380,
                        content: { focused in
                            AnyView(TVAISearchSubjectCard(subject: subject, reason: item.reason, focused: focused))
                        },
                        select: {
                            model.commitSearchTypingSession()
                            model.pushSubjectRoute(.subject(subject.id))
                        }
                    )
                case .entity(let entity):
                    return TVWallItem(
                        id: "ai-entity-\(entity.id)",
                        label: entity.displayName,
                        focusScale: 1.04,
                        width: 380,
                        content: { focused in
                            AnyView(TVSearchEntityCard(
                                entity: entity,
                                studioLogoURLs: model.studioLogoCandidateURLs(for: entity),
                                focused: focused
                            ))
                        },
                        select: {
                            model.commitSearchTypingSession()
                            model.pushSubjectRoute(model.route(for: entity))
                        }
                    )
                }
            }
        )]
    }

    private var allScopeSections: [TVWallSection] {
        var result: [TVWallSection] = [scopeSection]
        let promoteEntities = model.shouldPromoteEntitiesAboveSubjects

        if promoteEntities && !spotlightEntities.isEmpty {
            result.append(entityShelfSection(
                id: "search-entities",
                title: "相关厂牌、影人与角色",
                count: "\(spotlightEntities.count) 项",
                entities: spotlightEntities
            ))
        }

        if results.isEmpty && !spotlightEntities.isEmpty && !isWaiting {
            if !promoteEntities {
                result.append(entityShelfSection(
                    id: "search-entities",
                    title: "相关厂牌、影人与角色",
                    count: "\(spotlightEntities.count) 项",
                    entities: spotlightEntities
                ))
            }
            result.append(contentsOf: directSourceSections)
            return result
        }

        if results.isEmpty && spotlightEntities.isEmpty && isWaitingEntities {
            result.append(loadingSection)
            return result
        }

        result.append(contentsOf: subjectResultSections)
        if !promoteEntities && !spotlightEntities.isEmpty {
            result.append(entityShelfSection(
                id: "search-entities",
                title: "相关厂牌、影人与角色",
                count: "\(spotlightEntities.count) 项",
                entities: spotlightEntities
            ))
        }
        return result
    }

    private var hasAISearchHits: Bool {
        model.ai.aiSearchEnabled && !model.displayedAISearchResults.isEmpty
    }

    private var subjectResultSections: [TVWallSection] {
        if results.isEmpty {
            if showsFirstLoad { return [loadingSection] }
            if showsError, let error = model.searchError {
                return errorSections(error) + directSourceSections
            }
            if showsEmpty {
                return hasAISearchHits ? directSourceSections : (emptySections + directSourceSections)
            }
            return [loadingSection]
        }
        var result: [TVWallSection] = []
        if let error = model.searchError, !isWaiting {
            result.append(errorNoticeSection(error))
        }
        result.append(resultsStageSection)
        if let error = model.searchError, !isWaiting, model.hasMoreSearchResults {
            result.append(errorStatusSection(error))
        }
        if !model.usesFixtures, model.searchOffset < total,
           model.completedSearchQuery == trimmedQuery {
            result.append(loadMoreSection)
        }
        result.append(contentsOf: directSourceSections)
        return result
    }

    private var entityScopeSections: [TVWallSection] {
        if entityResults.isEmpty {
            if showsEntityFirstLoad { return [loadingSection] }
            if showsEntityError, let error = model.entitySearchError {
                return entityErrorSections(error)
            }
            if showsEntityEmpty { return hasAISearchHits ? [] : entityEmptySections }
            return [loadingSection]
        }
        var result: [TVWallSection] = []
        if let error = model.entitySearchError, !isWaitingEntities {
            result.append(errorNoticeSection(error))
        }
        result.append(entityGridSection)
        if !model.usesFixtures, model.hasMoreEntitySearchResults {
            result.append(entityLoadMoreSection)
        }
        return result
    }

    private func entityShelfSection(
        id: String,
        title: String,
        count: String?,
        entities: [SearchEntityResult]
    ) -> TVWallSection {
        TVWallSection(
            id: id,
            header: AnyView(SearchSectionHeader(title: title, count: count)),
            headerHeight: 42,
            size: CGSize(width: 340, height: 112),
            gap: 24,
            spacing: 34,
            revealsWholeRow: true,
            items: entities.map { entity in
                TVWallItem(
                    id: "entity-\(entity.id)",
                    label: entity.displayName,
                    focusScale: 1.03,
                    width: 340,
                    content: { focused in
                        AnyView(TVSearchEntityCard(
                            entity: entity,
                            studioLogoURLs: model.studioLogoCandidateURLs(for: entity),
                            focused: focused
                        ))
                    },
                    select: {
                        model.commitSearchTypingSession()
                        model.pushSubjectRoute(model.route(for: entity))
                    }
                )
            }
        )
    }

    private var entityGridSection: TVWallSection {
        TVWallSection(
            id: "search-entity-grid",
            header: AnyView(SearchSectionHeader(
                title: model.searchScope.title,
                count: "共 \(model.entitySearchDisplayTotal) \(model.searchScope.unitLabel)"
            )),
            headerHeight: 44,
            size: CGSize(width: 380, height: 122),
            gap: 26,
            spacing: 28,
            grid: true,
            revealsWholeRow: true,
            items: entityResults.map { entity in
                TVWallItem(
                    id: "entity-\(entity.id)",
                    label: entity.displayName,
                    focusScale: 1.03,
                    width: 380,
                    content: { focused in
                        AnyView(TVSearchEntityCard(
                            entity: entity,
                            studioLogoURLs: model.studioLogoCandidateURLs(for: entity),
                            focused: focused
                        ))
                    },
                    select: {
                        model.commitSearchTypingSession()
                        model.pushSubjectRoute(model.route(for: entity))
                    }
                )
            }
        )
    }

    private var entityLoadMoreSection: TVWallSection {
        let width = SearchActionMetrics.width(for: "载入更多")
        return TVWallSection(
            id: "search-entity-more",
            headerHeight: 16,
            size: CGSize(width: width, height: SearchActionMetrics.height),
            gap: 20,
            spacing: 36,
            centersItems: true,
            items: [TVWallItem(
                id: "search-entity-more",
                label: "载入更多",
                focusScale: 1,
                width: width,
                content: { focused in
                    AnyView(SearchActionPill(title: "载入更多", symbol: "plus", focused: focused))
                },
                select: {
                    Task { await model.searchEntities(scope: model.searchScope, loadMore: true) }
                }
            )]
        )
    }

    private var entityEmptySections: [TVWallSection] {
        let width = SearchActionMetrics.width(for: "在「全部」中搜索")
        return [
            TVWallSection(
                id: "search-entity-empty",
                header: AnyView(SearchStateStage(
                    symbol: model.searchScope.systemImage,
                    title: model.searchScope.emptyTitle,
                    message: model.searchScope.emptyDescription
                )),
                headerHeight: 270
            ),
            TVWallSection(
                id: "search-entity-empty-actions",
                size: CGSize(width: width, height: SearchActionMetrics.height),
                gap: 20,
                centersItems: true,
                items: [TVWallItem(
                    id: "search-entity-empty-all",
                    label: "在「全部」中搜索",
                    focusScale: 1,
                    width: width,
                    content: { focused in
                        AnyView(SearchActionPill(title: "在「全部」中搜索", symbol: "sparkles", focused: focused))
                    },
                    select: {
                        model.searchScope = .all
                    }
                )]
            )
        ]
    }

    private func entityErrorSections(_ error: String) -> [TVWallSection] {
        let retryWidth = SearchActionMetrics.width(for: "重试")
        return [
            TVWallSection(
                id: "search-entity-error",
                header: AnyView(SearchStateStage(
                    symbol: "exclamationmark.circle",
                    title: "搜索暂时不可用",
                    message: error
                )),
                headerHeight: 270
            ),
            TVWallSection(
                id: "search-entity-error-actions",
                size: CGSize(width: retryWidth, height: SearchActionMetrics.height),
                gap: 20,
                centersItems: true,
                items: [TVWallItem(
                    id: "search-error-retry",
                    label: "重试",
                    focusScale: 1,
                    width: retryWidth,
                    content: { focused in
                        AnyView(SearchActionPill(title: "重试", symbol: "arrow.clockwise", focused: focused))
                    },
                    select: {
                        model.entitySearchError = nil
                        if !model.usesFixtures {
                            Task { await model.searchEntities(scope: model.searchScope, revalidate: true) }
                        }
                    }
                )]
            )
        ]
    }

    private var idleSections: [TVWallSection] {
        var result: [TVWallSection] = []
        if !packedHistoryQueries.isEmpty {
            result.append(historySection)
        }
        if !hotSubjects.isEmpty {
            result.append(shelfSection(
                id: "popular",
                title: "正在热播",
                count: "本季热门",
                subjects: hotSubjects,
                spacingAfter: 34
            ))
        }
        if !seasonSubjects.isEmpty {
            result.append(shelfSection(
                id: "season",
                title: "本季新番",
                count: seasonCount ?? "\(seasonSubjects.count) 部",
                subjects: seasonSubjects,
                spacingAfter: 34
            ))
        }
        let featuredEntities = model.featuredIdleSearchEntities(studioLimit: 6, creatorLimit: 6)
        if !featuredEntities.isEmpty {
            result.append(entityShelfSection(
                id: "featured-entities",
                title: "热门厂牌与影人",
                count: "\(featuredEntities.count) 项",
                entities: featuredEntities
            ))
        }
        if result.isEmpty {
            result.append(TVWallSection(
                id: "search-idle-hint",
                header: AnyView(SearchStateStage(
                    symbol: "magnifyingglass",
                    title: "搜索番剧与影人",
                    message: "输入番名、声优、制作人员、厂牌或角色名，按确认开始检索。"
                )),
                headerHeight: 270
            ))
        }
        return result
    }

    private var hotSubjects: [Subject] {
        Array(model.popularSubjects.prefix(6))
    }

    private var seasonSubjects: [Subject] {
        let hot = Set(hotSubjects.map(\.id))
        return Array(model.seasonPicks.filter { !hot.contains($0.id) }.prefix(12))
    }

    private var seasonCount: String? {
        guard let first = seasonSubjects.first else { return nil }
        var parts: [String] = []
        if first.year > 0 { parts.append(String(first.year)) }
        if !first.season.isEmpty { parts.append(first.season) }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    private var packedHistoryQueries: [String] {
        SearchHistoryMetrics.pack(model.searchHistory)
    }

    private var historySection: TVWallSection {
        let queries = packedHistoryQueries
        var items: [TVWallItem] = queries.map { query in
            let width = SearchHistoryMetrics.queryWidth(query)
            return TVWallItem(
                id: "history-\(query)",
                label: query,
                menu: [
                    TVWallCommand(title: "删除这条记录") {
                        model.removeSearch(query)
                    },
                    TVWallCommand(title: "清空搜索历史") {
                        model.removeSearch(nil)
                    },
                ],
                focusScale: 1,
                width: width,
                content: { focused in
                    AnyView(SearchHistoryPill(title: query, focused: focused))
                },
                select: {
                    model.commitSearchTypingSession()
                    model.searchQuery = query
                }
            )
        }
        items.append(TVWallItem(
            id: "history-manage",
            label: "管理搜索历史",
            focusScale: 1,
            width: SearchHistoryMetrics.manageWidth,
            content: { focused in
                AnyView(SearchManagePill(focused: focused))
            },
            select: { manageHistory = true }
        ))
        return TVWallSection(
            id: "search-history",
            header: AnyView(SearchSectionHeader(title: "最近搜索")),
            headerHeight: 42,
            size: CGSize(width: 180, height: SearchHistoryMetrics.pillHeight),
            gap: SearchHistoryMetrics.gap,
            spacing: 34,
            revealsWholeRow: true,
            items: items
        )
    }

    private var resultsStageSection: TVWallSection {
        TVWallSection(
            id: "search-results",
            header: AnyView(SearchResultsHeader(
                total: total,
                updating: isWaiting,
                error: nil
            )),
            headerHeight: 44,
            size: CGSize(width: Self.cardWidth, height: Self.cardHeight),
            gap: Self.cardGap,
            spacing: Self.rowGap,
            grid: true,
            posterTopGap: 14,
            revealsWholeRow: true,
            items: results.map(resultItem)
        )
    }

    private var loadMoreSection: TVWallSection {
        let width = SearchActionMetrics.width(for: "载入更多")
        return TVWallSection(
            id: "search-more",
            headerHeight: 16,
            size: CGSize(width: width, height: SearchActionMetrics.height),
            gap: 20,
            spacing: 36,
            centersItems: true,
            items: [TVWallItem(
                id: "search-more",
                label: "载入更多",
                focusScale: 1,
                width: width,
                content: { focused in
                    AnyView(SearchActionPill(title: "载入更多", symbol: "plus", focused: focused))
                },
                select: {
                    Task { await model.searchCatalog(loadMore: true) }
                }
            )]
        )
    }

    private var loadingSection: TVWallSection {
        TVWallSection(
            id: "search-loading",
            header: AnyView(SearchStateStage(
                symbol: nil,
                title: "正在搜索…",
                message: "正在从 Bangumi 目录读取结果。",
                loading: true
            )),
            headerHeight: 270
        )
    }

    private var emptySections: [TVWallSection] {
        let width = SearchActionMetrics.width(for: "清空搜索")
        return [
            TVWallSection(
                id: "search-empty",
                header: AnyView(SearchStateStage(
                    symbol: "magnifyingglass",
                    title: "没有找到「\(trimmedQuery)」",
                    message: "试试日文原名、繁体写法，或更短的关键词。"
                )),
                headerHeight: 270
            ),
            TVWallSection(
                id: "search-empty-actions",
                size: CGSize(width: width, height: SearchActionMetrics.height),
                gap: 20,
                centersItems: true,
                items: [TVWallItem(
                    id: "search-empty-clear",
                    label: "清空搜索",
                    focusScale: 1,
                    width: width,
                    content: { focused in
                        AnyView(SearchActionPill(title: "清空搜索", symbol: "xmark", focused: focused))
                    },
                    select: {
                        model.searchQuery = ""
                        Task { @MainActor in
                            focusFirstContent()
                        }
                    }
                )]
            )
        ]
    }

    private func errorSections(_ error: String) -> [TVWallSection] {
        let retryWidth = SearchActionMetrics.width(for: "重试")
        let directWidth = SearchActionMetrics.width(for: "片源直搜")
        var items: [TVWallItem] = [
            TVWallItem(
                id: "search-error-retry",
                label: "重试",
                focusScale: 1,
                width: retryWidth,
                content: { focused in
                    AnyView(SearchActionPill(title: "重试", symbol: "arrow.clockwise", focused: focused))
                },
                select: {
                    model.searchError = nil
                    if model.usesFixtures {
                        if let first = model.searchResults.first {
                            model.searchFocusID = "search-\(first.id)"
                        }
                    } else {
                        Task { await model.searchCatalog(revalidate: true) }
                    }
                }
            )
        ]
        if !model.usesFixtures, !trimmedQuery.isEmpty {
            items.append(TVWallItem(
                id: "search-error-direct-source",
                label: "片源直搜",
                focusScale: 1,
                width: directWidth,
                content: { focused in
                    AnyView(SearchActionPill(
                        title: model.isSearchingDirectSources ? "直搜中…" : "片源直搜",
                        symbol: "play.tv",
                        focused: focused
                    ))
                },
                select: {
                    Task { await model.searchDirectSources(query: trimmedQuery) }
                }
            ))
        }
        return [
            TVWallSection(
                id: "search-error",
                header: AnyView(SearchStateStage(
                    symbol: "exclamationmark.circle",
                    title: "搜索暂时不可用",
                    message: error
                )),
                headerHeight: 270
            ),
            TVWallSection(
                id: "search-error-actions",
                size: CGSize(width: max(retryWidth, directWidth), height: SearchActionMetrics.height),
                gap: 20,
                centersItems: true,
                items: items
            )
        ]
    }

    private var directSourceSections: [TVWallSection] {
        guard !model.usesFixtures,
              !trimmedQuery.isEmpty,
              model.directSourceSearchQuery == trimmedQuery else { return [] }
        let items = model.directSourceSearchResults
        guard !items.isEmpty else { return [] }
        let wallItems: [TVWallItem] = items.map { entry in
            let title = "\(entry.subject.title) · \(entry.ruleName)"
            let width = min(460, max(220, SearchActionMetrics.width(for: title)))
            return TVWallItem(
                id: "direct-\(entry.id)",
                label: title,
                focusScale: 1,
                width: width,
                content: { focused in
                    AnyView(SearchActionPill(title: title, symbol: "play.circle.fill", focused: focused))
                },
                select: {
                    Task { await model.openDirectSourceSearchResult(entry) }
                }
            )
        }
        return [
            TVWallSection(
                id: "search-direct-sources",
                header: AnyView(SearchSectionHeader(title: "片源直搜结果")),
                headerHeight: 42,
                size: CGSize(width: 280, height: SearchActionMetrics.height),
                gap: 20,
                spacing: 32,
                revealsWholeRow: true,
                items: wallItems
            )
        ]
    }

    private func errorNoticeSection(_ error: String) -> TVWallSection {
        TVWallSection(
            id: "search-error-notice",
            header: AnyView(HStack(spacing: 10) {
                Image(systemName: "info.circle")
                Text(error)
                    .lineLimit(1)
                Spacer(minLength: 24)
            }
            .font(DokiType.caption)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 64)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)),
            headerHeight: 40
        )
    }

    private func errorStatusSection(_ error: String) -> TVWallSection {
        let width = SearchActionMetrics.width(for: "重试")
        return TVWallSection(
            id: "search-error-status",
            header: AnyView(HStack(spacing: 12) {
                Image(systemName: "exclamationmark.circle")
                Text(error)
                    .lineLimit(1)
                Spacer(minLength: 24)
            }
            .font(DokiType.caption)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 64)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)),
            headerHeight: 46,
            size: CGSize(width: width, height: SearchActionMetrics.height),
            gap: 20,
            items: [TVWallItem(
                id: "search-error-retry",
                label: "重试",
                focusScale: 1,
                width: width,
                content: { focused in
                    AnyView(SearchActionPill(title: "重试", symbol: "arrow.clockwise", focused: focused))
                },
                select: {
                    model.searchError = nil
                    if !model.usesFixtures {
                        Task { await model.searchCatalog(revalidate: true) }
                    }
                }
            )]
        )
    }

    private func shelfSection(
        id: String,
        title: String,
        count: String?,
        subjects: [Subject],
        spacingAfter: CGFloat
    ) -> TVWallSection {
        TVWallSection(
            id: id,
            header: AnyView(SearchSectionHeader(title: title, count: count)),
            headerHeight: 42,
            size: CGSize(width: Self.cardWidth, height: Self.cardHeight),
            gap: Self.cardGap,
            spacing: spacingAfter,
            grid: true,
            posterTopGap: 14,
            revealsWholeRow: true,
            items: subjects.map { subject in
                TVWallItem.poster(
                    subject,
                    prefix: id,
                    width: Self.cardWidth,
                    detail: detail(for: subject),
                    rating: subject.rating,
                    focusRing: Self.posterFocusRing
                ) {
                    model.commitSearchTypingSession()
                    model.transitionSourceID = nil
                    model.selectPoster(subject, in: .search)
                }
            }
        )
    }

    private func resultItem(_ subject: Subject) -> TVWallItem {
        TVWallItem.poster(
            subject,
            prefix: "search",
            width: Self.cardWidth,
            detail: detail(for: subject),
            rating: subject.rating,
            focusRing: Self.posterFocusRing
        ) {
            model.commitSearchTypingSession()
            model.transitionSourceID = nil
            model.selectPoster(subject, in: .search)
        }
    }

    private func detail(for subject: Subject) -> String? {
        var parts: [String] = []
        if subject.year > 0 { parts.append(String(subject.year)) }
        if subject.totalEpisodes > 0 { parts.append("\(subject.totalEpisodes) 话") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

// MARK: - Metrics

private enum SearchHistoryMetrics {
    static let pillHeight: CGFloat = 50
    static let gap: CGFloat = 14
    static let manageWidth: CGFloat = 118
    /// Must remain under TVContentWall's intrinsic-width threshold (1504pt on 1760pt viewport).
    static let maxRowWidth: CGFloat = 1480

    static func queryWidth(_ text: String) -> CGFloat {
        let font = UIFont.systemFont(ofSize: 20, weight: .medium)
        let measured = ceil((text as NSString).size(withAttributes: [.font: font]).width)
        return min(276, max(112, measured + 64))
    }

    static func pack(_ history: [String]) -> [String] {
        var packed: [String] = []
        var runningTotal: CGFloat = 0
        for query in history.prefix(6) {
            let w = queryWidth(query)
            let nextTotal = runningTotal + (packed.isEmpty ? 0 : gap) + w
            if packed.isEmpty || nextTotal + gap + manageWidth <= maxRowWidth {
                packed.append(query)
                runningTotal = nextTotal
            } else {
                break
            }
        }
        return packed
    }
}

private enum SearchActionMetrics {
    static let height: CGFloat = 54

    static func width(for title: String) -> CGFloat {
        let font = UIFont.systemFont(ofSize: 21, weight: .semibold)
        let measured = ceil((title as NSString).size(withAttributes: [.font: font]).width)
        return min(340, max(168, measured + 78))
    }
}

private enum SearchScopeMetrics {
    static func width(for title: String) -> CGFloat {
        let font = UIFont.systemFont(ofSize: 20, weight: .semibold)
        let measured = ceil((title as NSString).size(withAttributes: [.font: font]).width)
        return max(108, measured + 56)
    }
}

private struct SearchScopePill: View {
    let title: String
    var count: Int? = nil
    let selected: Bool
    let focused: Bool
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        SearchPillShell(focused: focused, quietOutline: !selected) {
            HStack(spacing: 7) {
                if selected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 15, weight: .bold))
                }
                Text(title)
                    .font(.system(size: 20, weight: selected ? .bold : .medium))
                    .lineLimit(1)
                if let count {
                    Text("\(count)")
                        .font(.system(size: 16, weight: .bold).monospacedDigit())
                        .opacity(0.78)
                }
            }
            .foregroundStyle(
                focused
                    ? TVDesignTokens.focusText(for: colorScheme)
                    : (selected ? TVDesignTokens.accent(for: colorScheme) : Color.primary.opacity(0.84))
            )
        }
    }
}

private struct TVSearchEntityCard: View {
    let entity: SearchEntityResult
    let studioLogoURLs: [URL]
    let focused: Bool
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @Environment(\.dokiReduceTransparency) private var reduceTransparency

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        let accent = Color(dokiHex: entity.accentHex)
        let primaryText = focused ? TVDesignTokens.focusText(for: colorScheme) : Color.primary
        let secondaryText = focused
            ? TVDesignTokens.focusText(for: colorScheme).opacity(0.76)
            : Color.secondary

        HStack(spacing: 16) {
            if entity.isStudio {
                let logoShape = RoundedRectangle(cornerRadius: 16, style: .continuous)
                let urls = studioLogoURLs.isEmpty ? (entity.imageURL.map { [$0] } ?? []) : studioLogoURLs
                ZStack {
                    logoShape.fill(accent.opacity(focused ? 0.22 : (colorScheme == .dark ? 0.24 : 0.14)))
                    if !urls.isEmpty {
                        DokiStudioLogoView(
                            remoteURLs: urls,
                            pixelLimit: 240,
                            maxLogoSize: CGSize(width: 58, height: 48),
                            adaptForDarkSurface: focused ? (colorScheme != .dark) : (colorScheme == .dark),
                            maxUpscale: 1.4
                        ) {
                            Text(String(entity.displayName.prefix(2)))
                                .font(.system(size: 20, weight: .bold))
                                .foregroundStyle(accent)
                                .lineLimit(1)
                        }
                        .padding(6)
                    } else {
                        Text(String(entity.displayName.prefix(2)))
                            .font(.system(size: 20, weight: .bold))
                            .foregroundStyle(accent)
                            .lineLimit(1)
                    }
                }
                .frame(width: 72, height: 72)
                .clipShape(logoShape)
            } else if let imageURL = entity.imageURL {
                DokiArtworkView(
                    assetName: nil,
                    title: entity.displayName,
                    accentHex: entity.accentHex,
                    remoteURL: imageURL,
                    retainWhileLoading: true,
                    imageAlignment: .top,
                    pixelLimit: 240,
                    placeholderStyle: .personBust
                )
                .frame(width: 72, height: 72)
                .clipShape(Circle())
            } else {
                ZStack {
                    Circle()
                        .fill(
                            LinearGradient(
                                colors: [
                                    accent.opacity(focused ? 0.26 : (colorScheme == .dark ? 0.34 : 0.18)),
                                    accent.opacity(focused ? 0.14 : (colorScheme == .dark ? 0.16 : 0.09))
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                    Text(entity.monogram)
                        .font(.system(size: 28, weight: .bold, design: .rounded))
                        .foregroundStyle(focused ? primaryText : (colorScheme == .dark ? Color.white.opacity(0.92) : accent))
                        .lineLimit(1)
                }
                .frame(width: 72, height: 72)
                .overlay {
                    Circle().strokeBorder(accent.opacity(focused ? 0.36 : 0.24), lineWidth: 1)
                }
            }

            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 8) {
                    Text(entity.displayName)
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(primaryText)
                        .lineLimit(1)

                    Text(entity.kindBadge)
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(focused ? primaryText : accent)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(
                            (focused ? primaryText.opacity(0.14) : accent.opacity(0.18)),
                            in: Capsule()
                        )
                }

                Text(entity.subtitle)
                    .font(.system(size: 17, weight: .regular))
                    .foregroundStyle(secondaryText)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 18)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            shape.fill(
                focused
                    ? TVDesignTokens.focusFill(for: colorScheme)
                    : TVDesignTokens.surface1(for: colorScheme, reduceTransparency: reduceTransparency)
            )
        }
        .overlay {
            if !focused {
                shape.strokeBorder(TVDesignTokens.hairline(for: colorScheme), lineWidth: 1)
            }
        }
        .shadow(
            color: TVDesignTokens.focusShadow(for: colorScheme, focused: focused),
            radius: focused ? 20 : 4,
            y: focused ? 8 : 2
        )
        .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: focused)
    }
}

// MARK: - Stage pieces

private struct SearchSectionHeader: View {
    let title: String
    var count: String?

    init(title: String, count: String? = nil) {
        self.title = title
        self.count = count
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Text(title)
                .font(.system(size: 28, weight: .semibold))
                .foregroundStyle(.primary)
            if let count {
                Text(count)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 11)
                    .frame(height: 26)
                    .background(Color.primary.opacity(0.08), in: Capsule())
            }
            Spacer(minLength: 24)
        }
        .padding(.horizontal, 64)
        .padding(.bottom, 2)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
    }
}

private struct SearchResultsHeader: View {
    let total: Int
    let updating: Bool
    let error: String?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Text("搜索结果")
                .font(.system(size: 28, weight: .semibold))
                .foregroundStyle(.primary)
            if total > 0 {
                Text("共 \(total) 部")
                    .font(.system(size: 16, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 11)
                    .frame(height: 26)
                    .background(Color.primary.opacity(0.08), in: Capsule())
            }
            if updating {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("正在更新…")
                }
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(.secondary)
            } else if error != nil {
                Text("搜索暂时不可用，显示上次结果")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 24)
        }
        .padding(.horizontal, 64)
        .padding(.bottom, 2)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
    }
}

private struct SearchPillShell<Content: View>: View {
    let focused: Bool
    var quietOutline = false
    var horizontalPadding: CGFloat = 18
    @ViewBuilder let content: Content
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        content
            .padding(.horizontal, horizontalPadding)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                Capsule().fill(
                    focused
                        ? TVDesignTokens.focusFill(for: colorScheme)
                        : (quietOutline ? .clear : TVDesignTokens.surface1(for: colorScheme, reduceTransparency: reduceTransparency))
                )
            }
            .overlay {
                if !focused {
                    Capsule().strokeBorder(
                        quietOutline ? TVDesignTokens.hairline(for: colorScheme) : TVDesignTokens.hairline(for: colorScheme),
                        lineWidth: 1
                    )
                }
            }
            .scaleEffect(focused ? 1.03 : 1)
            .shadow(
                color: TVDesignTokens.focusShadow(for: colorScheme, focused: focused),
                radius: focused ? 16 : (quietOutline ? 0 : 4),
                y: focused ? 6 : (quietOutline ? 0 : 2)
            )
            .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: focused)
            .contentShape(Capsule())
    }
}

private struct SearchHistoryPill: View {
    let title: String
    let focused: Bool
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        SearchPillShell(focused: focused) {
            HStack(spacing: 8) {
                Image(systemName: "clock.arrow.circlepath")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(focused ? TVDesignTokens.focusText(for: colorScheme).opacity(0.74) : Color.secondary)
                Text(title)
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(focused ? TVDesignTokens.focusText(for: colorScheme) : Color.primary.opacity(0.92))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        }
    }
}

private struct SearchManagePill: View {
    let focused: Bool
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        SearchPillShell(focused: focused, quietOutline: true) {
            HStack(spacing: 7) {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 15, weight: .semibold))
                Text("管理")
                    .font(.system(size: 19, weight: .semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(focused ? TVDesignTokens.focusText(for: colorScheme) : Color.primary.opacity(0.76))
        }
    }
}

private struct SearchActionPill: View {
    let title: String
    let symbol: String
    let focused: Bool
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        SearchPillShell(focused: focused, horizontalPadding: 22) {
            HStack(spacing: 9) {
                Image(systemName: symbol)
                    .font(.system(size: 18, weight: .semibold))
                Text(title)
                    .font(.system(size: 21, weight: .semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(focused ? TVDesignTokens.focusText(for: colorScheme) : Color.primary.opacity(0.90))
        }
    }
}

private struct SearchStateStage: View {
    let symbol: String?
    let title: String
    let message: String
    var loading = false
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(spacing: 14) {
            if loading {
                ProgressView()
                    .controlSize(.large)
                    .tint(TVDesignTokens.accent(for: colorScheme))
                    .frame(height: 48)
            } else if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: 38, weight: .light))
                    .foregroundStyle(TVDesignTokens.accent(for: colorScheme).opacity(0.85))
                    .frame(width: 78, height: 78)
                    .background(TVDesignTokens.surface1(for: colorScheme), in: Circle())
                    .overlay(Circle().strokeBorder(TVDesignTokens.specularRim(for: colorScheme), lineWidth: 1))
            }
            Text(title)
                .font(.system(size: 32, weight: .semibold))
                .foregroundStyle(.primary)
                .multilineTextAlignment(.center)
                .lineLimit(2)
            Text(message)
                .font(.system(size: 20, weight: .regular))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 740)
        }
        .padding(.horizontal, 64)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
    }
}

private struct SearchHistorySheet: View {
    @Bindable var model: AppModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section("搜索历史") {
                    if model.searchHistory.isEmpty {
                        Text("暂无搜索历史")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(model.searchHistory, id: \.self) { query in
                            Button {
                                model.removeSearch(query)
                            } label: {
                                HStack {
                                    Label(query, systemImage: "clock")
                                    Spacer()
                                    Text("删除")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
                Section {
                    if !model.searchHistory.isEmpty {
                        Button(role: .destructive) {
                            model.removeSearch(nil)
                        } label: {
                            Label("清空搜索历史", systemImage: "trash")
                        }
                    }
                    Button("完成") { dismiss() }
                }
            }
            .navigationTitle("管理搜索历史")
        }
    }
}

private struct TVAISearchSubjectCard: View {
    let subject: Subject
    let reason: String?
    let focused: Bool

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        HStack(spacing: 16) {
            DokiArtworkView(
                assetName: subject.posterAsset,
                title: subject.title,
                accentHex: subject.accentHex,
                contentMode: .fill,
                remoteURL: subject.preferredCardPosterURL,
                pixelLimit: 260,
                placeholderStyle: .poster
            )
            .frame(width: 78, height: 108)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

            VStack(alignment: .leading, spacing: 6) {
                Text(subject.title)
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(focused ? .black : .primary)
                    .lineLimit(1)

                HStack(spacing: 10) {
                    if let rating = subject.rating, rating > 0 {
                        HStack(spacing: 4) {
                            Image(systemName: "star.fill")
                                .font(.system(size: 14))
                                .foregroundStyle(Color(dokiHex: "F5A623"))
                            Text(String(format: "%.1f", rating))
                                .font(.system(size: 18, weight: .semibold).monospacedDigit())
                                .foregroundStyle(focused ? .black.opacity(0.85) : .primary)
                        }
                    }
                    if subject.year > 0 {
                        Text(String(subject.year))
                            .font(.system(size: 18).monospacedDigit())
                            .foregroundStyle(focused ? .black.opacity(0.65) : .secondary)
                    }
                }

                if let reason, !reason.isEmpty {
                    Text(reason)
                        .font(.system(size: 17))
                        .foregroundStyle(focused ? .black.opacity(0.75) : .secondary)
                        .lineLimit(2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(12)
        .frame(width: 380, height: 132, alignment: .leading)
        .background(
            focused
                ? Color.white
                : (scheme == .dark ? Color.white.opacity(0.10) : Color.black.opacity(0.06)),
            in: shape
        )
        .overlay {
            shape.strokeBorder(
                focused ? Color.white : DokiTheme.accent.opacity(0.42),
                lineWidth: focused ? 2 : 1
            )
        }
    }
}
