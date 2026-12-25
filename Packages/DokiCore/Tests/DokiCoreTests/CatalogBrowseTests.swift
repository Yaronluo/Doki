import Foundation
import Testing
@testable import DokiCore

struct CatalogBrowseTests {
    func page(_ ids: [Int], total: Int, year: Int = 2026, sourceIDs: [Int]? = nil, sourceYear: Int? = nil) throws -> CatalogPage {
        var json: [String: Any] = ["total": total, "data": ids.map { ["id": $0, "type": 2, "name": "Self-made", "date": "\(year)-01-01"] }]
        if let sourceIDs { json["sourceIDs"] = sourceIDs }
        if let sourceYear { json["sourceYear"] = sourceYear }
        return try JSONDecoder().decode(CatalogPage.self, from: JSONSerialization.data(withJSONObject: json))
    }
    @Test("Ranked results continue into dated years without losing unranked entries or repeating IDs")
    func rankedThenYears() throws {
        var cursor = CatalogBrowseCursor()
        #expect(try cursor.consume(page([1, 2], total: 2)).map(\.id) == [1, 2])
        #expect(cursor.request?.sort == "date")
        #expect(cursor.request?.year == nil)
        #expect(try cursor.consume(page([3, 4], total: 4, year: 2028, sourceYear: 2028)).map(\.id) == [3, 4])
        #expect(cursor.request?.year == 2028)
        #expect(try cursor.consume(page([4, 5], total: 2, year: 2028)).map(\.id) == [5])
        #expect(cursor.request?.year == 2027)
        #expect(try cursor.consume(page([6], total: 1, year: 2027)).map(\.id) == [6])
        #expect(!cursor.hasMore)
    }
    @Test("Hub safety filtering preserves raw offsets and prevents false early completion")
    func rawOffsets() throws {
        var cursor = CatalogBrowseCursor(year: 2026)
        #expect(try cursor.consume(page([1], total: 3, sourceIDs: [1, 9])).count == 1)
        #expect(cursor.request?.offset == 2)
        _ = try cursor.consume(page([2], total: 3))
        #expect(cursor.request?.sort == "date")
        #expect(try cursor.consume(page([1, 2], total: 4, sourceIDs: [1, 2, 9])).isEmpty)
        #expect(cursor.request?.offset == 3)
        #expect(try cursor.consume(page([3], total: 4)).map(\.id) == [3])
        #expect(!cursor.hasMore)
    }
    @Test("Empty first response with a positive count cannot silently advance the cursor")
    func invalidEmpty() throws {
        var cursor = CatalogBrowseCursor()
        let request = cursor.request
        #expect(throws: CatalogError.self) { try cursor.consume(page([], total: 99)) }
        #expect(cursor.request == request)
    }
    @Test("Unscored and missing-image anime are included unless the user applies filters")
    func completeFilters() throws {
        let entry = try #require(page([42], total: 1).data.first)
        #expect(CatalogBrowseFilter().accepts(entry))
        #expect(!CatalogBrowseFilter(minimumScore: 7).accepts(entry))
        #expect(!CatalogBrowseFilter(year: 2025).accepts(entry))
    }
    @Test("A growing ranked directory switches to dates instead of requesting an invalid global offset")
    func rankedWindow() throws {
        var cursor = CatalogBrowseCursor()
        for start in stride(from: 0, to: 10008, by: 24) {
            _ = try cursor.consume(page(Array((start + 1)...(start + 24)), total: 20000))
        }
        #expect(cursor.request?.sort == "date")
        #expect(cursor.request?.offset == 0)
    }
    @Test("Live browse passes the search ceiling and fetches distinct pages", .enabled(if: ProcessInfo.processInfo.environment["DOKI_LIVE_BROWSE"] == "1"))
    func live() async throws {
        let client = CatalogClient()
        let first = try await client.browse(.init())
        let second = try await client.browse(.init(offset: 24))
        let deep = try await client.browse(.init(sort: "date", offset: 9999, limit: 1))
        #expect(!first.data.isEmpty && !second.data.isEmpty && !deep.data.isEmpty)
        #expect(Set(first.data.map(\.id)).isDisjoint(with: second.data.map(\.id)))
        print("LIVE_BROWSE rankedTotal=\(first.total) first=\(first.data.count) second=\(second.data.count) deepOffset=9999 dateTotal=\(deep.total)")
    }
}
