import Foundation
import Testing
@testable import DokiAppCore
import DokiCore

@MainActor
@Suite("Discover freshness gate", .serialized)
struct DiscoverFreshnessGateTests {
    private static var sharedResourcesURL: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("App/SharedResources", isDirectory: true)
    }

    private func makeModel() -> (suite: String, defaults: UserDefaults, model: AppModel) {
        let suite = "com.doki.freshness.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let env = PlatformEnvironment.testing(
            credentials: InMemoryCredentialStore(),
            resourceDirectory: Self.sharedResourcesURL
        )
        let model = AppModel(defaults: defaults, environment: env)
        model.usesFixtures = false
        model.clearDiscoverFreshnessGate()
        return (suite, defaults, model)
    }

    private func subject(_ id: Int, name: String = "Subject") throws -> Subject {
        try JSONDecoder().decode(
            CatalogSubject.self,
            from: Data(#"{"id":\#(id),"type":2,"name":"\#(name)"}"#.utf8)
        ).subject()
    }

    private func staleDate() -> Date {
        Date().addingTimeInterval(-86_400)
    }

    private func writeStaleSnapshots(
        model: AppModel,
        subject: Subject,
        shelf: DiscoveryShelf
    ) throws {
        let snapshot = CatalogSnapshot(
            subjects: [subject.id: subject],
            picks: [subject.id],
            days: [:],
            updatedAt: staleDate(),
            popular: [subject.id],
            popularSource: "homepage-trending-v1",
            schemaVersion: 2
        )
        model.contentStore.writeSync(snapshot, key: "catalog")
        model.contentStore.writeSync(
            DiscoverySnapshot(
                version: 1,
                shelves: [shelf],
                subjects: [subject.id: subject]
            ),
            key: "discovery"
        )
        model.contentStore.writeSync(
            DiscoveryCurationSnapshot(
                version: 1,
                updatedAt: staleDate(),
                studiosAt: staleDate(),
                creatorsAt: staleDate(),
                darkHorseIDs: [subject.id],
                collectionItems: [:],
                studioItems: [:],
                rankingItems: [:],
                creatorAvatars: [:],
                subjects: [subject.id: subject],
                source: model.catalogReadIdentity
            ),
            key: "discovery-curation-v1"
        )
    }

    @Test func staleSnapshotStagesRankingsButHydratesSubjects() throws {
        let (suite, defaults, model) = makeModel()
        defer {
            model.contentStore.clear()
            defaults.removePersistentDomain(forName: suite)
        }
        let hydrated = try subject(42, name: "Hydrated")
        let shelf = DiscoveryShelf(
            kind: .season,
            title: "Stale Season",
            day: DiscoveryPolicy.day(staleDate()),
            picks: [DiscoveryPick(subjectID: hydrated.id, reason: "stale", family: 42)]
        )
        try writeStaleSnapshots(model: model, subject: hydrated, shelf: shelf)

        model.restoreCatalog()
        #expect(model.catalogSubjects[hydrated.id]?.title == "Hydrated")
        #expect(model.catalogPopular.isEmpty)
        #expect(model.stalePopularBackup == [hydrated.id])
        #expect(model.isDiscoverFreshnessGating)

        model.restoreDiscovery()
        #expect(model.catalogSubjects[hydrated.id] != nil)
        #expect(model.discoveryShelves.isEmpty)
        #expect(model.staleDiscoveryShelvesBackup?.map(\.id) == [shelf.id])
        #expect(model.isDiscoverFreshnessGating)

        model.restoreDiscoveryCuration()
        #expect(model.catalogSubjects[hydrated.id] != nil)
        #expect(model.curatedDarkHorseIDs.isEmpty)
        #expect(model.staleDarkHorseBackup == [hydrated.id])
        #expect(model.isDiscoverFreshnessGating)
    }

    @Test func freshSnapshotPublishesImmediatelyAndFixturesNeverGate() throws {
        let (suite, defaults, model) = makeModel()
        defer {
            model.contentStore.clear()
            defaults.removePersistentDomain(forName: suite)
        }
        let hydrated = try subject(55, name: "Fresh")
        let shelf = DiscoveryShelf(
            kind: .season,
            title: "Fresh Season",
            day: DiscoveryPolicy.day(.now),
            picks: [DiscoveryPick(subjectID: hydrated.id, reason: "fresh", family: 55)]
        )
        model.contentStore.writeSync(
            CatalogSnapshot(
                subjects: [hydrated.id: hydrated],
                picks: [hydrated.id],
                days: [:],
                updatedAt: .now,
                popular: [hydrated.id],
                popularSource: "homepage-trending-v1",
                schemaVersion: 2
            ),
            key: "catalog"
        )
        model.contentStore.writeSync(
            DiscoverySnapshot(version: 1, shelves: [shelf], subjects: [hydrated.id: hydrated]),
            key: "discovery"
        )
        model.contentStore.writeSync(
            DiscoveryCurationSnapshot(
                version: 1,
                updatedAt: .now,
                studiosAt: .now,
                creatorsAt: .now,
                darkHorseIDs: [hydrated.id],
                collectionItems: [:],
                studioItems: [:],
                rankingItems: [:],
                creatorAvatars: [:],
                subjects: [hydrated.id: hydrated],
                source: model.catalogReadIdentity
            ),
            key: "discovery-curation-v1"
        )

        model.restoreCatalog()
        model.restoreDiscovery()
        model.restoreDiscoveryCuration()
        #expect(model.catalogPopular == [hydrated.id])
        #expect(model.discoveryShelves.map(\.id) == [shelf.id])
        #expect(model.curatedDarkHorseIDs == [hydrated.id])
        #expect(!model.isDiscoverFreshnessGating)
        #expect(model.stalePopularBackup == nil)
        #expect(model.staleDiscoveryShelvesBackup == nil)
        #expect(model.staleDarkHorseBackup == nil)

        // Fixtures never enable the gate, even when a stale snapshot exists.
        model.usesFixtures = true
        model.contentStore.writeSync(
            CatalogSnapshot(
                subjects: [hydrated.id: hydrated],
                picks: [hydrated.id],
                days: [:],
                updatedAt: staleDate(),
                popular: [hydrated.id],
                popularSource: "homepage-trending-v1",
                schemaVersion: 2
            ),
            key: "catalog"
        )
        model.clearDiscoverFreshnessGate()
        model.restoreCatalog()
        #expect(model.catalogPopular == [hydrated.id])
        #expect(!model.isDiscoverFreshnessGating)
    }

    @Test func activationTimeoutReleasesStagedBackups() async throws {
        let (suite, defaults, model) = makeModel()
        defer {
            model.contentStore.clear()
            defaults.removePersistentDomain(forName: suite)
        }
        let hydrated = try subject(71, name: "Offline")
        let shelf = DiscoveryShelf(
            kind: .season,
            title: "Offline Season",
            day: DiscoveryPolicy.day(.now),
            picks: [DiscoveryPick(subjectID: hydrated.id, reason: "cached", family: 71)]
        )
        model.stalePopularBackup = [hydrated.id]
        model.catalogPopular = []
        model.staleDiscoveryShelvesBackup = [shelf]
        model.discoveryShelves = []
        model.staleDarkHorseBackup = [hydrated.id]
        model.curatedDarkHorseIDs = []
        model.isDiscoverFreshnessGating = true
        model.selectedTab = .settings
        model.hubURLString = ""
        model.lifecycleRefreshSource = model.catalogReadIdentity
        model.defaults.set(Date(), forKey: model.refreshKey(.account))
        model.discoverFreshnessGateWindow = .milliseconds(120)

        await model.refreshAfterActivation(entering: true)
        #expect(model.isDiscoverFreshnessGating)
        try await Task.sleep(for: .milliseconds(260))
        #expect(!model.isDiscoverFreshnessGating)
        #expect(model.catalogPopular == [hydrated.id])
        #expect(model.discoveryShelves.map(\.id) == [shelf.id])
        #expect(model.curatedDarkHorseIDs == [hydrated.id])
        #expect(model.stalePopularBackup == nil)
        #expect(model.staleDiscoveryShelvesBackup == nil)
        #expect(model.staleDarkHorseBackup == nil)
    }

    @Test func freshPopularClearsGateAndDiscardsStaleBackups() async throws {
        let (suite, defaults, model) = makeModel()
        defer {
            model.contentStore.clear()
            defaults.removePersistentDomain(forName: suite)
        }
        let shelf = DiscoveryShelf(
            kind: .season,
            title: "Stale Season",
            day: DiscoveryPolicy.day(staleDate()),
            picks: [DiscoveryPick(subjectID: "bgm-501", reason: "old", family: 501)]
        )
        model.stalePopularBackup = ["bgm-999"]
        model.catalogPopular = []
        model.staleDiscoveryShelvesBackup = [shelf]
        model.discoveryShelves = []
        model.staleDarkHorseBackup = ["bgm-999"]
        model.curatedDarkHorseIDs = []
        model.isDiscoverFreshnessGating = true
        model.hubURLString = ""
        model.bangumiRouteMode = .official

        let transport = FreshPopularTransport()
        model.cachedCatalogClient = (
            "direct|\(model.bangumiRouteMode.rawValue)|\(model.bangumiCustomRoot)",
            CatalogClient(
                routePolicy: .init(configuration: .init(mode: .official), transport: transport),
                cacheIdentity: UUID().uuidString
            )
        )

        await model.refreshPopular()
        #expect(model.popularError == nil)
        #expect(model.catalogPopular == ["bgm-501", "bgm-502"])
        #expect(!model.isDiscoverFreshnessGating)
        #expect(model.stalePopularBackup == nil)
        #expect(model.staleDiscoveryShelvesBackup == nil)
        #expect(model.staleDarkHorseBackup == nil)
        #expect(model.discoveryShelves.isEmpty)
        #expect(model.curatedDarkHorseIDs.isEmpty)
        #expect(DiscoverFreshnessPolicy.isSnapshotFresh(model.lastRefresh, at: .now))
    }

    @Test func popularFailureReleasesStagedBackupsImmediately() async throws {
        let (suite, defaults, model) = makeModel()
        defer {
            model.contentStore.clear()
            defaults.removePersistentDomain(forName: suite)
        }
        let hydrated = try subject(81, name: "Cached")
        let shelf = DiscoveryShelf(
            kind: .season,
            title: "Cached Season",
            day: DiscoveryPolicy.day(.now),
            picks: [DiscoveryPick(subjectID: hydrated.id, reason: "cached", family: 81)]
        )
        model.stalePopularBackup = [hydrated.id]
        model.catalogPopular = []
        model.staleDiscoveryShelvesBackup = [shelf]
        model.discoveryShelves = []
        model.staleDarkHorseBackup = [hydrated.id]
        model.curatedDarkHorseIDs = []
        model.isDiscoverFreshnessGating = true
        model.hubURLString = ""
        model.bangumiRouteMode = .official

        let transport = OfflineFreshnessTransport()
        model.cachedCatalogClient = (
            "direct|\(model.bangumiRouteMode.rawValue)|\(model.bangumiCustomRoot)",
            CatalogClient(
                routePolicy: .init(configuration: .init(mode: .official), transport: transport),
                cacheIdentity: UUID().uuidString
            )
        )

        await model.refreshPopular()
        #expect(model.popularError != nil)
        #expect(!model.isDiscoverFreshnessGating)
        #expect(model.catalogPopular == [hydrated.id])
        #expect(model.discoveryShelves.map(\.id) == [shelf.id])
        #expect(model.curatedDarkHorseIDs == [hydrated.id])
        #expect(model.stalePopularBackup == nil)
        #expect(model.staleDiscoveryShelvesBackup == nil)
        #expect(model.staleDarkHorseBackup == nil)
    }
}

private actor FreshPopularTransport: BangumiTransport {
    func send(_ request: URLRequest) async throws -> BangumiHTTPResult {
        let path = request.url?.path ?? ""
        if path.contains("/p1/trending/subjects") {
            let json = #"{"data":[{"subject":{"id":501,"type":2,"nsfw":false,"name":"Fresh 501"}},{"subject":{"id":502,"type":2,"nsfw":false,"name":"Fresh 502"}}]}"#
            return .init(data: Data(json.utf8), statusCode: 200, headers: ["Content-Type": "application/json"])
        }
        if path.hasSuffix("/v0/subjects/501") {
            let json = #"{"id":501,"type":2,"name":"Fresh 501","name_cn":"新热播 501"}"#
            return .init(data: Data(json.utf8), statusCode: 200, headers: ["Content-Type": "application/json"])
        }
        if path.hasSuffix("/v0/subjects/502") {
            let json = #"{"id":502,"type":2,"name":"Fresh 502","name_cn":"新热播 502"}"#
            return .init(data: Data(json.utf8), statusCode: 200, headers: ["Content-Type": "application/json"])
        }
        return .init(data: Data(#"{"total":0,"data":[]}"#.utf8), statusCode: 200, headers: ["Content-Type": "application/json"])
    }
}

private actor OfflineFreshnessTransport: BangumiTransport {
    func send(_ request: URLRequest) async throws -> BangumiHTTPResult {
        throw URLError(.notConnectedToInternet)
    }
}
