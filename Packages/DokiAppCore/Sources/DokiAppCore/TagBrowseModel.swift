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
