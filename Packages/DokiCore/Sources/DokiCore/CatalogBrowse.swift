import Foundation

public struct CatalogBrowseRequest: Codable, Sendable, Equatable {
    public var sort: String
    public var year: Int?
    /// Bangumi's browse endpoint filters the first-air month exactly (1...12);
    /// a quarter therefore needs three adjacent month windows.
    public var month: Int?
    public var offset: Int
    public var limit: Int
    public init(sort: String = "rank", year: Int? = nil, month: Int? = nil, offset: Int = 0, limit: Int = 24) {
        self.sort = sort; self.year = year; self.month = month; self.offset = offset; self.limit = limit
    }
}

/// Browse, not search: search stops at 1,000 hits. Ranked entries come first,
/// then chronological year partitions include unranked entries too. A single
/// global offset would hit the upstream 9,999 offset limit before the end.
public struct CatalogBrowseCursor: Sendable {
    enum Phase { case ranked, dated, finished }
    private var phase: Phase = .ranked
    private let selectedYear: Int?
    private var datedYear: Int?
    private var offset = 0
    private var seen = Set<Int>()
    private var datedSeen = Set<Int>()
    private var datedTotal: Int?
    public var hasMore: Bool { phase != .finished }
    public init(year: Int? = nil) { selectedYear = year }
    public var request: CatalogBrowseRequest? {
        guard hasMore else { return nil }
        return CatalogBrowseRequest(sort: phase == .ranked ? "rank" : "date", year: phase == .ranked ? selectedYear : datedYear ?? selectedYear, offset: offset)
    }
    public mutating func consume(_ page: CatalogPage) throws -> [CatalogSubject] {
        guard let current = request else { return [] }
        let sourceIDs = page.sourceIDs ?? page.data.map(\.id)
        if sourceIDs.isEmpty && page.total > 0 && current.offset == 0 { throw CatalogError.unavailable }
        var newIDs = Set<Int>()
        for id in sourceIDs {
            if phase == .dated { datedSeen.insert(id) }
            if seen.insert(id).inserted { newIDs.insert(id) }
        }
        var emitted = Set<Int>()
        let unique = page.data.filter { newIDs.contains($0.id) && emitted.insert($0.id).inserted && $0.type == 2 && $0.nsfw != true }
        offset += sourceIDs.count
        if phase == .ranked {
            if sourceIDs.isEmpty || offset >= page.total || offset > 9999 {
                phase = .dated; offset = 0; datedYear = selectedYear
            }
        } else {
            if datedTotal == nil { datedTotal = max(0, page.total) }
            if selectedYear == nil && datedYear == nil {
                // The first global date page discovers the newest available
                // years, including announced titles beyond the current year.
                datedYear = (page.data.compactMap { Int(($0.date ?? $0.air_date ?? "").prefix(4)) } + [page.sourceYear].compactMap { $0 }).filter { $0 > 0 }.min()
                offset = 0
                if datedYear == nil { phase = .finished }
            } else if sourceIDs.isEmpty || offset >= page.total {
                offset = 0
                if selectedYear != nil { phase = .finished }
                else if let year = datedYear, year > 1 { datedYear = year - 1 }
                else { phase = .finished }
            }
            if let total = datedTotal, datedSeen.count >= total { phase = .finished }
        }
        return unique
    }
}

public struct CatalogBrowseFilter: Equatable, Sendable {
    public var year: Int = 0
    public var genre = "全部"
    public var minimumScore = 0
    public init(year: Int = 0, genre: String = "全部", minimumScore: Int = 0) {
        self.year = year; self.genre = genre; self.minimumScore = minimumScore
    }
    public func accepts(_ subject: CatalogSubject) -> Bool {
        subject.type == 2 && subject.nsfw != true
            && (genre == "全部" || subject.tags?.contains { $0.name == genre } == true)
            && (year == 0 || Int((subject.date ?? subject.air_date ?? "").prefix(4)) == year)
            && (minimumScore == 0 || (subject.rating?.score ?? 0) >= Double(minimumScore))
    }
}

extension CatalogClient {
    public func browse(_ query: CatalogBrowseRequest, force: Bool = false) async throws -> CatalogPage {
        guard ["date", "rank"].contains(query.sort), (0...9999).contains(query.offset), (1...100).contains(query.limit),
              query.year == nil || (1...9999).contains(query.year!),
              query.month == nil || (1...12).contains(query.month!) else { throw CatalogError.unavailable }
        let parameters = "sort=\(query.sort)&offset=\(query.offset)&limit=\(query.limit)"
            + (query.year.map { "&year=\($0)" } ?? "")
            + (query.month.map { "&month=\($0)" } ?? "")
        return try await request(CatalogPage.self, direct: "/v0/subjects?type=2&\(parameters)", proxy: "v1/catalog/browse?\(parameters)", force: force)
    }
    public func calendar() async throws -> [CatalogDay] {
        try await request([CatalogDay].self, direct: "/calendar", proxy: "v1/calendar")
    }
}
