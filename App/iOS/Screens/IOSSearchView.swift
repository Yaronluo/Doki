#if os(iOS)
import SwiftUI
import DokiCore
import DokiUI
import DokiAppCore

enum IOSSearchResultSort: String, CaseIterable, Identifiable, Sendable {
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

enum IOSSearchFollowFilter: String, CaseIterable, Identifiable, Sendable {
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

enum IOSSearchResultLayout: String, Sendable {
    case list
    case grid
}

enum IOSSearchEntitySort: String, CaseIterable, Identifiable, Sendable {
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

enum IOSSearchLogic {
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
        sort: IOSSearchResultSort,
        followFilter: IOSSearchFollowFilter,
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

    static func sortChipTitle(for sort: IOSSearchResultSort) -> (title: String, active: Bool) {
        switch sort {
        case .relevance:
            return ("排序", false)
        case .rating, .latest:
            return (sort.title, true)
        }
    }

    static func hasActiveRefinements(
        sort: IOSSearchResultSort,
        followFilter: IOSSearchFollowFilter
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

    @MainActor
    static func normalizedSynopsis(_ raw: String) -> String? {
        IOSSubjectDetailView.normalizedSynopsis(raw)
    }
}

struct IOSSearchView: View {
    @Bindable var model: AppModel
    var zoomNamespace: Namespace.ID
    var zoomCoordinator: IOSZoomCoordinator

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiPureBlackDark) private var pureBlack
    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    @State private var scrollPosition = ScrollPosition(idType: String.self)
    @State private var attemptedSearchQuery: String?
    @State private var attemptedEntityKey: String?
    @State private var lastRequestedScope: SearchScope = .all
    @State private var submittedSearchID = 0
    @State private var handledSearchID = 0
    @State private var handledAISearchID = 0
    @Environment(\.dokiReduceMotion) private var reduceMotion

    @AppStorage("doki.ios.search.resultMode")
    private var storedResultLayout: String = IOSSearchResultLayout.list.rawValue

    @State private var popularExpanded = false
    @State private var resultSort: IOSSearchResultSort = .relevance
    @State private var followFilter: IOSSearchFollowFilter = .all
    @State private var entitySort: IOSSearchEntitySort = .relevance
    @State private var idleEntityShuffleSeed = 0
    @State private var showAISettingsSheet = false

    private var trimmedQuery: String {
        model.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var currentEntityKey: String {
        AppModel.entitySearchKey(scope: model.searchScope, query: trimmedQuery)
    }

    private var currentAIKey: String {
        AppModel.aiSearchKey(scope: model.searchScope, query: trimmedQuery)
    }

    private var aiResults: [AISearchResultItem] {
        model.displayedAISearchResults
    }

    private var awaitingAIResults: Bool {
        model.ai.aiSearchEnabled
            && !trimmedQuery.isEmpty
            && model.completedAISearchKey != currentAIKey
            && model.aiSearchError == nil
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
            && model.searchScope.includesSubjects
            && model.completedSearchQuery != trimmedQuery
            && attemptedSearchQuery != trimmedQuery
    }

    private var awaitingEntityResults: Bool {
        !model.usesFixtures
            && model.searchScope.includesEntities
            && model.completedEntitySearchKey != currentEntityKey
            && attemptedEntityKey != currentEntityKey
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

    private var popularItems: [Subject] {
        Array(model.popularSubjects.prefix(10))
    }

    private var seasonRail: [Subject] {
        let seasonShelfSubjects = model.discoveryHomepage
            .first(where: { $0.kind == .season })?
            .picks
            .compactMap { model.subject(id: $0.subjectID) ?? model.catalogSubjects[$0.subjectID] } ?? []
        let popularTail = Array(model.popularSubjects.dropFirst(10))
        return IOSSearchLogic.seasonRailSubjects(
            seasonPicks: model.seasonPicks,
            fallbackPools: [seasonShelfSubjects, model.todayCatalog, popularTail],
            excludingPopularIDs: Set(popularItems.map(\.id))
        )
    }

    private var spotlightSubject: Subject? {
        IOSSearchLogic.ambientSpotlightSubject(
            query: model.searchQuery,
            results: rawResults,
            popular: popularItems,
            seasonPicks: model.seasonPicks
        )
    }

    private var isGridMode: Bool {
        IOSSearchResultLayout(rawValue: storedResultLayout) == .grid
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
        IOSSearchLogic.matchingFollowedSubjects(
            query: model.searchQuery,
            followed: model.allFollowedSubjects
        )
    }

    private var displayedResults: [Subject] {
        IOSSearchLogic.filteredAndSortedResults(
            rawResults,
            sort: resultSort,
            followFilter: followFilter,
            followedIDs: followedIDs
        )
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
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 20) {
                if trimmedQuery.isEmpty {
                    idleContent
                } else {
                    resultsContent
                }
            }
            .padding(.horizontal, IOSMetrics.horizontalPadding)
            .padding(.top, 6)
            .padding(.bottom, 96)
        }
        .scrollIndicators(.hidden)
        .scrollPosition($scrollPosition, anchor: .top)
        .scrollDismissesKeyboard(.interactively)
        .background(alignment: .top) {
            ZStack(alignment: .top) {
                IOSPalette.background(for: scheme, pureBlack: pureBlack).ignoresSafeArea()
                IOSAmbientHeaderBackdrop(subject: spotlightSubject)
            }
        }
        .navigationTitle("搜索")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(
            text: $model.searchQuery,
            placement: .navigationBarDrawer(displayMode: .always),
            prompt: model.ai.aiSearchEnabled
                ? SearchScope.aiSearchPrompt
                : SearchScope.searchPrompt
        )
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                IOSAISearchToggleToolbarButton(
                    persona: model.ai.activePersona,
                    isEnabled: model.ai.aiSearchEnabled,
                    isSearching: model.isSearchingAI || awaitingAIResults,
                    action: toggleAISearch
                )
            }
            .sharedBackgroundVisibility(.hidden)

            if !trimmedQuery.isEmpty {
                ToolbarSpacer(.fixed, placement: .topBarTrailing)

                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        toggleResultLayout()
                    } label: {
                        Image(systemName: isGridMode ? "list.bullet.below.rectangle" : "square.grid.2x2")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(.primary)
                    }
                    .accessibilityLabel(isGridMode ? "切换富信息列表" : "切换海报网格")
                    .accessibilityIdentifier("search-mode-toggle")
                }
            }
        }
        .sensoryFeedback(.selection, trigger: model.ai.aiSearchEnabled)
        .sheet(isPresented: $showAISettingsSheet) {
            NavigationStack {
                SharedAISettingsView(model: model)
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("完成") {
                                showAISettingsSheet = false
                            }
                        }
                    }
            }
        }
        .accessibilityElement(children: .contain)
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
            scrollPosition.scrollTo(edge: .top)
            if query.isEmpty {
                resultSort = .relevance
                followFilter = .all
                entitySort = .relevance
            }
        }
        .onChange(of: model.searchScope) { _, _ in
            entitySort = .relevance
            scrollPosition.scrollTo(edge: .top)
        }
        .onSubmit(of: .search) {
            model.commitSearchTypingSession()
            submittedSearchID += 1
        }
        .task(id: SearchRequest(query: trimmedQuery, scope: model.searchScope, submission: submittedSearchID)) {
            [query = trimmedQuery, scope = model.searchScope, submission = submittedSearchID] in
            guard !query.isEmpty, !Task.isCancelled else { return }
            let revalidate = submission != handledSearchID
            handledSearchID = submission
            let scopeChanged = scope != lastRequestedScope
            lastRequestedScope = scope
            await refreshResults(
                query: query,
                scope: scope,
                revalidate: revalidate,
                debounce: !revalidate && !scopeChanged
            )
        }
        .task(id: AISearchRequest(
            query: trimmedQuery,
            scope: model.searchScope,
            enabled: model.ai.aiSearchEnabled,
            submission: submittedSearchID
        )) {
            [query = trimmedQuery, scope = model.searchScope, enabled = model.ai.aiSearchEnabled, submission = submittedSearchID] in
            guard enabled, !query.isEmpty, !Task.isCancelled else {
                if !enabled || query.isEmpty {
                    model.resetAISearchState()
                }
                return
            }
            let revalidate = submission != handledAISearchID
            handledAISearchID = submission
            await model.searchWithAI(
                scope: scope,
                revalidate: revalidate,
                debounce: !revalidate
            )
        }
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
            HStack(alignment: .center) {
                Text("热门厂牌与影人")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.primary)

                Spacer(minLength: 8)

                Button {
                    if reduceMotion {
                        idleEntityShuffleSeed += 1
                    } else {
                        withAnimation(.snappy(duration: 0.24)) {
                            idleEntityShuffleSeed += 1
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.trianglehead.2.clockwise")
                            .font(.system(size: 10.5, weight: .semibold))
                        Text("换一批")
                    }
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("换一批热门厂牌与影人")
                .accessibilityIdentifier("search-idle-entities-shuffle")
            }

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 10) {
                    ForEach(featured) { entity in
                        IOSSearchEntitySpotlightCard(
                            entity: entity,
                            studioLogoURLs: model.studioLogoCandidateURLs(for: entity),
                            route: model.route(for: entity),
                            reduceTransparency: reduceTransparency,
                            onNavigate: { model.commitSearchTypingSession() }
                        )
                    }
                }
                .padding(.horizontal, IOSMetrics.horizontalPadding)
                .padding(.vertical, 2)
            }
            .scrollClipDisabled()
            .padding(.horizontal, -IOSMetrics.horizontalPadding)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("search-idle-entities")
        }
        .task(id: featured.map(\.id)) {
            model.resolveStudioLogos(for: featured)
        }
    }

    private var recentHistorySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center) {
                Text("最近搜索")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.primary)

                Spacer(minLength: 8)

                Button {
                    model.removeSearch(nil)
                } label: {
                    Image(systemName: "trash")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清空搜索历史")
                .accessibilityIdentifier("search-history-clear")
            }

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 8) {
                    ForEach(model.searchHistory, id: \.self) { query in
                        Button {
                            triggerSearch(query)
                        } label: {
                            Text(query)
                                .font(.footnote.weight(.medium))
                                .foregroundStyle(.primary)
                                .padding(.horizontal, 14)
                                .frame(height: 34)
                                .background(
                                    reduceTransparency
                                        ? IOSPalette.surface(for: scheme)
                                        : (scheme == .dark ? Color.white.opacity(0.09) : Color.white.opacity(0.76)),
                                    in: Capsule()
                                )
                                .overlay {
                                    Capsule().strokeBorder(IOSPalette.hairline(for: scheme), lineWidth: 0.5)
                                }
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button("删除", role: .destructive) {
                                model.removeSearch(query)
                            }
                        }
                        .accessibilityIdentifier("search-history-\(query)")
                    }
                }
                .padding(.horizontal, IOSMetrics.horizontalPadding)
                .padding(.vertical, 2)
            }
            .scrollClipDisabled()
            .padding(.horizontal, -IOSMetrics.horizontalPadding)
        }
    }

    private var quickExploreSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center) {
                Text("热门探索")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.primary)

                Spacer(minLength: 8)

                Button {
                    model.selectedTab = .catalog
                } label: {
                    HStack(spacing: 3) {
                        Text("去片库")
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("search-open-catalog")
            }

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 8) {
                    ForEach(IOSSearchLogic.quickExploreItems()) { item in
                        Button {
                            model.openQuickExplore(item)
                        } label: {
                            HStack(spacing: 5) {
                                if item.isTag {
                                    Text("#")
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(.secondary)
                                } else {
                                    Image(systemName: "calendar")
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(IOSPalette.accent)
                                }
                                Text(item.title)
                                    .font(.footnote.weight(.medium))
                                    .foregroundStyle(.primary)
                            }
                            .padding(.horizontal, 13)
                            .frame(height: 34)
                            .background(
                                reduceTransparency
                                    ? IOSPalette.surface(for: scheme)
                                    : (scheme == .dark ? Color.white.opacity(0.09) : Color.white.opacity(0.76)),
                                in: Capsule()
                            )
                            .overlay {
                                Capsule().strokeBorder(IOSPalette.hairline(for: scheme), lineWidth: 0.5)
                            }
                            .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("search-quick-tag-\(item.title)")
                    }
                }
                .padding(.horizontal, IOSMetrics.horizontalPadding)
                .padding(.vertical, 2)
            }
            .scrollClipDisabled()
            .padding(.horizontal, -IOSMetrics.horizontalPadding)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("search-quick-tags")
        }
    }

    private var popularSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button {
                var transaction = Transaction(animation: nil)
                transaction.disablesAnimations = true
                withTransaction(transaction) {
                    popularExpanded.toggle()
                }
            } label: {
                HStack(spacing: 6) {
                    Text("热门动漫")
                        .font(.title3.weight(.bold))
                        .foregroundStyle(.primary)

                    Spacer(minLength: 8)

                    HStack(spacing: 4) {
                        Text(popularExpanded ? "收起横轨" : "展开全部")
                            .font(.caption.weight(.semibold))
                        Image(systemName: popularExpanded ? "rectangle.split.2x1" : "list.bullet")
                            .font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("search-popular-expand-toggle")

            if popularItems.isEmpty {
                ProgressView()
                    .frame(maxWidth: .infinity, minHeight: 136)
            } else if popularExpanded {
                LazyVStack(spacing: 12) {
                    ForEach(Array(popularItems.enumerated()), id: \.element.id) { index, subject in
                        IOSRichSubjectCard(
                            subject: subject,
                            model: model,
                            sourceID: "searchidle-\(subject.id)",
                            zoomNamespace: zoomNamespace,
                            zoomCoordinator: zoomCoordinator,
                            rank: index + 1,
                            isFollowed: isFollowed(subject),
                            followBadgeTitle: explicitFollowBadgeTitle(for: subject),
                            synopsis: IOSSearchLogic.normalizedSynopsis(model.displaySynopsis(for: subject)),
                            titleLineLimit: 2
                        )
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("search-idle-popular")
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 12) {
                        ForEach(Array(popularItems.enumerated()), id: \.element.id) { index, subject in
                            IOSRichSubjectCard(
                                subject: subject,
                                model: model,
                                sourceID: "searchidle-\(subject.id)",
                                zoomNamespace: zoomNamespace,
                                zoomCoordinator: zoomCoordinator,
                                rank: index + 1,
                                isFollowed: isFollowed(subject),
                                followBadgeTitle: explicitFollowBadgeTitle(for: subject),
                                synopsis: IOSSearchLogic.normalizedSynopsis(model.displaySynopsis(for: subject)),
                                titleLineLimit: 2,
                                fixedWidth: 286,
                                fixedHeight: 136
                            )
                        }
                    }
                    .scrollTargetLayout()
                    .padding(.horizontal, IOSMetrics.horizontalPadding)
                    .padding(.vertical, 2)
                }
                .scrollTargetBehavior(.viewAligned)
                .scrollClipDisabled()
                .padding(.horizontal, -IOSMetrics.horizontalPadding)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("search-idle-popular")
            }
        }
    }

    private var seasonPicksSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("本季新番")
                .font(.title3.weight(.bold))
                .foregroundStyle(.primary)

            let hasSeasonSubtitle = seasonRail.contains { ($0.rating ?? 0) > 0 || $0.year > 0 }
            IOSHorizontalPosterViewport(
                cardWidth: 112,
                cardHeight: 168,
                includesSubtitle: hasSeasonSubtitle,
                verticalPadding: 2
            ) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(seasonRail) { subject in
                        IOSCleanPosterCard(
                            subject: subject,
                            width: 112,
                            height: 168,
                            posterRadius: 10,
                            ratingScore: subject.rating,
                            ratingTail: subject.year > 0 ? String(subject.year) : nil,
                            topTrailingDotColor: isFollowed(subject) ? IOSPalette.accent : nil,
                            model: model,
                            zoomNamespace: zoomNamespace,
                            zoomCoordinator: zoomCoordinator,
                            sourceID: "searchseason-\(subject.id)",
                            reservesTitleHeight: true,
                            reservesSubtitleHeight: hasSeasonSubtitle
                        )
                    }
                }
                .padding(.horizontal, IOSMetrics.horizontalPadding)
            }
            .scrollClipDisabled()
            .padding(.horizontal, -IOSMetrics.horizontalPadding)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("search-idle-season")
        }
    }

    // MARK: - Results Stage

    @ViewBuilder
    private var resultsContent: some View {
        scopeStrip

        if model.searchScope.includesSubjects,
           let shortcut = SearchBrowseShortcut.resolve(for: trimmedQuery) {
            searchBrowseShortcutBanner(shortcut)
        }

        if model.ai.aiSearchEnabled {
            aiSearchResultsSection
        }

        switch model.searchScope {
        case .all:
            allScopeResultsContent
        case .subjects:
            subjectScopeResultsContent
        case .studios, .voiceActors, .staff, .characters:
            entityScopeResultsContent
        }
    }

    private func searchBrowseShortcutBanner(_ shortcut: SearchBrowseShortcut) -> some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return Button {
            model.commitSearchTypingSession()
            model.openSearchBrowseShortcut(shortcut)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: shortcut.systemImage)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(IOSPalette.accent)
                    .frame(width: 34, height: 34)
                    .background(
                        IOSPalette.accent.opacity(scheme == .dark ? 0.20 : 0.12),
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
            .padding(.vertical, 11)
            .iosDetailGlassSurface(
                in: shape,
                reduceTransparency: reduceTransparency,
                scheme: scheme
            )
            .contentShape(shape)
        }
        .buttonStyle(IOSPressScaleButtonStyle())
        .accessibilityIdentifier("search-browse-shortcut")
    }

    private var aiSearchResultsSection: some View {
        let isBusy = model.isSearchingAI || awaitingAIResults
        let items = aiResults
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "sparkles")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(IOSPalette.accent)

                Text("AI 搜索结果")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.primary)

                if isBusy {
                    ProgressView()
                        .controlSize(.mini)
                } else if !items.isEmpty {
                    Text("\(items.count)")
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(IOSPalette.accent)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(IOSPalette.accent.opacity(0.14), in: Capsule())
                }

                Spacer(minLength: 8)

                if model.aiSearchError != nil {
                    Button {
                        if !model.usesFixtures && !model.ai.isActiveProviderReady {
                            showAISettingsSheet = true
                        } else {
                            Task {
                                await model.searchWithAI(scope: model.searchScope, revalidate: true, debounce: false)
                            }
                        }
                    } label: {
                        Text(!model.usesFixtures && !model.ai.isActiveProviderReady ? "去配置" : "重试")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(IOSPalette.accent)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("search-ai-retry-or-settings")
                } else if !isBusy && items.isEmpty && model.completedAISearchKey == currentAIKey {
                    Button {
                        Task {
                            await model.searchWithAI(
                                scope: model.searchScope,
                                revalidate: true,
                                debounce: false,
                                preferThinking: true
                            )
                        }
                    } label: {
                        Text("重新联想")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(IOSPalette.accent)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("search-ai-retry-empty")
                }
            }

            if let summary = model.aiSearchSummary, !summary.isEmpty, !items.isEmpty {
                Text(summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .accessibilityIdentifier("search-ai-summary")
            }

            if isBusy && items.isEmpty {
                HStack(spacing: 10) {
                    ProgressView()
                        .controlSize(.small)
                    Text("正在用 AI 解析别名、称号与语义关联…")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 12)
                .iosDetailGlassSurface(in: shape, reduceTransparency: reduceTransparency, scheme: scheme)
                .accessibilityIdentifier("search-ai-loading")
            } else if let error = model.aiSearchError, items.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "sparkles.rectangle.stack")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .iosDetailGlassSurface(in: shape, reduceTransparency: reduceTransparency, scheme: scheme)
                .accessibilityIdentifier("search-ai-error")
            } else if !items.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 10) {
                        ForEach(items) { item in
                            switch item.payload {
                            case .entity(let entity):
                                IOSSearchEntitySpotlightCard(
                                    entity: entity,
                                    studioLogoURLs: model.studioLogoCandidateURLs(for: entity),
                                    route: model.route(for: entity),
                                    reduceTransparency: reduceTransparency,
                                    aiReason: item.reason,
                                    onNavigate: { model.commitSearchTypingSession() }
                                )
                            case .subject(let subject):
                                IOSAISearchSubjectCard(
                                    subject: subject,
                                    model: model,
                                    reason: item.reason,
                                    zoomNamespace: zoomNamespace,
                                    zoomCoordinator: zoomCoordinator,
                                    reduceTransparency: reduceTransparency
                                )
                            }
                        }
                    }
                    .padding(.horizontal, IOSMetrics.horizontalPadding)
                    .padding(.vertical, 2)
                }
                .scrollClipDisabled()
                .padding(.horizontal, -IOSMetrics.horizontalPadding)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("search-ai-results-rail")
            } else if model.completedAISearchKey == currentAIKey {
                let hasRegularResults = !rawResults.isEmpty || !spotlightEntities.isEmpty || !displayedEntities.isEmpty
                Text(
                    hasRegularResults
                        ? "AI 未找到额外关联条目，已展示下方常规结果。"
                        : "AI 聚合搜索未找到相关条目，换个关键词或描述试试。"
                )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("search-ai-empty")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("search-ai-section")
    }

    private var scopeStrip: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(SearchScope.allCases) { scope in
                        let active = model.searchScope == scope
                        Button {
                            if reduceMotion {
                                model.searchScope = scope
                            } else {
                                withAnimation(.snappy(duration: 0.22)) {
                                    model.searchScope = scope
                                }
                            }
                        } label: {
                            HStack(spacing: 5) {
                                Text(scope.title)
                                    .font(.footnote.weight(.semibold))
                                if active && !model.isSearchingCurrentScope {
                                    Text("\(model.combinedSearchDisplayTotal)")
                                        .font(.caption2.weight(.bold).monospacedDigit())
                                        .opacity(0.78)
                                }
                            }
                            .padding(.horizontal, 13)
                            .frame(height: 34)
                            .foregroundStyle(active ? IOSPalette.primaryCTAForeground(for: scheme) : .primary)
                            .modifier(
                                SearchChipSurfaceModifier(
                                    highlighted: active,
                                    reduceTransparency: reduceTransparency,
                                    scheme: scheme
                                )
                            )
                            .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .id(scope)
                        .accessibilityIdentifier("search-scope-\(scope.rawValue)")
                    }
                }
                .padding(.horizontal, IOSMetrics.horizontalPadding)
                .padding(.vertical, 2)
            }
            .scrollClipDisabled()
            .padding(.horizontal, -IOSMetrics.horizontalPadding)
            .onAppear {
                proxy.scrollTo(model.searchScope, anchor: .center)
            }
            .onChange(of: model.searchScope) { _, scope in
                if reduceMotion {
                    proxy.scrollTo(scope, anchor: .center)
                } else {
                    withAnimation(.snappy(duration: 0.22)) {
                        proxy.scrollTo(scope, anchor: .center)
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("search-scope-strip")
    }

    @ViewBuilder
    private var allScopeResultsContent: some View {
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
            HStack(spacing: 6) {
                Image(systemName: "info.circle")
                    .font(.caption)
                Text("未找到同名番剧，可点上方厂牌、影人或角色查看作品。")
                    .font(.caption)
            }
            .foregroundStyle(.secondary)
            directSourceResultsBlock
        } else {
            subjectScopeResultsContentBody(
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
            HStack(spacing: 6) {
                Text("相关厂牌、影人与角色")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.primary)

                Text("\(spotlightEntities.count)")
                    .font(.caption2.weight(.semibold).monospacedDigit())
                    .foregroundStyle(IOSPalette.accent)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(IOSPalette.accent.opacity(0.14), in: Capsule())

                Spacer(minLength: 8)

                Button {
                    model.searchScope = targetScope
                } label: {
                    HStack(spacing: 3) {
                        Text("全部\(targetScope.title)")
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("search-spotlight-more")
            }

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 10) {
                    ForEach(spotlightEntities) { entity in
                        IOSSearchEntitySpotlightCard(
                            entity: entity,
                            studioLogoURLs: model.studioLogoCandidateURLs(for: entity),
                            route: model.route(for: entity),
                            reduceTransparency: reduceTransparency,
                            onNavigate: { model.commitSearchTypingSession() }
                        )
                    }
                }
                .padding(.horizontal, IOSMetrics.horizontalPadding)
                .padding(.vertical, 2)
            }
            .scrollClipDisabled()
            .padding(.horizontal, -IOSMetrics.horizontalPadding)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("search-entity-spotlight")
        }
    }

    @ViewBuilder
    private var subjectScopeResultsContent: some View {
        subjectScopeResultsContentBody(suppressFollowedMatches: false)
    }

    @ViewBuilder
    private func subjectScopeResultsContentBody(
        suppressFollowedMatches: Bool,
        allScopeLoading: Bool = false,
        allScopeFallbackError: String? = nil
    ) -> some View {
        let isWaitingForResults = awaitingSearchResults || model.isSearching || allScopeLoading
        let effectiveError = isWaitingForResults ? nil : (model.searchError ?? allScopeFallbackError)

        if !suppressFollowedMatches && !followedMatches.isEmpty {
            followedMatchesSection
        }

        if !rawResults.isEmpty {
            refinementStrip
            if let notice = model.searchError, !notice.isEmpty {
                searchNoticeBanner(notice)
            }
        }

            if rawResults.isEmpty {
                let hasAIHits = model.ai.aiSearchEnabled && !aiResults.isEmpty
                VStack(spacing: 14) {
                    if !isWaitingForResults && effectiveError == nil && hasAIHits {
                        HStack(spacing: 8) {
                            Image(systemName: "info.circle")
                                .font(.caption)
                            Text("常规字面搜索无直接匹配，可直接点击上方 AI 搜索结果。")
                                .font(.caption)
                            Spacer(minLength: 0)
                        }
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    } else {
                        SharedBrowseStateView(
                            isLoading: isWaitingForResults,
                            error: effectiveError,
                            isEmpty: true,
                            emptyTitle: model.searchScope.emptyTitle,
                            emptySystemImage: "magnifyingglass",
                            emptyDescription: emptyStateDescription(for: model.searchScope),
                            retry: {
                                submittedSearchID += 1
                            }
                        )
                    }

                    if !isWaitingForResults, effectiveError == nil {
                        VStack(spacing: 10) {
                            if !model.ai.aiSearchEnabled {
                                Button {
                                    toggleAISearch()
                                } label: {
                                    HStack(spacing: 6) {
                                        Image(systemName: "sparkles")
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(IOSAIToolbarButton.sparkleGradient)
                                        Text("开启 AI 聚合搜索")
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(IOSPalette.primaryCTAForeground(for: scheme))
                                    }
                                    .padding(.horizontal, 20)
                                    .padding(.vertical, 10)
                                    .background(IOSPalette.primaryCTABackground(for: scheme), in: Capsule())
                                }
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("search-empty-enable-ai")
                            }

                            HStack(spacing: 10) {
                                Button {
                                    model.selectedTab = .catalog
                                } label: {
                                    Text("去片库按题材筛选")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(
                                            model.ai.aiSearchEnabled
                                                ? IOSPalette.primaryCTAForeground(for: scheme)
                                                : .primary
                                        )
                                        .padding(.horizontal, 18)
                                        .padding(.vertical, 9)
                                        .background {
                                            if model.ai.aiSearchEnabled {
                                                Capsule().fill(IOSPalette.primaryCTABackground(for: scheme))
                                            }
                                        }
                                        .modifier(
                                            SearchEmptySecondaryPillModifier(
                                                useGlass: !model.ai.aiSearchEnabled,
                                                reduceTransparency: reduceTransparency,
                                                scheme: scheme
                                            )
                                        )
                                }
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("search-empty-to-catalog")

                                directSourceEscapeButton
                            }
                        }
                    } else if !isWaitingForResults {
                        directSourceEscapeButton
                    }
                }
                directSourceResultsBlock
        } else if displayedResults.isEmpty {
            filteredEmptyCard
            directSourceResultsBlock
        } else {
            if isGridMode {
                IOSPosterGrid(
                    subjects: displayedResults,
                    posterRadius: 10,
                    model: model,
                    ratingMeta: { subject in
                        (
                            score: subject.rating,
                            tail: subject.year > 0 ? String(subject.year) : nil
                        )
                    },
                    topTrailingDotColor: { subject in
                        isFollowed(subject) ? IOSPalette.accent : nil
                    },
                    sourcePrefix: "search",
                    zoomNamespace: zoomNamespace,
                    zoomCoordinator: zoomCoordinator,
                    tracksScrollPosition: false,
                    hasMore: model.hasMoreSearchResults,
                    showsLoadingSkeletonRow: model.isSearching,
                    onNearEnd: {
                        if model.hasMoreSearchResults {
                            Task { await model.searchCatalog(loadMore: true) }
                        }
                    }
                )
                .accessibilityIdentifier("search-results-grid")
            } else {
                LazyVStack(spacing: 12) {
                    ForEach(Array(displayedResults.enumerated()), id: \.element.id) { index, subject in
                        IOSRichSubjectCard(
                            subject: subject,
                            model: model,
                            sourceID: "search-\(subject.id)",
                            zoomNamespace: zoomNamespace,
                            zoomCoordinator: zoomCoordinator,
                            isFollowed: isFollowed(subject),
                            followBadgeTitle: explicitFollowBadgeTitle(for: subject),
                            synopsis: IOSSearchLogic.normalizedSynopsis(model.displaySynopsis(for: subject)),
                            titleLineLimit: 2
                        )
                        .onAppear {
                            if model.hasMoreSearchResults, index >= displayedResults.count - 4 {
                                Task { await model.searchCatalog(loadMore: true) }
                            }
                        }
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("search-results-list")
            }

            if model.isSearching {
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
            } else if let error = model.searchError, model.hasMoreSearchResults {
                Button {
                    Task { await model.searchCatalog(loadMore: true, revalidate: true) }
                } label: {
                    Label("加载更多失败，点击重试 · \(error)", systemImage: "arrow.clockwise")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .iosDetailGlassSurface(
                            in: Capsule(),
                            reduceTransparency: reduceTransparency,
                            scheme: scheme
                        )
                }
                .buttonStyle(.plain)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
            }

            if !model.usesFixtures, !model.onlineRules.isEmpty {
                directSourceResultsBlock
            }
        }
    }

    @ViewBuilder
    private var entityScopeResultsContent: some View {
        if !displayedEntities.isEmpty {
            entityRefinementStrip
            if let notice = model.entitySearchError, !notice.isEmpty {
                searchNoticeBanner(notice)
            }
        }

        if displayedEntities.isEmpty {
            VStack(spacing: 14) {
                SharedBrowseStateView(
                    isLoading: awaitingEntityResults || model.isSearchingEntities,
                    error: awaitingEntityResults ? nil : model.entitySearchError,
                    isEmpty: true,
                    emptyTitle: model.searchScope.emptyTitle,
                    emptySystemImage: model.searchScope.systemImage,
                    emptyDescription: emptyStateDescription(for: model.searchScope),
                    retry: {
                        submittedSearchID += 1
                    }
                )

                if !awaitingEntityResults, !model.isSearchingEntities, model.entitySearchError == nil {
                    HStack(spacing: 10) {
                        if !model.ai.aiSearchEnabled {
                            Button {
                                toggleAISearch()
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: "sparkles")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(IOSAIToolbarButton.sparkleGradient)
                                    Text("开启 AI 聚合搜索")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(IOSPalette.primaryCTAForeground(for: scheme))
                                }
                                .padding(.horizontal, 18)
                                .padding(.vertical, 9)
                                .background(IOSPalette.primaryCTABackground(for: scheme), in: Capsule())
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("search-empty-enable-ai")
                        }

                        Button {
                            model.searchScope = .all
                        } label: {
                            Text("在「全部」中搜索")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(
                                    model.ai.aiSearchEnabled
                                        ? IOSPalette.primaryCTAForeground(for: scheme)
                                        : .primary
                                )
                                .padding(.horizontal, 18)
                                .padding(.vertical, 9)
                                .background {
                                    if model.ai.aiSearchEnabled {
                                        Capsule().fill(IOSPalette.primaryCTABackground(for: scheme))
                                    }
                                }
                                .modifier(
                                    SearchEmptySecondaryPillModifier(
                                        useGlass: !model.ai.aiSearchEnabled,
                                        reduceTransparency: reduceTransparency,
                                        scheme: scheme
                                    )
                                )
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("search-entity-empty-all")
                    }
                }
            }
        } else {
            if isGridMode {
                let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]
                LazyVGrid(columns: columns, spacing: 12) {
                    ForEach(Array(displayedEntities.enumerated()), id: \.element.id) { index, entity in
                        IOSSearchEntityGridCard(
                            entity: entity,
                            studioLogoURLs: model.studioLogoCandidateURLs(for: entity),
                            route: model.route(for: entity),
                            reduceTransparency: reduceTransparency,
                            onNavigate: { model.commitSearchTypingSession() }
                        )
                        .onAppear {
                            if model.hasMoreEntitySearchResults, index >= displayedEntities.count - 4 {
                                Task { await model.searchEntities(scope: model.searchScope, loadMore: true) }
                            }
                        }
                    }
                }
                .accessibilityIdentifier("search-entity-results-grid")
            } else {
                LazyVStack(spacing: 10) {
                    ForEach(Array(displayedEntities.enumerated()), id: \.element.id) { index, entity in
                        IOSSearchEntityRowCard(
                            entity: entity,
                            studioLogoURLs: model.studioLogoCandidateURLs(for: entity),
                            route: model.route(for: entity),
                            reduceTransparency: reduceTransparency,
                            onNavigate: { model.commitSearchTypingSession() }
                        )
                        .onAppear {
                            if model.hasMoreEntitySearchResults, index >= displayedEntities.count - 4 {
                                Task { await model.searchEntities(scope: model.searchScope, loadMore: true) }
                            }
                        }
                    }
                }
                .accessibilityIdentifier("search-entity-results-list")
            }

            if model.isSearchingEntities {
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
            } else if let error = model.entitySearchError, model.hasMoreEntitySearchResults {
                Button {
                    Task { await model.searchEntities(scope: model.searchScope, loadMore: true, revalidate: true) }
                } label: {
                    Label("加载更多失败，点击重试 · \(error)", systemImage: "arrow.clockwise")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .iosDetailGlassSurface(
                            in: Capsule(),
                            reduceTransparency: reduceTransparency,
                            scheme: scheme
                        )
                }
                .buttonStyle(.plain)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
            }
        }
    }

    private var entityRefinementStrip: some View {
        HStack(spacing: 8) {
            Menu {
                ForEach(IOSSearchEntitySort.allCases) { option in
                    Button {
                        entitySort = option
                    } label: {
                        if entitySort == option {
                            Label(option.title, systemImage: "checkmark")
                        } else {
                            Text(option.title)
                        }
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(entitySort == .relevance ? "排序：综合" : "排序：\(entitySort.title)")
                        .font(.footnote.weight(.semibold))
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .bold))
                }
                .padding(.horizontal, 13)
                .frame(height: 34)
                .foregroundStyle(entitySort != .relevance ? IOSPalette.primaryCTAForeground(for: scheme) : .primary)
                .modifier(
                    SearchChipSurfaceModifier(
                        highlighted: entitySort != .relevance,
                        reduceTransparency: reduceTransparency,
                        scheme: scheme
                    )
                )
                .contentShape(Capsule())
            }
            .accessibilityIdentifier("search-entity-sort-menu")

            Spacer(minLength: 0)
        }
    }

    @ViewBuilder
    private var directSourceEscapeButton: some View {
        let trimmed = model.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        if !model.usesFixtures, !trimmed.isEmpty {
            Button {
                Task { await model.searchDirectSources(query: trimmed) }
            } label: {
                Label(
                    model.isSearchingDirectSources ? "正在直搜片源…" : "直搜已订阅片源",
                    systemImage: "play.tv"
                )
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
                .padding(.horizontal, 16)
                .padding(.vertical, 9)
                .iosDetailGlassSurface(
                    in: Capsule(),
                    reduceTransparency: reduceTransparency,
                    scheme: scheme
                )
            }
            .buttonStyle(.plain)
            .disabled(model.isSearchingDirectSources)
            .accessibilityIdentifier("search-direct-sources-button")
        }
    }

    private func emptyStateDescription(for scope: SearchScope) -> String {
        guard !model.ai.aiSearchEnabled else {
            return scope.emptyDescription
        }
        switch scope {
        case .all:
            return "试试中文名、日文原名或英文简称；开启 AI 聚合搜索可按外号、别名或描述更准确查找。"
        case .subjects:
            return "换个关键词试试，或开启 AI 聚合搜索，支持别名与剧情描述查找更准确。"
        case .studios:
            return "试试厂牌中英文名，或开启 AI 聚合搜索，用俗称与代表作也能精准定位。"
        case .voiceActors:
            return "试试声优中文名或日文原名，或开启 AI 聚合搜索，支持外号与角色反查更准确。"
        case .staff:
            return "试试监督、编剧或作曲姓名，或开启 AI 聚合搜索，用代表作查找更准确。"
        case .characters:
            return "试试角色中/日/英文名，或开启 AI 聚合搜索，用外号或出处作品查找更准确。"
        }
    }

    @ViewBuilder
    private var directSourceResultsBlock: some View {
        let trimmed = model.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let matching = model.directSourceSearchQuery == trimmed ? model.directSourceSearchResults : []
        let hasError = model.directSourceSearchError != nil && model.directSourceSearchQuery == trimmed
        let shouldShow = model.isSearchingDirectSources || !matching.isEmpty || hasError
        if !model.usesFixtures, !trimmed.isEmpty, shouldShow {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Label("片源直搜", systemImage: "antenna.radiowaves.left.and.right")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.primary)
                    Spacer(minLength: 0)
                    Button {
                        Task { await model.searchDirectSources(query: trimmed) }
                    } label: {
                        Text(model.isSearchingDirectSources ? "搜索中…" : "重新直搜")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(model.isSearchingDirectSources)
                    .accessibilityIdentifier("search-direct-sources-trigger")
                }

                if model.isSearchingDirectSources {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                } else if !matching.isEmpty {
                    VStack(spacing: 8) {
                        ForEach(matching) { entry in
                            Button {
                                Task { await model.openDirectSourceSearchResult(entry) }
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: "play.circle.fill")
                                        .font(.title3)
                                        .foregroundStyle(IOSPalette.accent)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(entry.subject.title)
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(.primary)
                                            .lineLimit(1)
                                        Text(entry.ruleName)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                    Spacer(minLength: 0)
                                    Image(systemName: "chevron.right")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.tertiary)
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 10)
                                .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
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
                .controlSize(.mini)
                .disabled(model.isProbingBangumiRecovery)
                .accessibilityIdentifier("search-retry-bangumi")
            }
        }
        .font(.caption.weight(.medium))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .accessibilityIdentifier("search-notice-banner")
    }

    private var followedMatchesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Text("我的追番")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.primary)

                Text("\(followedMatches.count)")
                    .font(.caption2.weight(.semibold).monospacedDigit())
                    .foregroundStyle(IOSPalette.accent)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(IOSPalette.accent.opacity(0.14), in: Capsule())
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(followedMatches) { subject in
                        followedMatchPillCard(subject)
                    }
                }
                .padding(.horizontal, IOSMetrics.horizontalPadding)
                .padding(.vertical, 2)
            }
            .scrollClipDisabled()
            .padding(.horizontal, -IOSMetrics.horizontalPadding)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("search-followed-matches")
        }
    }

    private func followedMatchPillCard(_ subject: Subject) -> some View {
        let sourceID = "searchfollowed-\(subject.id)"
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        let followTitle = explicitFollowBadgeTitle(for: subject) ?? model.resolvedFollowState(for: subject.id).title
        let subtitle: String = if let ep = model.nextEpisode(for: subject) {
            "\(followTitle) · 第 \(ep.number) 话"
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
                .frame(width: 44, height: 66)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(IOSPalette.hairline(for: scheme), lineWidth: 0.5)
                }
                .modifier(OptionalZoomSourceModifier(sourceID: sourceID, namespace: zoomNamespace))

                VStack(alignment: .leading, spacing: 4) {
                    Text(subject.title)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)

                    Text(subtitle)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(isFollowed(subject) ? IOSPalette.accent : .secondary)
                        .lineLimit(1)
                }
                .frame(width: 132, alignment: .leading)
            }
            .padding(8)
            .iosDetailGlassSurface(
                in: shape,
                reduceTransparency: reduceTransparency,
                scheme: scheme
            )
            .contentShape(shape)
        }
        .buttonStyle(IOSPressScaleButtonStyle())
        .simultaneousGesture(
            TapGesture().onEnded {
                zoomCoordinator.register(sourceID: sourceID, for: subject.id)
            }
        )
        .contextMenu {
            let playIntent = model.externalPlayIntent(for: subject)
            if playIntent.isPlayable {
                Button {
                    model.playSubjectExternally(subject)
                } label: {
                    Label(playIntent.buttonTitle, systemImage: "play.fill")
                }
            }
            Button {
                model.openSubjectFromAnyTab(subject.id)
            } label: {
                Label("查看详情", systemImage: "info.circle")
            }
        }
    }

    private var refinementStrip: some View {
        let sortState = IOSSearchLogic.sortChipTitle(for: resultSort)
        let hasRefinements = IOSSearchLogic.hasActiveRefinements(sort: resultSort, followFilter: followFilter)

        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Menu {
                    ForEach(IOSSearchResultSort.allCases) { option in
                        Button {
                            resultSort = option
                        } label: {
                            if resultSort == option {
                                Label(option.title, systemImage: "checkmark")
                            } else {
                                Text(option.title)
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(sortState.title)
                            .font(.footnote.weight(.semibold))
                        Image(systemName: "chevron.down")
                            .font(.system(size: 10, weight: .bold))
                    }
                    .padding(.horizontal, 13)
                    .frame(height: 34)
                    .foregroundStyle(sortState.active ? IOSPalette.primaryCTAForeground(for: scheme) : .primary)
                    .modifier(
                        SearchChipSurfaceModifier(
                            highlighted: sortState.active,
                            reduceTransparency: reduceTransparency,
                            scheme: scheme
                        )
                    )
                    .contentShape(Capsule())
                }
                .accessibilityIdentifier("search-sort-menu")

                Button {
                    followFilter = followFilter == .followedOnly ? .all : .followedOnly
                } label: {
                    let active = followFilter == .followedOnly
                    Text("仅看在追")
                        .font(.footnote.weight(.semibold))
                        .padding(.horizontal, 13)
                        .frame(height: 34)
                        .foregroundStyle(active ? IOSPalette.primaryCTAForeground(for: scheme) : .primary)
                        .modifier(
                            SearchChipSurfaceModifier(
                                highlighted: active,
                                reduceTransparency: reduceTransparency,
                                scheme: scheme
                            )
                        )
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("search-filter-followed")

                Button {
                    followFilter = followFilter == .unfollowedOnly ? .all : .unfollowedOnly
                } label: {
                    let active = followFilter == .unfollowedOnly
                    Text("未追番")
                        .font(.footnote.weight(.semibold))
                        .padding(.horizontal, 13)
                        .frame(height: 34)
                        .foregroundStyle(active ? IOSPalette.primaryCTAForeground(for: scheme) : .primary)
                        .modifier(
                            SearchChipSurfaceModifier(
                                highlighted: active,
                                reduceTransparency: reduceTransparency,
                                scheme: scheme
                            )
                        )
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("search-filter-unfollowed")

                if hasRefinements {
                    Button {
                        resultSort = .relevance
                        followFilter = .all
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(.primary)
                            .frame(width: 34, height: 34)
                            .iosDetailGlassSurface(
                                in: Circle(),
                                reduceTransparency: reduceTransparency,
                                scheme: scheme
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("重置筛排")
                    .accessibilityIdentifier("search-refinement-reset")
                }
            }
            .padding(.horizontal, IOSMetrics.horizontalPadding)
            .padding(.vertical, 2)
        }
        .scrollClipDisabled()
        .padding(.horizontal, -IOSMetrics.horizontalPadding)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("search-refinement-strip")
    }

    private var filteredEmptyCard: some View {
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        return VStack(spacing: 12) {
            Image(systemName: "line.3.horizontal.decrease.circle")
                .font(.title2)
                .foregroundStyle(.secondary)
            Text("当前过滤条件下暂无匹配")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
            Text("尝试取消「\(followFilter.title)」以查看全部搜索结果。")
                .font(.caption)
                .foregroundStyle(.secondary)
            Button("显示全部结果") {
                resultSort = .relevance
                followFilter = .all
            }
            .font(.footnote.weight(.semibold))
            .foregroundStyle(IOSPalette.primaryCTAForeground(for: scheme))
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(IOSPalette.primaryCTABackground(for: scheme), in: Capsule())
            .buttonStyle(.plain)
            .accessibilityIdentifier("search-filtered-empty-reset")
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 28)
        .padding(.horizontal, 16)
        .iosDetailGlassSurface(in: shape, reduceTransparency: reduceTransparency, scheme: scheme)
    }

    // MARK: - Actions

    private func triggerSearch(_ query: String) {
        model.searchQuery = query
        model.commitSearchTypingSession()
        submittedSearchID += 1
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
              model.searchScope == scope else { return }
        if scope.includesSubjects {
            attemptedSearchQuery = query
        }
        if scope.includesEntities {
            attemptedEntityKey = AppModel.entitySearchKey(scope: scope, query: query)
        }
    }

    private func toggleResultLayout() {
        let next: IOSSearchResultLayout = isGridMode ? .list : .grid
        storedResultLayout = next.rawValue
    }

    private func toggleAISearch() {
        let next = !model.ai.aiSearchEnabled
        model.ai.aiSearchEnabled = next
        if !next {
            model.resetAISearchState()
        } else if !model.usesFixtures && !model.ai.isActiveProviderReady {
            showAISettingsSheet = true
        }
    }
}

private struct SearchChipSurfaceModifier: ViewModifier {
    let highlighted: Bool
    let reduceTransparency: Bool
    let scheme: ColorScheme

    func body(content: Content) -> some View {
        if highlighted {
            content.background(IOSPalette.primaryCTABackground(for: scheme), in: Capsule())
        } else {
            content.iosDetailGlassSurface(
                in: Capsule(),
                reduceTransparency: reduceTransparency,
                scheme: scheme
            )
        }
    }
}

// MARK: - iOS Entity Search Cards

private struct IOSSearchEntityAvatar: View {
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
                shape.fill(accent.opacity(scheme == .dark ? 0.24 : 0.12))
                if !urls.isEmpty {
                    DokiStudioLogoView(
                        remoteURLs: urls,
                        pixelLimit: 240,
                        maxLogoSize: CGSize(width: size * 0.78, height: size * 0.62),
                        maxUpscale: 1.5
                    ) {
                        Text(String(entity.displayName.prefix(2)))
                            .font(.system(size: size * 0.30, weight: .bold))
                            .foregroundStyle(accent)
                            .lineLimit(1)
                    }
                    .padding(5)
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
                shape.strokeBorder(accent.opacity(scheme == .dark ? 0.34 : 0.20), lineWidth: 0.5)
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
                Circle().strokeBorder(IOSPalette.hairline(for: scheme), lineWidth: 0.5)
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

private struct IOSSearchEntitySpotlightCard: View {
    let entity: SearchEntityResult
    let studioLogoURLs: [URL]
    let route: AppRoute
    let reduceTransparency: Bool
    var aiReason: String? = nil
    let onNavigate: () -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        let accent = Color(dokiHex: entity.accentHex)
        let secondaryLine: String = {
            if let aiReason, !aiReason.isEmpty {
                return aiReason
            }
            return entity.subtitle
        }()
        NavigationLink(value: route) {
            HStack(spacing: 10) {
                IOSSearchEntityAvatar(entity: entity, studioLogoURLs: studioLogoURLs, size: 44)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 5) {
                        Text(entity.displayName)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Text(entity.kindBadge)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(accent)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(accent.opacity(scheme == .dark ? 0.24 : 0.12), in: Capsule())
                    }

                    Text(secondaryLine)
                        .font(.caption2)
                        .foregroundStyle(aiReason != nil ? IOSPalette.accent : .secondary)
                        .lineLimit(1)
                }
                .frame(minWidth: 104, maxWidth: 168, alignment: .leading)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(minHeight: aiReason != nil ? 76 : nil)
            .iosDetailGlassSurface(
                in: shape,
                reduceTransparency: reduceTransparency,
                scheme: scheme
            )
            .contentShape(shape)
        }
        .buttonStyle(IOSPressScaleButtonStyle())
        .simultaneousGesture(TapGesture().onEnded { onNavigate() })
        .accessibilityIdentifier("search-entity-\(entity.id)")
    }
}

private struct IOSAISearchSubjectCard: View {
    let subject: Subject
    let model: AppModel
    let reason: String?
    var zoomNamespace: Namespace.ID
    var zoomCoordinator: IOSZoomCoordinator
    let reduceTransparency: Bool
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let sourceID = "searchai-\(subject.id)"
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        let metaText: String = {
            var parts: [String] = []
            if let rating = subject.rating, rating > 0 {
                parts.append(String(format: "★ %.1f", rating))
            }
            if subject.year > 0 {
                parts.append(String(subject.year))
            }
            if let reason, !reason.isEmpty {
                parts.append(reason)
            }
            return parts.isEmpty ? "AI 推荐条目" : parts.joined(separator: " · ")
        }()

        NavigationLink(value: AppRoute.subject(subject.id)) {
            HStack(spacing: 10) {
                DokiArtworkView(
                    assetName: subject.posterAsset,
                    title: subject.title,
                    accentHex: subject.accentHex,
                    remoteURL: subject.preferredCardPosterURL,
                    retainWhileLoading: true,
                    pixelLimit: 320
                )
                .frame(width: 42, height: 60)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(IOSPalette.hairline(for: scheme), lineWidth: 0.5)
                }
                .modifier(OptionalZoomSourceModifier(sourceID: sourceID, namespace: zoomNamespace))

                VStack(alignment: .leading, spacing: 4) {
                    Text(subject.title)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)

                    Text(metaText)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(IOSPalette.accent)
                        .lineLimit(1)
                }
                .frame(width: 144, alignment: .leading)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(minHeight: 76)
            .iosDetailGlassSurface(
                in: shape,
                reduceTransparency: reduceTransparency,
                scheme: scheme
            )
            .contentShape(shape)
        }
        .buttonStyle(IOSPressScaleButtonStyle())
        .simultaneousGesture(
            TapGesture().onEnded {
                model.commitSearchTypingSession()
                zoomCoordinator.register(sourceID: sourceID, for: subject.id)
            }
        )
        .accessibilityIdentifier("search-ai-subject-\(subject.id)")
    }
}

private struct IOSSearchEntityRowCard: View {
    let entity: SearchEntityResult
    let studioLogoURLs: [URL]
    let route: AppRoute
    let reduceTransparency: Bool
    let onNavigate: () -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        let accent = Color(dokiHex: entity.accentHex)
        NavigationLink(value: route) {
            HStack(spacing: 12) {
                IOSSearchEntityAvatar(entity: entity, studioLogoURLs: studioLogoURLs, size: 56)

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(entity.displayName)
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)

                        Text(entity.kindBadge)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(accent)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(accent.opacity(scheme == .dark ? 0.24 : 0.12), in: Capsule())

                        Spacer(minLength: 4)

                        if entity.collects > 0 {
                            Label("\(entity.collects)", systemImage: "heart")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }

                    if entity.hasDistinctOriginalName, let original = entity.originalName {
                        Text(original)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    Text(entity.subtitle)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)

                    if !entity.summary.isEmpty && !entity.subtitle.contains(entity.summary) {
                        Text(entity.summary)
                            .font(.caption2)
                            .foregroundStyle(.secondary.opacity(0.9))
                            .lineLimit(2)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(12)
            .iosDetailGlassSurface(
                in: shape,
                reduceTransparency: reduceTransparency,
                scheme: scheme
            )
            .contentShape(shape)
        }
        .buttonStyle(IOSPressScaleButtonStyle())
        .simultaneousGesture(TapGesture().onEnded { onNavigate() })
        .accessibilityIdentifier("search-entity-\(entity.id)")
    }
}

private struct IOSSearchEntityGridCard: View {
    let entity: SearchEntityResult
    let studioLogoURLs: [URL]
    let route: AppRoute
    let reduceTransparency: Bool
    let onNavigate: () -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        let accent = Color(dokiHex: entity.accentHex)
        NavigationLink(value: route) {
            VStack(spacing: 8) {
                IOSSearchEntityAvatar(entity: entity, studioLogoURLs: studioLogoURLs, size: 68)

                VStack(spacing: 3) {
                    Text(entity.displayName)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    Text(entity.subtitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)

                    Text(entity.kindBadge)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(accent)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(accent.opacity(scheme == .dark ? 0.24 : 0.12), in: Capsule())
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity)
            .iosDetailGlassSurface(
                in: shape,
                reduceTransparency: reduceTransparency,
                scheme: scheme
            )
            .contentShape(shape)
        }
        .buttonStyle(IOSPressScaleButtonStyle())
        .simultaneousGesture(TapGesture().onEnded { onNavigate() })
        .accessibilityIdentifier("search-entity-\(entity.id)")
    }
}

private struct SearchEmptySecondaryPillModifier: ViewModifier {
    let useGlass: Bool
    let reduceTransparency: Bool
    let scheme: ColorScheme

    func body(content: Content) -> some View {
        if useGlass {
            content.iosDetailGlassSurface(
                in: Capsule(),
                reduceTransparency: reduceTransparency,
                scheme: scheme
            )
        } else {
            content
        }
    }
}
#endif
