import Foundation
import Testing
@testable import DokiAppCore
import DokiCore
import DokiDanmaku
import DokiPlayback

private final class RecordingSnapshotWriter: SharedSnapshotWriter, @unchecked Sendable {
    private let lock = NSLock()
    private(set) var recordedSnapshots: [TopShelfSnapshot] = []

    @discardableResult
    func saveTopShelfSnapshot(_ snapshot: TopShelfSnapshot) -> Bool {
        lock.lock()
        recordedSnapshots.append(snapshot)
        lock.unlock()
        return true
    }

    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return recordedSnapshots.count
    }
}

@MainActor
@Suite("DokiAppCore macOS host tests", .serialized)
struct AppCoreHostTests {
    private static var sharedResourcesURL: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // DokiAppCoreTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // DokiAppCore
            .deletingLastPathComponent() // Packages
            .deletingLastPathComponent() // repo root
            .appendingPathComponent("App/SharedResources", isDirectory: true)
    }

    private static func makeIsolatedDefaults() -> (suiteName: String, defaults: UserDefaults) {
        let suiteName = "com.doki.appcore.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        return (suiteName, defaults)
    }

    @Test func appModelLoadsMaintainedSourcesAndDemoMediaFromSharedResources() {
        let (suiteName, defaults) = Self.makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let credentials = InMemoryCredentialStore()
        let env = PlatformEnvironment.testing(
            credentials: credentials,
            resourceDirectory: Self.sharedResourcesURL
        )
        let model = AppModel(defaults: defaults, environment: env)

        #expect(model.maintainedRules.isEmpty)
        #expect(model.onlineRules.isEmpty)
        #expect(model.needsSourceSubscriptionSetup)
        #expect(model.environment.clientTokenName == DokiClientIdentity.defaultTokenName)

        let demoURL = model.demoMediaURL
        #expect(demoURL != nil)
        if let demoURL {
            #expect(demoURL.lastPathComponent == "doki-demo-24min.mp4")
            #expect(FileManager.default.fileExists(atPath: demoURL.path))
        }
    }

    @Test func inMemoryCredentialStoreIsolatesTokensNamespacesAndServices() throws {
        let (suiteName, defaults) = Self.makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = InMemoryCredentialStore()
        let env = PlatformEnvironment.testing(
            credentials: store,
            resourceDirectory: Self.sharedResourcesURL
        )
        let model = AppModel(defaults: defaults, environment: env)

        #expect(store.bangumiToken == nil)
        #expect(!model.permitsAppContent)

        try store.save(Data("host-test-bangumi-token-001".utf8), name: "bangumi")
        model.bangumiCredentialRevision &+= 1
        #expect(store.bangumiToken == "host-test-bangumi-token-001")
        #expect(model.permitsAppContent)

        store.testingNamespace = "secondary-suite"
        #expect(store.bangumiToken == nil)
        try store.save(Data("isolated-token-002".utf8), name: "bangumi")
        #expect(store.bangumiToken == "isolated-token-002")
        #expect(store.clearAll())
        #expect(store.bangumiToken == nil)

        store.testingNamespace = nil
        #expect(store.bangumiToken == "host-test-bangumi-token-001")

        let creds = ServiceCredentials(
            tmdb: "fixture-tmdb-read-token",
            dandanID: "fixture-app-id",
            dandanSecret: "fixture-app-secret"
        )
        try store.save(JSONEncoder().encode(creds), name: "services")
        let decoded = store.services(importProvisioning: false)
        #expect(decoded.hasTMDB)
        #expect(decoded.hasDanmaku)
        #expect(decoded == creds)

        store.clear("bangumi")
        model.bangumiCredentialRevision &+= 1
        #expect(store.bangumiToken == nil)
        #expect(!model.permitsAppContent)

        model.accountSessionExpired = true
        #expect(!model.isBangumiSignedIn)
    }

    @Test func storedBuiltInRelayHostFallsBackToTheEmbeddedRelayKey() throws {
        let (suiteName, defaults) = Self.makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        TMDBImageRoute.configureRelay(host: nil, accessKey: nil)
        defer { TMDBImageRoute.configureRelay(host: nil, accessKey: nil) }

        let store = InMemoryCredentialStore()
        try store.save(
            JSONEncoder().encode(ServiceCredentials(
                tmdb: "real-tmdb-token", dandanID: "", dandanSecret: ""
            )),
            name: "services"
        )
        defaults.set("tmdb.relay.example", forKey: "doki.tmdb.relay-host.v1")
        let builtIn = DokiBuiltInConfig(
            profile: .personal,
            tmdbRelayHost: "tmdb.relay.example",
            tmdbRelayKey: "built-in-relay-key"
        )
        let model = AppModel(
            defaults: defaults,
            environment: PlatformEnvironment.testing(credentials: store, builtInConfig: builtIn)
        )

        #expect(model.directTMDB != nil)
        #expect(model.tmdbRelayHost == "tmdb.relay.example")
        #expect(TMDBImageRoute.relayHost == "tmdb.relay.example")
        #expect(TMDBImageRoute.relayAccessKey == "built-in-relay-key")
    }

    @Test func customRelayHostWithoutAKeyDoesNotBorrowTheEmbeddedKey() throws {
        let (suiteName, defaults) = Self.makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        TMDBImageRoute.configureRelay(host: nil, accessKey: nil)
        defer { TMDBImageRoute.configureRelay(host: nil, accessKey: nil) }

        let store = InMemoryCredentialStore()
        try store.save(
            JSONEncoder().encode(ServiceCredentials(
                tmdb: "real-tmdb-token", dandanID: "", dandanSecret: ""
            )),
            name: "services"
        )
        defaults.set("custom.relay.example", forKey: "doki.tmdb.relay-host.v1")
        let builtIn = DokiBuiltInConfig(
            profile: .personal,
            tmdbRelayHost: "tmdb.relay.example",
            tmdbRelayKey: "built-in-relay-key"
        )
        let model = AppModel(
            defaults: defaults,
            environment: PlatformEnvironment.testing(credentials: store, builtInConfig: builtIn)
        )

        #expect(model.directTMDB != nil)
        #expect(TMDBImageRoute.relayHost == "custom.relay.example")
        #expect(TMDBImageRoute.relayAccessKey == nil)
    }

    @Test func progressAndFollowOverridesPersistAcrossReload() throws {
        let (suiteName, defaults) = Self.makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let env = PlatformEnvironment.testing(
            credentials: InMemoryCredentialStore(),
            resourceDirectory: Self.sharedResourcesURL
        )
        let model = AppModel(defaults: defaults, environment: env)
        let subject = try #require(model.library.subjects.first)
        let episode = try #require(model.library.episodes(for: subject).first)

        model.setFollowState(subject, state: .completed)
        let route = PlaybackRoute(
            subject: subject,
            episode: episode,
            sourceID: "host-test-source",
            startAtSeconds: 0
        )
        model.playerRoute = route
        model.recordPlayback(route: route, position: 345.0, duration: 1440.0, reason: .pause)
        model.playerRoute = nil
        model.flushPendingWritesWithoutSync()

        let reloadedEnv = PlatformEnvironment.testing(
            credentials: InMemoryCredentialStore(),
            resourceDirectory: Self.sharedResourcesURL
        )
        let reloaded = AppModel(defaults: defaults, environment: reloadedEnv)

        let savedPosition = try #require(reloaded.progress(for: episode.id))
        #expect(savedPosition.positionSeconds == 345.0)
        #expect(savedPosition.durationSeconds == 1440.0)
        #expect(reloaded.followOverrides[subject.id] == .completed)
    }

    @Test func sourceReplacementPrerollsBeforeChangingItemAndKeepsPausedPosition() async throws {
        let sample = Self.sharedResourcesURL.appendingPathComponent("DemoMedia/doki-demo-24min.mp4")
        let player = PlayerViewModel()
        defer { player.stop() }
        player.load(url: sample, startAt: 120, durationHint: 1440) { _, _, _ in }
        try await waitForPlayback { player.phase == .playing }
        player.pause()
        let oldItem = try #require(player.player.currentItem)
        let position = player.playbackPosition

        var rejected = false
        player.load(url: sample.appendingPathExtension("missing"), startAt: 0, durationHint: 1440,
            sourceReplacement: .init(start: .resume, onCannotResume: { Issue.record("Expected a compatible timeline") }, onInstall: {
                Issue.record("A missing file must not replace the active item")
            }, onFailure: { message in rejected = message != nil })) { _, _, _ in }
        try await waitForPlayback { rejected }
        #expect(player.player.currentItem === oldItem)
        #expect(player.phase == .paused)

        var installed = false
        player.load(url: sample, startAt: 0, durationHint: 1440,
            sourceReplacement: .init(start: .resume, onCannotResume: { Issue.record("Expected a compatible timeline") }, onInstall: { installed = true }, onFailure: { message in
                Issue.record("Expected prepared replacement: \(message ?? "cancelled")")
            })) { _, _, _ in }
        try await waitForPlayback { installed && player.phase == .paused }
        #expect(player.player.currentItem !== oldItem)
        #expect(abs(player.playbackPosition - position) < 0.5)
    }

    @Test func sourceReplacementRequiresConfirmationAndKeepsOriginalClock() async throws {
        let sample = Self.sharedResourcesURL.appendingPathComponent("DemoMedia/doki-demo-24min.mp4")
        let player = PlayerViewModel()
        defer { player.stop() }
        player.load(url: sample, startAt: 165, durationHint: 1440) { _, _, _ in }
        try await waitForPlayback { player.phase == .playing }
        player.pause()
        let oldItem = try #require(player.player.currentItem)
        let position = player.playbackPosition

        var needsConfirmation = false
        player.load(url: sample, startAt: 0, durationHint: 1440, sourceReplacement: .init(
            start: .confirmRestart,
            onCannotResume: { needsConfirmation = true },
            onInstall: { Issue.record("Unconfirmed restart replaced the active item") },
            onFailure: { _ in Issue.record("Expected a restart choice") }
        )) { _, _, _ in }
        try await waitForPlayback { needsConfirmation }
        #expect(player.player.currentItem === oldItem)
        #expect(abs(player.playbackPosition - position) < 0.5)
        #expect(player.phase == .paused)
        #expect(PlayerViewModel.sourceSwitchResumePosition(165, oldDuration: 6770, newDuration: 6773) == 165)
        #expect(PlayerViewModel.sourceSwitchResumePosition(165, oldDuration: 6770, newDuration: 6790) == nil)
        #expect(PlayerViewModel.sourceSwitchResumePosition(165, oldDuration: 6770, newDuration: .nan) == nil)
        #expect(PlayerViewModel.sourceSwitchResumePosition(6772, oldDuration: 6770, newDuration: 6773) == nil)
    }

    @Test func pausedSeekNearEndDoesNotAttestWatchButNaturalEndDoes() async throws {
        let sample = Self.sharedResourcesURL.appendingPathComponent("DemoMedia/doki-demo-24min.mp4")
        let player = PlayerViewModel()
        defer { player.stop() }
        var checkpoints: [PlaybackCheckpointReason] = []
        player.load(url: sample, startAt: 0, durationHint: 1440) { _, _, reason in checkpoints.append(reason) }
        try await waitForPlayback { player.phase == .playing }

        player.pause()
        let sought = await player.seek(to: player.duration - 1.5)
        try #require(sought)
        player.pause()
        #expect(checkpoints.contains(.seek))
        #expect(!checkpoints.contains(.watched))
        #expect(!checkpoints.contains(.ended))

        player.play()
        try await waitForPlayback { checkpoints.contains(.ended) }
        #expect(checkpoints.contains(.watched))
    }

    @Test func playbackEndCancelsPendingSeekAndPublishesEndedCheckpointOnce() async throws {
        let sample = Self.sharedResourcesURL.appendingPathComponent("DemoMedia/doki-demo-24min.mp4")
        let player = PlayerViewModel()
        defer { player.stop() }
        var checkpoints: [(position: Double, reason: PlaybackCheckpointReason)] = []
        player.load(url: sample, startAt: 0, durationHint: 1440) { position, _, reason in
            checkpoints.append((position, reason))
        }
        try await waitForPlayback { player.phase == .playing }

        // Arm the 120ms coalesced seek, then deliver the natural end event before
        // its Task can call AVPlayer.seek. The end must win and stay `.ended`.
        _ = player.seekBy(30)
        player.finish()
        try await Task.sleep(for: .milliseconds(280))
        #expect(player.phase == .ended)
        #expect(player.isPlaying == false)
        #expect(player.playWhenReady == false)
        #expect(checkpoints.filter { $0.reason == .ended }.count == 1)
        #expect(!checkpoints.contains { $0.reason == .seek && $0.position > 20 })

        // A second end notification is idempotent.
        player.finish()
        #expect(checkpoints.filter { $0.reason == .ended }.count == 1)
    }

    @Test func completedRouteWithoutEpisodeCacheWaitsForItsOwnAccountAndWritesAfterReauth() async throws {
        let (suiteName, defaults) = Self.makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let credentials = InMemoryCredentialStore()
        try credentials.save(Data("synthetic-offline-account-token".utf8), name: "bangumi")
        let model = AppModel(defaults: defaults, environment: .testing(credentials: credentials))
        model.usesFixtures = false
        model.demoAccountID = nil
        model.cachedAccount = .init(id: 73, username: "fixture", nickname: "fixture", avatar: nil)
        model.activateDirectAccountScope(73)
        model.accountSessionExpired = true
        let route = PlaybackRoute(
            episodeID: "bgm-ep-19", subjectID: "bgm-8", subjectTitle: "Fixture",
            episodeNumber: 2, episodeTitle: "Two", sourceID: "test-line", sourceDisplayName: "Fixture",
            startAtSeconds: 0, durationSeconds: 1400,
            mediaURL: URL(fileURLWithPath: "/fixture.mp4")
        )
        model.playerRoute = route
        #expect(model.episode(id: route.episodeID) == nil)
        model.recordPlayback(route: route, position: 1390, duration: 1400, reason: .pause)
        #expect(model.syncQueue.items.isEmpty)
        #expect(model.playbackHistoryItems.first?.watched == false)

        model.recordPlayback(route: route, position: 1400, duration: 1400, reason: .ended)
        #expect(model.syncQueue.items.first?.entity == "episode:19")
        #expect(model.syncQueue.items.first?.parent == "subject:8")
        #expect(model.syncQueue.items.first?.scope == "direct:73")
        let saved = try #require(defaults.data(forKey: "doki.sync.queue.v1"))
        #expect(try JSONDecoder().decode(AccountIntentQueue.self, from: saved).items.count == 1)

        model.directAccount = DirectBangumiClient(http: DirectHTTP { request, _ in
            #expect(request.httpMethod == "PATCH")
            #expect(request.url?.path == "/v0/users/-/collections/8/episodes")
            return .init(data: Data(), status: 204, url: request.url!)
        })
        await model.flushSyncIntents()
        #expect(model.syncQueue.items.count == 1)
        model.activateDirectAccountScope(81)
        model.accountSessionExpired = false
        await model.flushSyncIntents()
        #expect(model.syncQueue.items.count == 1)
        model.activateDirectAccountScope(73)
        await model.flushSyncIntents()
        #expect(model.syncQueue.items.isEmpty)
        #expect(model.remoteEpisodeStates[route.episodeID] == true)
    }

    private func waitForPlayback(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(10)
        while !condition(), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(40))
        }
        try #require(condition())
    }

    @Test func fullBackupV2RoundTripAndSnapshotWriter() throws {
        let (sourceSuite, sourceDefaults) = Self.makeIsolatedDefaults()
        let (targetSuite, targetDefaults) = Self.makeIsolatedDefaults()
        defer {
            sourceDefaults.removePersistentDomain(forName: sourceSuite)
            targetDefaults.removePersistentDomain(forName: targetSuite)
        }

        let sourceModel = AppModel(
            defaults: sourceDefaults,
            environment: .testing(
                credentials: InMemoryCredentialStore(),
                resourceDirectory: Self.sharedResourcesURL
            )
        )
        sourceModel.appearanceMode = .light
        sourceModel.pureBlackDark = true
        sourceModel.visualEffectsLevel = .minimal
        sourceModel.danmakuPreferences = DanmakuPreferences(
            enabled: true,
            density: .dense,
            fontScale: 1.2,
            opacity: 0.7,
            area: .half,
            offsetSeconds: 1.5
        )
        sourceModel.playbackPreferences = PlaybackPreferences(
            opEdSkipSeconds: 90,
            defaultPlaybackSpeed: 1.5,
            matchContentFrameRate: false,
            autoPlayNext: true
        )
        sourceModel.sourceSelectionPreferences = SourceSelectionPreferences(
            orderedRuleIDs: ["sample-rule-a", "sample-rule-b"],
            resolution: .p1080,
            channel: .chineseSubtitle,
            demotedMediaHosts: ["slow.example"]
        )
        sourceModel.followOverrides["bgm-424242"] = .watching
        sourceModel.manualWatchOverrides["bgm-ep-123"] = true

        let subject = try #require(sourceModel.library.subjects.first)
        let episode = try #require(sourceModel.library.episodes(for: subject).first)
        let route = PlaybackRoute(subject: subject, episode: episode, sourceID: "backup-source", startAtSeconds: 0)
        sourceModel.playerRoute = route
        sourceModel.recordPlayback(route: route, position: 512.0, duration: 1440.0, reason: .pause)
        sourceModel.playerRoute = nil
        sourceModel.flushPendingWritesWithoutSync()

        let exportedData = try sourceModel.exportFullBackupData()

        let snapshotWriter = RecordingSnapshotWriter()
        let targetModel = AppModel(
            defaults: targetDefaults,
            environment: .testing(
                credentials: InMemoryCredentialStore(),
                resourceDirectory: Self.sharedResourcesURL,
                snapshotWriter: snapshotWriter
            )
        )
        try targetModel.importFullBackupData(exportedData)

        #expect(targetModel.appearanceMode == .light)
        #expect(targetModel.pureBlackDark == true)
        #expect(targetModel.visualEffectsLevel == .minimal)
        #expect(targetModel.danmakuPreferences.enabled == true)
        #expect(targetModel.danmakuPreferences.density == .dense)
        #expect(targetModel.danmakuPreferences.area == .half)
        #expect(targetModel.danmakuPreferences.offsetSeconds == 1.5)
        #expect(targetModel.playbackPreferences.opEdSkipSeconds == 90)
        #expect(targetModel.playbackPreferences.defaultPlaybackSpeed == 1.5)
        #expect(targetModel.playbackPreferences.autoPlayNext == true)
        #expect(targetModel.sourceSelectionPreferences.orderedRuleIDs == ["sample-rule-a", "sample-rule-b"])
        #expect(targetModel.sourceSelectionPreferences.resolution == .p1080)
        #expect(targetModel.sourceSelectionPreferences.channel == .chineseSubtitle)
        #expect(targetModel.followOverrides["bgm-424242"] == .watching)
        #expect(targetModel.manualWatchOverrides["bgm-ep-123"] == true)
        #expect(targetModel.progress(for: episode.id)?.positionSeconds == 512.0)
        #expect(snapshotWriter.count >= 1)
    }

    @Test func loadingAnimationStylePersistsAndBacksUpWithLegacyCompatibility() throws {
        let (sourceSuite, sourceDefaults) = Self.makeIsolatedDefaults()
        let (targetSuite, targetDefaults) = Self.makeIsolatedDefaults()
        let (legacySuite, legacyDefaults) = Self.makeIsolatedDefaults()
        defer {
            sourceDefaults.removePersistentDomain(forName: sourceSuite)
            targetDefaults.removePersistentDomain(forName: targetSuite)
            legacyDefaults.removePersistentDomain(forName: legacySuite)
        }

        let environment = PlatformEnvironment.testing(
            credentials: InMemoryCredentialStore(),
            resourceDirectory: Self.sharedResourcesURL
        )

        let writer = AppModel(defaults: sourceDefaults, environment: environment)
        #expect(writer.loadingAnimationStyle == .prism)
        writer.loadingAnimationStyle = .classic
        #expect(sourceDefaults.string(forKey: "doki.appearance.loadingAnimationStyle.v1") == "classic")

        let reloaded = AppModel(defaults: sourceDefaults, environment: environment)
        #expect(reloaded.loadingAnimationStyle == .classic)

        let backup = try writer.exportFullBackupData()
        let restored = AppModel(defaults: targetDefaults, environment: environment)
        #expect(restored.loadingAnimationStyle == .prism)
        try restored.importFullBackupData(backup)
        #expect(restored.loadingAnimationStyle == .classic)

        // Backups written before the loading preference existed must decode cleanly.
        var object = try #require(JSONSerialization.jsonObject(with: backup) as? [String: Any])
        object.removeValue(forKey: "loadingAnimationStyle")
        let legacyData = try JSONSerialization.data(withJSONObject: object)

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let legacyArchive = try decoder.decode(DokiBackupArchive.self, from: legacyData)
        #expect(legacyArchive.loadingAnimationStyle == nil)

        let legacyModel = AppModel(defaults: legacyDefaults, environment: environment)
        try legacyModel.importFullBackupData(legacyData)
        #expect(legacyModel.loadingAnimationStyle == .prism)
    }

    @Test func sharedModelsInstantiateOnMacHost() async {
        let playerVM = PlayerViewModel()
        #expect(playerVM.phase == .idle)
        #expect(playerVM.isPlaying == false)

        let networkState = NetworkState()
        _ = networkState.online

        // Legacy "balanced" visual effects value maps safely to .standard.
        #expect(DokiVisualEffectsLevel.fromStoredRawValue("balanced") == .standard)
        #expect(DokiDeepLink.parse(URL(string: "doki://tab/calendar")!) == .tab("calendar"))

        let checker = ServiceConnectionCheckModel(timeout: 5)
        #expect(checker.state(.tmdb) == .idle)

        let expectedRevision = 1
        checker.check(
            .tmdb,
            revision: expectedRevision,
            currentRevision: { expectedRevision },
            operation: { .passed("OK") }
        )
        for _ in 0..<40 {
            if case .result = checker.state(.tmdb) { break }
            try? await Task.sleep(for: .milliseconds(25))
        }
        if case .result(let result) = checker.state(.tmdb) {
            #expect(result.isSuccess)
        } else {
            Issue.record("Expected passed ServiceCheckResult, got \(checker.state(.tmdb))")
        }

        checker.invalidate()
        #expect(checker.state(.tmdb) == .idle)
    }

    @Test func discoverPopularShelfShowsHonestTopTenAndCuratedHero() throws {
        let (suiteName, defaults) = Self.makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let model = AppModel(
            defaults: defaults,
            environment: .testing(
                credentials: InMemoryCredentialStore(),
                resourceDirectory: Self.sharedResourcesURL
            )
        )
        model.usesFixtures = false
        for rank in 1...16 {
            let payload = Data(#"{"id":\#(rank),"type":2,"name":"Popular \#(rank)"}"#.utf8)
            let subject = try JSONDecoder().decode(CatalogSubject.self, from: payload).subject()
            model.catalogSubjects[subject.id] = subject
        }
        model.popularIsProvisional = false
        model.catalogPopular = (1...16).map { "bgm-\($0)" }

        #expect(model.discoverHeroSubjects.map(\.id) == (1...6).map { "bgm-\($0)" })
        #expect(model.discoverHeroBadge(for: "bgm-1") == "全站热播 #1")
        #expect(model.discoverPopularShelfSubjects.map(\.id) == (1...10).map { "bgm-\($0)" })
    }

    @Test func legacyServiceCredentialsDecodeAndTMDBRelayPersistsAndResets() throws {
        defer { TMDBImageRoute.configureRelay(host: nil, accessKey: nil) }
        let legacyJSON = Data(#"{"tmdb":"tok-1","dandanID":"id-1","dandanSecret":"sec-1"}"#.utf8)
        let decoded = try JSONDecoder().decode(ServiceCredentials.self, from: legacyJSON)
        #expect(decoded.tmdb == "tok-1")
        #expect(decoded.dandanID == "id-1")
        #expect(decoded.dandanSecret == "sec-1")
        #expect(decoded.tmdbRelayKey == "")

        let (suiteName, defaults) = Self.makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = InMemoryCredentialStore()
        let model = AppModel(
            defaults: defaults,
            environment: .testing(credentials: store, resourceDirectory: Self.sharedResourcesURL)
        )
        try model.saveTMDBToken("tmdb-token-1")
        #expect(model.tmdbRelaySummary == "官方直连")

        #expect(throws: (any Error).self) {
            try model.saveTMDBRelay(host: "http://bad.example.com", accessKey: "k1")
        }
        try model.saveTMDBRelay(host: "https://TMDB.EXAMPLE.COM/", accessKey: "relay-k1")
        #expect(model.tmdbRelayHost == "tmdb.example.com")
        #expect(model.tmdbRelaySummary == "tmdb.example.com")
        #expect(model.serviceCredentials.tmdbRelayKey == "relay-k1")
        #expect(TMDBImageRoute.relayHost == "tmdb.example.com")
        #expect(TMDBImageRoute.relayAccessKey == "relay-k1")

        // Blank key keeps the previously stored relay key.
        try model.saveTMDBRelay(host: "tmdb2.example.com", accessKey: "  ")
        #expect(model.tmdbRelayHost == "tmdb2.example.com")
        #expect(model.serviceCredentials.tmdbRelayKey == "relay-k1")

        // Clearing host resets back to official direct TMDB.
        try model.saveTMDBRelay(host: "", accessKey: "")
        #expect(model.tmdbRelayHost == "")
        #expect(model.tmdbRelaySummary == "官方直连")
        #expect(model.serviceCredentials.tmdbRelayKey == "")
        #expect(TMDBImageRoute.relayHost == nil)
    }

    @Test func builtInPersonalAndPublicProfilesPrecedenceOverrideAndRevert() throws {
        defer { TMDBImageRoute.configureRelay(host: nil, accessKey: nil) }
        let personal = DokiBuiltInConfig(
            profile: .personal,
            tmdbRelayHost: "tmdb.example.com",
            tmdbRelayKey: "personal-key",
            danmakuRelayHost: "dandan.example.com",
            danmakuRelayKey: "personal-key",
            bangumiCustomRoot: "bgm.example.com",
            progressSyncServerURL: "http://10.0.0.10:8790",
            progressSyncToken: "personal-sync-token"
        )
        let (suite1, defaults1) = Self.makeIsolatedDefaults()
        defer { defaults1.removePersistentDomain(forName: suite1) }
        let model = AppModel(
            defaults: defaults1,
            environment: .testing(
                credentials: InMemoryCredentialStore(),
                resourceDirectory: Self.sharedResourcesURL,
                builtInConfig: personal
            )
        )
        #expect(model.tmdbConfigurationState == .builtIn)
        #expect(model.danmakuConfigurationState == .builtIn)
        #expect(model.servicesConfigurationSummary == "已内置服务")
        #expect(model.tmdbRelaySummary == "内置云端加速")
        #expect(TMDBImageRoute.relayHost == "tmdb.example.com")
        #expect(TMDBImageRoute.relayAccessKey == "personal-key")
        #expect(model.bangumiRouteMode == .cloud)
        #expect(model.bangumiCustomRoot == "")
        #expect(model.hasBuiltInBangumiRoot == true)
        #expect(model.isUsingBuiltInBangumiRoot == true)
        #expect(model.effectiveBangumiCustomRoot == "bgm.example.com")
        #expect(model.bangumiRouteLabel == "内置云端加速")
        #expect(model.bangumiAccelerationSummary == "内置云端加速")
        #expect(model.progressSyncConfig.isEnabled)
        #expect(model.progressSyncConfig.serverURL == "http://10.0.0.10:8790")
        #expect(model.savedProgressSyncToken() == "personal-sync-token")
        // Built-in sync token is scoped strictly to matching server URL.
        #expect(model.savedProgressSyncToken(forServerURL: "http://evil.example.com:8790") == nil)

        // Custom Bangumi root overrides built-in, and clearing reverts cleanly.
        model.bangumiCustomRoot = "my.relay.example"
        #expect(model.isUsingBuiltInBangumiRoot == false)
        #expect(model.effectiveBangumiCustomRoot == "my.relay.example")
        #expect(model.bangumiRouteLabel == "自建 my.relay.example")
        #expect(model.bangumiAccelerationSummary == "自建 my.relay.example")
        model.bangumiCustomRoot = ""
        #expect(model.isUsingBuiltInBangumiRoot == true)
        #expect(model.effectiveBangumiCustomRoot == "bgm.example.com")
        #expect(model.bangumiRouteLabel == "内置云端加速")

        // Legacy Personal persisted state (.custom + built-in domain) migrates seamlessly to .cloud + built-in.
        let (suiteLegacy, defaultsLegacy) = Self.makeIsolatedDefaults()
        defer { defaultsLegacy.removePersistentDomain(forName: suiteLegacy) }
        defaultsLegacy.set("custom", forKey: "doki.bangumi.route.v1")
        defaultsLegacy.set("bgm.example.com", forKey: "doki.bangumi.mirror.v1")
        let migratedModel = AppModel(
            defaults: defaultsLegacy,
            environment: .testing(
                credentials: InMemoryCredentialStore(),
                resourceDirectory: Self.sharedResourcesURL,
                builtInConfig: personal
            )
        )
        #expect(migratedModel.bangumiRouteMode == .cloud)
        #expect(migratedModel.bangumiCustomRoot == "")
        #expect(migratedModel.isUsingBuiltInBangumiRoot == true)
        #expect(migratedModel.bangumiRouteLabel == "内置云端加速")

        // User-chosen distinct custom root is NOT overwritten by migration.
        let (suiteUser, defaultsUser) = Self.makeIsolatedDefaults()
        defer { defaultsUser.removePersistentDomain(forName: suiteUser) }
        defaultsUser.set("custom", forKey: "doki.bangumi.route.v1")
        defaultsUser.set("user.custom.example", forKey: "doki.bangumi.mirror.v1")
        let preservedUserModel = AppModel(
            defaults: defaultsUser,
            environment: .testing(
                credentials: InMemoryCredentialStore(),
                resourceDirectory: Self.sharedResourcesURL,
                builtInConfig: personal
            )
        )
        #expect(preservedUserModel.bangumiRouteMode == .cloud)
        #expect(preservedUserModel.bangumiCustomRoot == "user.custom.example")
        #expect(preservedUserModel.isUsingBuiltInBangumiRoot == false)
        #expect(preservedUserModel.bangumiRouteLabel == "自建 user.custom.example")

        // Custom credentials override built-in and move state to .saved.
        try model.saveTMDBToken("custom-tmdb-tok")
        try model.saveDanmakuCredentials(appID: "custom-id", secret: "custom-secret")
        #expect(model.tmdbConfigurationState == .saved)
        #expect(model.danmakuConfigurationState == .saved)
        #expect(model.servicesConfigurationSummary == "已配置 2/2")
        #expect(TMDBImageRoute.relayHost == nil)

        // Clearing overrides cleanly falls back to .builtIn.
        try model.clearTMDBCredentials()
        try model.clearDanmakuCredentials()
        #expect(model.tmdbConfigurationState == .builtIn)
        #expect(model.danmakuConfigurationState == .builtIn)
        #expect(TMDBImageRoute.relayHost == "tmdb.example.com")

        // Public profile never activates home SyncServer or Bangumi root unless configured.
        let publicCfg = DokiBuiltInConfig(
            profile: .public,
            tmdbRelayHost: "tmdb.example.com",
            tmdbRelayKey: "public-key",
            danmakuRelayHost: "dandan.example.com",
            danmakuRelayKey: "public-key",
            progressSyncServerURL: "http://10.0.0.10:8790",
            progressSyncToken: "should-be-stripped"
        )
        let (suite2, defaults2) = Self.makeIsolatedDefaults()
        defer { defaults2.removePersistentDomain(forName: suite2) }
        let publicModel = AppModel(
            defaults: defaults2,
            environment: .testing(
                credentials: InMemoryCredentialStore(),
                resourceDirectory: Self.sharedResourcesURL,
                builtInConfig: publicCfg
            )
        )
        #expect(publicModel.tmdbConfigurationState == .builtIn)
        #expect(publicModel.danmakuConfigurationState == .builtIn)
        #expect(publicModel.bangumiRouteMode == .cloud)
        #expect(publicModel.bangumiCustomRoot == "")
        #expect(!publicModel.progressSyncConfig.isConfigured)
        #expect(publicModel.savedProgressSyncToken() == nil)
    }

    @Test func playbackPreferencesPersistRememberToggleAndSkipSeconds() {
        let (suiteName, defaults) = Self.makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let environment = PlatformEnvironment.testing(
            credentials: InMemoryCredentialStore(),
            resourceDirectory: Self.sharedResourcesURL
        )

        let writer = AppModel(defaults: defaults, environment: environment)
        writer.playbackPreferences.rememberPlaybackSpeed = false
        writer.playbackPreferences.defaultPlaybackSpeed = 1.5
        writer.playbackPreferences.opEdSkipSeconds = 0

        let reader = AppModel(defaults: defaults, environment: environment)
        #expect(reader.playbackPreferences.rememberPlaybackSpeed == false)
        #expect(reader.playbackPreferences.defaultPlaybackSpeed == 1.5)
        #expect(reader.playbackPreferences.opEdSkipSeconds == 0)
        #expect(reader.playbackPreferences.skipIntroSeconds == nil)
        #expect(reader.playbackPreferences.initialPlaybackSpeed == 1.0)
    }

    @Test func preloadedPlaylistsExpireAfterTTLAndNextEpisodePreservesMediaFlags() throws {
        let (suiteName, defaults) = Self.makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let environment = PlatformEnvironment.testing(
            credentials: InMemoryCredentialStore(),
            resourceDirectory: Self.sharedResourcesURL
        )

        let model = AppModel(defaults: defaults, environment: environment)
        let freshURL = URL(string: "https://cdn.example/fresh.m3u8")!
        let staleURL = URL(string: "https://cdn.example/stale.m3u8")!
        model.recordPreloadedPlaylists([
            freshURL: PreloadedHLSPlaylist(url: freshURL, finalURL: freshURL, text: "#EXTM3U\n", fetchedAt: .now),
            staleURL: PreloadedHLSPlaylist(url: staleURL, finalURL: staleURL, text: "#EXTM3U\n", fetchedAt: Date.now.addingTimeInterval(-45)),
        ])
        #expect(model.takePreloadedPlaylists(for: freshURL)[freshURL] != nil)
        #expect(model.takePreloadedPlaylists(for: staleURL).isEmpty)

        let ruleJSON = """
        {"factoryId":"web-selector","version":2,"arguments":{"name":"测试源","tier":0,"searchConfig":{"searchUrl":"https://source.example/s?wd={keyword}","subjectFormatId":"a","channelFormatId":"no-channel","selectorSubjectFormatA":{"selectLists":"a"},"selectorChannelFormatNoChannel":{"selectEpisodes":"a","matchEpisodeSortFromName":"(?<ep>\\\\d+)"}}}}
        """
        let rule = try JSONDecoder().decode(OnlineSourceRule.self, from: Data(ruleJSON.utf8))
        let subject = Subject(
            id: "bgm-999",
            bgmSubjectId: 999,
            title: "测试番剧",
            originalTitle: "Test",
            tagline: "",
            synopsis: "",
            year: 2026,
            season: "TV",
            genres: [],
            posterAsset: nil,
            backdropAsset: nil,
            accentHex: "#3C5E8C",
            rating: nil,
            totalEpisodes: 12,
            weekday: 1,
            broadcastTime: "",
            followState: .watching,
            updateState: .available,
            isSeasonPick: false
        )
        let ep2 = Episode(
            id: "bgm-ep-2",
            bgmEpisodeId: 2,
            subjectID: subject.id,
            number: 2,
            sort: 2,
            title: "第2话",
            synopsis: "",
            durationSeconds: 1440,
            airDate: nil,
            availability: .available
        )
        let preRoute = PlaybackRoute(
            episodeID: ep2.id,
            subjectID: subject.id,
            subjectTitle: subject.title,
            episodeNumber: ep2.number,
            episodeTitle: ep2.title,
            sourceID: "src-ep-2",
            sourceDisplayName: rule.name,
            startAtSeconds: 0,
            durationSeconds: ep2.durationSeconds,
            mediaURL: freshURL
        ).withMedia(userAgent: "UA", headers: ["Referer": "https://source.example/"], mediaType: "m3u8", requiresProxy: true)
        model.preResolvedNextRoute = (
            episodeID: ep2.id,
            route: preRoute,
            rule: rule,
            sourceSubject: OnlineSourceSubject(id: "s-1", name: "测试番剧", url: URL(string: "https://source.example/s1")!, sourceID: rule.id),
            sourceEpisode: OnlineSourceEpisode(id: "src-ep-2", number: 2, title: "第2话", channel: "主线", url: URL(string: "https://source.example/play/2")!)
        )

        let consumed = model.consumePreResolvedNextEpisode(for: ep2, in: subject)
        #expect(consumed?.mediaURL == freshURL)
        #expect(consumed?.mediaType == "m3u8")
        #expect(consumed?.requiresMediaProxy == true)
        #expect(consumed?.mediaHeaders["Referer"] == "https://source.example/")
        #expect(model.preResolvedNextRoute == nil)
    }

    @Test @MainActor func preResolvedRouteExpiresAfterFiveMinutesAndFeedbackRejectsStaleToken() throws {
        let model = AppModel(
            defaults: UserDefaults(suiteName: "com.doki.host.test.\(UUID().uuidString)")!,
            environment: .testing(credentials: InMemoryCredentialStore())
        )
        let subject = Subject(
            id: "bgm-2", bgmSubjectId: 2, title: "过期测试", originalTitle: "Expire",
            tagline: "", synopsis: "", year: 2025, season: "2025年4月", genres: [],
            posterAsset: nil, backdropAsset: nil, accentHex: "#3C5E8C", rating: nil,
            totalEpisodes: 12, weekday: 1, broadcastTime: "",
            followState: .watching, updateState: .available, isSeasonPick: false
        )
        let ep2 = Episode(
            id: "bgm-ep-2", bgmEpisodeId: 2, subjectID: subject.id, number: 2, sort: 2,
            title: "第2话", synopsis: "", durationSeconds: 1440, airDate: nil, availability: .available
        )
        let rule = try JSONDecoder().decode(
            OnlineSourceRule.self,
            from: Data(#"{"factoryId":"web-selector","version":2,"arguments":{"name":"S","searchConfig":{"searchUrl":"https://source.example/s?q={keyword}","subjectFormatId":"a","channelFormatId":"no-channel"}}}"#.utf8)
        )
        let preRoute = PlaybackRoute(
            episodeID: ep2.id, subjectID: subject.id, subjectTitle: subject.title,
            episodeNumber: ep2.number, episodeTitle: ep2.title, sourceID: "src-ep-2",
            sourceDisplayName: rule.name, startAtSeconds: 0, durationSeconds: ep2.durationSeconds,
            mediaURL: URL(string: "https://cdn.example/old.m3u8")!
        )
        model.preResolvedNextRoute = (
            episodeID: ep2.id,
            route: preRoute,
            rule: rule,
            sourceSubject: OnlineSourceSubject(id: "s-1", name: "过期测试", url: URL(string: "https://source.example/s1")!, sourceID: rule.id),
            sourceEpisode: OnlineSourceEpisode(id: "src-ep-2", number: 2, title: "第2话", channel: "主线", url: URL(string: "https://source.example/play/2")!)
        )
        model.preResolvedNextRouteAt = Date.now.addingTimeInterval(-301)
        #expect(model.consumePreResolvedNextEpisode(for: ep2, in: subject) == nil)
        #expect(model.preResolvedNextRoute == nil)

        let feedback = SourceSwitchFeedback()
        let tokenA = feedback.beginResolving(sourceName: "线路 A", ruleID: "a")
        let tokenB = feedback.beginResolving(sourceName: "线路 B", ruleID: "b")
        let returned = feedback.beginBuffering(sourceName: "线路 A", token: tokenA)
        #expect(returned == tokenA)
        #expect(returned != tokenB)
        #expect(feedback.activeTargetRuleID == "b")
    }

    @Test @MainActor func maintainedCatalogFiltersByPlatformAndWiresWebKitResolver() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("doki-platform-cat-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let catalogJSON = """
        {
          "version": 1,
          "rules": [
            {"stableID":"doki-maintained-tv-one","provenance":{"reference":"https://example.com","revision":"1","licenseStatus":"synthetic"},"factoryId":"web-selector","version":2,"arguments":{"name":"All Platforms","searchConfig":{"searchUrl":"https://all.example/search?q={keyword}","subjectFormatId":"a","channelFormatId":"no-channel"}}},
            {"stableID":"doki-maintained-wk-one","provenance":{"reference":"https://example.com","revision":"1","licenseStatus":"synthetic"},"factoryId":"web-selector","version":2,"arguments":{"name":"Mobile Desktop Only","supportedPlatforms":["ios","macos"],"requiresWebKit":true,"searchConfig":{"searchUrl":"https://wk.example/search?q={keyword}","subjectFormatId":"a","channelFormatId":"no-channel"}}}
          ]
        }
        """
        try Data(catalogJSON.utf8).write(to: dir.appendingPathComponent("maintained-sources.json"))

        let tvModel = AppModel(
            defaults: UserDefaults(suiteName: "com.doki.host.tv.\(UUID().uuidString)")!,
            environment: .testing(credentials: InMemoryCredentialStore(), resourceDirectory: dir, platformID: "tvos")
        )
        #expect(tvModel.onlineRules.map(\.id) == ["doki-maintained-tv-one"])

        struct StubResolver: WebKitMediaResolving {
            func resolve(pageURL: URL, timeoutSeconds: TimeInterval) async -> WebKitSniffedMedia? {
                nil
            }
        }
        let iosModel = AppModel(
            defaults: UserDefaults(suiteName: "com.doki.host.ios.\(UUID().uuidString)")!,
            environment: .testing(credentials: InMemoryCredentialStore(), resourceDirectory: dir, platformID: "ios", webKitResolver: StubResolver())
        )
        #expect(iosModel.onlineRules.map(\.id) == ["doki-maintained-tv-one", "doki-maintained-wk-one"])
    }

    @Test @MainActor func dandanplayLoadsOnlyFromDandanplayAndWarnsOnCollectionDurationMismatch() async throws {
        let (suiteName, defaults) = Self.makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        struct StubDandan: DirectDanmakuProviding {
            let commentsToReturn: [DirectDanmakuComment]
            func candidates(subjectID: Int, title: String, episodeNumbers: [Double]) async throws -> [DirectDanmakuCandidate] { [] }
            func searchCandidates(title: String, episodeNumbers: [Double]) async throws -> [DirectDanmakuCandidate] { [] }
            func comments(episodeID: String) async throws -> [DirectDanmakuComment] { commentsToReturn }
        }

        let model = AppModel(defaults: defaults, environment: .testing(credentials: InMemoryCredentialStore()))
        model.usesFixtures = false
        model.danmakuPreferences.enabled = true

        let subject = Subject(
            id: "bgm-400602", bgmSubjectId: 400602, title: "葬送的芙莉莲", originalTitle: "葬送のフリーレン",
            tagline: "", synopsis: "", year: 2023, season: "2023年秋", genres: ["奇幻"],
            posterAsset: nil, backdropAsset: nil, accentHex: "8BB8C8", rating: nil,
            totalEpisodes: 28, weekday: 5, broadcastTime: "",
            followState: .watching, updateState: .available, isSeasonPick: false
        )
        let episode = Episode(
            id: "bgm-ep-1227087", bgmEpisodeId: 1227087, subjectID: subject.id,
            number: 1, sort: 1, title: "冒险的结束", synopsis: "", durationSeconds: 1440,
            airDate: nil, availability: .available
        )
        model.catalogSubjects[subject.id] = subject
        model.catalogEpisodes[subject.id] = [episode]
        model.danmakuMappings[episode.id] = DanmakuMapping(
            episodeID: episode.id, danmakuEpisodeID: "4006020001", title: "第1话", revision: 1, confirmed: true, provenance: "test"
        )

        // Normal duration -> no warning
        model.directDanmaku = StubDandan(commentsToReturn: [
            .init(id: "1001", seconds: 1200, mode: 1, color: 0xffffff, text: "dd", service: .bilibili),
        ])
        await model.loadRealDanmaku(episode)
        let normal = try #require(model.timeline(for: episode))
        #expect(normal.sourceCounts == [DanmakuSource.bilibili: 1])
        #expect(model.danmakuDurationWarning(for: episode, videoDuration: 1440) == nil)

        // Omnibus-length danmaku pool (5 hours for a 24-minute episode) -> duration mismatch warning
        model.danmakuMappings[episode.id]?.revision = 2
        model.directDanmaku = StubDandan(commentsToReturn: [
            .init(id: "2001", seconds: 17528, mode: 1, color: 0xffffff, text: "omnibus", service: .dandanplay),
        ])
        await model.loadRealDanmaku(episode)
        let warning = model.danmakuDurationWarning(for: episode, videoDuration: 1440)
        #expect(warning != nil)
        #expect(warning?.contains("合集") == true)

        // Extended ±300s source offset clamping
        model.setDanmakuOffset(180, forSourceID: "src-1")
        #expect(model.danmakuOffset(forSourceID: "src-1") == 180)
        model.setDanmakuOffset(-450, forSourceID: "src-1")
        #expect(model.danmakuOffset(forSourceID: "src-1") == -300)
    }

    @Test @MainActor func legacyRestrictiveDanmakuDefaultsMigrateOnceToBalanced() throws {
        let (suiteName, defaults) = Self.makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let legacy = DanmakuPreferences(
            enabled: true,
            density: .normal,
            fontScale: 1.3,
            area: .topThird,
            deduplicateBurst: true,
            allowOverlap: false
        )
        defaults.set(try JSONEncoder().encode(legacy), forKey: "doki.danmaku-preferences.v1")

        let first = AppModel(defaults: defaults, environment: .testing(credentials: InMemoryCredentialStore()))
        #expect(first.danmakuPreferences.area == .half)
        #expect(first.danmakuPreferences.deduplicateBurst == false)
        #expect(first.danmakuPreferences.fontScale == 1.3)

        // Subsequent explicit user choice back to topThird is respected permanently.
        first.danmakuPreferences.area = .topThird
        first.danmakuPreferences.deduplicateBurst = true
        let second = AppModel(defaults: defaults, environment: .testing(credentials: InMemoryCredentialStore()))
        #expect(second.danmakuPreferences.area == .topThird)
        #expect(second.danmakuPreferences.deduplicateBurst == true)
    }

    @Test @MainActor func playbackHistoryMergesBySubjectAndSupportsSingleOrWholeSubjectDeletion() throws {
        let (suiteName, defaults) = Self.makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let model = AppModel(
            defaults: defaults,
            environment: .testing(credentials: InMemoryCredentialStore())
        )
        model.progress = ProgressBook()

        let subjects = Array(model.library.subjects.prefix(2))
        try #require(subjects.count == 2)
        let s0Eps = model.episodes(for: subjects[0])
        let s1Eps = model.episodes(for: subjects[1])
        try #require(s0Eps.count >= 2 && s1Eps.count >= 2)

        let now = Date()
        model.progress.record(subjectID: subjects[0].id, episodeID: s0Eps[1].id, positionSeconds: 180, durationSeconds: 1_440, at: now)
        model.progress.record(subjectID: subjects[0].id, episodeID: s0Eps[0].id, positionSeconds: 1_430, durationSeconds: 1_440, at: now.addingTimeInterval(-600))
        model.progress.record(subjectID: subjects[1].id, episodeID: s1Eps[1].id, positionSeconds: 1_435, durationSeconds: 1_440, at: now.addingTimeInterval(-3_600))
        model.progress.record(subjectID: subjects[1].id, episodeID: s1Eps[0].id, positionSeconds: 1_435, durationSeconds: 1_440, at: now.addingTimeInterval(-90_000))

        #expect(model.playbackHistoryItems.count == 4)
        #expect(model.playbackHistoryGroups.count == 2)
        #expect(model.profileLocalHistoryCount == 2)
        #expect(model.playbackHistoryCountText == "2 部番剧 · 共 4 话记录")
        #expect(model.playbackHistoryGroups[0].subjectID == subjects[0].id)
        #expect(model.playbackHistoryGroups[0].latest.entry.episodeID == s0Eps[1].id)
        #expect(model.playbackHistoryGroups[0].olderEpisodes.map(\.entry.episodeID) == [s0Eps[0].id])

        // Deleting a single older episode keeps the show and its latest episode.
        let older = try #require(model.playbackHistoryGroups[0].olderEpisodes.first)
        model.removePlaybackHistory(older, shared: false)
        #expect(model.playbackHistoryItems.count == 3)
        #expect(model.playbackHistoryGroups.count == 2)
        #expect(model.playbackHistoryGroups[0].episodeCount == 1)

        // Deleting a merged show group clears all recorded episodes of that subject while keeping manual watched state.
        model.manualWatchOverrides[s1Eps[1].id] = true
        let secondShowGroup = try #require(model.playbackHistoryGroups.first { $0.subjectID == subjects[1].id })
        #expect(secondShowGroup.episodeCount == 2)
        model.removePlaybackHistory(secondShowGroup, shared: false)
        #expect(model.playbackHistoryGroups.count == 1)
        #expect(model.playbackHistoryItems.count == 1)
        #expect(model.playbackHistoryCountText == "1 部番剧")
        #expect(model.manualWatchOverrides[s1Eps[1].id] == true)

        // Parsing bgm-ep-<id> fallback resolves episode still even when episode cache and bgmEpisodeID are absent.
        let orphanEntry = PlaybackPosition(
            subjectID: "bgm-9999",
            episodeID: "bgm-ep-54321",
            positionSeconds: 120,
            durationSeconds: 1_440
        )
        let orphanItem = PlaybackHistoryItem(entry: orphanEntry, subject: nil, episode: nil, watched: false)
        #expect(model.resolvedHistoryBGMEpisodeID(for: orphanItem) == 54321)
    }

    @Test @MainActor func seriesSortsUndatedAfterDatedAndKeepsSeasonMenuClean() throws {
        let (suiteName, defaults) = Self.makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let model = AppModel(defaults: defaults, environment: .testing(credentials: InMemoryCredentialStore()))
        model.usesFixtures = false

        func make(_ id: Int, name: String, date: String, platform: String = "TV") throws -> Subject {
            let dateJSON = date.isEmpty ? "" : "\"date\":\"\(date)\","
            let payload = #"{"id":\#(id),"type":2,"name":"\#(name)","name_cn":"\#(name)",\#(dateJSON)"platform":"\#(platform)"}"#
            return try JSONDecoder().decode(CatalogSubject.self, from: Data(payload.utf8)).subject()
        }

        let s1 = try make(135275, name: "第一季", date: "2016-01-13")
        let oad = try make(162771, name: "OAD", date: "2016-06-24", platform: "OVA")
        let s2 = try make(174043, name: "第二季", date: "2017-01-11")
        let bakuen = try make(385209, name: "爆焰", date: "2023-04-05")
        let s4 = try make(544024, name: "第四季", date: "")
        for item in [s1, oad, s2, bakuen, s4] {
            model.catalogSubjects[item.id] = item
        }

        var cursor = CatalogSeriesCursor(rootID: 135275)
        cursor.accept(135275, safe: true, isFilm: false, relations: try JSONDecoder().decode(
            [CatalogRelation].self,
            from: Data(#"[{"id":174043,"type":2,"name":"S2","relation":"续集"},{"id":385209,"type":2,"name":"Bakuen","relation":"衍生"},{"id":162771,"type":2,"name":"OAD","relation":"衍生"}]"#.utf8)
        ))
        cursor.accept(174043, safe: true, isFilm: false, relations: try JSONDecoder().decode(
            [CatalogRelation].self,
            from: Data(#"[{"id":544024,"type":2,"name":"S4","relation":"续集"}]"#.utf8)
        ))
        cursor.accept(544024, safe: true, isFilm: false, relations: [])
        cursor.acceptRelated(385209, safe: true, relations: [])
        cursor.acceptRelated(162771, safe: true, relations: [])

        model.subjectSeries[s1.id] = cursor
        model.relatedSources[s1.id] = model.catalogReadIdentity

        #expect(model.series(for: s1.id).map(\.bgmSubjectId) == [135275, 162771, 174043, 385209, 544024])
        #expect(model.seasonSeries(for: s1.id).map(\.bgmSubjectId) == [135275, 174043, 544024])
        #expect(model.directSequel(for: s1)?.bgmSubjectId == 174043)
    }

    @Test @MainActor func multiSubscriptionLifecycleBuiltInSeedDeepLinkAndBackup() async throws {
        let (suiteName, defaults) = Self.makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let builtIn = DokiBuiltInConfig(
            profile: .public,
            defaultSourceSubscriptionURL: "https://sources.example.com/default.json",
            defaultSourceSubscriptionName: "默认聚合"
        )
        let model = AppModel(
            defaults: defaults,
            environment: .testing(credentials: InMemoryCredentialStore(), builtInConfig: builtIn, platformID: "ios")
        )
        defer { model.contentStore.clear() }

        // Build-configured default link is seeded for all profiles (including public).
        #expect(model.sourceSubscriptions.count == 1)
        #expect(model.sourceSubscriptions[0].url == "https://sources.example.com/default.json")
        #expect(model.sourceSubscriptions[0].name == "默认聚合")
        #expect(model.sourceSubscriptions[0].isBuiltInDefault)

        // Preview + commit an Animeko community subscription with mixed online + BT entries.
        let animekoBundle = """
        {
          "name": "Animeko 社区包",
          "mediaSources": [
            {"id":"sub-web-1","factoryId":"web-selector","version":2,"arguments":{"name":"站点一","tier":"t0","searchConfig":{"searchUrl":"https://s1.example/search?wd={keyword}","subjectFormatId":"a","channelFormatId":"index-grouped"}}},
            {"id":"sub-bt-1","factoryId":"mikan","version":1,"arguments":{"name":"蜜柑BT"}}
          ]
        }
        """
        let stubHTTP = DirectHTTP { req, _ in
            .init(data: Data(animekoBundle.utf8), status: 200, url: req.url!)
        }
        let preview = try await model.previewSourceSubscription("https://community.example/css1.json?raw=1", http: stubHTTP)
        #expect(preview.suggestedName == "Animeko 社区包")
        #expect(preview.platformSupportedCount == 1)
        #expect(preview.report.skippedNonOnline == 1)

        let added = model.commitSourceSubscription(preview, customName: "我的社区源")
        #expect(added.name == "我的社区源")
        #expect(model.onlineRules.map(\.id) == ["sub-web-1"])

        // Failed refresh must keep cached rules and record lastError.
        let failingHTTP = DirectHTTP { req, _ in
            .init(data: Data("not-json".utf8), status: 200, url: req.url!)
        }
        do {
            _ = try await model.refreshSourceSubscription(id: added.id, http: failingHTTP)
            Issue.record("Expected invalid JSON refresh to throw")
        } catch { }
        #expect(model.onlineRules.map(\.id) == ["sub-web-1"])
        #expect(model.sourceSubscriptions.first(where: { $0.id == added.id })?.lastError != nil)

        // Toggle off removes rules from active pool without deleting subscription.
        model.setSourceSubscription(id: added.id, enabled: false)
        #expect(model.onlineRules.isEmpty)
        model.setSourceSubscription(id: added.id, enabled: true)
        #expect(model.onlineRules.map(\.id) == ["sub-web-1"])

        // Deep link populates pendingDeepLinkSubscription without silently committing.
        let deepLink = try #require(DokiDeepLink.subscribeURL(url: "https://another.example/sub.json", name: "朋友分享"))
        model.handleDeepLink(deepLink)
        #expect(model.pendingDeepLinkSubscription?.url == "https://another.example/sub.json")
        #expect(model.pendingDeepLinkSubscription?.suggestedName == "朋友分享")

        // Deleting built-in default remembers dismissal across reloads, and manual restore brings it back.
        let defaultID = model.sourceSubscriptions.first(where: { $0.isBuiltInDefault })!.id
        model.removeSourceSubscription(id: defaultID)
        #expect(model.hasDismissedBuiltInDefaultSubscription)
        let reloaded = AppModel(
            defaults: defaults,
            environment: .testing(credentials: InMemoryCredentialStore(), builtInConfig: builtIn, platformID: "ios")
        )
        #expect(!reloaded.sourceSubscriptions.contains(where: { $0.url == "https://sources.example.com/default.json" }))
        #expect(reloaded.restoreBuiltInDefaultSubscriptionIfAvailable())
        #expect(reloaded.sourceSubscriptions.contains(where: { $0.url == "https://sources.example.com/default.json" }))

        // Backup v2 preserves sourceSubscriptions.
        let backupData = try reloaded.exportFullBackupData()
        let (suite2, defaults2) = Self.makeIsolatedDefaults()
        defer { defaults2.removePersistentDomain(forName: suite2) }
        let restored = AppModel(defaults: defaults2, environment: .testing(credentials: InMemoryCredentialStore(), platformID: "ios"))
        try restored.importFullBackupData(backupData)
        #expect(restored.sourceSubscriptions.contains(where: { $0.url == "https://community.example/css1.json?raw=1" }))
    }

    @Test @MainActor func kazumiIndexSubscriptionAutoExpandsRuleFiles() async throws {
        let (suiteName, defaults) = Self.makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let model = AppModel(
            defaults: defaults,
            environment: .testing(credentials: InMemoryCredentialStore(), platformID: "ios")
        )
        defer { model.contentStore.clear() }

        let indexJSON = """
        [
          {"name": "siteA", "version": "1.0", "useNativePlayer": true},
          {"name": "siteB", "version": "1.1", "useNativePlayer": true},
          {"name": "broken", "version": "1.0", "useNativePlayer": true}
        ]
        """
        let ruleA = """
        {"api":"4","type":"anime","name":"SiteA","version":"1.0","baseURL":"https://a.example/","searchURL":"https://a.example/s?wd=@keyword","searchList":"//li","searchName":"//a/text()","searchResult":"//a","chapterRoads":"//ul","chapterResult":"//a"}
        """
        let ruleB = """
        {"api":"4","type":"anime","name":"SiteB","version":"1.1","baseURL":"https://b.example/","searchURL":"https://b.example/s?wd=@keyword","searchList":"//li","searchName":"//a/text()","searchResult":"//a","chapterRoads":"//ul","chapterResult":"//a"}
        """
        let stubHTTP = DirectHTTP { req, _ in
            let path = req.url?.lastPathComponent ?? ""
            switch path {
            case "index.json":
                return .init(data: Data(indexJSON.utf8), status: 200, url: req.url!)
            case "siteA.json":
                return .init(data: Data(ruleA.utf8), status: 200, url: req.url!)
            case "siteB.json":
                return .init(data: Data(ruleB.utf8), status: 200, url: req.url!)
            default:
                return .init(data: Data("not found".utf8), status: 404, url: req.url!)
            }
        }

        let preview = try await model.previewSourceSubscription(
            "https://cdn.example.com/KazumiRules/index.json",
            http: stubHTTP
        )
        #expect(preview.report.rules.count == 2)
        #expect(preview.report.rules.allSatisfy { $0.factoryId == "kazumi-xpath" })
        #expect(preview.report.skippedUnsupportedFormat == 1)

        let committed = model.commitSourceSubscription(preview)
        #expect(committed.ruleCount == 2)
        #expect(model.onlineRules.count == 2)
    }
}
