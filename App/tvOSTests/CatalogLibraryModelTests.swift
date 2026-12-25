import XCTest
import DokiCore
@testable import Doki
@testable import DokiAppCore

@MainActor
final class CatalogLibraryModelTests: XCTestCase {
    private func app() -> AppModel {
        AppModel(defaults: UserDefaults(suiteName: "doki.catalog-library.\(UUID().uuidString)")!)
    }


    private func waitFor(_ description: String, timeout: TimeInterval = 5,
                         _ predicate: @escaping () -> Bool) async {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if predicate() { return }
            try? await Task.sleep(for: .milliseconds(20))
        }
        XCTFail("Timed out waiting for \(description)")
    }

    private func waitUntil(_ description: String, timeout: TimeInterval = 5,
                           _ predicate: @escaping () async -> Bool) async {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if await predicate() { return }
            try? await Task.sleep(for: .milliseconds(20))
        }
        XCTFail("Timed out waiting for \(description)")
    }

    func testPaginationFailureKeepsLoadedRowsAndRetriesTheSameOffset() async throws {
        let source = CatalogTestSource(pages: [
            0: try catalogTestPage(Array(9001...9018), total: 54, year: 2020),
            18: try catalogTestPage(Array(9019...9036), total: 54, year: 2020),
            36: try catalogTestPage(Array(9037...9054), total: 54, year: 2020),
        ], failures: [18])
        let model = CatalogLibraryModel(app: app(), fetch: { req, _ in try await source.fetch(req) })
        model.reload()
        await waitFor("first page") { model.subjects.count == 18 }
        XCTAssertNil(model.pageError)
        XCTAssertTrue(model.hasMore)
        model.loadMore()
        await waitFor("paging error") { model.pageError != nil }
        XCTAssertEqual(model.subjects.count, 18, "A failed page must keep the shown rows")
        XCTAssertTrue(model.hasMore)
        model.loadMore()
        await waitFor("retried page") { model.subjects.count == 36 }
        XCTAssertNil(model.pageError)
        XCTAssertEqual(Set(model.subjects.map(\.id)).count, 36)
        let attempts = await source.attempts
        XCTAssertEqual(attempts, [0, 18, 18])
    }

    func testFirstPageFailureShowsBlockingErrorAndRetryLoads() async throws {
        let source = CatalogTestSource(pages: [0: try catalogTestPage(Array(9101...9118), total: 18, year: 2024)],
                                       failures: [0])
        let model = CatalogLibraryModel(app: app(), fetch: { req, _ in try await source.fetch(req) })
        model.reload()
        await waitFor("blocking error") { model.error != nil }
        XCTAssertTrue(model.subjects.isEmpty)
        XCTAssertFalse(model.didLoad)
        model.retry()
        await waitFor("rows after retry") { model.subjects.count == 18 }
        XCTAssertNil(model.error)
        XCTAssertFalse(model.hasMore)
        XCTAssertEqual(model.endReason, .exhausted)
        let attempts = await source.attempts
        XCTAssertEqual(attempts, [0, 0], "Retry starts the same conditions at page 0")
    }

    func testRapidConditionChangeIgnoresTheOlderResponse() async throws {
        let source = SlowFirstSource(first: try catalogTestPage(Array(9201...9218), total: 18, year: 2015),
                                    second: try catalogTestPage(Array(9301...9318), total: 18, year: 2020))
        let app = app()
        let model = CatalogLibraryModel(app: app, fetch: { req, _ in try await source.fetch(req) })
        model.apply(CatalogLibraryQuery(year: 2015))
        await source.waitUntilStarted()
        model.apply(CatalogLibraryQuery(year: 2020))
        await waitFor("new conditions") { model.subjects.count == 18 }
        XCTAssertEqual(model.subjects.first?.bgmSubjectId, 9301)
        await source.release()
        try? await Task.sleep(for: .milliseconds(120))
        XCTAssertEqual(model.subjects.map(\.bgmSubjectId), Array(9301...9318),
                       "The older request must not overwrite the new condition list")
        XCTAssertNil(app.catalogSubjects["bgm-9201"],
                     "A stale response must not merge its rows into the catalog either")
        XCTAssertEqual(model.query.year, 2020)
        XCTAssertNil(model.error)
    }

    func testLatestWithGenreOrFormBecomesHeatAndExplainsWhy() async throws {
        let model = CatalogLibraryModel(app: app(), fetch: { _, _ in try catalogTestPage([], total: 0, year: 2020) })
        model.apply(CatalogLibraryQuery(tag: "日常", sort: .latest))
        XCTAssertEqual(model.query.sort, .heat)
        XCTAssertNotNil(model.notice)
        XCTAssertTrue(model.query.isSupported)
        model.apply(CatalogLibraryQuery(form: .tv, sort: .latest))
        XCTAssertEqual(model.query.sort, .heat)
        model.apply(CatalogLibraryQuery(year: 2015, season: .fall, sort: .latest))
        XCTAssertEqual(model.query.sort, .latest)
        XCTAssertNil(model.notice)
    }

    func testCancellingTheFirstPageIsATerminalState() async throws {
        let gate = CatalogFetchGate()
        let model = CatalogLibraryModel(app: app(), fetch: { _, _ in
            let page = try catalogTestPage(Array(9401...9418), total: 18, year: 2022)
            await gate.wait()
            return page
        }, snapshotsEnabled: false)
        model.reload()
        await waitUntil("first request") { await gate.parked }
        XCTAssertTrue(model.isLoading)
        model.cancelFirstLoad()
        XCTAssertTrue(model.didCancel)
        XCTAssertFalse(model.isLoading)
        XCTAssertTrue(model.subjects.isEmpty)
        XCTAssertNil(model.error, "Cancelling is not a network failure")
        // Leaving and returning to the page must not silently restart a cancel.
        model.resume()
        try? await Task.sleep(for: .milliseconds(80))
        XCTAssertFalse(model.isLoading)
        XCTAssertTrue(model.didCancel)
        // An explicit reload clears the state and loads the page.
        await gate.passThrough()
        // Let the cancelled warm leave the MainActor before starting reload.
        await Task.yield()
        model.retry()
        await waitFor("rows after reload") { model.subjects.count == 18 }
        XCTAssertFalse(model.didCancel)
        XCTAssertNil(model.error)
    }

    func testApplyingNewConditionsClearsACancel() async throws {
        let gate = CatalogFetchGate()
        let model = CatalogLibraryModel(app: app(), fetch: { _, _ in
            let page = try catalogTestPage(Array(9501...9506), total: 6, year: 2021)
            await gate.wait()
            return page
        }, snapshotsEnabled: false)
        model.reload()
        await waitUntil("first request") { await gate.parked }
        model.cancelFirstLoad()
        XCTAssertTrue(model.didCancel)
        await gate.passThrough()
        await Task.yield()
        model.apply(CatalogLibraryQuery(year: 2021))
        await waitFor("new conditions load") { model.subjects.count == 6 }
        XCTAssertFalse(model.didCancel)
        XCTAssertEqual(model.query.year, 2021)
    }

    func testSeasonWithoutYearIsDroppedButKeptWithAYear() {
        let model = CatalogLibraryModel(app: app(), fetch: { _, _ in throw CatalogError.unavailable })
        model.apply(CatalogLibraryQuery(season: .fall))
        XCTAssertNil(model.query.season)
        model.apply(CatalogLibraryQuery(year: 2013, season: .fall))
        XCTAssertEqual(model.query.season, .fall)
        XCTAssertEqual(model.query.dateWindow?.airDateFilters, [">=2013-10-01", "<2014-01-01"])
    }

    func testSnapshotPaintsWallWithoutFullPageLoading() async throws {
        let host = app()
        let seed = CatalogLibraryModel(
            app: host,
            fetch: { _, _ in try catalogTestPage(Array(9601...9618), total: 18, year: 2024) },
            snapshotsEnabled: true
        )
        seed.reload()
        await waitFor("seeded first page") { seed.subjects.count == 18 }

        let source = CatalogFetchGate()
        let model = CatalogLibraryModel(
            app: host,
            fetch: { _, _ in
                let page = try catalogTestPage(Array(9601...9618), total: 18, year: 2024)
                await source.wait()
                return page
            },
            snapshotsEnabled: true
        )
        model.resume()
        XCTAssertEqual(model.subjects.count, 18, "Cold model must paint the snapshot before the network returns")
        XCTAssertTrue(model.didLoad)
        XCTAssertFalse(model.isLoading, "Snapshot paint must not enter the blocking loading stage")
        XCTAssertFalse(model.isSoftRefreshing, "A fresh snapshot skips the immediate soft refresh")
        // Age the painted wall past the soft TTL, then resume again to force soft.
        model.pause()
        let stale = CatalogLibrarySnapshotEntry(
            query: .initial,
            subjects: model.subjects,
            reportedTotal: 18,
            savedAt: Date().addingTimeInterval(-(CatalogLibrarySession.freshLifetime + 10))
        )
        CatalogLibrarySession.upsert(stale, identity: host.catalogReadIdentity, into: host.contentStore)
        // Rebuild so lastPaintedAt comes from the aged snapshot.
        let aged = CatalogLibraryModel(
            app: host,
            fetch: { _, _ in
                let page = try catalogTestPage(Array(9601...9618), total: 18, year: 2024)
                await source.wait()
                return page
            },
            snapshotsEnabled: true
        )
        aged.resume()
        XCTAssertEqual(aged.subjects.count, 18)
        XCTAssertTrue(aged.isSoftRefreshing, "A stale snapshot soft-revalidates in the background")
        await waitUntil("soft refresh parked") { await source.parked }
        await source.release()
        await waitFor("soft refresh settles") { !aged.isSoftRefreshing }
        XCTAssertEqual(aged.subjects.count, 18)
        XCTAssertNil(aged.refreshNotice)
    }

    func testApplyDoesNotShowPreviousQueryRowsUnderNewConditions() async throws {
        let host = app()
        let model = CatalogLibraryModel(
            app: host,
            fetch: { request, _ in
                switch request {
                case let .search(value) where value.body.filter.air_date?.first == ">=2015-01-01":
                    return try catalogTestPage(Array(9701...9706), total: 6, year: 2015)
                default:
                    return try catalogTestPage(Array(9801...9806), total: 6, year: 2020)
                }
            },
            snapshotsEnabled: true
        )
        model.apply(CatalogLibraryQuery(year: 2015))
        await waitFor("2015 wall") { model.subjects.first?.bgmSubjectId == 9701 }
        model.apply(CatalogLibraryQuery(year: 2020))
        XCTAssertTrue(
            model.subjects.isEmpty || model.subjects.first?.bgmSubjectId == 9801
                || model.isLoading || model.isSoftRefreshing,
            "The previous year's wall must not linger under the new query name"
        )
        await waitFor("2020 wall") { model.subjects.first?.bgmSubjectId == 9801 }
        XCTAssertEqual(model.subjects.map(\.bgmSubjectId), Array(9801...9806))
    }

    func testPauseKeepsWarmSnapshotWithoutWritingStaleUI() async throws {
        let host = app()
        let gate = CatalogFetchGate()
        let model = CatalogLibraryModel(
            app: host,
            fetch: { _, _ in
                let page = try catalogTestPage(Array(9901...9912), total: 12, year: 2023)
                await gate.wait()
                return page
            },
            snapshotsEnabled: true
        )
        model.reload()
        await waitUntil("parked first page") { await gate.parked }
        XCTAssertTrue(model.isLoading)
        model.pause()
        XCTAssertFalse(model.isLoading)
        XCTAssertTrue(model.subjects.isEmpty)
        await gate.release()
        await waitFor("warm snapshot") {
            CatalogLibrarySession.entry(
                from: host.contentStore,
                identity: host.catalogReadIdentity,
                query: .initial
            ) != nil
        }
        XCTAssertTrue(model.subjects.isEmpty, "A paused generation must not paint into the UI")
        XCTAssertNil(host.catalogSubjects["bgm-9901"], "Detached warm must not merge into the live catalog map")
        model.resume()
        XCTAssertEqual(model.subjects.count, 12, "Resume paints the warmed snapshot")
        await waitFor("soft refresh after resume") { !model.isSoftRefreshing || model.subjects.count == 12 }
    }

    func testSoftRefreshFailureKeepsWallAndSetsNotice() async throws {
        let host = app()
        let pages = CatalogTestSource(pages: [
            0: try catalogTestPage(Array(9913...9930), total: 18, year: 2022),
        ])
        let model = CatalogLibraryModel(
            app: host,
            fetch: { req, _ in try await pages.fetch(req) },
            snapshotsEnabled: true
        )
        model.reload()
        await waitFor("first wall") { model.subjects.count == 18 }
        let failing = CatalogLibraryModel(
            app: host,
            fetch: { _, _ in throw CatalogError.unavailable },
            snapshotsEnabled: true
        )
        // Seed the in-memory wall as if the reader already browsed this query.
        failing.resume()
        XCTAssertEqual(failing.subjects.count, 18)
        // Fresh snapshot skips soft; explicit reload force-softs the painted wall.
        failing.reload()
        await waitFor("soft failure notice") { failing.refreshNotice != nil }
        XCTAssertEqual(failing.subjects.count, 18)
        XCTAssertFalse(failing.isLoading)
        XCTAssertNil(failing.error)
    }

    func testPauseResumeWhileWarmStillParkedPaintsWhenReleased() async throws {
        let host = app()
        let gate = CatalogFetchGate()
        let model = CatalogLibraryModel(
            app: host,
            fetch: { _, _ in
                let page = try catalogTestPage(Array(9941...9952), total: 12, year: 2021)
                await gate.wait()
                return page
            },
            snapshotsEnabled: true
        )
        model.reload()
        await waitUntil("parked") { await gate.parked }
        model.pause()
        model.resume()
        XCTAssertTrue(model.subjects.isEmpty, "Warm still in flight must not leave a parallel load")
        await gate.release()
        await waitFor("resume awaiting warm paints") { model.subjects.count == 12 }
        XCTAssertNil(model.error)
        XCTAssertFalse(model.didCancel)
    }

    func testSoftRefreshFailureBlocksLoadMoreAndKeepsMultiPageWall() async throws {
        let source = CatalogTestSource(pages: [
            0: try catalogTestPage(Array(9961...9978), total: 54, year: 2019),
            18: try catalogTestPage(Array(9979...9996), total: 54, year: 2019),
            36: try catalogTestPage(Array(9997...10_014), total: 54, year: 2019),
        ])
        let failSoft = CatalogForceFailGate()
        let wall = CatalogLibraryModel(
            app: app(),
            fetch: { req, force in
                if await failSoft.shouldFail(force) { throw CatalogError.unavailable }
                return try await source.fetch(req)
            },
            snapshotsEnabled: false
        )
        wall.reload()
        await waitFor("page 0") { wall.subjects.count == 18 }
        wall.loadMore()
        await waitFor("page 1") { wall.subjects.count == 36 }
        let attemptsBeforeSoft = await source.attempts
        await failSoft.enable()
        wall.reload() // force soft while wall is present
        await waitFor("soft notice") { wall.refreshNotice != nil }
        XCTAssertEqual(wall.subjects.count, 36, "Soft failure must keep the multi-page wall")
        wall.loadMore()
        XCTAssertEqual(wall.subjects.count, 36, "loadMore stays blocked while refreshNotice is set")
        let attemptsAfterBlocked = await source.attempts
        XCTAssertEqual(attemptsAfterBlocked, attemptsBeforeSoft,
                       "Force soft failure throws before the source; the live pager must not rewind into more pages")
        wall.retry()
        await waitFor("retry still notices") { wall.refreshNotice != nil }
        XCTAssertEqual(wall.subjects.count, 36)
    }
}

private actor CatalogForceFailGate {
    private var enabled = false
    func enable() { enabled = true }
    func shouldFail(_ force: Bool) -> Bool { enabled && force }
}

private actor CatalogTestSource {
    private let pages: [Int: CatalogPage]
    private var failures: Set<Int>
    private(set) var attempts: [Int] = []

    init(pages: [Int: CatalogPage], failures: Set<Int> = []) {
        self.pages = pages
        self.failures = failures
    }

    func fetch(_ request: CatalogLibraryRequest) async throws -> CatalogPage {
        attempts.append(request.offset)
        if failures.remove(request.offset) != nil { throw CatalogError.unavailable }
        guard let page = pages[request.offset] else { throw CatalogError.unavailable }
        return page
    }
}

/// Holds a fetch until the test releases it, so the loading/cancel states can
/// be observed without sleeping on wall-clock timings. Each ``wait`` parks
/// once; ``release`` resumes the current waiter. Call ``passThrough`` when a
/// later fetch in the same test must return immediately.
private actor CatalogFetchGate {
    private(set) var parked = false
    private var passthrough = false
    private var pending: CheckedContinuation<Void, Never>?

    func wait() async {
        if passthrough { return }
        parked = true
        await withCheckedContinuation { pending = $0 }
        parked = false
    }

    func release() {
        pending?.resume()
        pending = nil
    }

    /// Subsequent waits return immediately (reload/retry after an explicit cancel).
    func passThrough() {
        passthrough = true
        release()
    }
}

/// The first request parks on a continuation that ignores cancellation, so the
/// newer conditions complete while the older response is still in flight.
private actor SlowFirstSource {
    private let first: CatalogPage
    private let second: CatalogPage
    private var started = false
    private var pending: CheckedContinuation<Void, Never>?

    init(first: CatalogPage, second: CatalogPage) {
        self.first = first
        self.second = second
    }

    func fetch(_ request: CatalogLibraryRequest) async throws -> CatalogPage {
        switch request {
        case let .search(value) where value.body.filter.air_date?.first == ">=2015-01-01":
            started = true
            await withCheckedContinuation { pending = $0 }
            return first
        default:
            return second
        }
    }

    func waitUntilStarted() async {
        while !started { await Task.yield() }
    }

    func release() {
        pending?.resume()
        pending = nil
    }
}

private func catalogTestPage(_ ids: [Int], total: Int, year: Int) throws -> CatalogPage {
    let json: [String: Any] = ["total": total, "data": ids.map {
        ["id": $0, "type": 2, "name": "Anime \($0)", "name_cn": "番剧 \($0)",
         "date": "\(year)-04-01", "platform": "TV", "eps": 12,
         "rating": ["score": 7.5, "rank": $0]]
    }]
    return try JSONDecoder().decode(CatalogPage.self, from: JSONSerialization.data(withJSONObject: json))
}
