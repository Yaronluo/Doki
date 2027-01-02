import SwiftUI
import DokiCore
import DokiUI
import DokiAI
import DokiAppCore

enum MacSearchResultSort: String, CaseIterable, Identifiable, Sendable {
    case relevance
    case rating
    case latest

    var id: String { rawValue }

    var title: String {
        switch self {
        case .relevance: "综合"
        case .rating: "评分最高"
        case .latest: "最新年份"
        }
    }
}

enum MacSearchFollowFilter: String, CaseIterable, Identifiable, Sendable {
    case all
    case followedOnly
    case unfollowedOnly

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: "全部"
        case .followedOnly: "仅看在追"
        case .unfollowedOnly: "未追番"
        }
    }
}

enum MacSearchEntitySort: String, CaseIterable, Identifiable, Sendable {
    case relevance
    case collects

    var id: String { rawValue }

    var title: String {
        switch self {
        case .relevance: "综合"
        case .collects: "收藏最多"
        }
    }
}

enum MacSearchLogic {
    static func ambientSpotlightSubject(
        query: String,
        results: [Subject],
        popular: [Subject],
        seasonPicks: [Subject]
    ) -> Subject? {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty, let firstResult = results.first {
            return firstResult
        }
        return popular.first ?? seasonPicks.first
    }

    static func quickExploreItems(
        currentYear: Int = Calendar.current.component(.year, from: .now)
    ) -> [SearchQuickExploreItem] {
        SearchQuickExploreItem.defaultItems(currentYear: currentYear)
    }

    static func quickExploreTerms(
        currentYear: Int = Calendar.current.component(.year, from: .now)
    ) -> [String] {
        quickExploreItems(currentYear: currentYear).map(\.title)
    }

    static func matchingFollowedSubjects(
        query: String,
        followed: [Subject],
        limit: Int = 8
    ) -> [Subject] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, limit > 0 else { return [] }

        var seen = Set<String>()
        var result = SubjectSearch.matches(
            query: trimmed,
            subjects: followed,
            limit: limit,
            includeContains: true
        ).map(\.subject).filter { seen.insert($0.id).inserted }

        // Genres remain the last resort, after every name/alias tier.
        if result.count < limit {
            let needle = trimmed.lowercased()
            let genreMatches = followed
                .filter { subject in
                    !seen.contains(subject.id)
                        && subject.genres.contains { $0.lowercased().contains(needle) }
                }
                .sorted { lhs, rhs in
                    let left = lhs.rating ?? -1
                    let right = rhs.rating ?? -1
                    if left != right { return left > right }
                    return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
                }
            for subject in genreMatches where result.count < limit {
                if seen.insert(subject.id).inserted { result.append(subject) }
            }
        }
        return result
    }

    static func filteredAndSortedResults(
        _ results: [Subject],
        sort: MacSearchResultSort,
        followFilter: MacSearchFollowFilter,
        followedIDs: Set<String>
    ) -> [Subject] {
        let filtered: [Subject] = switch followFilter {
        case .all:
            results
        case .followedOnly:
            results.filter { followedIDs.contains($0.id) }
        case .unfollowedOnly:
            results.filter { !followedIDs.contains($0.id) }
        }

        switch sort {
        case .relevance:
            return filtered
        case .rating:
            return filtered.enumerated().sorted { lhs, rhs in
                let leftRating = lhs.element.rating ?? -1
                let rightRating = rhs.element.rating ?? -1
                if leftRating != rightRating {
                    return leftRating > rightRating
                }
                return lhs.offset < rhs.offset
            }.map(\.element)
        case .latest:
            return filtered.enumerated().sorted { lhs, rhs in
                if lhs.element.year != rhs.element.year {
                    return lhs.element.year > rhs.element.year
                }
                let leftRating = lhs.element.rating ?? -1
                let rightRating = rhs.element.rating ?? -1
                if leftRating != rightRating {
                    return leftRating > rightRating
                }
                return lhs.offset < rhs.offset
            }.map(\.element)
        }
    }

    static func sortChipTitle(for sort: MacSearchResultSort) -> (title: String, active: Bool) {
        switch sort {
        case .relevance:
            return ("排序：综合", false)
        case .rating, .latest:
            return ("排序：\(sort.title)", true)
        }
    }

    static func hasActiveRefinements(
        sort: MacSearchResultSort,
        followFilter: MacSearchFollowFilter
    ) -> Bool {
        sort != .relevance || followFilter != .all
    }

    static func seasonRailSubjects(
        seasonPicks: [Subject],
        fallbackPools: [[Subject]] = [],
        excludingPopularIDs: Set<String>,
        limit: Int = 12
    ) -> [Subject] {
        guard limit > 0 else { return [] }
        var collected: [Subject] = []
        var seen = excludingPopularIDs
        for pool in [seasonPicks] + fallbackPools {
            for subject in pool where seen.insert(subject.id).inserted {
                collected.append(subject)
                if collected.count >= limit {
                    return collected
                }
            }
        }
        if !collected.isEmpty {
            return collected
        }
        return Array(seasonPicks.prefix(limit))
    }

    static func secondaryTitle(for subject: Subject, query: String = "") -> String? {
        let original = subject.originalTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = subject.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let titleTier = trimmedQuery.isEmpty
            ? SubjectSearch.Tier.none
            : max(
                SubjectSearch.tier(query: trimmedQuery, name: title),
                SubjectSearch.tier(query: trimmedQuery, name: original)
            )
        let alias = (subject.aliases ?? [])
            .map { ($0, SubjectSearch.tier(query: trimmedQuery, name: $0)) }
            .filter { !$0.0.isEmpty && $0.1 > titleTier && $0.1 >= .prefix }
            .max { $0.1 < $1.1 }?
            .0
        if let alias { return "别名 · \(alias)" }

        guard !original.isEmpty, original.caseInsensitiveCompare(title) != .orderedSame else {
            return nil
        }
        return original
    }

    /// Mirrors `IOSSearchView.directSourceResultsBlock`: only render the direct-source
    /// results area once the user has explicitly triggered direct source search
    /// (loading, results, or an error for the active query), eliminating the idle
    /// banner on normal/entity/empty search screens.
    static func shouldShowDirectSourceResultsSection(
        usesFixtures: Bool,
        trimmedQuery: String,
        isSearchingDirectSources: Bool,
        directSourceSearchQuery: String,
        directSourceSearchResultsCount: Int,
        directSourceSearchError: String?
    ) -> Bool {
        guard !usesFixtures, !trimmedQuery.isEmpty else { return false }
        let matchesQuery = directSourceSearchQuery == trimmedQuery
        let hasResults = matchesQuery && directSourceSearchResultsCount > 0
        let hasError = matchesQuery && directSourceSearchError != nil
        return isSearchingDirectSources || hasResults || hasError
    }
}

struct MacSearchView: View {
    @Bindable var model: AppModel
    var viewportSize: CGSize = CGSize(width: 1200, height: 780)
    var initialListMode: Bool? = nil

    @AppStorage("doki.mac.search.listMode") private var storedListMode = true
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiPureBlackDark) private var pureBlack
    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @Environment(\.dokiMacTabActive) private var isTabActive

    @Environment(\.openSettings) private var openSettings
    @State private var submission = 0
    @State private var handledSubmission = 0
    @State private var handledAISubmission = 0
    @State private var lastRequestedAIScope: SearchScope = .all
    @State private var attemptedSearchQuery: String?
    @State private var attemptedEntityKey: String?
    @State private var lastRequestedScope: SearchScope = .all
    @State private var measuredWidth: CGFloat?

    @State private var popularExpanded = false
    @State private var resultSort: MacSearchResultSort = .relevance
    @State private var followFilter: MacSearchFollowFilter = .all
    @State private var entitySort: MacSearchEntitySort = .relevance
    @State private var idleEntityShuffleSeed = 0
    @Namespace private var scopeBarNamespace

    private var listMode: Bool {
        initialListMode ?? storedListMode
    }

    private var trimmedQuery: String {
        model.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var currentEntityKey: String {
        AppModel.entitySearchKey(scope: model.searchScope, query: trimmedQuery)
    }

    private var rawResults: [Subject] {
        model.searchResults
    }

    private var rawEntityResults: [SearchEntityResult] {
        model.displayedEntitySearchResults
    }

    private var displayedEntities: [SearchEntityResult] {
        switch entitySort {
        case .relevance:
            return rawEntityResults
        case .collects:
            return rawEntityResults.enumerated().sorted { lhs, rhs in
                if lhs.element.collects != rhs.element.collects {
                    return lhs.element.collects > rhs.element.collects
                }
                return lhs.offset < rhs.offset
            }.map(\.element)
        }
    }

    private var spotlightEntities: [SearchEntityResult] {
        model.spotlightEntityResults
    }

    private var awaitingSearchResults: Bool {
        !model.usesFixtures
            && !trimmedQuery.isEmpty
            && model.searchScope.includesSubjects
            && model.completedSearchQuery != trimmedQuery
            && attemptedSearchQuery != trimmedQuery
    }

    private var awaitingEntityResults: Bool {
        !model.usesFixtures
            && !trimmedQuery.isEmpty
            && model.searchScope.includesEntities
            && model.completedEntitySearchKey != currentEntityKey
            && attemptedEntityKey != currentEntityKey
    }

    private var isAwaitingCurrentScope: Bool {
        switch model.searchScope {
        case .all:
            return (awaitingSearchResults || model.isSearching) && rawResults.isEmpty && spotlightEntities.isEmpty
        case .subjects:
            return awaitingSearchResults || (model.isSearching && rawResults.isEmpty)
        case .studios, .voiceActors, .staff, .characters:
            return awaitingEntityResults || (model.isSearchingEntities && rawEntityResults.isEmpty)
        }
    }

    private var popularItems: [Subject] {
        Array(model.popularSubjects.prefix(12))
    }

    private var seasonRail: [Subject] {
        let seasonShelfSubjects = model.discoveryHomepage
            .first(where: { $0.kind == .season })?
            .picks
            .compactMap { model.subject(id: $0.subjectID) ?? model.catalogSubjects[$0.subjectID] } ?? []
        let popularTail = Array(model.popularSubjects.dropFirst(12))
        let fixturePool = model.usesFixtures ? model.library.subjects : []
        return MacSearchLogic.seasonRailSubjects(
            seasonPicks: model.seasonPicks,
            fallbackPools: [seasonShelfSubjects, model.todayCatalog, popularTail, fixturePool],
            excludingPopularIDs: Set(popularItems.map(\.id))
        )
    }

    private var spotlightSubject: Subject? {
        MacSearchLogic.ambientSpotlightSubject(
            query: model.searchQuery,
            results: rawResults,
            popular: popularItems,
            seasonPicks: model.seasonPicks
        )
    }

    private var effectiveWidth: CGFloat {
        measuredWidth ?? viewportSize.width
    }

    private var layoutMetrics: (columns: Int, width: CGFloat, height: CGFloat) {
        MacCatalogLogic.cardSize(for: effectiveWidth)
    }

    private var followedIDs: Set<String> {
        var ids = Set<String>()
        for subject in rawResults + popularItems + seasonRail + model.allFollowedSubjects {
            if isFollowed(subject) {
                ids.insert(subject.id)
            }
        }
        return ids
    }

    private var followedMatches: [Subject] {
        MacSearchLogic.matchingFollowedSubjects(
            query: model.searchQuery,
            followed: model.allFollowedSubjects
        )
    }

    private var displayedResults: [Subject] {
        MacSearchLogic.filteredAndSortedResults(
            rawResults,
            sort: resultSort,
            followFilter: followFilter,
            followedIDs: followedIDs
        )
    }

    private struct SearchRequest: Equatable {
        let query: String
        let scope: SearchScope
        let submission: Int
    }

    private struct AISearchRequest: Equatable {
        let query: String
        let scope: SearchScope
        let enabled: Bool
        let submission: Int
    }

    private var currentAISearchKey: String {
        AppModel.aiSearchKey(scope: model.searchScope, query: trimmedQuery)
    }

    private var isAwaitingAIResults: Bool {
        guard model.ai.aiSearchEnabled, !trimmedQuery.isEmpty else { return false }
        if model.isSearchingAI { return true }
        if model.aiSearchError != nil { return false }
        return model.completedAISearchKey != currentAISearchKey
    }

    private func isFollowed(_ subject: Subject) -> Bool {
        if model.followOverrides[subject.id] != nil {
            return model.resolvedFollowState(for: subject.id) == .watching
        }
        if model.usesFixtures {
            return subject.followState == .watching
        }
        return model.resolvedFollowState(for: subject.id) == .watching || subject.followState == .watching
    }

    private func explicitFollowBadgeTitle(for subject: Subject) -> String? {
        if model.followOverrides[subject.id] != nil || model.accountCollectionIDs.contains(subject.id) {
            return model.resolvedFollowState(for: subject.id).title
        }
        if model.usesFixtures && subject.followState == .watching {
            return subject.followState.title
        }
        return nil
    }

    var body: some View {
        let metrics = layoutMetrics
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 22) {
                headerRow
                    .padding(.top, 56)
                    .padding(.horizontal, MacDiscoverPalette.horizontalInset)

                if trimmedQuery.isEmpty {
                    idleContent
                } else {
                    scopePickerRow
                    resultsContent(metrics: metrics)
                }
            }
            .padding(.bottom, 44)
        }
        .macPreserveScrollOffset(resetTrigger: "\(trimmedQuery)|\(model.searchScope.rawValue)")
        .dokiScrollActivity()
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.width
        } action: { newWidth in
            if newWidth > 100, abs(newWidth - (measuredWidth ?? 0)) > 1 {
                measuredWidth = newWidth
            }
        }
        .background {
            MacCatalogAmbientBackdrop(subject: spotlightSubject)
        }
        .macImmersiveScrollChrome(title: "搜索")
        .background {
            if isTabActive {
                Color.clear
                    .searchable(
                        text: $model.searchQuery,
                        placement: .toolbar,
                        prompt: model.ai.aiSearchEnabled ? SearchScope.aiSearchPrompt : SearchScope.searchPrompt
                    )
            }
        }
        .toolbar {
            if isTabActive {
                if !trimmedQuery.isEmpty {
                    ToolbarItem(placement: .primaryAction) {
                        viewModePicker
                    }
                }
                ToolbarItem(placement: .primaryAction) {
                    aiSearchToggleButton
                }
                .sharedBackgroundVisibility(.hidden)
            }
        }
        .accessibilityIdentifier("search-root")
        .task {
            guard !model.usesFixtures else { return }
            let needsPopular = model.popularSubjects.isEmpty
            let needsCalendar = model.seasonPicks.isEmpty && model.todayCatalog.isEmpty
            if needsPopular && needsCalendar {
                async let popularTask: Void = model.refreshPopular(revalidate: false)
                async let calendarTask: Void = model.refreshCalendar(revalidate: false)
                _ = await (popularTask, calendarTask)
            } else if needsPopular {
                await model.refreshPopular(revalidate: false)
            } else if needsCalendar {
                await model.refreshCalendar(revalidate: false)
            }
        }
        .onChange(of: model.searchQuery) { _, value in
            model.recordLiveSearchQuery(value)
        }
        .onChange(of: trimmedQuery) { _, query in
            attemptedSearchQuery = nil
            attemptedEntityKey = nil
            if query.isEmpty {
                resultSort = .relevance
                followFilter = .all
                entitySort = .relevance
                model.resetAISearchState()
            }
        }
        .onChange(of: model.searchScope) { _, _ in
            entitySort = .relevance
        }
        .onSubmit(of: .search) {
            model.commitSearchTypingSession()
            submission += 1
        }
        .task(id: SearchRequest(query: trimmedQuery, scope: model.searchScope, submission: submission)) {
            [query = trimmedQuery, scope = model.searchScope, currentSubmission = submission] in
            let submitted = currentSubmission != handledSubmission
            handledSubmission = currentSubmission
            let scopeChanged = scope != lastRequestedScope
            lastRequestedScope = scope
            await refreshResults(
                query: query,
                scope: scope,
                revalidate: submitted,
                debounce: !submitted && !scopeChanged
            )
        }
        .task(id: AISearchRequest(
            query: trimmedQuery,
            scope: model.searchScope,
            enabled: model.ai.aiSearchEnabled,
            submission: submission
        )) {
            [query = trimmedQuery, scope = model.searchScope, enabled = model.ai.aiSearchEnabled, currentSubmission = submission] in
            let submitted = currentSubmission != handledAISubmission
            handledAISubmission = currentSubmission
            let scopeChanged = scope != lastRequestedAIScope
            lastRequestedAIScope = scope
            guard enabled, !query.isEmpty else {
                model.resetAISearchState()
                return
            }
            await model.searchWithAI(
                scope: scope,
                revalidate: submitted,
                debounce: !submitted && !scopeChanged
            )
        }
    }

    // MARK: - Header & Toolbar

    private var headerRow: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text("搜索")
                .font(.system(size: 30, weight: .bold))
                .tracking(-0.4)
                .foregroundStyle(.primary)

            if !trimmedQuery.isEmpty {
                let aiCount = model.ai.aiSearchEnabled ? model.displayedAISearchResults.count : 0
                if model.isSearchingCurrentScope || isAwaitingCurrentScope {
                    HStack(spacing: 6) {
                        ProgressView()
                            .controlSize(.mini)
                        Text("正在检索…")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(pillInactiveFill, in: Capsule())
                    .overlay {
                        Capsule().strokeBorder(pillBorderColor(active: false), lineWidth: 0.75)
                    }
                } else if model.combinedSearchDisplayTotal == 0 && aiCount > 0 {
                    Text("AI 联想 \(aiCount) 项")
                        .font(.caption.weight(.medium).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(pillInactiveFill, in: Capsule())
                        .overlay {
                            Capsule().strokeBorder(pillBorderColor(active: false), lineWidth: 0.75)
                        }
                }
            } else if model.popularSubjects.isEmpty {
                HStack(spacing: 6) {
                    ProgressView()
                        .controlSize(.mini)
                    Text("正在准备推荐…")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(pillInactiveFill, in: Capsule())
                .overlay {
                    Capsule().strokeBorder(pillBorderColor(active: false), lineWidth: 0.75)
                }
            }

            Spacer(minLength: 0)
        }
    }

    private var scopePickerRow: some View {
        let showActiveCount = !isAwaitingCurrentScope && !model.isSearchingCurrentScope
        let activeCount = model.combinedSearchDisplayTotal
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(SearchScope.allCases) { scope in
                    let selected = model.searchScope == scope
                    MacSearchScopePill(
                        title: scope.title,
                        count: (selected && showActiveCount) ? activeCount : nil,
                        selected: selected,
                        inactiveFill: pillInactiveFill,
                        namespace: scopeBarNamespace
                    ) {
                        if reduceMotion {
                            model.searchScope = scope
                        } else {
                            withAnimation(MacMotion.snappy) {
                                model.searchScope = scope
                            }
                        }
                    }
                    .accessibilityIdentifier("search-scope-\(scope.rawValue)")
                }
            }
            .padding(.horizontal, MacDiscoverPalette.horizontalInset)
            .padding(.vertical, 2)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("search-scope-picker")
    }

    private var aiSearchToggleButton: some View {
        MacAISearchToggleToolbarButton(
            persona: model.ai.activePersona,
            isEnabled: model.ai.aiSearchEnabled,
            isSearching: isAwaitingAIResults
        ) {
            let next = !model.ai.aiSearchEnabled
            if reduceMotion {
                model.ai.aiSearchEnabled = next
            } else {
                withAnimation(MacMotion.snappy) {
                    model.ai.aiSearchEnabled = next
                }
            }
            if !next {
                model.resetAISearchState()
            } else if !model.usesFixtures && !model.ai.isActiveProviderReady {
                MacSettingsRouter.shared.select(.ai)
                openSettings()
            }
        }
    }

    private var viewModePicker: some View {
        Picker("视图", selection: Binding(
            get: { listMode },
            set: { newValue in
                if reduceMotion {
                    storedListMode = newValue
                } else {
                    withAnimation(MacMotion.snappy) {
                        storedListMode = newValue
                    }
                }
            }
        )) {
            Label("列表", systemImage: "list.bullet.rectangle")
                .tag(true)
            Label("海报墙", systemImage: "square.grid.2x2")
                .tag(false)
        }
        .pickerStyle(.segmented)
        .frame(width: 92)
        .help(listMode ? "切换为高清海报墙" : "切换为映匣富信息卡片")
        .accessibilityIdentifier("search-view-mode")
    }

    // MARK: - Idle Stage

    @ViewBuilder
    private var idleContent: some View {
        if !model.searchHistory.isEmpty {
            recentHistorySection
        }

        quickExploreSection

        featuredEntitiesSection

        popularSection

        if !seasonRail.isEmpty {
            seasonPicksSection
        }
    }

    private var featuredEntitiesSection: some View {
        let featured = model.featuredIdleSearchEntities(
            studioLimit: 6,
            creatorLimit: 6,
            rotationSeed: idleEntityShuffleSeed
        )
        return VStack(alignment: .leading, spacing: 10) {
            MacShelfHeader(title: "热门厂牌与影人") {
                Button {
                    if reduceMotion {
                        idleEntityShuffleSeed += 1
                    } else {
                        withAnimation(MacMotion.snappy) {
                            idleEntityShuffleSeed += 1
                        }
                    }
                } label: {
                    Label("换一批", systemImage: "arrow.trianglehead.2.clockwise")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("search-idle-entities-shuffle")
            }

            MacHorizontalRail {
                HStack(spacing: 12) {
                    ForEach(featured) { entity in
                        MacSearchEntitySpotlightCard(
                            entity: entity,
                            studioLogoURLs: model.studioLogoCandidateURLs(for: entity),
                            route: model.route(for: entity),
                            cardSurface: cardSurface,
                            onNavigate: { model.commitSearchTypingSession() }
                        )
                    }
                }
                .padding(.vertical, 2)
            }
            .accessibilityIdentifier("search-idle-entities")
        }
        .task(id: featured.map(\.id)) {
            model.resolveStudioLogos(for: featured)
        }
    }

    private var recentHistorySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            MacShelfHeader(title: "最近搜索") {
                Button {
                    model.removeSearch(nil)
                } label: {
                    Label("清空", systemImage: "trash")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("清空最近搜索记录")
                .accessibilityIdentifier("search-history-clear")
            }

            MacHorizontalRail {
                HStack(spacing: 8) {
                    ForEach(model.searchHistory, id: \.self) { query in
                        MacSearchHistoryChip(
                            query: query,
                            fill: pillInactiveFill,
                            borderColor: pillBorderColor(active: false),
                            onSelect: { triggerSearch(query) },
                            onRemove: { model.removeSearch(query) }
                        )
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }

    private var quickExploreSection: some View {
        let items = MacSearchLogic.quickExploreItems()
        return VStack(alignment: .leading, spacing: 10) {
            MacShelfHeader(title: "热门探索") {
                Button {
                    model.selectedTab = .catalog
                } label: {
                    MacShelfTrailingLabel(title: "去番剧库")
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("search-quick-to-catalog")
            }

            MacHorizontalRail {
                HStack(spacing: 8) {
                    ForEach(items) { item in
                        Button {
                            model.openQuickExplore(item)
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: item.isTag ? "number" : "calendar")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(item.isTag ? AnyShapeStyle(.secondary) : AnyShapeStyle(Color.accentColor))
                                Text(item.title)
                                    .font(.callout.weight(.medium))
                                    .foregroundStyle(.primary)
                            }
                            .padding(.horizontal, 13)
                            .padding(.vertical, 7)
                            .background(pillInactiveFill, in: Capsule())
                            .overlay {
                                Capsule().strokeBorder(pillBorderColor(active: false), lineWidth: 0.75)
                            }
                            .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("search-explore-\(item.title)")
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }

    private var popularSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            MacShelfHeader(title: "正在热播", badge: "TOP \(popularItems.count)") {
                if !popularItems.isEmpty {
                    Button {
                        withAnimation(reduceMotion ? nil : MacMotion.snappy) {
                            popularExpanded.toggle()
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(popularExpanded ? "收起横轨" : "展开全部")
                            Image(systemName: popularExpanded ? "rectangle.split.2x1" : "square.grid.2x2")
                                .font(.caption2.weight(.bold))
                                .contentTransition(.symbolEffect(.replace))
                        }
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("search-popular-expand-toggle")
                }
            }

            if popularItems.isEmpty {
                MacHorizontalRail {
                    HStack(spacing: 14) {
                        ForEach(0..<4, id: \.self) { _ in
                            MacSearchSkeletonRichCard()
                                .frame(width: 320, height: 146)
                        }
                    }
                }
            } else if popularExpanded {
                let colCount = MacCatalogLogic.listColumns(for: effectiveWidth)
                let rows = MacGridRows.chunk(popularItems, columns: colCount)
                VStack(alignment: .leading, spacing: 16) {
                    ForEach(rows) { row in
                        HStack(alignment: .top, spacing: 16) {
                            ForEach(Array(row.items.enumerated()), id: \.element.id) { offset, subject in
                                MacSearchRichCard(
                                    subject: subject,
                                    model: model,
                                    rank: row.startIndex + offset + 1,
                                    isFollowed: isFollowed(subject),
                                    followBadgeTitle: explicitFollowBadgeTitle(for: subject),
                                    synopsis: MacCatalogLogic.normalizedSynopsis(model.displaySynopsis(for: subject))
                                )
                            }
                            if row.items.count < colCount {
                                ForEach(0..<(colCount - row.items.count), id: \.self) { _ in
                                    Color.clear.frame(maxWidth: .infinity)
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, MacDiscoverPalette.horizontalInset)
                .accessibilityIdentifier("search-idle-popular")
            } else {
                MacHorizontalRail {
                    HStack(alignment: .top, spacing: 14) {
                        ForEach(Array(popularItems.enumerated()), id: \.element.id) { index, subject in
                            MacSearchRichCard(
                                subject: subject,
                                model: model,
                                rank: index + 1,
                                isFollowed: isFollowed(subject),
                                followBadgeTitle: explicitFollowBadgeTitle(for: subject),
                                synopsis: MacCatalogLogic.normalizedSynopsis(model.displaySynopsis(for: subject)),
                                fixedWidth: 326
                            )
                        }
                    }
                    .padding(.vertical, 4)
                }
                .accessibilityIdentifier("search-idle-popular")
            }
        }
    }

    private var seasonPicksSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            MacShelfHeader(title: "本季新番")

            MacHorizontalRail {
                HStack(alignment: .top, spacing: 16) {
                    ForEach(seasonRail) { subject in
                        MacPosterCard(
                            subject: subject,
                            width: 154,
                            height: 231,
                            model: model,
                            isFollowed: isFollowed(subject)
                        )
                    }
                }
                .padding(.vertical, 4)
            }
            .accessibilityIdentifier("search-idle-season")
        }
    }

    // MARK: - Results Stage

    @ViewBuilder
    private func resultsContent(metrics: (columns: Int, width: CGFloat, height: CGFloat)) -> some View {
        if model.ai.aiSearchEnabled {
            aiSearchResultsSection
        }

        if model.searchScope.includesSubjects,
           let shortcut = SearchBrowseShortcut.resolve(for: trimmedQuery) {
            searchBrowseShortcutBanner(shortcut)
                .padding(.horizontal, MacDiscoverPalette.horizontalInset)
        }

        switch model.searchScope {
        case .all:
            allScopeResultsContent(metrics: metrics)
        case .subjects:
            subjectScopeResultsContent(metrics: metrics)
        case .studios, .voiceActors, .staff, .characters:
            entityScopeResultsContent(metrics: metrics)
        }
    }

    private func searchBrowseShortcutBanner(_ shortcut: SearchBrowseShortcut) -> some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return Button {
            model.commitSearchTypingSession()
            model.openSearchBrowseShortcut(shortcut)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: shortcut.systemImage)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 34, height: 34)
                    .background(
                        Color.accentColor.opacity(scheme == .dark ? 0.20 : 0.12),
                        in: Circle()
                    )

                VStack(alignment: .leading, spacing: 2) {
                    Text(shortcut.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    Text(shortcut.subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(cardSurface, in: shape)
            .overlay {
                shape.strokeBorder(pillBorderColor(active: false), lineWidth: 0.75)
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("search-browse-shortcut")
    }

    @ViewBuilder
    private func allScopeResultsContent(metrics: (columns: Int, width: CGFloat, height: CGFloat)) -> some View {
        let promoteEntities = model.shouldPromoteEntitiesAboveSubjects
        let allScopeStillLoading = awaitingSearchResults
            || model.isSearching
            || awaitingEntityResults
            || model.isSearchingEntities

        if !followedMatches.isEmpty {
            followedMatchesSection
        }

        if promoteEntities && !spotlightEntities.isEmpty {
            entitySpotlightSection
        }

        if rawResults.isEmpty && !spotlightEntities.isEmpty && !awaitingSearchResults && !model.isSearching {
            if !promoteEntities {
                entitySpotlightSection
            }
            HStack(spacing: 8) {
                Image(systemName: "info.circle")
                    .foregroundStyle(.secondary)
                Text("未找到同名番剧，可点击上方厂牌、影人或角色进入详情查看相关作品。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, MacDiscoverPalette.horizontalInset)
            directSourceResultsSection
                .padding(.horizontal, MacDiscoverPalette.horizontalInset)
        } else {
            subjectScopeResultsContent(
                metrics: metrics,
                suppressFollowedMatches: true,
                allScopeLoading: allScopeStillLoading,
                allScopeFallbackError: spotlightEntities.isEmpty ? model.entitySearchError : nil
            )

            if !promoteEntities && !spotlightEntities.isEmpty {
                entitySpotlightSection
            }
        }
    }

    private var entitySpotlightSection: some View {
        let targetScope: SearchScope = {
            guard let first = spotlightEntities.first else { return .studios }
            switch first.kind {
            case .studio: return .studios
            case .voiceActor: return .voiceActors
            case .staff: return .staff
            case .character: return .characters
            }
        }()
        return VStack(alignment: .leading, spacing: 10) {
            MacShelfHeader(title: "相关厂牌、影人与角色", badge: "\(spotlightEntities.count)") {
                Button {
                    model.searchScope = targetScope
                } label: {
                    MacShelfTrailingLabel(title: "查看全部\(targetScope.title)")
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("search-spotlight-more")
            }

            MacHorizontalRail {
                HStack(spacing: 12) {
                    ForEach(spotlightEntities) { entity in
                        MacSearchEntitySpotlightCard(
                            entity: entity,
                            studioLogoURLs: model.studioLogoCandidateURLs(for: entity),
                            route: model.route(for: entity),
                            cardSurface: cardSurface,
                            onNavigate: { model.commitSearchTypingSession() }
                        )
                    }
                }
                .padding(.vertical, 2)
            }
            .accessibilityIdentifier("search-entity-spotlight")
        }
    }

    @ViewBuilder
    private func subjectScopeResultsContent(
        metrics: (columns: Int, width: CGFloat, height: CGFloat),
        suppressFollowedMatches: Bool = false,
        allScopeLoading: Bool = false,
        allScopeFallbackError: String? = nil
    ) -> some View {
        let isWaitingForResults = awaitingSearchResults || model.isSearching || allScopeLoading
        let effectiveError = isWaitingForResults ? nil : (model.searchError ?? allScopeFallbackError)

        if !suppressFollowedMatches && !followedMatches.isEmpty {
            followedMatchesSection
        }

        if !rawResults.isEmpty {
            refinementBar
                .padding(.horizontal, MacDiscoverPalette.horizontalInset)
            if let notice = model.searchError, !notice.isEmpty {
                searchNoticeBanner(notice)
                    .padding(.horizontal, MacDiscoverPalette.horizontalInset)
            }
        }

        if rawResults.isEmpty {
            if isWaitingForResults {
                skeletonResultsView(metrics: metrics)
                    .padding(.horizontal, MacDiscoverPalette.horizontalInset)
            } else if model.ai.aiSearchEnabled && !model.displayedAISearchResults.isEmpty && effectiveError == nil {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 8) {
                        Image(systemName: "info.circle")
                            .foregroundStyle(.secondary)
                        Text("精确词条暂无直接匹配，上方为 AI 核验后的站内联想结果。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 0)
                    }
                    directSourceResultsSection
                }
                .padding(.horizontal, MacDiscoverPalette.horizontalInset)
            } else {
                VStack(spacing: 16) {
                    SharedBrowseStateView(
                        isLoading: false,
                        error: effectiveError,
                        isEmpty: true,
                        emptyTitle: model.searchScope.emptyTitle,
                        emptySystemImage: "magnifyingglass",
                        emptyDescription: model.searchScope.emptyDescription,
                        retry: {
                            submission += 1
                        }
                    )

                    if effectiveError == nil {
                        HStack(spacing: 10) {
                            if !model.ai.aiSearchEnabled {
                                Button {
                                    model.ai.aiSearchEnabled = true
                                } label: {
                                    Label("开启 AI 聚合搜索", systemImage: "sparkles")
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(SharedAITheme.accent)
                                .controlSize(.small)
                                .accessibilityIdentifier("search-empty-enable-ai")
                            }
                            ForEach(Array(MacSearchLogic.quickExploreItems().prefix(4))) { item in
                                Button {
                                    model.openQuickExplore(item)
                                } label: {
                                    Label(item.title, systemImage: item.isTag ? "number" : "calendar")
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                            Button("去番剧库筛选") {
                                model.selectedTab = .catalog
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .accessibilityIdentifier("search-empty-to-catalog")
                            directSourceTriggerButton
                        }
                    } else {
                        directSourceTriggerButton
                    }
                    directSourceResultsSection
                }
                .frame(maxWidth: .infinity, minHeight: 300)
                .padding(.horizontal, MacDiscoverPalette.horizontalInset)
            }
        } else if displayedResults.isEmpty {
            filteredEmptyCard
                .padding(.horizontal, MacDiscoverPalette.horizontalInset)
            directSourceResultsSection
                .padding(.horizontal, MacDiscoverPalette.horizontalInset)
        } else {
            if listMode {
                resultsRichListView
            } else {
                resultsPosterGridView(metrics: metrics)
            }

            resultsFooterView(metrics: metrics)
                .padding(.horizontal, MacDiscoverPalette.horizontalInset)

            directSourceResultsSection
                .padding(.horizontal, MacDiscoverPalette.horizontalInset)
        }
    }

    @ViewBuilder
    private func entityScopeResultsContent(metrics: (columns: Int, width: CGFloat, height: CGFloat)) -> some View {
        if !displayedEntities.isEmpty {
            entityRefinementBar
                .padding(.horizontal, MacDiscoverPalette.horizontalInset)
            if let notice = model.entitySearchError, !notice.isEmpty {
                searchNoticeBanner(notice)
                    .padding(.horizontal, MacDiscoverPalette.horizontalInset)
            }
        }

        if displayedEntities.isEmpty {
            if awaitingEntityResults || model.isSearchingEntities {
                entitySkeletonView
                    .padding(.horizontal, MacDiscoverPalette.horizontalInset)
            } else if model.ai.aiSearchEnabled && !model.displayedAISearchResults.isEmpty && model.entitySearchError == nil {
                HStack(spacing: 8) {
                    Image(systemName: "info.circle")
                        .foregroundStyle(.secondary)
                    Text("该分类精确词条暂无直接匹配，上方为 AI 核验后的站内联想结果。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, MacDiscoverPalette.horizontalInset)
            } else {
                VStack(spacing: 16) {
                    SharedBrowseStateView(
                        isLoading: false,
                        error: model.entitySearchError,
                        isEmpty: true,
                        emptyTitle: model.searchScope.emptyTitle,
                        emptySystemImage: model.searchScope.systemImage,
                        emptyDescription: model.searchScope.emptyDescription,
                        retry: {
                            submission += 1
                        }
                    )

                    if model.entitySearchError == nil {
                        HStack(spacing: 10) {
                            if !model.ai.aiSearchEnabled {
                                Button {
                                    model.ai.aiSearchEnabled = true
                                } label: {
                                    Label("开启 AI 聚合搜索", systemImage: "sparkles")
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(SharedAITheme.accent)
                                .controlSize(.small)
                                .accessibilityIdentifier("search-entity-empty-enable-ai")
                            }
                            Button("在「全部」中搜索") {
                                model.searchScope = .all
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .accessibilityIdentifier("search-entity-empty-all")
                        }
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 300)
                .padding(.horizontal, MacDiscoverPalette.horizontalInset)
            }
        } else {
            if listMode {
                entityRichListView
            } else {
                entityTileGridView(metrics: metrics)
            }

            entityResultsFooterView
                .padding(.horizontal, MacDiscoverPalette.horizontalInset)
        }
    }

    private var entityRefinementBar: some View {
        HStack(spacing: 8) {
            Menu {
                ForEach(MacSearchEntitySort.allCases) { option in
                    Toggle(
                        option.title,
                        isOn: Binding(
                            get: { entitySort == option },
                            set: { _ in entitySort = option }
                        )
                    )
                }
            } label: {
                chipLabel(
                    entitySort == .relevance ? "排序：综合" : "排序：\(entitySort.title)",
                    active: entitySort != .relevance,
                    chevron: true
                )
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityIdentifier("search-entity-sort-menu")

            if entitySort != .relevance {
                Button {
                    entitySort = .relevance
                } label: {
                    Label("重置", systemImage: "arrow.counterclockwise")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.plain)
            }

            Spacer(minLength: 0)
        }
        .accessibilityIdentifier("search-entity-refinement-strip")
    }

    @ViewBuilder
    private var entityRichListView: some View {
        let colCount = MacCatalogLogic.listColumns(for: effectiveWidth)
        let rows = MacGridRows.chunk(displayedEntities, columns: colCount)
        let nearEndIDs = Set(displayedEntities.suffix(max(colCount * 2, 4)).map(\.id))
        ForEach(rows) { row in
            HStack(alignment: .top, spacing: 16) {
                ForEach(row.items) { entity in
                    MacSearchEntityRowCard(
                        entity: entity,
                        studioLogoURLs: model.studioLogoCandidateURLs(for: entity),
                        route: model.route(for: entity),
                        cardSurface: cardSurface,
                        onNavigate: { model.commitSearchTypingSession() }
                    )
                }
                if row.items.count < colCount {
                    ForEach(0..<(colCount - row.items.count), id: \.self) { _ in
                        Color.clear.frame(maxWidth: .infinity)
                    }
                }
            }
            .padding(.horizontal, MacDiscoverPalette.horizontalInset)
            .onAppear {
                if model.hasMoreEntitySearchResults,
                   let last = row.items.last,
                   nearEndIDs.contains(last.id) {
                    Task { await model.searchEntities(scope: model.searchScope, loadMore: true) }
                }
            }
        }
        .accessibilityIdentifier("search-entity-results-list")
    }

    @ViewBuilder
    private func entityTileGridView(metrics: (columns: Int, width: CGFloat, height: CGFloat)) -> some View {
        let colCount = max(3, min(metrics.columns, 6))
        let rows = MacGridRows.chunk(displayedEntities, columns: colCount)
        let nearEndIDs = Set(displayedEntities.suffix(max(colCount * 2, 6)).map(\.id))
        ForEach(rows) { row in
            HStack(alignment: .top, spacing: 16) {
                ForEach(row.items) { entity in
                    MacSearchEntityTileCard(
                        entity: entity,
                        studioLogoURLs: model.studioLogoCandidateURLs(for: entity),
                        route: model.route(for: entity),
                        cardSurface: cardSurface,
                        onNavigate: { model.commitSearchTypingSession() }
                    )
                }
                if row.items.count < colCount {
                    ForEach(0..<(colCount - row.items.count), id: \.self) { _ in
                        Color.clear.frame(maxWidth: .infinity)
                    }
                }
            }
            .padding(.horizontal, MacDiscoverPalette.horizontalInset)
            .onAppear {
                if model.hasMoreEntitySearchResults,
                   let last = row.items.last,
                   nearEndIDs.contains(last.id) {
                    Task { await model.searchEntities(scope: model.searchScope, loadMore: true) }
                }
            }
        }
        .accessibilityIdentifier("search-entity-results-grid")
    }

    private var entitySkeletonView: some View {
        let colCount = MacCatalogLogic.listColumns(for: effectiveWidth)
        let gridColumns = Array(
            repeating: GridItem(.flexible(), spacing: 16, alignment: .top),
            count: colCount
        )
        return LazyVGrid(columns: gridColumns, spacing: 16) {
            ForEach(0..<6, id: \.self) { _ in
                HStack(spacing: 14) {
                    Circle()
                        .fill(skeletonFill)
                        .frame(width: 60, height: 60)
                    VStack(alignment: .leading, spacing: 8) {
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(skeletonFill)
                            .frame(width: 140, height: 15)
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(skeletonFill.opacity(0.7))
                            .frame(width: 96, height: 11)
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(skeletonFill.opacity(0.55))
                            .frame(maxWidth: .infinity)
                            .frame(height: 11)
                    }
                    Spacer(minLength: 0)
                }
                .padding(14)
                .frame(maxWidth: .infinity, minHeight: 96, alignment: .leading)
                .background(cardSurface.opacity(0.65), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .macSkeletonPulse()
            }
        }
        .accessibilityIdentifier("browse-loading")
    }

    @ViewBuilder
    private var entityResultsFooterView: some View {
        if model.isSearchingEntities {
            HStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                Text("正在加载更多…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
        } else if let error = model.entitySearchError, model.hasMoreEntitySearchResults {
            HStack {
                Button {
                    Task { await model.searchEntities(scope: model.searchScope, loadMore: true, revalidate: true) }
                } label: {
                    Label("加载更多失败，点击重试 · \(error)", systemImage: "arrow.clockwise")
                        .font(.caption.weight(.medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
        }
    }

    @ViewBuilder
    private var directSourceTriggerButton: some View {
        let trimmed = model.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        if !model.usesFixtures, !trimmed.isEmpty {
            Button {
                Task { await model.searchDirectSources(query: trimmed) }
            } label: {
                Label(
                    model.isSearchingDirectSources ? "直搜片源中…" : "直搜已订阅片源",
                    systemImage: "play.tv"
                )
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(model.isSearchingDirectSources)
            .accessibilityIdentifier("search-direct-sources-button")
        }
    }

    @ViewBuilder
    private var directSourceResultsSection: some View {
        let trimmed = model.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let matching = model.directSourceSearchQuery == trimmed ? model.directSourceSearchResults : []
        let shouldShow = MacSearchLogic.shouldShowDirectSourceResultsSection(
            usesFixtures: model.usesFixtures,
            trimmedQuery: trimmed,
            isSearchingDirectSources: model.isSearchingDirectSources,
            directSourceSearchQuery: model.directSourceSearchQuery,
            directSourceSearchResultsCount: matching.count,
            directSourceSearchError: model.directSourceSearchError
        )
        if shouldShow {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Label("片源直搜", systemImage: "antenna.radiowaves.left.and.right")
                        .font(.subheadline.weight(.semibold))
                    Spacer(minLength: 0)
                    Button(model.isSearchingDirectSources ? "搜索中…" : "重新直搜") {
                        Task { await model.searchDirectSources(query: trimmed) }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(model.isSearchingDirectSources)
                    .accessibilityIdentifier("search-direct-sources-trigger")
                }

                if model.isSearchingDirectSources {
                    ProgressView()
                        .controlSize(.small)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                } else if !matching.isEmpty {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 220, maximum: 320), spacing: 10)], spacing: 10) {
                        ForEach(matching) { entry in
                            Button {
                                Task { await model.openDirectSourceSearchResult(entry) }
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: "play.circle.fill")
                                        .font(.title3)
                                        .foregroundStyle(Color.accentColor)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(entry.subject.title)
                                            .font(.subheadline.weight(.medium))
                                            .foregroundStyle(.primary)
                                            .lineLimit(1)
                                        Text(entry.ruleName)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                    Spacer(minLength: 0)
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 10)
                                .background(cardSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                .overlay {
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .strokeBorder(pillBorderColor(active: false), lineWidth: 0.75)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .accessibilityIdentifier("search-direct-sources-list")
                } else if let err = model.directSourceSearchError, model.directSourceSearchQuery == trimmed {
                    Text(err)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.top, 8)
        }
    }

    private func searchNoticeBanner(_ message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: model.isBangumiDegraded ? "bolt.horizontal.circle" : "info.circle")
            Text(message)
                .lineLimit(2)
            Spacer(minLength: 0)
            if model.isBangumiDegraded {
                Button(model.isProbingBangumiRecovery ? "检测中…" : "重试 Bangumi") {
                    Task { await model.retryBangumiConnection() }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(model.isProbingBangumiRecovery)
                .accessibilityIdentifier("search-retry-bangumi")
            }
        }
        .font(.caption.weight(.medium))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(cardSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(pillBorderColor(active: false), lineWidth: 0.75)
        }
        .accessibilityIdentifier("search-notice-banner")
    }

    private var followedMatchesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            MacShelfHeader(title: "我的追番", badge: "\(followedMatches.count)")

            MacHorizontalRail {
                HStack(spacing: 12) {
                    ForEach(followedMatches) { subject in
                        followedMatchCard(subject)
                    }
                }
                .padding(.vertical, 2)
            }
            .accessibilityIdentifier("search-followed-matches")
        }
    }

    private func followedMatchCard(_ subject: Subject) -> some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        let followTitle = explicitFollowBadgeTitle(for: subject) ?? model.resolvedFollowState(for: subject.id).title
        let subtitle: String = if let ep = model.nextEpisode(for: subject) {
            "\(followTitle) · \(model.episodeShortLabel(for: ep, in: subject))"
        } else {
            followTitle
        }

        return NavigationLink(value: AppRoute.subject(subject.id)) {
            HStack(spacing: 10) {
                DokiArtworkView(
                    assetName: subject.posterAsset,
                    title: subject.title,
                    accentHex: subject.accentHex,
                    remoteURL: subject.preferredCardPosterURL,
                    retainWhileLoading: true,
                    pixelLimit: 320
                )
                .frame(width: 46, height: 69)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(MacDiscoverPalette.cardStroke(for: scheme, hovering: false), lineWidth: 0.5)
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text(subject.title)
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)

                    Text(subtitle)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(isFollowed(subject) ? DokiTheme.accent : .secondary)
                        .lineLimit(1)
                }
                .frame(width: 152, alignment: .leading)
            }
            .padding(9)
            .background(cardSurface, in: shape)
            .shadow(
                color: MacDiscoverPalette.cardShadowColor(for: scheme, hovering: false),
                radius: 3,
                y: 1.5
            )
            .overlay {
                shape.strokeBorder(MacDiscoverPalette.cardStroke(for: scheme, hovering: false), lineWidth: 0.75)
            }
        }
        .buttonStyle(.plain)
        .contextMenu {
            macSubjectContextMenu(subject: subject, model: model)
        }
    }

    private var refinementBar: some View {
        let sortState = MacSearchLogic.sortChipTitle(for: resultSort)
        let hasRefinements = MacSearchLogic.hasActiveRefinements(sort: resultSort, followFilter: followFilter)

        return HStack(spacing: 8) {
            Menu {
                ForEach(MacSearchResultSort.allCases) { option in
                    Toggle(
                        option.title,
                        isOn: Binding(
                            get: { resultSort == option },
                            set: { _ in resultSort = option }
                        )
                    )
                }
            } label: {
                chipLabel(sortState.title, active: sortState.active, chevron: true)
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityIdentifier("search-sort-menu")

            Button {
                followFilter = followFilter == .followedOnly ? .all : .followedOnly
            } label: {
                chipLabel("仅看在追", active: followFilter == .followedOnly)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("search-filter-followed")

            Button {
                followFilter = followFilter == .unfollowedOnly ? .all : .unfollowedOnly
            } label: {
                chipLabel("未追番", active: followFilter == .unfollowedOnly)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("search-filter-unfollowed")

            if hasRefinements {
                Button {
                    resultSort = .relevance
                    followFilter = .all
                } label: {
                    Label("重置", systemImage: "arrow.counterclockwise")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("search-refinement-reset")
            }

            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("search-refinement-strip")
    }

    @ViewBuilder
    private var resultsRichListView: some View {
        let colCount = MacCatalogLogic.listColumns(for: effectiveWidth)
        let results = GridRowAlignment.visibleItems(
            displayedResults,
            columns: colCount,
            hasMore: model.hasMoreSearchResults
        )
        let rows = MacGridRows.chunk(results, columns: colCount)
        let nearEndIDs = GridRowAlignment.nearEndIDs(in: results, columns: colCount, preloadRows: 2)
        ForEach(rows) { row in
            HStack(alignment: .top, spacing: 16) {
                ForEach(row.items) { subject in
                    MacSearchRichCard(
                        subject: subject,
                        model: model,
                        secondaryTitle: MacSearchLogic.secondaryTitle(for: subject, query: model.searchQuery),
                        isFollowed: isFollowed(subject),
                        followBadgeTitle: explicitFollowBadgeTitle(for: subject),
                        synopsis: MacCatalogLogic.normalizedSynopsis(model.displaySynopsis(for: subject))
                    )
                }
                if row.items.count < colCount {
                    ForEach(0..<(colCount - row.items.count), id: \.self) { _ in
                        Color.clear.frame(maxWidth: .infinity)
                    }
                }
            }
            .padding(.horizontal, MacDiscoverPalette.horizontalInset)
            .onAppear {
                if model.hasMoreSearchResults, let last = row.items.last, nearEndIDs.contains(last.id) {
                    Task { await model.searchCatalog(loadMore: true) }
                }
            }
        }
    }

    @ViewBuilder
    private func resultsPosterGridView(metrics: (columns: Int, width: CGFloat, height: CGFloat)) -> some View {
        let results = GridRowAlignment.visibleItems(
            displayedResults,
            columns: metrics.columns,
            hasMore: model.hasMoreSearchResults
        )
        let rows = MacGridRows.chunk(results, columns: metrics.columns)
        let nearEndIDs = GridRowAlignment.nearEndIDs(in: results, columns: metrics.columns, preloadRows: 2)
        ForEach(rows) { row in
            HStack(alignment: .top, spacing: 18) {
                ForEach(row.items) { subject in
                    MacPosterCard(
                        subject: subject,
                        width: metrics.width,
                        height: metrics.height,
                        model: model,
                        isFollowed: isFollowed(subject)
                    )
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, MacDiscoverPalette.horizontalInset)
            .padding(.bottom, 4)
            .onAppear {
                if model.hasMoreSearchResults, let last = row.items.last, nearEndIDs.contains(last.id) {
                    Task { await model.searchCatalog(loadMore: true) }
                }
            }
        }
    }

    private func skeletonResultsView(metrics: (columns: Int, width: CGFloat, height: CGFloat)) -> some View {
        Group {
            if listMode {
                let colCount = MacCatalogLogic.listColumns(for: effectiveWidth)
                let gridColumns = Array(
                    repeating: GridItem(.flexible(), spacing: 16, alignment: .top),
                    count: colCount
                )
                LazyVGrid(columns: gridColumns, spacing: 16) {
                    ForEach(0..<6, id: \.self) { _ in
                        MacSearchSkeletonRichCard()
                    }
                }
            } else {
                let gridColumns = Array(
                    repeating: GridItem(.flexible(), spacing: 18, alignment: .top),
                    count: metrics.columns
                )
                LazyVGrid(columns: gridColumns, spacing: 24) {
                    ForEach(0..<(metrics.columns * 2), id: \.self) { _ in
                        VStack(alignment: .leading, spacing: 8) {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(skeletonFill)
                                .frame(width: metrics.width, height: metrics.height)
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(skeletonFill)
                                .frame(width: metrics.width * 0.78, height: 13)
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(skeletonFill.opacity(0.7))
                                .frame(width: metrics.width * 0.48, height: 11)
                        }
                    }
                }
            }
        }
        .accessibilityIdentifier("browse-loading")
    }

    private var filteredEmptyCard: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return VStack(spacing: 12) {
            Image(systemName: "line.3.horizontal.decrease.circle")
                .font(.title2)
                .foregroundStyle(.secondary)
            Text("当前过滤条件下暂无匹配")
                .font(.headline)
                .foregroundStyle(.primary)
            Text("尝试取消「\(followFilter.title)」以查看全部搜索结果。")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Button("显示全部结果") {
                resultSort = .relevance
                followFilter = .all
            }
            .buttonStyle(.borderedProminent)
            .accessibilityIdentifier("search-filtered-empty-reset")
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 36)
        .padding(.horizontal, 20)
        .background(cardSurface, in: shape)
        .overlay {
            shape.strokeBorder(pillBorderColor(active: false), lineWidth: 0.75)
        }
    }

    @ViewBuilder
    private func resultsFooterView(metrics: (columns: Int, width: CGFloat, height: CGFloat)) -> some View {
        if model.isSearching {
            VStack(alignment: .leading, spacing: 12) {
                if listMode {
                    MacRichCardSkeletonRow(columns: MacCatalogLogic.listColumns(for: effectiveWidth))
                } else {
                    MacPosterSkeletonRow(
                        columns: metrics.columns,
                        cardWidth: metrics.width,
                        cardHeight: metrics.height
                    )
                }
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text("正在加载更多…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
            }
        } else if let error = model.searchError, model.hasMoreSearchResults {
            HStack {
                Button {
                    Task { await model.searchCatalog(loadMore: true, revalidate: true) }
                } label: {
                    Label("加载更多失败，点击重试 · \(error)", systemImage: "arrow.clockwise")
                        .font(.caption.weight(.medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
        }
    }

    // MARK: - Styling Helpers

    private var cardSurface: Color {
        if reduceTransparency {
            return scheme == .dark ? Color(red: 0.13, green: 0.135, blue: 0.16) : Color.white
        }
        return scheme == .dark ? Color.white.opacity(0.065) : Color.white.opacity(0.80)
    }

    private var skeletonFill: Color {
        scheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.06)
    }

    private var pillInactiveFill: Color {
        if reduceTransparency {
            return scheme == .dark ? Color(red: 0.16, green: 0.165, blue: 0.19) : Color.white
        }
        return scheme == .dark ? Color.white.opacity(0.085) : Color.white.opacity(0.76)
    }

    private var pillActiveBackground: Color {
        scheme == .dark ? .white : Color(red: 0.10, green: 0.11, blue: 0.14)
    }

    private var pillActiveForeground: Color {
        scheme == .dark ? Color(red: 0.08, green: 0.09, blue: 0.11) : .white
    }

    private func pillBorderColor(active: Bool) -> Color {
        if active { return .clear }
        return scheme == .dark ? .white.opacity(0.14) : .black.opacity(0.09)
    }

    private func chipLabel(_ title: String, active: Bool, chevron: Bool = false) -> some View {
        HStack(spacing: 5) {
            Text(title)
                .font(.callout.weight(active ? .semibold : .medium))
                .lineLimit(1)
            if chevron {
                Image(systemName: "chevron.down")
                    .font(.system(size: 10, weight: .bold))
                    .opacity(0.78)
            }
        }
        .foregroundStyle(active ? pillActiveForeground : .primary)
        .padding(.horizontal, 13)
        .padding(.vertical, 7)
        .background(active ? pillActiveBackground : pillInactiveFill, in: Capsule())
        .overlay {
            Capsule().strokeBorder(pillBorderColor(active: active), lineWidth: 0.75)
        }
        .contentShape(Capsule())
    }

    // MARK: - Actions

    private var aiSearchResultsSection: some View {
        let items = model.displayedAISearchResults
        let loading = isAwaitingAIResults
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "sparkles")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(SharedAITheme.sparkleGradient)
                Text("AI 搜索结果")
                    .font(.headline.weight(.bold))
                if loading {
                    ProgressView()
                        .controlSize(.mini)
                    Text("正在联想并核验站内条目…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else if !items.isEmpty {
                    Text("\(items.count)")
                        .font(.caption2.monospacedDigit().weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(pillInactiveFill, in: Capsule())
                }

                Spacer(minLength: 8)

                if !loading {
                    if model.aiSearchError != nil {
                        Button("重试") {
                            Task {
                                await model.searchWithAI(scope: model.searchScope, revalidate: true, debounce: false)
                            }
                        }
                        .font(.caption.weight(.semibold))
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    } else {
                        Button {
                            Task {
                                await model.searchWithAI(
                                    scope: model.searchScope,
                                    revalidate: true,
                                    debounce: false,
                                    preferThinking: items.isEmpty
                                )
                            }
                        } label: {
                            Label("重新联想", systemImage: "arrow.trianglehead.2.clockwise")
                                .font(.caption.weight(.medium))
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("search-ai-reexpand")
                    }
                }
            }
            .padding(.horizontal, MacDiscoverPalette.horizontalInset)

            if let summary = model.aiSearchSummary, !summary.isEmpty, !items.isEmpty {
                Text(summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .padding(.horizontal, MacDiscoverPalette.horizontalInset)
            }

            if loading && items.isEmpty {
                MacHorizontalRail {
                    HStack(spacing: 12) {
                        ForEach(0..<4, id: \.self) { _ in
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(cardSurface)
                                .frame(width: 248, height: 92)
                        }
                    }
                }
                .macSkeletonPulse()
            } else if let error = model.aiSearchError, items.isEmpty {
                HStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    if !model.ai.isActiveProviderReady {
                        Button("前往配置模型") {
                            MacSettingsRouter.shared.select(.ai)
                            openSettings()
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(SharedAITheme.accent)
                        .controlSize(.small)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(cardSurface, in: shape)
                .overlay { shape.strokeBorder(pillBorderColor(active: false), lineWidth: 0.75) }
                .padding(.horizontal, MacDiscoverPalette.horizontalInset)
            } else if items.isEmpty {
                HStack(spacing: 8) {
                    Text("AI 暂未找到可核验的站内匹配条目，可尝试深度思考重新联想或换个描述。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    Button("深度重新联想") {
                        Task {
                            await model.searchWithAI(
                                scope: model.searchScope,
                                revalidate: true,
                                debounce: false,
                                preferThinking: true
                            )
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(cardSurface, in: shape)
                .overlay { shape.strokeBorder(pillBorderColor(active: false), lineWidth: 0.75) }
                .padding(.horizontal, MacDiscoverPalette.horizontalInset)
            } else {
                MacHorizontalRail {
                    HStack(spacing: 12) {
                        ForEach(items) { item in
                            aiSearchResultCard(item)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
        .accessibilityIdentifier("search-ai-results-section")
    }

    @ViewBuilder
    private func aiSearchResultCard(_ item: AISearchResultItem) -> some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        switch item.payload {
        case .subject(let subject):
            NavigationLink(value: AppRoute.subject(subject.id)) {
                HStack(spacing: 11) {
                    DokiArtworkView(
                        assetName: subject.posterAsset,
                        title: subject.title,
                        accentHex: subject.accentHex,
                        contentMode: .fill,
                        remoteURL: subject.preferredCardPosterURL,
                        pixelLimit: 240,
                        placeholderStyle: .poster
                    )
                    .frame(width: 52, height: 74)
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))

                    VStack(alignment: .leading, spacing: 4) {
                        Text(subject.title)
                            .font(.callout.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)

                        HStack(spacing: 6) {
                            if let rating = subject.rating, rating > 0 {
                                HStack(spacing: 2) {
                                    Image(systemName: "star.fill")
                                        .font(.system(size: 9))
                                        .foregroundStyle(SharedAITheme.ratingGold)
                                    Text(String(format: "%.1f", rating))
                                        .font(.caption.monospacedDigit().weight(.semibold))
                                }
                            }
                            if subject.year > 0 {
                                Text(String(subject.year))
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }

                        if let reason = item.reason, !reason.isEmpty {
                            Text(reason)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(10)
                .frame(width: 264, height: 96, alignment: .leading)
                .background(cardSurface, in: shape)
                .overlay {
                    shape.strokeBorder(SharedAITheme.accent.opacity(scheme == .dark ? 0.28 : 0.22), lineWidth: 0.75)
                }
            }
            .buttonStyle(.plain)
        case .entity(let entity):
            NavigationLink(value: model.route(for: entity)) {
                HStack(spacing: 11) {
                    if entity.isStudio {
                        let logoURLs = model.studioLogoCandidateURLs(for: entity)
                        if !logoURLs.isEmpty {
                            DokiStudioLogoView(
                                remoteURLs: logoURLs,
                                pixelLimit: 240,
                                maxLogoSize: CGSize(width: 52, height: 52),
                                adaptForDarkSurface: scheme == .dark,
                                maxUpscale: 1.4
                            )
                            .frame(width: 52, height: 74)
                            .padding(.horizontal, 4)
                            .background(Color.primary.opacity(scheme == .dark ? 0.08 : 0.05), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                        } else {
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(Color.primary.opacity(scheme == .dark ? 0.08 : 0.05))
                                .frame(width: 52, height: 74)
                                .overlay {
                                    Image(systemName: "building.2.fill")
                                        .foregroundStyle(.secondary)
                                }
                        }
                    } else {
                        DokiPersonAvatarView(
                            title: entity.displayName,
                            remoteURL: model.usesFixtures ? nil : entity.imageURL,
                            minimumShortEdge: 180,
                            pixelLimit: 240
                        )
                        .frame(width: 52, height: 74)
                        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    }

                    VStack(alignment: .leading, spacing: 3) {
                        Text(entity.kind.badgeTitle)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(SharedAITheme.accent)
                        Text(entity.displayName)
                            .font(.callout.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        let reasonText = (item.reason?.isEmpty == false ? item.reason : nil) ?? (entity.subtitle.isEmpty ? nil : entity.subtitle)
                        if let reasonText {
                            Text(reasonText)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(10)
                .frame(width: 264, height: 96, alignment: .leading)
                .background(cardSurface, in: shape)
                .overlay {
                    shape.strokeBorder(SharedAITheme.accent.opacity(scheme == .dark ? 0.28 : 0.22), lineWidth: 0.75)
                }
            }
            .buttonStyle(.plain)
        }
    }

    private func triggerSearch(_ query: String) {
        model.searchQuery = query
        model.commitSearchTypingSession()
        submission += 1
    }

    private func refreshResults(
        query: String,
        scope: SearchScope,
        revalidate: Bool,
        debounce: Bool
    ) async {
        await model.searchForCurrentScope(loadMore: false, revalidate: revalidate, debounce: debounce)
        guard !Task.isCancelled,
              model.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines) == query,
              model.searchScope == scope else {
            return
        }
        if scope.includesSubjects {
            attemptedSearchQuery = query
        }
        if scope.includesEntities {
            attemptedEntityKey = AppModel.entitySearchKey(scope: scope, query: query)
        }
    }
}

// MARK: - History Chip

private struct MacSearchHistoryChip: View {
    let query: String
    let fill: Color
    let borderColor: Color
    let onSelect: () -> Void
    let onRemove: () -> Void

    @State private var hovering = false

    var body: some View {
        HStack(spacing: 4) {
            Button(action: onSelect) {
                Text(query)
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
            }
            .buttonStyle(.plain)

            if hovering {
                Button(action: onRemove) {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 16, height: 16)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help("删除「\(query)」")
            }
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 7)
        .background(fill, in: Capsule())
        .overlay {
            Capsule().strokeBorder(borderColor, lineWidth: 0.75)
        }
        .contentShape(Capsule())
        .onHover { hovering = $0 }
        .contextMenu {
            Button("删除", role: .destructive, action: onRemove)
        }
        .accessibilityIdentifier("search-history-\(query)")
    }
}

// MARK: - 映匣-style Rich Search Card

struct MacSearchRichCard: View {
    let subject: Subject
    let model: AppModel
    var rank: Int? = nil
    var secondaryTitle: String? = nil
    var isFollowed: Bool = false
    var followBadgeTitle: String? = nil
    var synopsis: String? = nil
    var fixedWidth: CGFloat? = nil

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @State private var hovering = false

    private var cardSurface: Color {
        if reduceTransparency {
            return scheme == .dark ? Color(red: 0.13, green: 0.135, blue: 0.16) : Color.white
        }
        return scheme == .dark ? Color.white.opacity(0.065) : Color.white.opacity(0.80)
    }

    private func rankBadgeColor(for rank: Int) -> Color {
        switch rank {
        case 1: return DokiTheme.accent
        case 2: return Color(red: 0.94, green: 0.56, blue: 0.18)
        case 3: return Color(red: 0.84, green: 0.66, blue: 0.22)
        default: return Color.black.opacity(0.68)
        }
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        let metadata = MacCatalogLogic.metadataLine(for: subject)

        ZStack(alignment: .topLeading) {
            Button {
                model.pushMacSubject(subject.id)
            } label: {
                HStack(alignment: .center, spacing: 14) {
                    ZStack(alignment: .topLeading) {
                        DokiArtworkView(
                            assetName: subject.posterAsset,
                            title: subject.title,
                            accentHex: subject.accentHex,
                            remoteURL: subject.preferredCardPosterURL,
                            retainWhileLoading: true,
                            pixelLimit: 480,
                            animateTransition: true
                        )
                        .scaleEffect(hovering && !reduceMotion ? 1.035 : 1.0)
                        .frame(width: 84, height: 126)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(MacDiscoverPalette.cardStroke(for: scheme, hovering: false), lineWidth: 0.5)
                        }

                        if let rank {
                            Text("#\(rank)")
                                .font(.caption2.weight(.black).monospacedDigit())
                                .foregroundStyle(.white)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2.5)
                                .background(rankBadgeColor(for: rank), in: Capsule())
                                .padding(6)
                        } else if isFollowed {
                            Circle()
                                .fill(DokiTheme.accent)
                                .frame(width: 8, height: 8)
                                .overlay {
                                    Circle().strokeBorder(.white.opacity(0.9), lineWidth: 1.2)
                                }
                                .padding(7)
                                .accessibilityLabel("在追")
                        }
                    }

                    VStack(alignment: .leading, spacing: 5) {
                        HStack(alignment: .center, spacing: 8) {
                            Text(subject.title)
                                .font(.headline.weight(.semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                                .multilineTextAlignment(.leading)

                            Spacer(minLength: 4)

                            if let followBadgeTitle {
                                Text(followBadgeTitle)
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(DokiTheme.accent)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2.5)
                                    .background(DokiTheme.accent.opacity(0.14), in: Capsule())
                            }
                        }

                        if let secondaryTitle {
                            Text(secondaryTitle)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }

                        if let rating = subject.rating, rating > 0 {
                            HStack(spacing: 5) {
                                MacFiveStarStrip(rating: rating)
                                Text(String(format: "%.1f", rating))
                                    .font(.caption.weight(.bold).monospacedDigit())
                                    .foregroundStyle(.primary)
                            }
                        }

                        if !metadata.isEmpty {
                            Text(metadata)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }

                        Group {
                            if model.isSynopsisResolving(for: subject) {
                                DokiSynopsisSkeleton()
                                    .padding(.top, 1)
                                    .transition(.opacity)
                            } else if let synopsis {
                                Text(synopsis)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.leading)
                                    .padding(.top, 1)
                                    .transition(.opacity)
                            }
                        }
                        .animation(.easeOut(duration: 0.2), value: model.isSynopsisResolving(for: subject))
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(12)
                .frame(width: fixedWidth, alignment: .leading)
                .frame(
                    maxWidth: fixedWidth == nil ? .infinity : fixedWidth,
                    alignment: .leading
                )
                .frame(height: secondaryTitle == nil ? 150 : 162, alignment: .leading)
                .background(cardSurface, in: shape)
                .overlay {
                    shape.strokeBorder(
                        MacDiscoverPalette.cardStroke(for: scheme, hovering: hovering),
                        lineWidth: hovering ? 1.2 : 0.75
                    )
                }
                .contentShape(shape)
            }
            .buttonStyle(MacCardTapButtonStyle(pressedScale: 0.985))

            if hovering {
                let playIntent = model.externalPlayIntent(for: subject)
                if playIntent.isPlayable {
                    Button {
                        model.playSubjectExternally(subject)
                    } label: {
                        Image(systemName: "play.fill")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(.black)
                            .frame(width: 28, height: 28)
                            .background(Color.white.opacity(0.95), in: Circle())
                            .shadow(color: .black.opacity(0.30), radius: 6, y: 2)
                    }
                    .buttonStyle(MacCardTapButtonStyle(pressedScale: 0.90))
                    .help(playIntent.helpText)
                    .padding(.leading, 12 + 84 - 28 - 6)
                    .padding(.top, 12 + 126 - 28 - 6)
                    .transition(.opacity.combined(with: .scale(scale: 0.86)))
                }
            }
        }
        .macDebouncedHover(isHovering: $hovering)
        .onChange(of: hovering) { _, isHovering in
            if isHovering { model.preheatHoverChapters(subjectID: subject.id) }
            else { model.cancelHoverChapterPreheat(subjectID: subject.id) }
        }
        .contextMenu {
            macSubjectContextMenu(subject: subject, model: model)
        }
        .accessibilityIdentifier("poster-\(subject.id)")
        .task(id: "\(subject.id)|\(model.tmdbLanguage)") {
            guard model.needsChineseSynopsis(for: subject) else { return }
            await model.enrichSubjectMetadataIfNeeded(subject.id)
        }
    }
}

private struct MacSearchSkeletonRichCard: View {
    @Environment(\.colorScheme) private var scheme

    private var fill: Color {
        scheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.06)
    }

    var body: some View {
        HStack(spacing: 14) {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(fill)
                .frame(width: 84, height: 126)
            VStack(alignment: .leading, spacing: 10) {
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(fill)
                    .frame(width: 170, height: 16)
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(fill.opacity(0.75))
                    .frame(width: 115, height: 12)
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(fill.opacity(0.6))
                    .frame(maxWidth: .infinity)
                    .frame(height: 12)
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(fill.opacity(0.6))
                    .frame(width: 190, height: 12)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxWidth: .infinity, minHeight: 150, alignment: .leading)
        .background(
            scheme == .dark ? Color.white.opacity(0.04) : Color.white.opacity(0.55),
            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
        )
        .macSkeletonPulse()
    }
}

// MARK: - Entity Search Cards (Studios, Voice Actors, Staff, Characters)

private struct MacSearchEntityAvatar: View {
    let entity: SearchEntityResult
    let studioLogoURLs: [URL]
    let size: CGFloat
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let accent = Color(dokiHex: entity.accentHex)
        if entity.isStudio {
            let shape = RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
            let urls = studioLogoURLs.isEmpty ? (entity.imageURL.map { [$0] } ?? []) : studioLogoURLs
            ZStack {
                shape.fill(accent.opacity(scheme == .dark ? 0.22 : 0.12))
                if !urls.isEmpty {
                    DokiStudioLogoView(
                        remoteURLs: urls,
                        pixelLimit: 240,
                        maxLogoSize: CGSize(width: size * 0.78, height: size * 0.62),
                        maxUpscale: 1.4
                    ) {
                        Text(String(entity.displayName.prefix(2)))
                            .font(.system(size: size * 0.30, weight: .bold))
                            .foregroundStyle(accent)
                            .lineLimit(1)
                    }
                    .padding(6)
                } else {
                    Text(String(entity.displayName.prefix(2)))
                        .font(.system(size: size * 0.30, weight: .bold))
                        .foregroundStyle(accent)
                        .lineLimit(1)
                }
            }
            .frame(width: size, height: size)
            .clipShape(shape)
            .overlay {
                shape.strokeBorder(accent.opacity(scheme == .dark ? 0.32 : 0.20), lineWidth: 0.75)
            }
        } else if let imageURL = entity.imageURL {
            DokiArtworkView(
                assetName: nil,
                title: entity.displayName,
                accentHex: entity.accentHex,
                remoteURL: imageURL,
                retainWhileLoading: true,
                imageAlignment: .top,
                pixelLimit: 240,
                placeholderStyle: .personBust,
                animateTransition: true
            )
            .frame(width: size, height: size)
            .clipShape(Circle())
            .overlay {
                Circle().strokeBorder(MacDiscoverPalette.cardStroke(for: scheme, hovering: false), lineWidth: 0.75)
            }
        } else {
            ZStack {
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [
                                accent.opacity(scheme == .dark ? 0.34 : 0.18),
                                accent.opacity(scheme == .dark ? 0.16 : 0.08)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                Text(entity.monogram)
                    .font(.system(size: size * 0.40, weight: .bold, design: .rounded))
                    .foregroundStyle(scheme == .dark ? Color.white.opacity(0.92) : accent)
                    .lineLimit(1)
            }
            .frame(width: size, height: size)
            .overlay {
                Circle().strokeBorder(accent.opacity(scheme == .dark ? 0.36 : 0.22), lineWidth: 0.75)
            }
        }
    }
}

private struct MacSearchEntitySpotlightCard: View {
    let entity: SearchEntityResult
    let studioLogoURLs: [URL]
    let route: AppRoute
    let cardSurface: Color
    let onNavigate: () -> Void

    @Environment(\.colorScheme) private var scheme
    @State private var hovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        let accent = Color(dokiHex: entity.accentHex)
        NavigationLink(value: route) {
            HStack(spacing: 11) {
                MacSearchEntityAvatar(entity: entity, studioLogoURLs: studioLogoURLs, size: 48)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(entity.displayName)
                            .font(.callout.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Text(entity.kindBadge)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(accent)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(accent.opacity(scheme == .dark ? 0.22 : 0.12), in: Capsule())
                    }

                    Text(entity.subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .frame(minWidth: 112, maxWidth: 186, alignment: .leading)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(cardSurface, in: shape)
            .overlay {
                shape.strokeBorder(
                    MacDiscoverPalette.cardStroke(for: scheme, hovering: hovering),
                    lineWidth: hovering ? 1.2 : 0.75
                )
            }
            .shadow(
                color: MacDiscoverPalette.cardShadowColor(for: scheme, hovering: hovering),
                radius: hovering ? 6 : 2,
                y: hovering ? 3 : 1
            )
            .contentShape(shape)
        }
        .buttonStyle(MacCardTapButtonStyle(pressedScale: 0.98))
        .simultaneousGesture(TapGesture().onEnded { onNavigate() })
        .macDebouncedHover(isHovering: $hovering)
        .accessibilityIdentifier("search-entity-\(entity.id)")
    }
}

private struct MacSearchEntityRowCard: View {
    let entity: SearchEntityResult
    let studioLogoURLs: [URL]
    let route: AppRoute
    let cardSurface: Color
    let onNavigate: () -> Void

    @Environment(\.colorScheme) private var scheme
    @State private var hovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        let accent = Color(dokiHex: entity.accentHex)
        NavigationLink(value: route) {
            HStack(alignment: .center, spacing: 14) {
                MacSearchEntityAvatar(entity: entity, studioLogoURLs: studioLogoURLs, size: 64)

                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .center, spacing: 8) {
                        Text(entity.displayName)
                            .font(.headline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)

                        Text(entity.kindBadge)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(accent)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(accent.opacity(scheme == .dark ? 0.22 : 0.12), in: Capsule())

                        Spacer(minLength: 4)

                        if entity.collects > 0 {
                            Label("\(entity.collects)", systemImage: "heart")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }

                    if entity.hasDistinctOriginalName, let original = entity.originalName {
                        Text(original)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    Text(entity.subtitle)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)

                    if !entity.summary.isEmpty && !entity.subtitle.contains(entity.summary) {
                        Text(entity.summary)
                            .font(.caption)
                            .foregroundStyle(.secondary.opacity(0.9))
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 102, alignment: .leading)
            .background(cardSurface, in: shape)
            .overlay {
                shape.strokeBorder(
                    MacDiscoverPalette.cardStroke(for: scheme, hovering: hovering),
                    lineWidth: hovering ? 1.2 : 0.75
                )
            }
            .contentShape(shape)
        }
        .buttonStyle(MacCardTapButtonStyle(pressedScale: 0.985))
        .simultaneousGesture(TapGesture().onEnded { onNavigate() })
        .macDebouncedHover(isHovering: $hovering)
        .accessibilityIdentifier("search-entity-\(entity.id)")
    }
}

private struct MacSearchEntityTileCard: View {
    let entity: SearchEntityResult
    let studioLogoURLs: [URL]
    let route: AppRoute
    let cardSurface: Color
    let onNavigate: () -> Void

    @Environment(\.colorScheme) private var scheme
    @State private var hovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        let accent = Color(dokiHex: entity.accentHex)
        NavigationLink(value: route) {
            VStack(spacing: 10) {
                MacSearchEntityAvatar(entity: entity, studioLogoURLs: studioLogoURLs, size: 78)

                VStack(spacing: 4) {
                    Text(entity.displayName)
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    Text(entity.subtitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)

                    Text(entity.kindBadge)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(accent)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2)
                        .background(accent.opacity(scheme == .dark ? 0.22 : 0.12), in: Capsule())
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 16)
            .frame(maxWidth: .infinity)
            .background(cardSurface, in: shape)
            .overlay {
                shape.strokeBorder(
                    MacDiscoverPalette.cardStroke(for: scheme, hovering: hovering),
                    lineWidth: hovering ? 1.2 : 0.75
                )
            }
            .contentShape(shape)
        }
        .buttonStyle(MacCardTapButtonStyle(pressedScale: 0.98))
        .simultaneousGesture(TapGesture().onEnded { onNavigate() })
        .macDebouncedHover(isHovering: $hovering)
        .accessibilityIdentifier("search-entity-\(entity.id)")
    }
}

private struct MacSearchScopePill: View {
    let title: String
    let count: Int?
    let selected: Bool
    let inactiveFill: Color
    let namespace: Namespace.ID
    let action: () -> Void

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Text(title)
                    .font(.subheadline.weight(selected ? .semibold : .medium))
                    .lineLimit(1)

                if let count {
                    Text("\(count)")
                        .font(.caption.weight(.bold).monospacedDigit())
                        .contentTransition(.numericText())
                        .foregroundStyle(MacDesignTokens.ctaText(for: scheme).opacity(0.78))
                }
            }
            .foregroundStyle(selected ? MacDesignTokens.ctaText(for: scheme) : .primary)
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background {
                ZStack {
                    Capsule().fill(
                        hovering && !selected
                            ? MacDesignTokens.surface2(for: scheme, reduceTransparency: reduceTransparency)
                            : inactiveFill
                    )
                    if selected {
                        Capsule()
                            .fill(MacDesignTokens.ctaFill(for: scheme))
                            .shadow(
                                color: .black.opacity(scheme == .dark ? 0.28 : 0.12),
                                radius: 5,
                                y: 1.5
                            )
                            .matchedGeometryEffect(id: "mac-search-scope-selection", in: namespace)
                    }
                }
            }
            .overlay {
                if !selected {
                    Capsule().strokeBorder(
                        MacDesignTokens.hairline(for: scheme, hovering: hovering),
                        lineWidth: 0.75
                    )
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(MacCardTapButtonStyle(pressedScale: 0.96))
        .onHover { hovering = $0 }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
