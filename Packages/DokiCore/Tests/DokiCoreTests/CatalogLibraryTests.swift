import Foundation
import Testing
@testable import DokiCore

struct CatalogLibraryTests {
    private func page(_ ids: [Int], total: Int, year: Int = 2026, month: Int = 1,
                      sourceIDs: [Int]? = nil) throws -> CatalogPage {
        var json: [String: Any] = ["total": total, "data": ids.map {
            ["id": $0, "type": 2, "name": "Self-made", "date": String(format: "%04d-%02d-01", year, month)]
        }]
        if let sourceIDs { json["sourceIDs"] = sourceIDs }
        return try JSONDecoder().decode(CatalogPage.self, from: JSONSerialization.data(withJSONObject: json))
    }

    private func body(_ query: CatalogLibraryQuery, offset: Int = 0) throws -> [String: Any] {
        let data = query.searchRequest(offset: offset).bodyData
        return try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    // MARK: Season / date boundaries

    @Test("Quarters are calendar quarters of the first-air date with an exclusive next quarter")
    func seasonWindows() {
        #expect(CatalogLibrarySeason.winter.window(year: 2026).airDateFilters == [">=2026-01-01", "<2026-04-01"])
        #expect(CatalogLibrarySeason.spring.window(year: 2026).airDateFilters == [">=2026-04-01", "<2026-07-01"])
        #expect(CatalogLibrarySeason.summer.window(year: 2026).airDateFilters == [">=2026-07-01", "<2026-10-01"])
        // Autumn is the only quarter whose exclusive bound crosses the year.
        #expect(CatalogLibrarySeason.fall.window(year: 2026).airDateFilters == [">=2026-10-01", "<2027-01-01"])
        #expect(CatalogLibrarySeason.fall.months == [10, 11, 12])
    }

    @Test("A year uses the whole first-air year and a missing year has no date window")
    func yearWindows() {
        #expect(CatalogLibraryQuery(year: 2015).dateWindow?.airDateFilters == [">=2015-01-01", "<2016-01-01"])
        #expect(CatalogLibraryQuery(year: 2015, season: .fall).dateWindow?.airDateFilters == [">=2015-10-01", "<2016-01-01"])
        #expect(CatalogLibraryQuery().dateWindow == nil)
        #expect(CatalogLibraryQuery(year: 2015).appliedConditionCount == 1)
        #expect(CatalogLibraryQuery().appliedConditionCount == 0)
    }

    @Test("A season without a year is dropped instead of guessing a year")
    func seasonRequiresYear() {
        let query = CatalogLibraryQuery(season: .fall, form: .tv).normalized
        #expect(query.season == nil)
        #expect(query.year == nil)
        #expect(query.form == .tv)
        #expect(query.dateWindow == nil)
        #expect(CatalogLibraryQuery(year: 1200).normalized.year == nil)
        #expect(CatalogLibraryQuery(year: 2015, season: .winter).normalized.season == .winter)
    }

    // MARK: Draft compatibility

    @Test("A draft form/tag moves 最新 back to 热度 and says it did")
    func draftMovesOffLatest() {
        var draft = CatalogLibraryQuery(sort: .latest)
        #expect(draft.allowsLatestSort)
        #expect(draft.availableSorts == CatalogLibrarySort.allCases)
        let movedForForm = draft.selectForm(.tv)
        #expect(movedForForm)
        #expect(draft.sort == .heat)
        #expect(draft.form == .tv)
        // The second selection has nothing left to move and reports no change.
        let movedForTag = draft.selectTag("日常")
        #expect(!movedForTag)
        #expect(draft.tag == "日常")
        // 最新 is not offered while a form/tag condition is present.
        #expect(draft.availableSorts == [.heat, .score])
        // Clearing both restores the date order as a selectable option.
        let movedAgain = draft.selectForm(nil)
        #expect(!movedAgain)
        let movedForClear = draft.selectTag(nil)
        #expect(!movedForClear)
        #expect(draft.allowsLatestSort)
        #expect(draft.availableSorts.contains(.latest))
    }

    @Test("A draft keeps 最新 with a year or quarter because the browse endpoint supports both")
    func draftKeepsLatestForDates() {
        var draft = CatalogLibraryQuery(year: 2013, season: .fall, sort: .latest)
        let moved = draft.selectForm(nil)
        #expect(!moved)
        #expect(draft.sort == .latest)
        #expect(draft.isSupported)
        #expect(draft.appliedConditionCount == 3)
    }

    // MARK: Request shape

    @Test("Search body keeps the empty keyword, type/nsfw bounds and the selected conditions")
    func searchBody() throws {
        let heat = try body(CatalogLibraryQuery(year: 2015, season: .spring, form: .movie, tag: "科幻"))
        #expect(heat["keyword"] as? String == "")
        #expect(heat["sort"] as? String == "heat")
        let filter = try #require(heat["filter"] as? [String: Any])
        #expect(filter["type"] as? [Int] == [2])
        #expect(filter["nsfw"] as? Bool == false)
        #expect(filter["tag"] as? [String] == ["科幻"])
        #expect(filter["meta_tags"] as? [String] == ["剧场版"])
        #expect(filter["air_date"] as? [String] == [">=2015-04-01", "<2015-07-01"])

        let score = try body(CatalogLibraryQuery(sort: .score))
        #expect(score["sort"] as? String == "score")
        let empty = try #require(score["filter"] as? [String: Any])
        #expect(empty["tag"] == nil && empty["meta_tags"] == nil && empty["air_date"] == nil)
    }

    @Test("Minimum votes filters upstream with rating_count and moves 最新 back to 热度")
    func minimumVotesUpstream() throws {
        let query = CatalogLibraryQuery(minimumVotes: 1000)
        let json = try body(query)
        let filter = try #require(json["filter"] as? [String: Any])
        #expect(filter["rating_count"] as? [String] == [">=1000"])
        #expect(query.allowsLatestSort == false)
        #expect(!query.availableSorts.contains(.latest))

        var draft = CatalogLibraryQuery(sort: .latest)
        let moved = draft.selectMinimumVotes(500)
        #expect(moved)
        #expect(draft.sort == .heat)
        #expect(draft.minimumVotes == 500)
        let cleared = draft.selectMinimumVotes(nil)
        #expect(!cleared)
        #expect(draft.minimumVotes == nil)
    }

    @Test("Only the safe NSFW policy is honored; R18 options normalize and never reach the request")
    func safeContentOnly() throws {
        for policy in NSFWContentPolicy.allCases {
            let query = CatalogLibraryQuery(nsfwPolicy: policy)
            #expect(query.normalized.nsfwPolicy == .hide)
            #expect(query.allowsLatestSort == (policy == .hide))
            #expect(query.normalized.allowsLatestSort)
            let filter = try #require(try body(query)["filter"] as? [String: Any])
            #expect(filter["nsfw"] as? Bool == false)
        }
        let nsfwSubject = try JSONDecoder().decode(CatalogSubject.self, from: Data(
            #"{"id":500,"type":2,"name":"R18","nsfw":true}"#.utf8
        ))
        let safeSubject = try JSONDecoder().decode(CatalogSubject.self, from: Data(
            #"{"id":501,"type":2,"name":"Safe","nsfw":false}"#.utf8
        ))
        #expect(!CatalogLibraryQuery(nsfwPolicy: .only).matchesClientFilters(nsfwSubject))
        #expect(CatalogLibraryQuery(nsfwPolicy: .allow).matchesClientFilters(safeSubject))
        #expect(CatalogLibraryQuery(nsfwPolicy: .hide).matchesClientFilters(nsfwSubject) == false)
    }

    @Test("Forms map to Bangumi public tags; ONA is stored as WEB")
    func formTags() {
        #expect(CatalogLibraryForm.allCases.map(\.metaTag) == ["TV", "剧场版", "OVA", "WEB"])
        #expect(CatalogLibraryForm.ona.title == "ONA")
    }

    @Test("Latest cannot carry a tag or form because /v0/subjects has no such filter")
    func latestCompatibility() {
        #expect(CatalogLibraryQuery(year: 2015, season: .fall, sort: .latest).isSupported)
        #expect(!CatalogLibraryQuery(tag: "日常", sort: .latest).isSupported)
        #expect(!CatalogLibraryQuery(form: .tv, sort: .latest).isSupported)
        #expect(CatalogLibraryQuery(form: .tv, tag: "日常", sort: .heat).isSupported)
    }

    @Test("Latest windows: one stream without a year, one year, or three descending months")
    func latestWindows() {
        #expect(CatalogLibraryQuery(sort: .latest).browseWindows == [.init(year: nil, month: nil)])
        #expect(CatalogLibraryQuery(year: 2015, sort: .latest).browseWindows == [.init(year: 2015, month: nil)])
        #expect(CatalogLibraryQuery(year: 2015, season: .fall, sort: .latest).browseWindows
            == [.init(year: 2015, month: 12), .init(year: 2015, month: 11), .init(year: 2015, month: 10)])
    }

    @Test("Year options reach old works and announced titles, not only recent years")
    func yearOptions() {
        let years = CatalogLibraryYears.options(currentYear: 2026)
        #expect(years.first == 2028)
        #expect(years.contains(1960))
        #expect(years.last == 1950)
        #expect(years == years.sorted(by: >))
        let groups = CatalogLibraryYears.groups(years)
        #expect(groups.map(\.decade) == [2020, 2010, 2000, 1990, 1980, 1970, 1960, 1950])
        #expect(groups.first?.title == "2020 年代")
        #expect(groups.first?.years == [2028, 2027, 2026, 2025, 2024, 2023, 2022, 2021, 2020])
        #expect(groups.last?.years == [1959, 1958, 1957, 1956, 1955, 1954, 1953, 1952, 1951, 1950])
        #expect(groups.reduce(0) { $0 + $1.years.count } == years.count)
    }

    // MARK: Paging

    @Test("Search paging dedupes repeated ids and ends at the reported total")
    func searchPaging() throws {
        var pager = CatalogLibraryPager(query: CatalogLibraryQuery(year: 2015))
        #expect(pager.next?.offset == 0)
        #expect(try pager.consume(page(Array(1...18), total: 40)).count == 18)
        #expect(pager.next?.offset == 18)
        // The upstream may repeat a row across a boundary; it must not be shown twice.
        let second = try pager.consume(page([18, 19, 20], total: 40, sourceIDs: [18, 19, 20]))
        #expect(second.map(\.id) == [19, 20])
        #expect(pager.next?.offset == 21)
        _ = try pager.consume(page(Array(22...40), total: 40))
        #expect(!pager.hasMore)
        #expect(pager.endReason == .exhausted)
        #expect(pager.next == nil)
    }

    @Test("Search paging reports the 1,000-row index window instead of claiming the whole catalogue")
    func searchWindow() throws {
        var pager = CatalogLibraryPager(query: CatalogLibraryQuery())
        for start in stride(from: 1, through: 999, by: 18) {
            let ids = Array(start...min(1000, start + 17))
            _ = try pager.consume(page(ids, total: 1000))
            if pager.endReason != nil { break }
        }
        // 999 + 18 reaches 1000 rows, which is the documented window.
        #expect(pager.endReason == .searchWindow)
        #expect(!pager.hasMore)
        #expect(pager.endReason?.notice?.isEmpty == false)
        #expect(pager.reportedTotal == 1000)
    }

    @Test("An empty search page before the reported total fails instead of finishing silently")
    func emptySearchPage() throws {
        var pager = CatalogLibraryPager(query: CatalogLibraryQuery())
        let request = pager.next
        #expect(throws: CatalogError.self) { try pager.consume(page([], total: 99)) }
        #expect(pager.endReason == nil)
        #expect(pager.next?.offset == request?.offset)
    }

    @Test("Latest walks the three quarter months, dedupes and ends when all windows are done")
    func latestQuarterPaging() throws {
        var pager = CatalogLibraryPager(query: CatalogLibraryQuery(year: 2015, season: .fall, sort: .latest))
        guard case let .browse(first)? = pager.next else { Issue.record("first request missing"); return }
        #expect(first.year == 2015 && first.month == 12 && first.sort == "date")
        _ = try pager.consume(page([1, 2], total: 2, year: 2015, month: 12))
        guard case let .browse(second)? = pager.next else { Issue.record("second request missing"); return }
        #expect(second.month == 11 && second.offset == 0)
        _ = try pager.consume(page([2, 3], total: 2, year: 2015, month: 11))
        guard case let .browse(third)? = pager.next else { Issue.record("third request missing"); return }
        #expect(third.month == 10)
        _ = try pager.consume(page([4], total: 1, year: 2015, month: 10))
        #expect(!pager.hasMore)
        #expect(pager.endReason == .exhausted)
    }

    @Test("A date-ordered stream stops at the browse offset bound instead of crawling the catalogue")
    func browseOffsetBound() throws {
        var pager = CatalogLibraryPager(query: CatalogLibraryQuery(sort: .latest))
        var emitted = 0
        var guardCount = 0
        while pager.hasMore && guardCount < 700 {
            guardCount += 1
            let offset = pager.next?.offset ?? 0
            let remaining = CatalogLibraryPager.browseOffsetLimit + 1 - offset
            let ids = Array(offset...(offset + min(1000, remaining) - 1))
            emitted += try pager.consume(page(ids, total: 20000)).count
        }
        #expect(pager.endReason == .browseOffsetWindow)
        #expect(guardCount < 700)
        #expect(!pager.hasMore)
    }

    @Test("An empty page before a month's total fails instead of skipping the window")
    func emptyBrowsePage() throws {
        var pager = CatalogLibraryPager(query: CatalogLibraryQuery(year: 2015, sort: .latest))
        guard case .browse? = pager.next else { Issue.record("request missing"); return }
        _ = try pager.consume(page([], total: 0, year: 2015, month: 1))
        #expect(pager.endReason == .exhausted)
    }

    @Test("Default catalog pageSize aligns evenly across 2, 3, 5 and 6 column grids")
    func pageSizeDivisibility() {
        #expect(CatalogLibraryPager.pageSize == 30)
        for columns in [2, 3, 5, 6] {
            #expect(CatalogLibraryPager.pageSize % columns == 0)
        }
    }

    @Test("Search paging preserves raw offsets when the hub filtered rows out")
    func rawSearchOffsets() throws {
        var pager = CatalogLibraryPager(query: CatalogLibraryQuery())
        let first = try pager.consume(page([1], total: 4, sourceIDs: [1, 9]))
        #expect(first.map(\.id) == [1])
        #expect(pager.next?.offset == 2)
        _ = try pager.consume(page([2, 3], total: 4))
        #expect(!pager.hasMore)
    }
}
