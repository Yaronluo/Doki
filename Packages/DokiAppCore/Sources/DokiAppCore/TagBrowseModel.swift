import Foundation
import Observation
import DokiCore

/// Shared browse state for the standalone tag topic screen (`AppRoute.tagBrowse`)
/// across macOS, iOS, and tvOS. Keeps its own pagination and filter state so
/// exploring tags from a subject detail page never hijacks or mutates the
/// Catalog tab's filters.
@MainActor
@Observable
public final class TagBrowseModel {
    public enum Sort: String, CaseIterable, Identifiable, Sendable {
        case heat
        case score
        case latest

        public var id: String { rawValue }

        public var title: String {
            switch self {
            case .heat: "热度最高"
            case .score: "评分最高"
            case .latest: "最新播出"
            }
        }

        public var shortTitle: String {
            switch self {
            case .heat: "热度"
            case .score: "评分"
            case .latest: "最新"
            }
        }

        public var bangumiSort: String {
            switch self {
            case .heat: "heat"
            case .score: "rank"
            case .latest: "date"
            }
        }

        public var catalogSort: CatalogLibrarySort {
            switch self {
            case .heat: .heat
            case .score: .score
            case .latest: .heat
            }
        }
    }

    public static let pageSize = 30
    public static let maxSecondaryTags = 3
    public static let maxRelatedTags = 8

    public let primaryTag: String
    public let readIdentity: String
    public private(set) var secondaryTags: [String] = []
    public private(set) var sort: Sort = .heat
    public private(set) var form: CatalogLibraryForm? = nil
    public var hideFollowed: Bool = false

    public private(set) var rawSubjects: [Subject] = []
    public private(set) var isLoading = false
    public private(set) var hasMore = true
    public private(set) var hasLoadedPage = false
    public private(set) var error: String?
    public private(set) var totalMatches: Int?
    public private(set) var relatedTags: [String] = []

    public var activeTags: [String] {
        [primaryTag] + secondaryTags
    }

    public var title: String {
        "# \(primaryTag)"
    }

    public var hasActiveRefinements: Bool {
        !secondaryTags.isEmpty || form != nil || hideFollowed || sort != .heat
    }

    public var displayedSubjects: [Subject] {
        guard hideFollowed else { return rawSubjects }
        return rawSubjects.filter { subject in
            app.followOverrides[subject.id] == nil && !app.accountCollectionIDs.contains(subject.id)
        }
    }

    public var countBadgeText: String? {
        if hideFollowed {
            return displayedSubjects.isEmpty ? nil : "显示 \(displayedSubjects.count) 部"
        }
        if let total = totalMatches, total > 0 {
            return total >= 1000 ? "1,000+ 部" : "共 \(total) 部"
        }
        return displayedSubjects.isEmpty ? nil : "已载入 \(displayedSubjects.count) 部"
    }

    public var subtitle: String {
        var parts: [String] = ["按\(sort.shortTitle)排序"]
        if let form {
            parts.append(form.title)
        }
        if !secondaryTags.isEmpty {
            parts.append("组合 \(secondaryTags.map { "#\($0)" }.joined(separator: " "))")
        }
        if hideFollowed {
            parts.append("已隐藏追番")
        }
        return parts.joined(separator: " · ")
    }

    @ObservationIgnored private let app: AppModel
    @ObservationIgnored private var offset = 0
    @ObservationIgnored private var seenIDs = Set<String>()
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var relaxedScoreMinimumVotes = false
    @ObservationIgnored private var baseRelatedTags: [String] = []

    public init(app: AppModel, tag: String) {
        self.app = app
        self.primaryTag = tag.trimmingCharacters(in: .whitespacesAndNewlines)
        self.readIdentity = app.catalogReadIdentity
    }

    public func makeQuery(at date: Date = .now, includeScoreVoteFloor: Bool = true) -> DiscoveryQuery {
        let ratingCount: [String]? = (sort == .score && includeScoreVoteFloor) ? [">=50"] : nil
        let airDate: [String]? = sort == .latest ? ["<=\(DiscoveryPolicy.day(date))"] : nil
        let metaTags: [String]? = form.map { [$0.metaTag] }
        let filter = DiscoveryQuery.Filter(
            type: [2],
            nsfw: false,
            air_date: airDate,
            rating: nil,
            rating_count: ratingCount,
            tag: activeTags,
            meta_tags: metaTags
        )
        return DiscoveryQuery(sort: sort.bangumiSort, filter: filter)
    }

    public func setSort(_ next: Sort) async {
        guard sort != next else { return }
        sort = next
        await reload()
    }

    public func setForm(_ next: CatalogLibraryForm?) async {
        guard form != next else { return }
        form = next
        await reload()
    }

    public func toggleSecondaryTag(_ tag: String) async {
        let trimmed = tag.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != primaryTag else { return }
        if let index = secondaryTags.firstIndex(of: trimmed) {
            secondaryTags.remove(at: index)
        } else {
            if secondaryTags.count >= Self.maxSecondaryTags {
                secondaryTags.removeFirst()
            }
            secondaryTags.append(trimmed)
        }
        await reload()
    }

    public func clearSecondaryTags() async {
        guard !secondaryTags.isEmpty else { return }
        secondaryTags = []
        await reload()
    }

    public func resetRefinements() async {
        let needsReload = !secondaryTags.isEmpty || form != nil || sort != .heat
        secondaryTags = []
        form = nil
        sort = .heat
        hideFollowed = false
        if needsReload {
            await reload()
        }
    }

    public func openInCatalog() {
        app.openCatalogWithGenre(primaryTag, form: form, sort: sort.catalogSort)
    }

    public func reload() async {
        hasLoadedPage = false
        generation += 1
        offset = 0
        totalMatches = nil
        error = nil
        hasMore = true
        rawSubjects = []
        seenIDs = []
        relaxedScoreMinimumVotes = false
        await loadMore()
    }

    public func loadInitialIfNeeded() async {
        guard !hasLoadedPage, hasMore, !isLoading else { return }
        await loadMore()
    }

    public func nearing(_ subjectID: String, columns: Int = 6) {
        guard hasMore, !isLoading, error == nil else { return }
        let displayed = displayedSubjects
        let visibleCount = GridRowAlignment.visibleCount(
            totalCount: displayed.count,
            columns: columns,
            hasMore: hasMore
        )
        guard let idx = displayed.firstIndex(where: { $0.id == subjectID }),
              idx >= max(0, visibleCount - max(columns * 2, 6)) else { return }
        Task { await loadMore(minNewVisible: hideFollowed ? max(1, columns) : 0) }
    }

    public func loadMore(minNewVisible: Int = 0) async {
        guard !isLoading, hasMore else { return }
        guard !primaryTag.isEmpty else {
            hasMore = false
            return
        }
        if app.usesFixtures {
            loadFixtures()
            return
        }

        let token = generation
        isLoading = true
        error = nil
        defer {
            if token == generation { isLoading = false }
        }

        let startVisible = displayedSubjects.count
        var fetches = 0
        let maxFetches = minNewVisible > 0 ? 3 : 1

        do {
            while fetches < maxFetches, hasMore {
                fetches += 1
                var query = makeQuery(includeScoreVoteFloor: !relaxedScoreMinimumVotes)
                var page = try await app.catalogClient.discoverySearch(query, offset: offset, limit: Self.pageSize)
                try Task.checkCancellation()
                guard token == generation else { return }
                hasLoadedPage = true

                // Niche tags can have fewer than 50 votes per work; relax the vote floor on page 1 if empty.
                if offset == 0, page.data.isEmpty, sort == .score, !relaxedScoreMinimumVotes {
                    relaxedScoreMinimumVotes = true
                    query = makeQuery(includeScoreVoteFloor: false)
                    page = try await app.catalogClient.discoverySearch(query, offset: 0, limit: Self.pageSize)
                    try Task.checkCancellation()
                    guard token == generation else { return }
                }

                offset += page.data.count
                let total = max(0, page.total)
                totalMatches = total
                let cappedTotal = min(1000, total)
                hasMore = !page.data.isEmpty && offset < cappedTotal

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
                refreshRelatedTagsIfNeeded()

                if minNewVisible <= 0 || displayedSubjects.count - startVisible >= minNewVisible {
                    break
                }
            }
        } catch is CancellationError {
        } catch {
            guard token == generation else { return }
            self.error = "暂时无法加载标签作品，请重试。"
        }
    }

    private func loadFixtures() {
        hasLoadedPage = true
        let pool = app.library.subjects.isEmpty ? app.library.seasonPicks : app.library.subjects
        guard !pool.isEmpty else {
            hasMore = false
            return
        }

        let matched = pool.filter { subject in
            activeTags.allSatisfy { tag in subject.genres.contains(tag) }
        }
        // When offline fixtures don't contain the requested tag (e.g. demo tags),
        // fall back to the fixture pool on base queries so tours & previews stay rich.
        var list = (!matched.isEmpty || !secondaryTags.isEmpty) ? matched : pool

        switch sort {
        case .heat:
            list.sort { ($0.statistics?.ratingCount ?? 0, $0.rating ?? 0, $0.id) > ($1.statistics?.ratingCount ?? 0, $1.rating ?? 0, $1.id) }
        case .score:
            list.sort { ($0.rating ?? 0, $0.year, $0.id) > ($1.rating ?? 0, $1.year, $1.id) }
        case .latest:
            list.sort { ($0.year, $0.airDate ?? "", $0.id) > ($1.year, $1.airDate ?? "", $1.id) }
        }

        rawSubjects = list
        seenIDs = Set(list.map(\.id))
        totalMatches = list.count
        hasMore = false
        refreshRelatedTagsIfNeeded()
    }

    /// Extracts high-frequency co-occurring tags from the base primary-tag results.
    /// Keeps the suggestion order steady while the user toggles secondary tags.
    private func refreshRelatedTagsIfNeeded() {
        if secondaryTags.isEmpty && form == nil {
            let extracted = Self.extractRelatedTags(
                from: rawSubjects,
                excluding: [primaryTag],
                limit: Self.maxRelatedTags
            )
            if !extracted.isEmpty {
                baseRelatedTags = extracted
            }
        }
        var combined = secondaryTags
        for tag in baseRelatedTags where !combined.contains(tag) {
            combined.append(tag)
        }
        if combined.isEmpty {
            combined = Self.extractRelatedTags(
                from: rawSubjects,
                excluding: [primaryTag],
                limit: Self.maxRelatedTags
            )
        }
        relatedTags = Array(combined.prefix(Self.maxRelatedTags))
    }

    public static func extractRelatedTags(
        from subjects: [Subject],
        excluding excluded: Set<String>,
        limit: Int = maxRelatedTags
    ) -> [String] {
        guard !subjects.isEmpty, limit > 0 else { return [] }
        var counts: [String: Int] = [:]
        var firstSeen: [String: Int] = [:]
        var cursor = 0
        for subject in subjects {
            var seenInSubject = Set<String>()
            for raw in subject.genres {
                let tag = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !tag.isEmpty, !excluded.contains(tag), seenInSubject.insert(tag).inserted else { continue }
                counts[tag, default: 0] += 1
                if firstSeen[tag] == nil {
                    firstSeen[tag] = cursor
                    cursor += 1
                }
            }
        }
        return counts.keys
            .sorted { lhs, rhs in
                let lc = counts[lhs, default: 0]
                let rc = counts[rhs, default: 0]
                if lc != rc { return lc > rc }
                return (firstSeen[lhs] ?? .max) < (firstSeen[rhs] ?? .max)
            }
            .prefix(limit)
            .map { $0 }
    }
}

/// Structured quick-explore chip shown on the idle Search screen across iOS and macOS.
/// Routes year releases to the Catalog year filter and genre tags to `TagBrowseModel`
/// instead of submitting them as literal title keywords.
public struct SearchQuickExploreItem: Identifiable, Hashable, Sendable {
    public enum Action: Hashable, Sendable {
        case year(Int)
        case tag(String)
    }

    public let title: String
    public let action: Action

    public var id: String {
        switch action {
        case .year(let year): "year-\(year)"
        case .tag(let tag): "tag-\(tag)"
        }
    }

    public var isTag: Bool {
        if case .tag = action { return true }
        return false
    }

    public init(title: String, action: Action) {
        self.title = title
        self.action = action
    }

    public static func defaultItems(
        currentYear: Int = Calendar.current.component(.year, from: .now)
    ) -> [SearchQuickExploreItem] {
        [
            SearchQuickExploreItem(title: "\(currentYear)新番", action: .year(currentYear)),
            SearchQuickExploreItem(title: "奇幻", action: .tag("奇幻")),
            SearchQuickExploreItem(title: "恋爱", action: .tag("恋爱")),
            SearchQuickExploreItem(title: "搞笑", action: .tag("搞笑")),
            SearchQuickExploreItem(title: "日常", action: .tag("日常")),
            SearchQuickExploreItem(title: "科幻", action: .tag("科幻")),
            SearchQuickExploreItem(title: "悬疑", action: .tag("悬疑")),
            SearchQuickExploreItem(title: "治愈", action: .tag("治愈")),
            SearchQuickExploreItem(title: "校园", action: .tag("校园")),
            SearchQuickExploreItem(title: "战斗", action: .tag("战斗"))
        ]
    }
}

/// Lightweight browse shortcut surfaced when a user manually types a year/season
/// release query (e.g. `2026新番`, `2026年10月新番`) or a genre tag (e.g. `奇幻`, `#百合`)
/// into the literal Search bar.
public struct SearchBrowseShortcut: Equatable, Sendable {
    public enum Action: Equatable, Sendable {
        case year(Int, season: CatalogLibrarySeason?)
        case tag(String)
    }

    public let action: Action
    public let title: String
    public let subtitle: String
    public let systemImage: String

    public init(action: Action, title: String, subtitle: String, systemImage: String) {
        self.action = action
        self.title = title
        self.subtitle = subtitle
        self.systemImage = systemImage
    }

    private static let extraKnownTags: [String] = [
        "百合", "后宫", "推理", "催泪", "历史", "赛博朋克",
        "轻改", "漫改", "原创", "剧场版", "泡面番",
        "恋爱喜剧", "青春", "职场", "群像", "穿越",
        "玄幻", "武侠", "萌系", "废土", "生存"
    ]

    public static let knownTags: Set<String> = {
        Set(DiscoveryCuration.genres.map(\.tag) + extraKnownTags)
    }()

    public static func resolve(
        for rawQuery: String,
        currentYear: Int = Calendar.current.component(.year, from: .now)
    ) -> SearchBrowseShortcut? {
        let halfwidth = rawQuery.applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? rawQuery
        let trimmed = halfwidth.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let hasHashPrefix = trimmed.hasPrefix("#")
        let stripped = (hasHashPrefix ? String(trimmed.dropFirst()) : trimmed)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !stripped.isEmpty else { return nil }

        let compact = stripped
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined()

        if let shortcut = resolveYearShortcut(compact: compact, currentYear: currentYear) {
            return shortcut
        }

        if knownTags.contains(compact) {
            return SearchBrowseShortcut(
                action: .tag(compact),
                title: "按 #\(compact) 标签浏览全部作品",
                subtitle: "进入标签专题页，按热度、评分或最新排序探索",
                systemImage: "number"
            )
        }

        if hasHashPrefix, compact.count <= 16 {
            return SearchBrowseShortcut(
                action: .tag(compact),
                title: "按 #\(compact) 标签浏览全部作品",
                subtitle: "进入标签专题页，按热度、评分或最新排序探索",
                systemImage: "number"
            )
        }

        return nil
    }

    private static func resolveYearShortcut(compact: String, currentYear: Int) -> SearchBrowseShortcut? {
        switch compact {
        case "今年新番", "本年新番", "今年动画", "今年番剧", "今年动漫":
            return makeYearShortcut(year: currentYear, season: nil)
        case "去年新番", "去年动画", "去年番剧", "去年动漫":
            return makeYearShortcut(year: currentYear - 1, season: nil)
        default:
            break
        }

        guard compact.count >= 5 else { return nil }
        let prefix4 = String(compact.prefix(4))
        guard prefix4.allSatisfy(\.isASCII), let year = Int(prefix4) else { return nil }
        let minYear = 1960
        let maxYear = min(CatalogLibraryQuery.validYears.upperBound, currentYear + 2)
        guard (minYear...maxYear).contains(year) else { return nil }

        var rest = String(compact.dropFirst(4))
        if rest.hasPrefix("年") {
            rest.removeFirst()
        }
        guard !rest.isEmpty else { return nil }

        let season: CatalogLibrarySeason?
        if rest.hasPrefix("01月") {
            season = .winter
            rest.removeFirst(3)
        } else if rest.hasPrefix("1月") || rest.hasPrefix("一月") || rest.hasPrefix("冬季") {
            season = .winter
            rest.removeFirst(2)
        } else if rest.hasPrefix("冬") {
            season = .winter
            rest.removeFirst(1)
        } else if rest.hasPrefix("04月") {
            season = .spring
            rest.removeFirst(3)
        } else if rest.hasPrefix("4月") || rest.hasPrefix("四月") || rest.hasPrefix("春季") {
            season = .spring
            rest.removeFirst(2)
        } else if rest.hasPrefix("春") {
            season = .spring
            rest.removeFirst(1)
        } else if rest.hasPrefix("07月") {
            season = .summer
            rest.removeFirst(3)
        } else if rest.hasPrefix("7月") || rest.hasPrefix("七月") || rest.hasPrefix("夏季") {
            season = .summer
            rest.removeFirst(2)
        } else if rest.hasPrefix("夏") {
            season = .summer
            rest.removeFirst(1)
        } else if rest.hasPrefix("10月") {
            season = .fall
            rest.removeFirst(3)
        } else if rest.hasPrefix("十月") || rest.hasPrefix("秋季") {
            season = .fall
            rest.removeFirst(2)
        } else if rest.hasPrefix("秋") {
            season = .fall
            rest.removeFirst(1)
        } else {
            season = nil
        }

        let validAnimeSuffixes: Set<String> = ["新番", "番剧", "动画", "动漫", "番"]
        if rest.isEmpty {
            // Require a season token when no anime suffix is present (e.g. "2026年10月" / "2026秋季").
            guard let season else { return nil }
            return makeYearShortcut(year: year, season: season)
        }
        guard validAnimeSuffixes.contains(rest) else { return nil }
        return makeYearShortcut(year: year, season: season)
    }

    private static func makeYearShortcut(year: Int, season: CatalogLibrarySeason?) -> SearchBrowseShortcut {
        if let season {
            return SearchBrowseShortcut(
                action: .year(year, season: season),
                title: "浏览 \(year) 年\(season.title)新番",
                subtitle: "在片库按 \(year) 年\(season.monthLabel)筛选全部作品",
                systemImage: "calendar"
            )
        }
        return SearchBrowseShortcut(
            action: .year(year, season: nil),
            title: "浏览 \(year) 年全部新番",
            subtitle: "在片库按年份与热度筛选，支持继续按季度和题材细分",
            systemImage: "calendar"
        )
    }
}
