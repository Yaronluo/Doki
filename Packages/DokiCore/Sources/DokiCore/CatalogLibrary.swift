import Foundation

/// Browsing the Bangumi **anime directory** without a keyword.
///
/// Two upstream endpoints exist and they do not share the same filters:
///
/// - `POST /v0/search/subjects` sorts by `heat` (收藏人数), `score` (评分) and
///   accepts `filter.tag`, `filter.meta_tags` and an `air_date` range. An empty
///   keyword is accepted and returns the filtered directory, but the response is
///   capped at 1,000 rows — that is a search window, not the whole catalogue.
/// - `GET /v0/subjects` sorts by `date` only and accepts `year`/`month`; it has
///   no tag or form filter, and ignores `platform`.
///
/// So "最新" (date order) can be combined with a year or a quarter, but not with
/// a 题材/形式 condition. The query type refuses that combination instead of
/// silently dropping a filter and presenting a narrower list as the full result.
public enum CatalogLibrarySort: String, CaseIterable, Codable, Sendable {
    /// Bangumi collection count, ordered by the search index.
    case heat
    /// Bangumi user score, ordered by the search index.
    case score
    /// First-air date, newest first. Only `/v0/subjects` provides this order.
    case latest

    public var title: String {
        switch self {
        case .heat: "热度"
        case .score: "评分"
        case .latest: "最新"
        }
    }

    public var detail: String {
        switch self {
        case .heat: "按 Bangumi 收藏人数"
        case .score: "按 Bangumi 评分"
        case .latest: "按首播日期由新到旧"
        }
    }

    /// `nil` for `.latest`: the browse endpoint has no tag/form filters.
    public var searchSortValue: String? {
        switch self {
        case .heat: "heat"
        case .score: "score"
        case .latest: nil
        }
    }
}

/// Calendar quarter of the **first air date**. A season always belongs to one
/// year (winter = Jan–Mar, spring = Apr–Jun, summer = Jul–Sep, fall = Oct–Dec),
/// so a series that keeps airing into January still belongs to the previous
/// year's autumn quarter. Entries without a date never match a date window.
public enum CatalogLibrarySeason: String, CaseIterable, Codable, Sendable {
    case winter
    case spring
    case summer
    case fall

    public var title: String {
        switch self {
        case .winter: "冬季"
        case .spring: "春季"
        case .summer: "夏季"
        case .fall: "秋季"
        }
    }

    public var months: [Int] {
        switch self {
        case .winter: [1, 2, 3]
        case .spring: [4, 5, 6]
        case .summer: [7, 8, 9]
        case .fall: [10, 11, 12]
        }
    }

    public var monthLabel: String {
        guard let first = months.first, let last = months.last else { return "" }
        return "\(first)–\(last) 月播出"
    }

    /// First-air date window for this quarter of `year`.
    public func window(year: Int) -> CatalogDateWindow {
        let start = months.first ?? 1
        let lower = String(format: "%04d-%02d-01", year, start)
        let upper: String
        if start == 10 {
            // Autumn spans October–December: the exclusive bound is next January.
            upper = String(format: "%04d-01-01", year + 1)
        } else {
            upper = String(format: "%04d-%02d-01", year, start + 3)
        }
        return CatalogDateWindow(lower: lower, upper: upper)
    }
}

/// Bangumi's public (meta) tag for each form. The directory's `platform`
/// parameter is ignored by the upstream API, so `meta_tags` is the reliable
/// field. ONA is stored by Bangumi as `WEB`.
public enum CatalogLibraryForm: String, CaseIterable, Codable, Sendable {
    case tv
    case movie
    case ova
    case ona

    public var title: String {
        switch self {
        case .tv: "TV"
        case .movie: "剧场版"
        case .ova: "OVA"
        case .ona: "ONA"
        }
    }

    public var detail: String {
        switch self {
        case .tv: "电视动画"
        case .movie: "剧场版"
        case .ova: "OVA"
        case .ona: "网络动画（Bangumi 标签 WEB）"
        }
    }

    public var metaTag: String {
        switch self {
        case .tv: "TV"
        case .movie: "剧场版"
        case .ova: "OVA"
        case .ona: "WEB"
        }
    }
}

/// An inclusive lower / exclusive upper first-air date window as `YYYY-MM-DD`.
public struct CatalogDateWindow: Equatable, Sendable {
    public let lower: String
    public let upper: String

    public init(lower: String, upper: String) {
        self.lower = lower
        self.upper = upper
    }

    /// Bangumi's `filter.air_date` syntax; both conditions must hold.
    public var airDateFilters: [String] { [">=\(lower)", "<\(upper)"] }

    public var caption: String { "首播 \(lower) 至 \(upper) 前" }
}

/// Content-rating policy for the public Bangumi catalogue.
///
/// `POST /v0/search/subjects` only returns R18 rows when the request carries an
/// authorized token with NSFW permission; anonymous reads ignore `filter.nsfw`
/// and never receive R18 rows. The catalog client is intentionally public-read
/// without credentials, so only `.hide` can be honored. The other cases remain
/// for decoding older cached queries and are normalized back to `.hide`.
public enum NSFWContentPolicy: String, CaseIterable, Codable, Sendable {
    case hide
    case allow
    case only

    public var title: String {
        switch self {
        case .hide: "仅安全内容（默认）"
        case .allow: "包含全部内容"
        case .only: "仅限 R18"
        }
    }

    /// `true` only for the policy the public catalogue endpoint can deliver.
    public var isSupportedByPublicCatalog: Bool { self == .hide }

    public func matches(nsfw: Bool?) -> Bool {
        switch self {
        case .hide, .allow, .only: nsfw != true
        }
    }
}

public struct CatalogLibraryQuery: Codable, Equatable, Sendable {
    public var year: Int?
    public var season: CatalogLibrarySeason?
    public var form: CatalogLibraryForm?
    public var tag: String?
    public var sort: CatalogLibrarySort
    public var minimumRating: Double?
    public var minimumVotes: Int?
    public var excludeFollowed: Bool
    public var nsfwPolicy: NSFWContentPolicy

    public static let initial = CatalogLibraryQuery()
    public static let validYears = 1900...2100

    public init(
        year: Int? = nil,
        season: CatalogLibrarySeason? = nil,
        form: CatalogLibraryForm? = nil,
        tag: String? = nil,
        sort: CatalogLibrarySort = .heat,
        minimumRating: Double? = nil,
        minimumVotes: Int? = nil,
        excludeFollowed: Bool = false,
        nsfwPolicy: NSFWContentPolicy = .hide
    ) {
        self.year = year
        self.season = season
        self.form = form
        self.tag = tag
        self.sort = sort
        self.minimumRating = minimumRating
        self.minimumVotes = minimumVotes
        self.excludeFollowed = excludeFollowed
        self.nsfwPolicy = nsfwPolicy
    }

    private enum CodingKeys: String, CodingKey {
        case year, season, form, tag, sort, minimumRating, minimumVotes, excludeFollowed, nsfwPolicy
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        year = try container.decodeIfPresent(Int.self, forKey: .year)
        season = try container.decodeIfPresent(CatalogLibrarySeason.self, forKey: .season)
        form = try container.decodeIfPresent(CatalogLibraryForm.self, forKey: .form)
        tag = try container.decodeIfPresent(String.self, forKey: .tag)
        sort = try container.decodeIfPresent(CatalogLibrarySort.self, forKey: .sort) ?? .heat
        minimumRating = try container.decodeIfPresent(Double.self, forKey: .minimumRating)
        minimumVotes = try container.decodeIfPresent(Int.self, forKey: .minimumVotes)
        excludeFollowed = try container.decodeIfPresent(Bool.self, forKey: .excludeFollowed) ?? false
        nsfwPolicy = try container.decodeIfPresent(NSFWContentPolicy.self, forKey: .nsfwPolicy) ?? .hide
    }

    /// Drops conditions that cannot be expressed by the selected upstream path.
    /// The page never relies on this alone: `isSupported` gates the request so a
    /// combination is refused rather than shown under a wrong promise.
    public var normalized: CatalogLibraryQuery {
        var value = self
        if let year, !Self.validYears.contains(year) { value.year = nil }
        if value.year == nil { value.season = nil }
        if value.tag?.isEmpty == true { value.tag = nil }
        if let minimumRating, minimumRating <= 0 { value.minimumRating = nil }
        if let minimumVotes, minimumVotes <= 0 { value.minimumVotes = nil }
        if !value.nsfwPolicy.isSupportedByPublicCatalog { value.nsfwPolicy = .hide }
        return value
    }

    /// `.latest` uses `/v0/subjects`, which cannot filter by tag, form, or rating threshold.
    public var isSupported: Bool {
        sort != .latest || allowsLatestSort
    }

    /// `true` when the date-ordered endpoint can honour a `.latest` order for
    /// these conditions. The directory's filter form and its quick sort entry
    /// both read this instead of offering a dead option.
    public var allowsLatestSort: Bool {
        tag == nil && form == nil && minimumRating == nil && minimumVotes == nil && nsfwPolicy == .hide
    }

    /// Orders the filter form may offer for a draft. `.latest` is absent while a
    /// 题材/形式/评分/NSFW condition is applied, instead of being selectable and then
    /// silently discarded. Every other sort works on the search index.
    public var availableSorts: [CatalogLibrarySort] {
        allowsLatestSort ? CatalogLibrarySort.allCases : CatalogLibrarySort.allCases.filter { $0 != .latest }
    }

    /// Applies a 形式 to a draft. Returns `true` when the draft had to leave
    /// `.latest`: the caller then shows the reason instead of dropping a
    /// condition quietly. Nothing is queried here; drafts only change on apply.
    @discardableResult
    public mutating func selectForm(_ value: CatalogLibraryForm?) -> Bool {
        form = value
        return moveOffLatestIfNeeded()
    }

    /// Same contract as ``selectForm(_:)`` for a 题材 tag.
    @discardableResult
    public mutating func selectTag(_ value: String?) -> Bool {
        tag = value
        return moveOffLatestIfNeeded()
    }

    /// Applies minimum score threshold and moves off `.latest` if needed.
    @discardableResult
    public mutating func selectMinimumRating(_ value: Double?) -> Bool {
        minimumRating = (value ?? 0) > 0 ? value : nil
        return moveOffLatestIfNeeded()
    }

    /// Applies minimum vote count and moves off `.latest` if needed.
    @discardableResult
    public mutating func selectMinimumVotes(_ value: Int?) -> Bool {
        minimumVotes = (value ?? 0) > 0 ? value : nil
        return moveOffLatestIfNeeded()
    }

    /// Moves `.latest` back to `.heat` when the current conditions cannot use
    /// the date-ordered endpoint. Returns whether the sort changed.
    @discardableResult
    public mutating func moveOffLatestIfNeeded() -> Bool {
        guard sort == .latest, !allowsLatestSort else { return false }
        sort = .heat
        return true
    }

    public var hasConditions: Bool {
        year != nil
            || season != nil
            || form != nil
            || tag != nil
            || sort != .heat
            || minimumRating != nil
            || minimumVotes != nil
            || excludeFollowed
            || nsfwPolicy != .hide
    }

    /// Number of conditions currently applied, including a non-default order.
    /// Used by the filter entry's badge and its VoiceOver value.
    public var appliedConditionCount: Int {
        [
            year != nil,
            season != nil,
            form != nil,
            tag != nil,
            sort != .heat,
            minimumRating != nil,
            minimumVotes != nil,
            excludeFollowed,
            nsfwPolicy != .hide,
        ].filter { $0 }.count
    }

    public var dateWindow: CatalogDateWindow? {
        guard let year else { return nil }
        if let season { return season.window(year: year) }
        return CatalogDateWindow(
            lower: String(format: "%04d-01-01", year),
            upper: String(format: "%04d-01-01", year + 1)
        )
    }

    public func searchRequest(offset: Int, limit: Int = CatalogLibraryPager.pageSize) -> CatalogLibrarySearchRequest {
        var body = CatalogLibrarySearchBody()
        body.sort = sort.searchSortValue ?? CatalogLibrarySort.heat.searchSortValue ?? "heat"
        body.filter.type = [2]
        // Public reads never receive R18 rows; only the safe policy is honest.
        body.filter.nsfw = false
        if let tag { body.filter.tag = [tag] }
        if let form { body.filter.meta_tags = [form.metaTag] }
        if let window = dateWindow { body.filter.air_date = window.airDateFilters }
        if let minimumRating, minimumRating > 0 {
            body.filter.rating = [String(format: ">=%.1f", minimumRating)]
        }
        if let minimumVotes, minimumVotes > 0 {
            body.filter.rating_count = [">=\(minimumVotes)"]
        }
        return CatalogLibrarySearchRequest(body: body, offset: max(0, offset), limit: max(1, min(100, limit)))
    }

    public func matchesClientFilters(_ subject: CatalogSubject, followedIDs: Set<String> = []) -> Bool {
        guard subject.type == 2, nsfwPolicy.matches(nsfw: subject.nsfw) else { return false }
        if excludeFollowed,
           followedIDs.contains("bgm-\(subject.id)") || followedIDs.contains(String(subject.id)) {
            return false
        }
        if let minimumRating, minimumRating > 0 {
            guard (subject.rating?.score ?? 0) >= minimumRating else { return false }
        }
        if let minimumVotes, minimumVotes > 0 {
            guard (subject.rating?.total ?? 0) >= minimumVotes else { return false }
        }
        return true
    }

    /// Date-ordered windows for `.latest`, newest quarter first. A year without
    /// a season is one window; a season is three adjacent month windows because
    /// `/v0/subjects` only accepts a single `month`.
    public var browseWindows: [CatalogLibraryMonthWindow] {
        guard let year else { return [CatalogLibraryMonthWindow(year: nil, month: nil)] }
        if let season { return season.months.reversed().map { CatalogLibraryMonthWindow(year: year, month: $0) } }
        return [CatalogLibraryMonthWindow(year: year, month: nil)]
    }
}

/// Descending years grouped by decade for native year submenus across all
/// three platforms.
public struct CatalogLibraryYearGroup: Identifiable, Equatable, Sendable {
    public let decade: Int
    public let years: [Int]

    public init(decade: Int, years: [Int]) {
        self.decade = decade
        self.years = years
    }

    public var id: Int { decade }
    public var title: String { "\(decade) 年代" }
}

/// Year chooser options. Catalogue rows exist from the 1950s on, and announced
/// titles can carry a date one or two years ahead, so those years stay
/// reachable instead of only the latest few.
public enum CatalogLibraryYears {
    public static let earliest = 1950
    public static let upcoming = 2

    public static func options(currentYear: Int) -> [Int] {
        let newest = max(earliest, currentYear) + upcoming
        return stride(from: newest, through: earliest, by: -1).map { $0 }
    }

    /// Groups descending year options into descending decades.
    public static func groups(_ years: [Int]) -> [CatalogLibraryYearGroup] {
        var grouped: [Int: [Int]] = [:]
        for year in years {
            grouped[year / 10 * 10, default: []].append(year)
        }
        return grouped.keys.sorted(by: >).map { decade in
            CatalogLibraryYearGroup(decade: decade, years: (grouped[decade] ?? []).sorted(by: >))
        }
    }
}


/// Wire model of `POST /v0/search/subjects`. Keys follow the public API.
public struct CatalogLibrarySearchBody: Codable, Equatable, Sendable {
    public struct Filter: Codable, Equatable, Sendable {
        public var type: [Int] = [2]
        public var nsfw: Bool? = false
        public var tag: [String]?
        public var meta_tags: [String]?
        public var air_date: [String]?
        public var rating: [String]?
        public var rating_count: [String]?

        public init(type: [Int] = [2], nsfw: Bool? = false, tag: [String]? = nil,
                    meta_tags: [String]? = nil, air_date: [String]? = nil, rating: [String]? = nil,
                    rating_count: [String]? = nil) {
            self.type = type
            self.nsfw = nsfw
            self.tag = tag
            self.meta_tags = meta_tags
            self.air_date = air_date
            self.rating = rating
            self.rating_count = rating_count
        }
    }

    public var keyword: String = ""
    public var sort: String = "heat"
    public var filter = Filter()

    public init(keyword: String = "", sort: String = "heat", filter: Filter = Filter()) {
        self.keyword = keyword
        self.sort = sort
        self.filter = filter
    }
}

public struct CatalogLibrarySearchRequest: Equatable, Sendable {
    public let body: CatalogLibrarySearchBody
    public let offset: Int
    public let limit: Int

    public init(body: CatalogLibrarySearchBody, offset: Int, limit: Int) {
        self.body = body
        self.offset = offset
        self.limit = limit
    }

    public var path: String { "/v0/search/subjects?limit=\(limit)&offset=\(offset)" }
    public var bodyData: Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return (try? encoder.encode(body)) ?? Data()
    }
}

public struct CatalogLibraryMonthWindow: Equatable, Sendable {
    public let year: Int?
    public let month: Int?

    public init(year: Int?, month: Int?) {
        self.year = year
        self.month = month
    }

    public func request(offset: Int, limit: Int = CatalogLibraryPager.pageSize) -> CatalogBrowseRequest {
        CatalogBrowseRequest(sort: "date", year: year, month: month, offset: max(0, offset), limit: max(1, min(100, limit)))
    }

    public var caption: String {
        if let year, let month { return "\(year) 年 \(month) 月" }
        if let year { return "\(year) 年" }
        return "全部年份"
    }
}

public enum CatalogLibraryRequest: Equatable, Sendable {
    case search(CatalogLibrarySearchRequest)
    case browse(CatalogBrowseRequest)

    public var offset: Int {
        switch self {
        case let .search(request): request.offset
        case let .browse(request): request.offset
        }
    }
}

/// Why paging stopped. The page reports the window limits instead of claiming a
/// complete directory.
public enum CatalogLibraryEndReason: Equatable, Sendable {
    /// The upstream reported no further rows inside the requested scope.
    case exhausted
    /// The search index returns at most 1,000 rows for one condition set.
    case searchWindow
    /// `/v0/subjects` offsets are bounded; the newest 9,999 rows are reachable.
    case browseOffsetWindow

    public var notice: String? {
        switch self {
        case .exhausted:
            nil
        case .searchWindow:
            "已到 Bangumi 检索窗口上限（1,000 条）。缩小年份或季度可以继续浏览。"
        case .browseOffsetWindow:
            "已到 Bangumi 浏览接口的分页上限（9,999 条）。缩小年份或季度可以继续浏览。"
        }
    }
}

/// Cursor for one condition set. It keeps two upstream shapes apart:
/// - search: one offset stream capped by the index window;
/// - browse: month windows, each with its own offset and total.
///
/// It only walks the windows of the selected year/quarter, never other years,
/// and it stops at the upstream offset bound instead of crawling the catalogue.
public struct CatalogLibraryPager: Sendable {
    /// 30 is evenly divisible by 2, 3, 5 and 6 columns across iPhone, Mac and tvOS,
    /// reducing paging frequency and keeping rows aligned on unfiltered walls.
    public static let pageSize = 30
    /// `POST /v0/search/subjects` never returns more than 1,000 hits.
    public static let searchWindow = 1000
    /// `/v0/subjects` rejects offsets beyond 9,999.
    public static let browseOffsetLimit = 9999

    public let query: CatalogLibraryQuery
    private let windows: [CatalogLibraryMonthWindow]
    private var searchOffset = 0
    private var searchTotal: Int?
    private var windowIndex = 0
    private var windowOffset = 0
    private var windowTotal: Int?
    private var seen = Set<Int>()
    public private(set) var endReason: CatalogLibraryEndReason?
    /// Rows the upstream reported for the current scope. Capped at 1,000 for
    /// search; never presented as an exact full-catalogue count.
    public private(set) var reportedTotal: Int?

    public init(query: CatalogLibraryQuery) {
        let normalized = query.normalized
        self.query = normalized
        windows = normalized.browseWindows
    }

    public var isSearching: Bool { query.sort != .latest }

    public var hasMore: Bool { endReason == nil && next != nil }

    public var next: CatalogLibraryRequest? {
        guard endReason == nil else { return nil }
        if isSearching {
            return .search(query.searchRequest(offset: searchOffset))
        }
        guard windows.indices.contains(windowIndex) else { return nil }
        return .browse(windows[windowIndex].request(offset: windowOffset))
    }

    public var currentWindow: CatalogLibraryMonthWindow? {
        isSearching ? nil : windows[safe: windowIndex]
    }

    @discardableResult
    public mutating func consume(_ page: CatalogPage) throws -> [CatalogSubject] {
        guard next != nil else { return [] }
        let rawIDs = page.sourceIDs ?? page.data.map(\.id)
        if isSearching { try consumeSearch(page, rawIDs: rawIDs) } else { try consumeBrowse(page, rawIDs: rawIDs) }
        var emitted = Set<Int>()
        var fresh = Set<Int>()
        for id in rawIDs where seen.insert(id).inserted { fresh.insert(id) }
        return page.data.filter {
            fresh.contains($0.id) && emitted.insert($0.id).inserted && query.matchesClientFilters($0)
        }
    }

    private mutating func consumeSearch(_ page: CatalogPage, rawIDs: [Int]) throws {
        let window = min(Self.searchWindow, max(0, page.total))
        if let existing = searchTotal { searchTotal = min(existing, window) } else { searchTotal = window }
        reportedTotal = searchTotal
        let capped = (searchTotal ?? 0) >= Self.searchWindow
        if rawIDs.isEmpty {
            guard searchOffset >= (searchTotal ?? 0) else { throw CatalogError.unavailable }
            finish(capped ? .searchWindow : .exhausted)
            return
        }
        searchOffset += rawIDs.count
        if searchOffset >= (searchTotal ?? 0) { finish(capped ? .searchWindow : .exhausted) }
    }

    private mutating func consumeBrowse(_ page: CatalogPage, rawIDs: [Int]) throws {
        let total = windowTotal ?? max(0, page.total)
        if windowTotal == nil { windowTotal = total }
        reportedTotal = total
        if rawIDs.isEmpty {
            guard windowOffset >= total else { throw CatalogError.unavailable }
            advanceWindow()
            return
        }
        windowOffset += rawIDs.count
        let bound = min(total, Self.browseOffsetLimit)
        if windowOffset >= bound {
            if total > Self.browseOffsetLimit { finish(.browseOffsetWindow) } else { advanceWindow() }
        }
    }

    private mutating func advanceWindow() {
        windowIndex += 1
        windowOffset = 0
        windowTotal = nil
        if windowIndex >= windows.count { finish(.exhausted) }
    }

    private mutating func finish(_ reason: CatalogLibraryEndReason) {
        endReason = reason
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}

extension CatalogClient {
    /// Keyword-less directory browse on the Bangumi search index. The empty
    /// keyword is intentional: with filters it returns the filtered directory,
    /// bounded by the documented 1,000-row search window.
    public func librarySearch(_ request: CatalogLibrarySearchRequest, force: Bool = false) async throws -> CatalogPage {
        guard (0...Self.librarySearchWindow).contains(request.offset), (1...100).contains(request.limit) else {
            throw CatalogError.unavailable
        }
        return try await self.request(CatalogPage.self,
            direct: request.path,
            proxy: "v1/search?offset=\(request.offset)&limit=\(request.limit)",
            body: request.bodyData,
            force: force)
    }

    /// Offset bound documented for `/v0/search/subjects`.
    public static let librarySearchWindow = CatalogLibraryPager.searchWindow
}
