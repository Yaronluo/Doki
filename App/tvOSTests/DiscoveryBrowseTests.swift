import XCTest
import DokiCore
@testable import Doki
@testable import DokiAppCore

@MainActor
final class DiscoveryBrowseTests: XCTestCase {
    private func app() -> AppModel {
        AppModel(defaults: UserDefaults(suiteName: "doki.browse-tests.\(UUID().uuidString)")!)
    }
    func testBrowseContinuesPastHomepageAndRetriesSameOffsetWithoutLosingRows() async throws {
        let app = app(), source = BrowsePageSource()
        let browser = DiscoveryBrowseModel(app: app, shelfID: "classics", fetch: { try await source.fetch($0) })
        await browser.loadMore()
        XCTAssertEqual(browser.subjects.count, 24)
        await source.failNext()
        await browser.loadMore()
        XCTAssertEqual(browser.subjects.count, 24)
        XCTAssertNotNil(browser.error)
        await browser.loadMore()
        XCTAssertEqual(browser.subjects.count, 48)
        XCTAssertNil(browser.error)
        let offsets = await source.offsets
        XCTAssertEqual(offsets, [0, 24, 24])
    }
    func testPausedReplyCannotOverwriteResumedBrowseOrMergeStaleSubjects() async throws {
        let app = app(), source = BrowseGate()
        let browser = DiscoveryBrowseModel(app: app, shelfID: "classics", fetch: { try await source.fetch($0) })
        let old = Task { await browser.loadMore() }
        await source.waitUntilStarted()
        browser.pause()
        await browser.loadMore()
        try await source.release()
        await old.value
        XCTAssertEqual(browser.subjects.map(\.id), ["bgm-200"])
        XCTAssertNil(app.catalogSubjects["bgm-100"])
    }
    func testHomepageTwelveStayVisibleDuringScopedPagingAndFailure() async throws {
        let app = app(), source = BrowsePageSource()
        let seed = try browsePage(ids: Array(1...12))
        for entry in seed.source.data { app.mergeCatalog(entry) }
        app.discoveryShelves = [DiscoveryPolicy.shelf(.classics, candidates: seed.candidates, at: .now)]
        let browser = DiscoveryBrowseModel(app: app, shelfID: "classics", fetch: { try await source.fetch($0) })
        let home = Set(app.discoveryHomepage[0].picks.map(\.subjectID))
        XCTAssertEqual(browser.title, "经典补番")
        XCTAssertEqual(Set(browser.subjects.map(\.id)), home)
        await browser.loadMore()
        XCTAssertEqual(browser.subjects.count, 24)
        XCTAssertTrue(home.isSubset(of: Set(browser.subjects.map(\.id))))
        await source.failNext()
        await browser.loadMore()
        XCTAssertEqual(browser.subjects.count, 24)
        XCTAssertTrue(home.isSubset(of: Set(browser.subjects.map(\.id))))
    }
    func testLiveScopedBrowseKeepsHomepageAndOnlyAppendsCurrentQuarter() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["DOKI_LIVE_UI"] == "1", "Opt-in live scoped paging")
        let app = app()
        app.hubURLString = ""
        let batch = try await app.catalogClient.discoveryShelf(.season)
        for subject in batch.subjects { app.mergeCatalog(subject) }
        app.discoveryShelves = [batch.shelf]
        let browser = DiscoveryBrowseModel(app: app, shelfID: "season")
        let seed = Set(browser.subjects.map(\.id))
        XCTAssertEqual(seed.count, 12)
        await browser.loadMore(); await browser.loadMore()
        XCTAssertNil(browser.error)
        XCTAssertGreaterThan(browser.subjects.count, 12)
        XCTAssertTrue(seed.isSubset(of: Set(browser.subjects.map(\.id))))
        let q = DiscoveryPolicy.quarter(.now)
        XCTAssertTrue(browser.subjects.allSatisfy { ($0.airDate ?? "") >= q.start && ($0.airDate ?? "") < q.end })
        print("LIVE_SCOPED_BROWSE kind=season seed=\(seed.count) loaded=\(browser.subjects.count) title=\(browser.title) hasMore=\(browser.hasMore)")
    }
    func testSparsePagesWaitForTwoWholeRowsAndRetryKeepsBufferedResults() async throws {
        let app = app(), source = SparseBatchSource()
        let browser = DiscoveryBrowseModel(app: app, shelfID: "classics", fetch: { try await source.fetch($0) })
        await browser.loadMore()
        XCTAssertTrue(browser.subjects.isEmpty, "Seven buffered matches must not become a partial row")
        XCTAssertNotNil(browser.error)
        await browser.loadMore()
        XCTAssertEqual(browser.subjects.count, 12)
        XCTAssertFalse(browser.hasMore)
        let offsets = await source.offsets
        XCTAssertEqual(offsets, [0,24,24])
        XCTAssertEqual(Set(browser.subjects.map(\.id)), Set((Array(1...7) + Array(25...29)).map { "bgm-\($0)" }))
    }
    func testGridWidthPublishesWholeRowsUntilNaturalFinalPartialRow() async throws {
        let app = app(), source = BrowsePageSource()
        let browser = DiscoveryBrowseModel(app: app, shelfID: "classics", fetch: { try await source.fetch($0) })
        browser.setColumns(5)
        await browser.loadMore()
        XCTAssertEqual(browser.subjects.count, 20)
        XCTAssertEqual(browser.subjects.count % 5, 0)
        await browser.loadMore()
        XCTAssertEqual(browser.subjects.count, 45)
        await browser.loadMore()
        XCTAssertEqual(browser.subjects.count, 72)
        XCTAssertFalse(browser.hasMore)
    }
    func testDailyBrowseIncludesFixtureEntriesWithoutArtwork() async {
        let app = app()
        app.usesFixtures = true
        app.installDiscoveryFixtures()
        let raw = app.discoveryShelves.first { $0.kind == .today }!.picks
        let browser = DiscoveryBrowseModel(app: app, shelfID: "today")
        await browser.loadMore()
        XCTAssertEqual(browser.subjects.count, raw.count)
        XCTAssertTrue(browser.subjects.contains { $0.posterAsset == nil && $0.posterURL == nil })
        XCTAssertFalse(browser.hasMore)
    }
    func testLiveDailyHomepageAndFullListBothKeepAllEntries() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["DOKI_LIVE_UI"] == "1", "Opt-in live daily list")
        let app = app()
        app.hubURLString = ""
        await app.refreshCatalog()
        let browser = DiscoveryBrowseModel(app: app, shelfID: "today")
        await browser.loadMore()
        let weekday = DiscoveryPolicy.calendar.component(.weekday, from: .now)
        XCTAssertEqual(Set(browser.subjects.map(\.id)), Set(app.catalogDays[weekday] ?? []))
        XCTAssertEqual(browser.subjects.count, app.makeDiscoveryTodayShelf()?.picks.count ?? 0)
        XCTAssertEqual(browser.subjects.count, app.discoveryHomepage.first { $0.kind == .today }?.picks.count)
        print("LIVE_DAILY_FULL list=\(browser.subjects.count) homepage=\(app.makeDiscoveryTodayShelf()?.picks.count ?? 0) missingPoster=\(browser.subjects.filter { $0.posterURL == nil }.count)")
    }
}

private func browsePage(ids: [Int], total: Int = 72, year: Int = 2026) throws -> DiscoveryBrowsePage {
    let entries: [[String: Any]] = ids.map { ["id": $0, "type": 2, "name": "Self-made", "date": "2010-01-01", "platform": "TV", "rating": ["score": 8, "total": 5000]] }
    let page = try JSONDecoder().decode(CatalogPage.self, from: JSONSerialization.data(withJSONObject: ["total": total, "data": entries]))
    return DiscoveryBrowsePage(source: page, candidates: page.data.map { DiscoveryCandidate(subject: $0, relations: []) })
}
private actor BrowsePageSource {
    var offsets: [Int] = []
    private var shouldFail = false
    func failNext() { shouldFail = true }
    func fetch(_ request: DiscoveryBrowseRequest) throws -> DiscoveryBrowsePage {
        offsets.append(request.offset)
        if shouldFail { shouldFail = false; throw URLError(.notConnectedToInternet) }
        return try browsePage(ids: Array((request.offset + 1)...(request.offset + 24)))
    }
}
private actor BrowseGate {
    private var reply: CheckedContinuation<DiscoveryBrowsePage, Never>?
    private var started: CheckedContinuation<Void, Never>?
    private var calls = 0
    func waitUntilStarted() async {
        if reply != nil { return }
        await withCheckedContinuation { started = $0 }
    }
    func fetch(_ request: DiscoveryBrowseRequest) async throws -> DiscoveryBrowsePage {
        calls += 1
        if calls > 1 { return try browsePage(ids: [200], total: 1) }
        return await withCheckedContinuation { reply = $0; started?.resume(); started = nil }
    }
    func release() throws { reply?.resume(returning: try browsePage(ids: [100], total: 1)); reply = nil }
}

private actor SparseBatchSource {
    var offsets: [Int] = []
    func fetch(_ request: DiscoveryBrowseRequest) throws -> DiscoveryBrowsePage {
        offsets.append(request.offset)
        if offsets.count == 2 { throw URLError(.notConnectedToInternet) }
        let entries = request.offset == 0 ? Array(1...7) : Array(25...29)
        let base = try browsePage(ids: entries, total: 48)
        var source = base.source
        source.sourceIDs = Array((request.offset + 1)...(request.offset + 24))
        return DiscoveryBrowsePage(source: source, candidates: base.candidates)
    }
}
