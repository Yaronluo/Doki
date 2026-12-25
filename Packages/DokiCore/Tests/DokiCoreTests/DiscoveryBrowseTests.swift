import Foundation
import Testing
@testable import DokiCore

@Suite("Scoped discovery pagination")
struct DiscoveryBrowseTests {
    let now = ISO8601DateFormatter().date(from: "2026-11-02T04:00:00Z")!
    func page(_ ids: [Int], total: Int, date: String = "2010-01-01", safeIDs: [Int]? = nil) throws -> CatalogPage {
        let data: [[String: Any]] = ids.map { ["id": $0, "type": 2, "name": "Self-made", "date": date, "platform": "TV", "rating": ["score": 8, "total": 4000]] }
        var page = try JSONDecoder().decode(CatalogPage.self, from: JSONSerialization.data(withJSONObject: ["total": total, "data": data]))
        page.sourceIDs = safeIDs
        return page
    }
    @Test("Every request retains its shelf's date, score, votes and topic scope")
    func scope() throws {
        for kind in DiscoveryKind.allCases where kind != .today {
            let cursor = DiscoveryBrowseCursor(kind: kind, at: now)
            let query = try #require(cursor.request?.query)
            let original = DiscoveryPolicy.query(kind, at: now)
            #expect(query.filter.rating == original.filter.rating)
            #expect(query.filter.rating_count == original.filter.rating_count)
            #expect(query.filter.tag == original.filter.tag)
            #expect(query.sort == original.sort)
            #expect(query.filter.air_date == original.filter.air_date)
        }
    }
    @Test("Security-filtered rows advance by raw IDs; off-topic entries do not escape")
    func rawPaging() throws {
        var cursor = DiscoveryBrowseCursor(kind: .classics, at: now)
        #expect(try cursor.consume(page([1], total: 4, safeIDs: [1, 2, 3])).map(\.id) == [1])
        #expect(cursor.request?.offset == 3)
        #expect(try cursor.consume(page([4], total: 4, date: "2026-10-01")).isEmpty)
        #expect(!cursor.hasMore)
    }
    @Test("Search ends at the upstream 1,000-hit limit without querying new date windows")
    func finiteSearch() throws {
        var cursor = DiscoveryBrowseCursor(kind: .classics, at: now)
        let dates = cursor.request?.query.filter.air_date
        for offset in stride(from: 0, to: 1000, by: 24) {
            let end = min(offset + 24, 1000)
            #expect(cursor.request?.offset == offset)
            #expect(cursor.request?.query.filter.air_date == dates)
            #expect(cursor.request?.limit == end - offset)
            _ = try cursor.consume(page(Array((offset + 1)...end), total: 10000))
        }
        #expect(!cursor.hasMore)
        #expect(cursor.request == nil)
    }
    @Test("Live search boundary and a real subject's reported facts", .enabled(if: ProcessInfo.processInfo.environment["DOKI_LIVE_DISCOVERY"] == "1"))
    func liveBoundaryAndFacts() async throws {
        let client = CatalogClient()
        let body = try JSONEncoder().encode(DiscoveryQuery(sort: "score", filter: DiscoveryQuery.Filter()))
        for offset in [0, 984, 1000] {
            let source = try await client.request(CatalogPage.self, direct: "/v0/search/subjects?limit=24&offset=\(offset)", proxy: "", body: body)
            print("LIVE_SEARCH_BOUNDARY offset=\(offset) total=\(source.total) returned=\(source.data.count)")
            if offset == 1000 { #expect(source.data.isEmpty) }
        }
        let results = try await client.search("ARIA The ORIGINATION")
        let match = try #require(results.data.first)
        let detail = try await client.subject(match.id)
        let subject = detail.subject()
        #expect(subject.statistics?.ratingCount == detail.rating?.total)
        print("LIVE_SUBJECT_FACTS id=\(detail.id) title=\(subject.title) score=\(detail.rating?.score ?? 0) votes=\(detail.rating?.total ?? -1) rank=\(detail.rating?.rank ?? -1) display=\(subject.catalogFacts ?? "unknown")")
    }
    @Test("An unexpected empty page fails without consuming the cursor")
    func emptyFailure() throws {
        var cursor = DiscoveryBrowseCursor(kind: .movies, at: now)
        #expect(throws: CatalogError.self) { try cursor.consume(page([], total: 12)) }
        #expect(cursor.request?.offset == 0)
    }
}
