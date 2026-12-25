import Foundation
import Testing
import DokiCore
@testable import DokiAppCore

@MainActor
struct GridRowAlignmentTests {
    private struct StubItem: Identifiable, Equatable {
        let id: Int
    }

    private func makeApp() -> (suite: String, defaults: UserDefaults, app: AppModel) {
        let suite = "doki.grid-row-align.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let app = AppModel(
            defaults: defaults,
            environment: .testing(credentials: InMemoryCredentialStore())
        )
        app.usesFixtures = false
        return (suite, defaults, app)
    }

    nonisolated private static func makeCatalogPage(ids: [Int], total: Int, year: Int = 2024) throws -> CatalogPage {
        let json: [String: Any] = [
            "total": total,
            "data": ids.map {
                [
                    "id": $0,
                    "type": 2,
                    "name": "Anime \($0)",
                    "name_cn": "番剧 \($0)",
                    "date": "\(year)-04-01",
                    "platform": "TV",
                    "eps": 12,
                    "rating": ["score": 7.8, "rank": $0, "total": 500]
                ]
            }
        ]
        return try JSONDecoder().decode(CatalogPage.self, from: JSONSerialization.data(withJSONObject: json))
    }

    private func catalogPage(ids: [Int], total: Int, year: Int = 2024) throws -> CatalogPage {
        try Self.makeCatalogPage(ids: ids, total: total, year: year)
    }

    @Test("Holds trailing remainder while hasMore is true and releases on final page")
    func wholeRowSlicingAcrossPages() {
        let page1 = (1...18).map(StubItem.init)
        let visible1 = GridRowAlignment.visibleItems(page1, columns: 5, hasMore: true)
        #expect(visible1.count == 15)
        #expect(GridRowAlignment.bufferedRemainderCount(totalCount: 18, columns: 5, hasMore: true) == 3)

        let page2 = (1...36).map(StubItem.init)
        let visible2 = GridRowAlignment.visibleItems(page2, columns: 5, hasMore: true)
        #expect(visible2.count == 35)
        #expect(visible2[15].id == 16) // Previously buffered items lead the newly completed row.

        let finalPage = (1...38).map(StubItem.init)
        let visibleFinal = GridRowAlignment.visibleItems(finalPage, columns: 5, hasMore: false)
        #expect(visibleFinal.count == 38)
        #expect(GridRowAlignment.bufferedRemainderCount(totalCount: 38, columns: 5, hasMore: false) == 0)
    }

    @Test("Handles iPhone 3-column client-filtered remainders, sparse results and 1-column lists")
    func edgeCasesNeverHideOnlyRow() {
        // iPhone 3-column grid after client filtering removes 1 entry from 18 -> 17
        #expect(GridRowAlignment.visibleCount(totalCount: 17, columns: 3, hasMore: true) == 15)
        #expect(GridRowAlignment.visibleCount(totalCount: 17, columns: 3, hasMore: false) == 17)

        // Mac 4-column grid with pageSize 30 -> 28 visible, 2 buffered, then 60 -> 60 visible
        #expect(GridRowAlignment.visibleCount(totalCount: 30, columns: 4, hasMore: true) == 28)
        #expect(GridRowAlignment.visibleCount(totalCount: 60, columns: 4, hasMore: true) == 60)

        // Fewer than a single row: always show so wall is never blank
        #expect(GridRowAlignment.visibleCount(totalCount: 2, columns: 5, hasMore: true) == 2)
        #expect(GridRowAlignment.visibleCount(totalCount: 0, columns: 5, hasMore: true) == 0)

        // Single-column list: never trims
        #expect(GridRowAlignment.visibleCount(totalCount: 17, columns: 1, hasMore: true) == 17)
    }

    @Test("nearEndIDs anchors on the last two visible rows rather than buffered remainder")
    func nearEndIDsTargetsVisibleTail() {
        let items = (1...18).map(StubItem.init)
        let visible = GridRowAlignment.visibleItems(items, columns: 5, hasMore: true) // 1...15
        let trigger = GridRowAlignment.nearEndIDs(in: visible, columns: 5, preloadRows: 2)
        // Last 2 rows of 15 items = items 6...15
        #expect(trigger == Set(6...15))
        #expect(!trigger.contains(16))
        #expect(!trigger.contains(18))
    }

    @Test("CatalogLibraryModel auto-continues past heavily filtered page to complete a full row")
    func catalogLibraryAutoContinuesWhenFilteredBelowOneRow() async throws {
        let (suite, defaults, app) = makeApp()
        defer {
            app.catalogDB.clear()
            app.contentStore.clear()
            defaults.removePersistentDomain(forName: suite)
        }
        // Mark 8 of 10 items on page 0 as already followed so only 2 survive client filter.
        app.accountCollectionIDs = Set((1001...1008).map { "bgm-\($0)" })
        let page0 = try catalogPage(ids: Array(1001...1010), total: 20)
        let page1 = try catalogPage(ids: Array(1011...1020), total: 20)

        let model = CatalogLibraryModel(
            app: app,
            fetch: { request, _ in
                request.offset == 0 ? page0 : page1
            },
            snapshotsEnabled: false
        )
        model.setColumns(5)
        model.apply(CatalogLibraryQuery(excludeFollowed: true))

        let deadline = Date().addingTimeInterval(5)
        while Date() < deadline && (model.isLoading || model.subjects.count < 5) {
            try? await Task.sleep(for: .milliseconds(20))
        }
        #expect(model.subjects.count == 12) // 2 from page 0 + 10 from page 1
        #expect(model.lastRequestOffsets == [0, 10])
    }

    @Test("CatalogLibraryModel.nearing fires on the last visible row even with buffered remainder")
    func catalogLibraryNearingUsesVisibleCount() async throws {
        let (suite, defaults, app) = makeApp()
        defer {
            app.catalogDB.clear()
            app.contentStore.clear()
            defaults.removePersistentDomain(forName: suite)
        }
        let page0 = try catalogPage(ids: Array(2001...2018), total: 36)
        let page1 = try catalogPage(ids: Array(2019...2036), total: 36)

        let model = CatalogLibraryModel(
            app: app,
            fetch: { request, _ in
                request.offset == 0 ? page0 : page1
            },
            snapshotsEnabled: false
        )
        model.setColumns(5)
        model.reload()

        let deadline1 = Date().addingTimeInterval(5)
        while Date() < deadline1 && model.subjects.count < 18 {
            try? await Task.sleep(for: .milliseconds(20))
        }
        #expect(model.subjects.count == 18)
        #expect(model.hasMore)

        // Visible items for 5 columns are indices 0...14 (2001...2015).
        // Second-to-last visible row ends at index 9 (bgm-2010), which is within 2 rows of 15.
        model.nearing("catalog-bgm-2010")
        let deadline2 = Date().addingTimeInterval(5)
        while Date() < deadline2 && model.subjects.count < 36 {
            try? await Task.sleep(for: .milliseconds(20))
        }
        #expect(model.subjects.count == 36)
    }

    @Test("DiscoveryBrowseModel accepts raw and prefixed IDs in nearing and realigns on column resize")
    func discoveryBrowseNearingAndColumnResize() async throws {
        let (suite, defaults, app) = makeApp()
        defer {
            app.catalogDB.clear()
            app.contentStore.clear()
            defaults.removePersistentDomain(forName: suite)
        }
        let page0 = try browsePage(ids: Array(3001...3024), total: 48)
        let page1 = try browsePage(ids: Array(3025...3048), total: 48)
        let browser = DiscoveryBrowseModel(app: app, shelfID: "classics", fetch: { req in
            req.offset == 0 ? page0 : page1
        })
        browser.setColumns(5)
        await browser.loadMore()
        #expect(browser.subjects.count == 20) // 24 buffered -> 20 visible + 4 pending

        // Widening to 6 columns releases the 4 pending items into a 4th complete row of 6 (24 total).
        browser.setColumns(6)
        #expect(browser.subjects.count == 24)

        // Raw subject.id (used by Mac & iOS views) must trigger loadMore cleanly.
        let lastID = try #require(browser.subjects.last?.id)
        browser.nearing(lastID)
        let deadline = Date().addingTimeInterval(5)
        while Date() < deadline && browser.subjects.count < 48 {
            try? await Task.sleep(for: .milliseconds(20))
        }
        #expect(browser.subjects.count == 48)
        #expect(!browser.hasMore)
    }

    @Test("AppModel.hasMoreSearchResults tracks offset against total for active query")
    func searchHasMoreTracking() {
        let (suite, defaults, app) = makeApp()
        defer {
            app.catalogDB.clear()
            app.contentStore.clear()
            defaults.removePersistentDomain(forName: suite)
        }
        app.searchQuery = "进击"
        app.completedSearchQuery = "进击"
        app.searchOffset = 24
        app.searchTotal = 60
        #expect(app.hasMoreSearchResults)

        app.searchOffset = 60
        #expect(!app.hasMoreSearchResults)

        app.searchOffset = 24
        app.searchQuery = "其他"
        #expect(!app.hasMoreSearchResults)
    }

    @Test("Hide followed reacts immediately to collection sync and local follow changes")
    func catalogHideFollowedReactsToAccountChanges() async throws {
        let (suite, defaults, app) = makeApp()
        defer {
            app.catalogDB.clear()
            app.contentStore.clear()
            defaults.removePersistentDomain(forName: suite)
        }
        let page = try catalogPage(ids: Array(4001...4006), total: 6)
        let model = CatalogLibraryModel(app: app, fetch: { _, _ in page }, snapshotsEnabled: false)
        model.apply(CatalogLibraryQuery(excludeFollowed: true))
        let deadline = Date().addingTimeInterval(5)
        while Date() < deadline && (model.isLoading || model.subjects.count != 6) {
            try? await Task.sleep(for: .milliseconds(20))
        }
        #expect(model.subjects.count == 6)

        // Collection sync arrives after the wall is already painted.
        app.accountCollectionIDs = ["bgm-4002"]
        #expect(model.subjects.map(\.bgmSubjectId) == [4001, 4003, 4004, 4005, 4006])

        // Local follow mutation hides the row; removing the override restores it.
        app.followOverrides["bgm-4004"] = .watching
        #expect(model.subjects.map(\.bgmSubjectId) == [4001, 4003, 4005, 4006])
        app.followOverrides.removeValue(forKey: "bgm-4004")
        #expect(model.subjects.map(\.bgmSubjectId) == [4001, 4003, 4004, 4005, 4006])

        // Turning the filter off shows every loaded row again.
        var off = model.query
        off.excludeFollowed = false
        model.apply(off)
        let offDeadline = Date().addingTimeInterval(5)
        while Date() < offDeadline && (model.isLoading || model.subjects.count != 6) {
            try? await Task.sleep(for: .milliseconds(20))
        }
        #expect(model.subjects.count == 6)
    }

    @Test("Hide followed keeps auto-continuing past heavily filtered pages instead of a false empty wall")
    func catalogHideFollowedAutoContinuesPastOldThreePageCap() async throws {
        let (suite, defaults, app) = makeApp()
        defer {
            app.catalogDB.clear()
            app.contentStore.clear()
            defaults.removePersistentDomain(forName: suite)
        }
        let followed = Set((5001...5040).map { "bgm-\($0)" })
        app.accountCollectionIDs = followed
        let fetch: CatalogLibraryModel.Fetch = { request, _ in
            let start = 5001 + request.offset
            return try Self.makeCatalogPage(ids: Array(start...(start + 9)), total: 50)
        }
        let model = CatalogLibraryModel(app: app, fetch: fetch, snapshotsEnabled: false)
        model.setColumns(5)
        model.apply(CatalogLibraryQuery(excludeFollowed: true))
        let deadline = Date().addingTimeInterval(5)
        while Date() < deadline && (model.isLoading || model.subjects.isEmpty) {
            try? await Task.sleep(for: .milliseconds(20))
        }
        #expect(model.subjects.map(\.bgmSubjectId) == Array(5041...5050))
        #expect(model.lastRequestOffsets == [0, 10, 20, 30, 40])
    }

    @Test("Snapshot paint re-applies the live follow filter")
    func catalogSnapshotPaintAppliesFollowFilter() async throws {
        let (suite, defaults, host) = makeApp()
        defer {
            host.catalogDB.clear()
            host.contentStore.clear()
            defaults.removePersistentDomain(forName: suite)
        }
        let query = CatalogLibraryQuery(excludeFollowed: true)
        let seed = CatalogLibraryModel(
            app: host,
            fetch: { _, _ in try Self.makeCatalogPage(ids: Array(6001...6006), total: 6) },
            snapshotsEnabled: true
        )
        seed.apply(query)
        let seeded = Date().addingTimeInterval(5)
        while Date() < seeded && (seed.isLoading || seed.subjects.count != 6) {
            try? await Task.sleep(for: .milliseconds(20))
        }
        #expect(seed.subjects.count == 6)

        host.accountCollectionIDs = ["bgm-6002"]
        let cold = CatalogLibraryModel(
            app: host,
            fetch: { _, _ in
                try Self.makeCatalogPage(ids: Array(6001...6006), total: 6)
            },
            snapshotsEnabled: true
        )
        cold.apply(query)
        #expect(cold.subjects.map(\.bgmSubjectId) == [6001, 6003, 6004, 6005, 6006])
        let settled = Date().addingTimeInterval(5)
        while Date() < settled && cold.isLoading {
            try? await Task.sleep(for: .milliseconds(20))
        }
        #expect(cold.subjects.map(\.bgmSubjectId) == [6001, 6003, 6004, 6005, 6006])
    }

    private func browsePage(ids: [Int], total: Int) throws -> DiscoveryBrowsePage {
        let json: [String: Any] = [
            "total": total,
            "data": ids.map {
                [
                    "id": $0,
                    "type": 2,
                    "name": "Classic \($0)",
                    "name_cn": "经典 \($0)",
                    "date": "2010-01-01",
                    "platform": "TV",
                    "eps": 12,
                    "rating": ["score": 8.4, "rank": $0, "total": 5000],
                    "collection": ["collect": 8000, "doing": 500, "wish": 1200]
                ]
            }
        ]
        let page = try JSONDecoder().decode(CatalogPage.self, from: JSONSerialization.data(withJSONObject: json))
        let candidates = page.data.map { DiscoveryCandidate(subject: $0, relations: []) }
        return DiscoveryBrowsePage(source: page, candidates: candidates)
    }
}
