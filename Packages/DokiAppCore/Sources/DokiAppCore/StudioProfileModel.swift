import Foundation
import Observation
import DokiCore

public enum StudioProfileTarget: Hashable, Sendable {
    case curated(String)
    case person(id: Int, fallbackName: String)
}

public enum StudioPilgrimageFilter: String, CaseIterable, Identifiable, Hashable, Sendable {
    case all
    case watchedOnly
    case unwatchedOnly

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .all: "全部"
        case .watchedOnly: "我看过的"
        case .unwatchedOnly: "待补清单"
        }
    }
}

public struct StudioTimelineEntry: Identifiable, Hashable, Sendable {
    public let subject: Subject
    public let year: Int
    public let yearLabel: String
    public let showYearLabel: Bool
    public let metadataSummary: String?
    public let roleSummary: String?

    public var id: String { subject.id }

    public init(
        subject: Subject,
        year: Int,
        yearLabel: String,
        showYearLabel: Bool,
        metadataSummary: String?,
        roleSummary: String?
    ) {
        self.subject = subject
        self.year = year
        self.yearLabel = yearLabel
        self.showYearLabel = showYearLabel
        self.metadataSummary = metadataSummary
        self.roleSummary = roleSummary
    }
}

public struct StudioTimelineYearGroup: Identifiable, Hashable, Sendable {
    public let year: Int
    public let yearLabel: String
    public let entries: [StudioTimelineEntry]

    public var id: Int { year }

    public init(year: Int, yearLabel: String, entries: [StudioTimelineEntry]) {
        self.year = year
        self.yearLabel = yearLabel
        self.entries = entries
    }
}

/// Unified studio / producer profile & catalog browser backing Mac, iPhone, and Apple TV.
/// Supports both the 20 curated flagship studios (Bangumi tag search + live `/v0/persons/{id}`
/// profile) and any arbitrary Bangumi company/producer clicked from an anime detail page.
@MainActor
@Observable
public final class StudioProfileBrowseModel {
    public let target: StudioProfileTarget
    public let curatedStudio: DiscoveryStudio?
    public let personID: Int?
    public let fallbackName: String?

    public private(set) var personDetail: CatalogPersonDetail? {
        didSet {
            cachedFacts = nil
            presentationRevision &+= 1
        }
    }
    public private(set) var isProfileLoading = false
    public private(set) var rawSubjects: [Subject] = [] {
        didSet { presentationRevision &+= 1 }
    }
    public private(set) var roleBySubjectID: [String: StudioWorkRoleFilter] = [:] {
        didSet { presentationRevision &+= 1 }
    }
    public private(set) var staffLabelBySubjectID: [String: String] = [:]
    public private(set) var isLoading = false
    public private(set) var isAutoDraining = false
    public private(set) var hasMore = true
    public private(set) var hasCompletedInitialLoad = false
    public private(set) var error: String?
    public private(set) var totalAvailable: Int?

    /// Authoritative studio catalog total when unfiltered.
    /// Never falls back to a partial loaded slice while more pages remain,
    /// avoiding misleading counts like "40 部" for a 124-work studio.
    public var authoritativeTotalCount: Int? {
        if !hasMore {
            return roleFilteredSubjects.count
        }
        if let totalAvailable, totalAvailable > 0 {
            return max(totalAvailable, roleFilteredSubjects.count)
        }
        return nil
    }

    /// Section count badge text for the works grid header.
    /// Returns `nil` when unfiltered and the true total is still unknown.
    public var catalogCountLabel: String? {
        if isFiltered {
            return "筛选出 \(displayedSubjects.count) 部"
        }
        guard let total = authoritativeTotalCount, total > 0 else { return nil }
        return "共 \(total) 部"
    }

    public var sortMode: StudioBrowseSort = .score
    public var roleFilter: StudioWorkRoleFilter = .all
    public var selectedTag: String? = nil
    public var pilgrimageFilter: StudioPilgrimageFilter = .all

    /// Convenience binding synchronized with `pilgrimageFilter == .unwatchedOnly`
    /// so existing "隐藏已追" toolbar toggles work seamlessly.
    public var hideFollowed: Bool {
        get { pilgrimageFilter == .unwatchedOnly }
        set {
            pilgrimageFilter = newValue ? .unwatchedOnly : .all
        }
    }

    public var usesCuratedSearch: Bool {
        curatedStudio != nil
    }

    public var supportsRoleFilter: Bool {
        guard !usesCuratedSearch else { return false }
        let roles = Set(roleBySubjectID.values)
        return roles.contains(.animationProduction) && roles.contains(.producedOrOther)
    }

    /// Ordered logo candidates: TMDB override first, then curated/Bangumi
    /// fallback from `facts`. If the override fails to load, `DokiStudioLogoView`
    /// tries the fallback before switching to typography.
    public var logoURLs: [URL] {
        var urls: [URL] = []
        if let personID = facts.personID,
           let override = app.studioLogoOverrides[personID] ?? app.cachedStudioLogoURL(personID: personID) {
            urls.append(override)
        }
        if let fallback = facts.logoURL, !urls.contains(fallback) {
            urls.append(fallback)
        }
        return urls
    }

    /// High-resolution transparent wordmark candidates eligible for cinema Hero
    /// lockups. Excludes user-uploaded Bangumi person JPEGs (which are often
    /// low-res, white-matted, or watermarked) so unknown producers fall back to
    /// crisp editorial typography instead of pixelated cutouts.
    public var heroLogoURLs: [URL] {
        var urls: [URL] = []
        func appendIfEligible(_ url: URL?) {
            guard let url, Self.isHighQualityHeroLogoURL(url), !urls.contains(url) else { return }
            urls.append(url)
        }
        if let personID = facts.personID {
            appendIfEligible(app.studioLogoOverrides[personID] ?? app.cachedStudioLogoURL(personID: personID))
        }
        appendIfEligible(CuratedStudioLogo.url(for: facts.curatedID))
        appendIfEligible(facts.logoURL)
        return urls
    }

    public nonisolated static func isHighQualityHeroLogoURL(_ url: URL) -> Bool {
        let host = (url.host ?? "").lowercased()
        return host == "image.tmdb.org" || host == "upload.wikimedia.org"
    }

    /// Primary logo candidate (kept for existing callers/tests).
    public var logoURL: URL? {
        logoURLs.first
    }

    public var facts: StudioProfileFacts {
        if app.usesFixtures, personDetail == nil {
            return fixtureFacts()
        }
        if let cachedFacts {
            return cachedFacts
        }
        let built = StudioProfileFacts.build(
            detail: personDetail,
            curated: curatedStudio,
            fallbackName: fallbackName,
            imageURL: { raw in
                guard let raw else { return nil }
                return (self.app.bangumiRoutePolicy.imageURL(raw) ?? CatalogSubject.approvedImage(raw))
                    .map { BangumiImageRendition.url($0, width: .hero) }
            }
        )
        cachedFacts = built
        return built
    }

    public var stats: StudioStatsSummary {
        presentation.stats
    }

    public var topGenreTags: [StudioTagStat] {
        presentation.tags
    }

    public var featuredMasterpieces: [Subject] {
        presentation.featured
    }

    /// Up to 5 flagship works powering the cinematic brand-hub showcase stage.
    public var showcaseSubjects: [Subject] {
        let pool = featuredMasterpieces.isEmpty ? roleFilteredSubjects : featuredMasterpieces
        if !pool.isEmpty {
            return Array(pool.prefix(5))
        }
        return Array(rawSubjects.prefix(5))
    }

    public var heroBackdropSubject: Subject? {
        if let withBackdrop = showcaseSubjects.first(where: { $0.backdropURL != nil || $0.backdropAsset != nil }) {
            return withBackdrop
        }
        return showcaseSubjects.first ?? roleFilteredSubjects.first ?? rawSubjects.first
    }

    public var pilgrimage: StudioPilgrimageProgress {
        var completed = Set<String>()
        var watching = Set<String>()
        for subject in roleFilteredSubjects {
            let state = app.resolvedFollowState(for: subject.id)
            let tracked = app.followOverrides[subject.id] != nil || app.accountCollectionIDs.contains(subject.id)
            guard tracked || app.usesFixtures else { continue }
            if state == .completed {
                completed.insert(subject.id)
            } else if state == .watching {
                watching.insert(subject.id)
            }
        }
        let progress = StudioAnalytics.pilgrimageProgress(
            subjects: roleFilteredSubjects,
            completedIDs: completed,
            watchingIDs: watching,
            userRates: app.accountCollectionRates
        )
        if let authoritative = authoritativeTotalCount, authoritative > progress.totalCount {
            return StudioPilgrimageProgress(
                completedCount: progress.completedCount,
                watchingCount: progress.watchingCount,
                totalCount: authoritative,
                averageUserRating: progress.averageUserRating
            )
        }
        return progress
    }

    public var isFiltered: Bool {
        roleFilter != .all || selectedTag != nil || pilgrimageFilter != .all
    }

    public var roleFilteredSubjects: [Subject] {
        presentation.roleFiltered
    }

    public var displayedSubjects: [Subject] {
        let base = presentation.displayed
        guard pilgrimageFilter != .all else { return base }
        return base.filter { subject in
            switch pilgrimageFilter {
            case .all:
                return true
            case .watchedOnly:
                let tracked = app.followOverrides[subject.id] != nil || app.accountCollectionIDs.contains(subject.id) || app.usesFixtures
                guard tracked else { return false }
                let state = app.resolvedFollowState(for: subject.id)
                return state == .completed || state == .watching
            case .unwatchedOnly:
                let tracked = app.followOverrides[subject.id] != nil || app.accountCollectionIDs.contains(subject.id)
                if !tracked { return true }
                let state = app.resolvedFollowState(for: subject.id)
                return state != .completed && state != .watching
            }
        }
    }

    public var decadeGroups: [StudioDecadeGroup] {
        if pilgrimageFilter == .all {
            return presentation.decades
        }
        return StudioAnalytics.decadeGroups(from: displayedSubjects)
    }

    /// Chronological entries sorted strictly newest-year first (with collapsed
    /// repeated year labels) for vertical editorial timelines on iPhone.
    /// Intentionally independent of `sortMode`: the sort picker only applies to
    /// `displayedSubjects` (poster wall / list); views hide it in timeline mode.
    public var timelineEntries: [StudioTimelineEntry] {
        if pilgrimageFilter == .all {
            return presentation.timelineEntries
        }
        return Self.buildTimelineEntries(
            from: displayedSubjects,
            staffLabelBySubjectID: staffLabelBySubjectID
        )
    }

    /// Year-bucketed chronological groups (2026, 2025, 2024...) for Mac's
    /// continuous year-gutter gallery and Apple TV's chronological shelves.
    public var timelineYearGroups: [StudioTimelineYearGroup] {
        if pilgrimageFilter == .all {
            return presentation.timelineYearGroups
        }
        return Self.buildTimelineYearGroups(from: timelineEntries)
    }

    // MARK: - Cached Presentation Snapshot

    /// One sorted/filtered/statistics pass per data or filter change. View
    /// bodies on all three platforms may read these properties many times in a
    /// single evaluation; without this cache each read re-sorted the entire
    /// studio filmography (583 entries for Aniplex) during scroll commits.
    private struct PresentationKey: Equatable {
        let revision: Int
        let role: StudioWorkRoleFilter
        let sort: StudioBrowseSort
        let tag: String?
    }

    private struct Presentation {
        let key: PresentationKey
        let roleFiltered: [Subject]
        let displayed: [Subject]
        let decades: [StudioDecadeGroup]
        let timelineEntries: [StudioTimelineEntry]
        let timelineYearGroups: [StudioTimelineYearGroup]
        let stats: StudioStatsSummary
        let tags: [StudioTagStat]
        let featured: [Subject]
    }

    private var presentation: Presentation {
        // Register Observation access before the cache short-circuit so the
        // consuming view still invalidates when data or filters change.
        _ = rawSubjects.count
        _ = roleBySubjectID.count
        _ = roleFilter
        _ = sortMode
        _ = selectedTag
        _ = pilgrimageFilter
        _ = usesCuratedSearch

        let key = PresentationKey(
            revision: presentationRevision,
            role: roleFilter,
            sort: sortMode,
            tag: selectedTag
        )
        if let cachedSnapshot, cachedSnapshot.key == key {
            return cachedSnapshot
        }
        let built = makePresentation(key: key)
        cachedSnapshot = built
        return built
    }

    private func makePresentation(key: PresentationKey) -> Presentation {
        let roleFiltered: [Subject]
        if supportsRoleFilter, roleFilter != .all {
            roleFiltered = rawSubjects.filter { roleBySubjectID[$0.id] == roleFilter }
        } else {
            roleFiltered = rawSubjects
        }

        var items = roleFiltered
        if let selectedTag, !selectedTag.isEmpty {
            items = items.filter { $0.genres.contains(selectedTag) }
        }

        if usesCuratedSearch {
            if sortMode == .latest {
                items.sort { compareSubjects($0, $1, sort: sortMode) }
            }
        } else if !rawSubjects.isEmpty {
            // Lock the first ordering for this sort mode so async metadata
            // enrichment can update ratings/years in place without shuffling
            // cards under the user's cursor or on back-navigation.
            let sort = sortMode
            if lockedOrderForSort?.sort != sort {
                let sortedIDs = rawSubjects
                    .sorted { compareSubjects($0, $1, sort: sort) }
                    .map(\.id)
                lockedOrderForSort = (sort, sortedIDs)
            }
            if let locked = lockedOrderForSort, locked.sort == sort {
                var rankByID: [String: Int] = [:]
                rankByID.reserveCapacity(locked.ids.count)
                for (index, id) in locked.ids.enumerated() {
                    rankByID[id] = index
                }
                items.sort { lhs, rhs in
                    switch (rankByID[lhs.id], rankByID[rhs.id]) {
                    case let (left?, right?):
                        return left < right
                    case (_?, nil):
                        return true
                    case (nil, _?):
                        return false
                    case (nil, nil):
                        return compareSubjects(lhs, rhs, sort: sort)
                    }
                }
            }
        }

        let facts = facts
        var excluded: [String] = [facts.displayName]
        if let sub = facts.subtitleName { excluded.append(sub) }
        if let tag = curatedStudio?.bangumiTag { excluded.append(tag) }

        let timeline = Self.buildTimelineEntries(
            from: items,
            staffLabelBySubjectID: staffLabelBySubjectID
        )
        let yearGroups = Self.buildTimelineYearGroups(from: timeline)

        return Presentation(
            key: key,
            roleFiltered: roleFiltered,
            displayed: items,
            decades: StudioAnalytics.decadeGroups(from: items),
            timelineEntries: timeline,
            timelineYearGroups: yearGroups,
            stats: StudioAnalytics.statsSummary(from: roleFiltered),
            tags: StudioAnalytics.topGenreTags(from: roleFiltered, excluding: excluded, limit: 8),
            featured: StudioAnalytics.featuredMasterpieces(from: roleFiltered, limit: 5)
        )
    }

    private static func buildTimelineEntries(
        from subjects: [Subject],
        staffLabelBySubjectID: [String: String]
    ) -> [StudioTimelineEntry] {
        let ordered = subjects.sorted { lhs, rhs in
            let lValid = (1950...2100).contains(lhs.year) ? lhs.year : 0
            let rValid = (1950...2100).contains(rhs.year) ? rhs.year : 0
            if lValid != rValid { return lValid > rValid }
            let lScore = lhs.rating ?? 0
            let rScore = rhs.rating ?? 0
            if abs(lScore - rScore) > 0.01 { return lScore > rScore }
            return lhs.title < rhs.title
        }
        var previousYear: Int?
        return ordered.map { subject in
            let year = (1950...2100).contains(subject.year) ? subject.year : 0
            let yearLabel = year > 0 ? String(year) : "待定"
            let showYear = previousYear != year
            previousYear = year

            var metaParts: [String] = []
            if !subject.genres.isEmpty {
                metaParts.append(subject.genres.prefix(3).joined(separator: " / "))
            }
            if subject.totalEpisodes > 0 {
                metaParts.append("\(subject.totalEpisodes) 话")
            }
            let metadataSummary = metaParts.isEmpty ? nil : metaParts.joined(separator: " · ")

            return StudioTimelineEntry(
                subject: subject,
                year: year,
                yearLabel: yearLabel,
                showYearLabel: showYear,
                metadataSummary: metadataSummary,
                roleSummary: staffLabelBySubjectID[subject.id]
            )
        }
    }

    private static func buildTimelineYearGroups(
        from entries: [StudioTimelineEntry]
    ) -> [StudioTimelineYearGroup] {
        var order: [Int] = []
        var grouped: [Int: [StudioTimelineEntry]] = [:]
        for entry in entries {
            if grouped[entry.year] == nil {
                order.append(entry.year)
            }
            grouped[entry.year, default: []].append(entry)
        }
        return order.compactMap { year in
            guard let items = grouped[year], !items.isEmpty else { return nil }
            return StudioTimelineYearGroup(
                year: year,
                yearLabel: year > 0 ? String(year) : "待定",
                entries: items
            )
        }
    }

    private func compareSubjects(_ lhs: Subject, _ rhs: Subject, sort: StudioBrowseSort) -> Bool {
        switch sort {
        case .score:
            let lRole = roleBySubjectID[lhs.id] == .animationProduction ? 0 : 1
            let rRole = roleBySubjectID[rhs.id] == .animationProduction ? 0 : 1
            if lRole != rRole { return lRole < rRole }
            let lScore = lhs.rating ?? 0
            let rScore = rhs.rating ?? 0
            if abs(lScore - rScore) > 0.01 { return lScore > rScore }
            return lhs.year > rhs.year
        case .heat:
            let lPop = lhs.statistics?.ratingCount ?? 0
            let rPop = rhs.statistics?.ratingCount ?? 0
            if lPop != rPop { return lPop > rPop }
            return (lhs.rating ?? 0) > (rhs.rating ?? 0)
        case .latest:
            if lhs.year != rhs.year { return lhs.year > rhs.year }
            return (lhs.rating ?? 0) > (rhs.rating ?? 0)
        }
    }

    @ObservationIgnored private let app: AppModel
    @ObservationIgnored private var offset = 0
    @ObservationIgnored private var seenIDs = Set<String>()
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var presentationRevision = 0
    @ObservationIgnored private var lockedOrderForSort: (sort: StudioBrowseSort, ids: [String])?
    @ObservationIgnored private var cachedSnapshot: Presentation?
    @ObservationIgnored private var cachedFacts: StudioProfileFacts?
    @ObservationIgnored private var enrichTask: Task<Void, Never>?
    @ObservationIgnored private var artworkTask: Task<Void, Never>?
    @ObservationIgnored private var drainTask: Task<Void, Never>?
    @ObservationIgnored private var profileLoaded = false

    public init(app: AppModel, target: StudioProfileTarget) {
        self.app = app
        self.target = target

        switch target {
        case .curated(let id):
            let studio = DiscoveryCuration.studio(id: id)
            self.curatedStudio = studio
            self.personID = studio.flatMap { $0.bangumiPersonID > 0 ? $0.bangumiPersonID : nil }
            self.fallbackName = studio?.name
            let initialIDs = app.curatedStudioItems[id] ?? []
            self.rawSubjects = initialIDs.compactMap { app.subject(id: $0) ?? app.catalogSubjects[$0] }
        case .person(let id, let fallbackName):
            let matched = DiscoveryCuration.studio(personID: id)
                ?? DiscoveryCuration.studio(matchingName: fallbackName)
            self.curatedStudio = matched
            self.personID = id > 0 ? id : matched?.bangumiPersonID
            self.fallbackName = fallbackName
            if let matched {
                let initialIDs = app.curatedStudioItems[matched.id] ?? []
                self.rawSubjects = initialIDs.compactMap { app.subject(id: $0) ?? app.catalogSubjects[$0] }
            }
        }

        var unique: [Subject] = []
        var uniqueIDs = Set<String>()
        for subject in rawSubjects where uniqueIDs.insert(subject.id).inserted {
            unique.append(subject)
        }
        self.rawSubjects = unique
        self.seenIDs = uniqueIDs
    }

    deinit {
        enrichTask?.cancel()
        artworkTask?.cancel()
        drainTask?.cancel()
    }

    private func requestStudioLogoResolution() {
        let facts = self.facts
        app.resolveStudioLogo(
            personID: facts.personID,
            name: facts.displayName,
            english: facts.subtitleName,
            curatedID: facts.curatedID
        )
    }

    public func loadInitial() async {
        async let works: Void = loadMore()
        await loadProfileIfNeeded()
        if !Task.isCancelled {
            // Start TMDB resolution as soon as profile facts settle instead of
            // waiting for a large filmography (e.g. Aniplex's 583 works).
            requestStudioLogoResolution()
        }
        _ = await works
        guard !Task.isCancelled else { return }
        if !rawSubjects.isEmpty || !hasMore {
            hasCompletedInitialLoad = true
        }
        prefetchFeaturedBackdrops()
        startBackgroundCatalogDrainIfNeeded()
    }

    /// Idempotent entry point for view `.task` hooks. Returning to a subpage
    /// must not clear already-loaded works, filters, sorting, or scroll layout.
    public func loadInitialIfNeeded() async {
        if hasCompletedInitialLoad && profileLoaded && (!rawSubjects.isEmpty || !hasMore) {
            return
        }
        let needsWorks = !hasCompletedInitialLoad && hasMore
        async let works: Void = needsWorks ? loadMore() : ()
        await loadProfileIfNeeded()
        if !Task.isCancelled {
            requestStudioLogoResolution()
        }
        _ = await works
        guard !Task.isCancelled else { return }
        if error == nil && (!needsWorks || !hasMore || offset > 0 || !rawSubjects.isEmpty) {
            hasCompletedInitialLoad = true
        }
        prefetchFeaturedBackdrops()
        if needsWorks && !isAutoDraining {
            startBackgroundCatalogDrainIfNeeded()
        }
    }

    public func updateSortMode(_ next: StudioBrowseSort) async {
        guard sortMode != next else { return }
        lockedOrderForSort = nil
        let previousDiscoverySort = sortMode.discoverySort
        sortMode = next
        if usesCuratedSearch, previousDiscoverySort != next.discoverySort {
            await reloadWorks()
        }
    }

    public func toggleTag(_ tag: String) {
        if selectedTag == tag {
            selectedTag = nil
        } else {
            selectedTag = tag
        }
    }

    public func reloadWorks() async {
        lockedOrderForSort = nil
        generation += 1
        offset = 0
        totalAvailable = nil
        error = nil
        hasMore = true
        rawSubjects = []
        seenIDs = []
        enrichTask?.cancel()
        drainTask?.cancel()
        isAutoDraining = false
        await loadMore(force: true)
        prefetchFeaturedBackdrops()
        startBackgroundCatalogDrainIfNeeded()
    }

    public func nearing(_ subjectID: String, columns: Int = 5) {
        guard hasMore, !isLoading, !isAutoDraining, error == nil else { return }
        let displayed = displayedSubjects
        let visibleCount = GridRowAlignment.visibleCount(
            totalCount: displayed.count,
            columns: columns,
            hasMore: hasMore
        )
        guard let idx = displayed.firstIndex(where: { $0.id == subjectID }),
              idx >= max(0, visibleCount - max(columns * 2, 6)) else { return }
        Task { await loadMore() }
    }

    public func loadProfileIfNeeded(force: Bool = false) async {
        guard force || !profileLoaded else { return }
        if app.usesFixtures {
            profileLoaded = true
            return
        }
        guard let personID, personID > 0 else {
            profileLoaded = true
            return
        }
        isProfileLoading = true
        defer { isProfileLoading = false }
        do {
            let detail = try await app.catalogClient.personDetail(personID, character: false, force: force)
            try Task.checkCancellation()
            self.personDetail = detail
            self.profileLoaded = true
        } catch is CancellationError {
        } catch {
            // Keep graceful fallback to curated studio info or fallbackName.
        }
    }

    public func loadMore(force: Bool = false) async {
        guard !isLoading, !isAutoDraining, hasMore else { return }
        if app.usesFixtures {
            loadFixtures()
            return
        }

        let shouldForce = force || error != nil
        if shouldForce, personDetail == nil {
            Task { [weak self] in
                await self?.loadProfileIfNeeded(force: true)
            }
        }
        let token = generation
        isLoading = true
        error = nil
        defer {
            if token == generation { isLoading = false }
        }

        if let studio = curatedStudio {
            do {
                let query = studio.query(sort: sortMode.discoverySort, at: .now)
                let page = try await app.catalogClient.discoverySearch(query, offset: offset, limit: 50, force: shouldForce)
                try Task.checkCancellation()
                guard token == generation else { return }
                offset += page.data.count
                let total = min(1000, max(0, page.total))
                totalAvailable = total
                hasMore = !page.data.isEmpty && offset < total

                let valid = page.data.filter { $0.type == 2 && $0.nsfw != true && $0.id > 0 }
                for entry in valid {
                    app.mergeCatalog(entry)
                }
                let appended = valid.compactMap { entry -> Subject? in
                    let id = "bgm-\(entry.id)"
                    guard seenIDs.insert(id).inserted else { return nil }
                    return app.catalogSubjects[id]
                }
                rawSubjects.append(contentsOf: appended)
                prefetchFeaturedBackdrops()
            } catch is CancellationError {
            } catch {
                guard token == generation else { return }
                self.error = "暂时无法继续加载，请重试。"
            }
        } else if let personID, personID > 0 {
            do {
                let rawWorks = try await app.catalogClient.personWorks(personID, character: false, force: shouldForce)
                try Task.checkCancellation()
                guard token == generation else { return }

                let animeWorks = rawWorks.filter { $0.type == 2 && $0.id > 0 }
                var orderedIDs: [Int] = []
                var roleMap: [Int: StudioWorkRoleFilter] = [:]
                var staffMap: [Int: [String]] = [:]
                var workByID: [Int: CatalogPersonWork] = [:]

                for work in animeWorks {
                    let staff = (work.staff ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    let isAnimation = staff.contains("动画制作") || staff.contains("動畫製作")
                    if workByID[work.id] == nil {
                        orderedIDs.append(work.id)
                        workByID[work.id] = work
                        roleMap[work.id] = isAnimation ? .animationProduction : .producedOrOther
                    } else if isAnimation {
                        roleMap[work.id] = .animationProduction
                    }
                    if !staff.isEmpty, !(staffMap[work.id]?.contains(staff) ?? false) {
                        staffMap[work.id, default: []].append(staff)
                    }
                }

                // Prefer animation production works first so primary creations lead the gallery.
                orderedIDs.sort { lhs, rhs in
                    let lPrimary = roleMap[lhs] == .animationProduction ? 0 : 1
                    let rPrimary = roleMap[rhs] == .animationProduction ? 0 : 1
                    return lPrimary < rPrimary
                }

                var subjects: [Subject] = []
                var nextRoleBySubject: [String: StudioWorkRoleFilter] = [:]
                var nextStaffBySubject: [String: String] = [:]

                for bgmID in orderedIDs {
                    let sid = "bgm-\(bgmID)"
                    guard seenIDs.insert(sid).inserted else { continue }
                    if let cached = app.subject(id: sid) ?? app.catalogSubjects[sid] {
                        subjects.append(cached)
                    } else if let work = workByID[bgmID] {
                        var subject = work.catalogSubject.subject(imageURL: { self.app.bangumiRoutePolicy.imageURL($0) })
                        subject.followState = app.resolvedFollowState(for: subject.id)
                        app.catalogSubjects[subject.id] = subject
                        subjects.append(subject)
                    }
                    nextRoleBySubject[sid] = roleMap[bgmID] ?? .producedOrOther
                    if let roles = staffMap[bgmID], !roles.isEmpty {
                        nextStaffBySubject[sid] = roles.prefix(2).joined(separator: " · ")
                    }
                }

                roleBySubjectID = nextRoleBySubject
                staffLabelBySubjectID = nextStaffBySubject
                rawSubjects = subjects
                totalAvailable = subjects.count
                hasMore = false

                startBackgroundMetadataEnrichment(for: subjects, token: token)
            } catch is CancellationError {
            } catch {
                guard token == generation else { return }
                self.error = "暂时无法读取该出品方的作品列表，请重试。"
            }
        } else {
            hasMore = false
        }
    }

    /// Bangumi `/v0/search/subjects` caps each response at ~20 entries even when
    /// `limit` is larger. After page 1 paints immediately with the authoritative
    /// `total`, eagerly fetch remaining pages in small concurrent batches (up to
    /// 200 items) so iPhone/Mac/TV show the complete studio filmography quickly
    /// without forcing 5–6 manual scroll stalls.
    private func startBackgroundCatalogDrainIfNeeded() {
        drainTask?.cancel()
        guard !app.usesFixtures,
              let studio = curatedStudio,
              hasMore,
              let total = totalAvailable,
              offset > 0 else { return }

        let targetCap = min(total, 200)
        guard offset < targetCap else { return }

        let pageStride = max(20, offset)
        let pendingOffsets = Array(stride(from: offset, to: targetCap, by: pageStride))
        guard !pendingOffsets.isEmpty else { return }

        let token = generation
        let query = studio.query(sort: sortMode.discoverySort, at: .now)
        let client = app.catalogClient

        isAutoDraining = true
        drainTask = Task(priority: .userInitiated) { @MainActor [weak self] in
            defer {
                if let self, token == self.generation {
                    self.isAutoDraining = false
                }
            }
            let batchWidth = 3
            for start in stride(from: 0, to: pendingOffsets.count, by: batchWidth) {
                if Task.isCancelled { return }
                guard let self, token == self.generation else { return }
                let batch = Array(pendingOffsets[start..<min(start + batchWidth, pendingOffsets.count)])
                let pages = await withTaskGroup(of: (Int, CatalogPage?).self) { group in
                    for pageOffset in batch {
                        group.addTask {
                            let page = try? await client.discoverySearch(query, offset: pageOffset, limit: pageStride)
                            return (pageOffset, page)
                        }
                    }
                    var collected: [(Int, CatalogPage?)] = []
                    for await pair in group { collected.append(pair) }
                    return collected.sorted { $0.0 < $1.0 }
                }
                if Task.isCancelled { return }
                guard token == self.generation else { return }

                var reachedEnd = false
                var appendedSubjects: [Subject] = []
                for (pageOffset, page) in pages {
                    guard let page else { continue }
                    let valid = page.data.filter { $0.type == 2 && $0.nsfw != true && $0.id > 0 }
                    if !valid.isEmpty {
                        self.app.mergeCatalog(valid)
                        for entry in valid {
                            let id = "bgm-\(entry.id)"
                            if self.seenIDs.insert(id).inserted,
                               let subject = self.app.catalogSubjects[id] {
                                appendedSubjects.append(subject)
                            }
                        }
                    }
                    self.offset = max(self.offset, pageOffset + page.data.count)
                    if page.data.isEmpty || self.offset >= min(1000, max(0, page.total)) {
                        reachedEnd = true
                    }
                }
                if !appendedSubjects.isEmpty {
                    self.rawSubjects.append(contentsOf: appendedSubjects)
                }
                if reachedEnd || self.offset >= total {
                    self.hasMore = false
                    break
                }
            }
            if let self, token == self.generation {
                self.prefetchFeaturedBackdrops()
            }
        }
    }

    private func startBackgroundMetadataEnrichment(for subjects: [Subject], token: Int) {
        enrichTask?.cancel()
        let candidates = subjects.filter { ($0.rating ?? 0) <= 0 || $0.year <= 0 }.prefix(36)
        let ids = candidates.map(\.bgmSubjectId).filter { $0 > 0 }
        guard !ids.isEmpty else { return }

        let client = app.catalogClient
        enrichTask = Task(priority: .utility) { @MainActor [weak self] in
            guard let self else { return }
            let batchSize = 6
            for start in stride(from: 0, to: ids.count, by: batchSize) {
                if Task.isCancelled || token != self.generation { return }
                let slice = Array(ids[start..<min(start + batchSize, ids.count)])
                let fetched = await withTaskGroup(of: CatalogSubject?.self) { group in
                    for bgmID in slice {
                        group.addTask {
                            try? await client.subject(bgmID)
                        }
                    }
                    var list: [CatalogSubject] = []
                    for await item in group {
                        if let item, item.type == 2, item.nsfw != true {
                            list.append(item)
                        }
                    }
                    return list
                }
                if Task.isCancelled || token != self.generation { return }
                if !fetched.isEmpty {
                    self.app.mergeCatalog(fetched)
                    var updated = self.rawSubjects
                    var changed = false
                    for idx in updated.indices {
                        let sid = updated[idx].id
                        if let enriched = self.app.catalogSubjects[sid], enriched != updated[idx] {
                            updated[idx] = enriched
                            changed = true
                        }
                    }
                    if changed {
                        self.rawSubjects = updated
                    }
                }
            }
            self.prefetchFeaturedBackdrops()
        }
    }

    private func prefetchFeaturedBackdrops() {
        guard !app.usesFixtures else { return }
        let targets = Array(showcaseSubjects.prefix(5).map(\.id))
        guard !targets.isEmpty else { return }
        artworkTask?.cancel()
        artworkTask = Task(priority: .utility) { @MainActor [weak self] in
            guard let self else { return }
            var updated = self.rawSubjects
            var changed = false
            for sid in targets {
                if Task.isCancelled { break }
                await self.app.prepareWideArtwork(sid)
                guard !Task.isCancelled else { break }
                if self.app.catalogSubjects[sid]?.backdropURL == nil {
                    await self.app.loadArtwork(sid, preheatLogo: false)
                    guard !Task.isCancelled else { break }
                }
                if let refreshed = self.app.catalogSubjects[sid],
                   let idx = updated.firstIndex(where: { $0.id == sid }),
                   updated[idx].backdropURL != refreshed.backdropURL {
                    updated[idx] = refreshed
                    changed = true
                }
            }
            // Publish once: per-image assignment re-evaluated the whole page
            // and re-sorted the 583-item filmography four times during load.
            if changed {
                self.rawSubjects = updated
            }
        }
    }

    private func loadFixtures() {
        profileLoaded = true
        hasCompletedInitialLoad = true
        let pool = app.library.subjects.isEmpty ? app.library.seasonPicks : app.library.subjects
        guard !pool.isEmpty else { hasMore = false; return }
        var combined: [Subject] = rawSubjects
        var seen = Set(combined.map(\.id))
        for item in pool where seen.insert(item.id).inserted {
            combined.append(item)
        }
        // Ensure at least 9 items in fixture mode so featured masterpieces and decade groups render cleanly.
        if combined.count < 9, let seed = combined.first {
            let syntheticYears = [2024, 2022, 2018, 2016, 2011, 2009, 2008, 2006]
            let syntheticRatings = [9.2, 8.7, 8.6, 8.5, 8.4, 8.3, 8.1, 7.8]
            let syntheticGenres = [
                ["治愈", "校园", "恋爱"],
                ["校园", "科幻", "青春"],
                ["音乐", "校园", "百合"],
                ["搞笑", "日常", "校园"],
                ["音乐", "青春", "校园"],
                ["日常", "音乐", "治愈"],
                ["治愈", "日常"],
                ["冒险", "奇幻"]
            ]
            for idx in 0..<max(0, 9 - combined.count) {
                let id = "demo-studio-work-\(idx + 1)"
                if seen.insert(id).inserted {
                    let s = Subject(
                        id: id,
                        bgmSubjectId: 99000 + idx,
                        title: "\(curatedStudio?.name ?? fallbackName ?? "厂牌")代表作 \(idx + 1)",
                        originalTitle: seed.originalTitle,
                        tagline: seed.tagline,
                        synopsis: seed.synopsis,
                        year: syntheticYears[idx % syntheticYears.count],
                        season: "TV",
                        genres: syntheticGenres[idx % syntheticGenres.count],
                        posterAsset: String(format: "poster-%02d", (idx % 6) + 1),
                        backdropAsset: seed.backdropAsset,
                        accentHex: curatedStudio?.accentHex ?? seed.accentHex,
                        rating: syntheticRatings[idx % syntheticRatings.count],
                        totalEpisodes: 12,
                        weekday: 0,
                        broadcastTime: "",
                        followState: idx < 3 ? .completed : (idx == 3 ? .watching : .planned),
                        updateState: .available,
                        isSeasonPick: false
                    )
                    combined.append(s)
                    if app.catalogSubjects[s.id] == nil {
                        app.catalogSubjects[s.id] = s
                    }
                }
            }
        }

        if sortMode == .score {
            combined.sort { ($0.rating ?? 0) > ($1.rating ?? 0) }
        } else if sortMode == .latest {
            combined.sort { ($0.year, $0.id) > ($1.year, $1.id) }
        }
        rawSubjects = combined
        seenIDs = Set(combined.map(\.id))
        totalAvailable = combined.count
        hasMore = false
    }

    private func fixtureFacts() -> StudioProfileFacts {
        let name = curatedStudio?.name ?? fallbackName ?? "京都动画"
        let english = curatedStudio?.englishName ?? "Kyoto Animation"
        let tagline = curatedStudio?.tagline ?? "细腻光影与青春物语"
        let accent = curatedStudio?.accentHex ?? "3B82F6"
        let summary = """
        以动画的企划、制作及高质量作画著称的日本动画工作室。作品擅长细腻刻画人物神态、日常光影与青春群像，坚持社内独立制作流程与严格品质把控，在国内外动画观众间拥有极高口碑。

        自成立以来，持续推出兼具艺术表达与情感共鸣的电视动画与剧场版代表作，成为一代观众心中不可替代的动画厂牌。
        """
        return StudioProfileFacts(
            personID: personID ?? 2481,
            curatedID: curatedStudio?.id,
            displayName: name,
            subtitleName: english,
            tagline: tagline,
            accentHex: accent,
            logoURL: nil,
            cleanedSummary: summary,
            shortSummary: BangumiBBCodeCleaner.excerpt(from: summary, maxLength: 165),
            founded: "1985年7月12日",
            headquarters: "京都府宇治市",
            leader: "八田真一郎",
            employeeCount: "172名",
            collectsCount: 3325,
            links: [
                StudioExternalLink(id: "demo-site", title: "官网", systemImage: "globe", url: URL(string: "https://www.kyotoanimation.co.jp")!),
                StudioExternalLink(id: "demo-bgm", title: "Bangumi", systemImage: "safari", url: URL(string: "https://bgm.tv/person/2481")!)
            ]
        )
    }
}
