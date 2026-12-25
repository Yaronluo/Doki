import Foundation
import Testing
@testable import DokiAppCore
import DokiCore
import DokiDanmaku
import DokiPlayback

@MainActor
@Suite("Settings fix host tests", .serialized)
struct SettingsFixHostTests {
    private static var sharedResourcesURL: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // DokiAppCoreTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // DokiAppCore
            .deletingLastPathComponent() // Packages
            .deletingLastPathComponent() // repo root
            .appendingPathComponent("App/SharedResources", isDirectory: true)
    }

    private static func makeModel() -> (suiteName: String, defaults: UserDefaults, model: AppModel) {
        let suiteName = "com.doki.settings-fix.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        let environment = PlatformEnvironment.testing(
            credentials: InMemoryCredentialStore(),
            resourceDirectory: sharedResourcesURL
        )
        return (suiteName, defaults, AppModel(defaults: defaults, environment: environment))
    }

    @Test func artworkBudgetAcceptsTheSettingsSetAndPersists() async {
        let (suiteName, defaults, model) = Self.makeModel()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        #expect(model.artworkBudgetMB == ArtworkCacheBudget.defaultMegabytes)
        await model.setArtworkBudget(48)
        #expect(model.artworkBudgetMB == 48)
        await model.setArtworkBudget(100)
        #expect(model.artworkBudgetMB == ArtworkCacheBudget.defaultMegabytes)

        let reloaded = AppModel(
            defaults: defaults,
            environment: .testing(resourceDirectory: Self.sharedResourcesURL)
        )
        #expect(reloaded.artworkBudgetMB == ArtworkCacheBudget.defaultMegabytes)
    }

    @Test func movingASourceChangesTheDisplayedOrder() throws {
        let (suiteName, defaults, model) = Self.makeModel()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let twoRules = """
        [
          {"id":"order-a","factoryId":"web-selector","version":2,"arguments":{"name":"Source A","searchConfig":{"searchUrl":"https://a.example/s/{keyword}","subjectFormatId":"a","channelFormatId":"no-channel"}}},
          {"id":"order-b","factoryId":"web-selector","version":2,"arguments":{"name":"Source B","searchConfig":{"searchUrl":"https://b.example/s/{keyword}","subjectFormatId":"a","channelFormatId":"no-channel"}}}
        ]
        """
        _ = try model.importCustomOnlineRules(from: Data(twoRules.utf8))
        let second = model.onlineRules[1]
        #expect(model.orderedOnlineRules.first?.id != second.id)

        model.moveOnlineRule(id: second.id, offset: -1)

        #expect(model.orderedOnlineRules.first?.id == second.id)
        #expect(model.activeOnlineRulesSorted.first?.id == second.id)
    }

    @Test func customRuleDeleteRemovesOnlyTheImportedRule() throws {
        let (suiteName, defaults, model) = Self.makeModel()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let json = """
        {
          "factoryId": "web-selector",
          "version": 2,
          "arguments": {
            "name": "DeleteMe",
            "searchConfig": {
              "searchUrl": "https://delete-me.example.com/s/{keyword}",
              "subjectFormatId": "a",
              "channelFormatId": "no-channel"
            }
          }
        }
        """
        #expect(try model.importCustomOnlineRules(from: Data(json.utf8)).added == 1)
        guard let rule = model.customOnlineRules.first else {
            Issue.record("custom rule import did not create a rule")
            return
        }
        let before = model.onlineRules.count
        model.setOnlineRule(rule.id, enabled: false)
        model.moveOnlineRule(id: rule.id, offset: -1)

        model.removeCustomOnlineRule(id: rule.id)

        #expect(model.customOnlineRules.isEmpty)
        #expect(!model.onlineRules.contains { $0.id == rule.id })
        #expect(model.onlineRules.count == before - 1)
        #expect(!model.disabledOnlineRuleIDs.contains(rule.id))
        #expect(!model.orderedOnlineRuleIDs.contains(rule.id))
    }

    @Test func serviceCredentialsAllowPartialUpdateAndClearTheRelay() throws {
        let (suiteName, defaults, model) = Self.makeModel()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        try model.saveDanmakuCredentials(appID: "app-id", secret: "app-secret")
        try model.saveDanmakuCredentials(appID: "app-id-2", secret: "")
        #expect(model.serviceCredentials.dandanID == "app-id-2")
        #expect(model.serviceCredentials.dandanSecret == "app-secret")

        try model.saveTMDBToken("tmdb-token")
        try model.saveTMDBRelay(host: "relay.example.com", accessKey: "relay-key")
        #expect(model.tmdbRelayHost == "relay.example.com")

        try model.clearTMDBCredentials()
        #expect(model.serviceCredentials.tmdb.isEmpty)
        #expect(model.serviceCredentials.tmdbRelayKey.isEmpty)
        #expect(model.tmdbRelayHost.isEmpty)
    }

    @Test func reminderToggleDoesNotRewriteCollectionState() {
        let (suiteName, defaults, model) = Self.makeModel()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        guard let subject = model.library.subjects.first else {
            Issue.record("fixture library is empty")
            return
        }

        model.setFollowState(subject, state: .watching)
        #expect(model.isAiringReminderEnabled(for: subject))

        model.setAiringReminder(false, for: subject)
        #expect(!model.isAiringReminderEnabled(for: subject))
        #expect(model.resolvedFollowState(for: subject.id) == .watching)

        model.setFollowState(subject, state: .planned)
        model.setAiringReminder(true, for: subject)
        #expect(model.isAiringReminderEnabled(for: subject))
        #expect(model.resolvedFollowState(for: subject.id) == .planned)
        #expect(model.activeAiringReminderCount >= 1)

        model.disableAllAiringReminders()
        #expect(!model.isAiringReminderEnabled(for: subject))
        #expect(model.activeAiringReminderCount == 0)
    }

    @Test func offlinePlaybackKeepsGlobalDanmakuAndConfirmedMapping() throws {
        let (suiteName, defaults, model) = Self.makeModel()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("doki-offline-test-\(UUID().uuidString)", isDirectory: true)
        model.configureOfflinePackStoreRoot(root)
        defer { try? FileManager.default.removeItem(at: root) }

        let manifest = try model.installDemoOfflinePack()
        let episode = Episode(
            id: manifest.episodeID,
            bgmEpisodeId: 0,
            subjectID: manifest.subjectID,
            number: manifest.episodeNumber,
            sort: Double(manifest.episodeNumber),
            title: manifest.episodeTitle,
            synopsis: "",
            durationSeconds: manifest.durationSeconds ?? 0,
            airDate: nil,
            availability: .available
        )
        let original = DanmakuMapping(
            episodeID: episode.id,
            danmakuEpisodeID: "real-danmaku-episode",
            title: "real mapping",
            revision: 9,
            confirmed: true,
            provenance: "test"
        )
        model.danmakuMappings[episode.id] = original
        model.danmakuPreferences.enabled = false

        model.playOfflinePack(manifest)

        #expect(model.danmakuPreferences.enabled == false)
        #expect(model.danmakuMappings[episode.id] == original)
        #expect(model.playerRoute?.sourceID == "offline-pack")
        #expect(model.timeline(for: episode) != nil)
    }

    @Test func reimportingACustomRuleReportsUpdatedInsteadOfAdded() throws {
        let (suiteName, defaults, model) = Self.makeModel()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let json = """
        {"factoryId":"web-selector","version":2,"arguments":{"name":"RepeatMe","searchConfig":{
          "searchUrl":"https://repeat.example.com/s/{keyword}","subjectFormatId":"a","channelFormatId":"no-channel"}}}
        """
        let first = try model.importCustomOnlineRules(from: Data(json.utf8))
        let second = try model.importCustomOnlineRules(from: Data(json.utf8))
        #expect(first.added == 1)
        #expect(first.updated == 0)
        #expect(second.added == 0)
        #expect(second.updated == 1)
        #expect(model.customOnlineRules.count == 1)
    }

    @Test func restoreDefaultOrderClearsManualPinsButKeepsEnabledState() throws {
        let (suiteName, defaults, model) = Self.makeModel()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let twoRules = """
        [
          {"id":"order-a","factoryId":"web-selector","version":2,"arguments":{"name":"Source A","searchConfig":{"searchUrl":"https://a.example/s/{keyword}","subjectFormatId":"a","channelFormatId":"no-channel"}}},
          {"id":"order-b","factoryId":"web-selector","version":2,"arguments":{"name":"Source B","searchConfig":{"searchUrl":"https://b.example/s/{keyword}","subjectFormatId":"a","channelFormatId":"no-channel"}}}
        ]
        """
        _ = try model.importCustomOnlineRules(from: Data(twoRules.utf8))
        let originalFirst = model.orderedOnlineRules.first?.id
        let second = model.onlineRules[1]
        model.moveOnlineRule(id: second.id, offset: -1)
        #expect(model.orderedOnlineRules.first?.id == second.id)
        model.setOnlineRule(second.id, enabled: false)

        model.restoreDefaultOnlineRuleOrder()

        #expect(model.orderedOnlineRules.first?.id == originalFirst)
        #expect(!model.isOnlineRuleEnabled(second.id))
    }

    @Test func removingOneDemotedHostKeepsTheOthers() {
        let (suiteName, defaults, model) = Self.makeModel()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        model.toggleDemotedMediaHost("slow.example")
        model.toggleDemotedMediaHost("bad.example")
        model.removeDemotedMediaHost("slow.example")
        #expect(model.sourceSelectionPreferences.demotedMediaHosts == ["bad.example"])
    }

    @Test func logoutAsGuestKeepsLocalAccess() {
        let (suiteName, defaults, model) = Self.makeModel()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        model.logoutBangumi(continueAsGuest: true)
        #expect(model.bangumiGuestMode)
        #expect(model.permitsAppContent)
        #expect(!model.isBangumiSignedIn)
    }

    @Test func clearingDanmakuCacheWithoutAProviderExplainsInsteadOfSilence() async {
        let (suiteName, defaults, model) = Self.makeModel()
        defer { defaults.removePersistentDomain(forName: suiteName) }

        model.directDanmaku = nil
        await model.clearDanmakuCache()
        #expect(model.toast?.message == "当前没有可清理的弹幕缓存")
    }

    @Test func switchingRouteAndTestingResetsTransportAndUsesCatalogUserAgent() async {
        let suiteName = "com.doki.settings-fix.route.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let transport = RouteProbeSpyTransport()
        let artworkCache = ArtworkResetSpyCache()
        var environment = PlatformEnvironment.testing(
            credentials: InMemoryCredentialStore(),
            resourceDirectory: Self.sharedResourcesURL
        )
        environment.transportFactory = StaticTransportFactory(transport: transport)
        environment.artworkCache = artworkCache

        let model = AppModel(defaults: defaults, environment: environment)
        model.bangumiRouteMode = .official
        #expect(transport.resetCount == 1)
        #expect(artworkCache.resetCount == 1)

        let result = await model.testBangumiRoute()
        #expect(result.succeeded)
        #expect(result.routeLabel == "官方直连")
        #expect(transport.resetCount == 2)
        #expect(transport.lastHost == "api.bgm.tv")
        #expect(transport.lastUserAgent == DokiClientIdentity.catalogUserAgent)
    }

    @Test func staleBangumiRouteProbeDoesNotOverwriteNewerRoute() async {
        let suiteName = "com.doki.settings-fix.stale-route.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let transport = DelayedRouteProbeTransport()
        let environment = PlatformEnvironment.testing(
            credentials: InMemoryCredentialStore(),
            resourceDirectory: Self.sharedResourcesURL,
            transportFactory: StaticTransportFactory(transport: transport)
        )
        let model = AppModel(defaults: defaults, environment: environment)
        model.bangumiCustomRoot = "bgm.old.example"
        model.bangumiRouteMode = .cloud
        let revBefore = model.bangumiRouteRevision

        let probeTask = Task { await model.testBangumiRoute() }
        await transport.waitUntilStarted()

        // User switches route while the old probe is still in flight.
        model.bangumiRouteMode = .official
        #expect(model.bangumiRouteRevision > revBefore)
        #expect(model.bangumiRouteLabel == "官方直连")
        #expect(model.bangumiRouteLatencyMilliseconds == nil)

        transport.finish()
        let result = await probeTask.value

        #expect(result.stale)
        #expect(!result.succeeded)
        #expect(model.bangumiRouteLabel == "官方直连")
        #expect(model.bangumiRouteLatencyMilliseconds == nil)
    }

    @Test func bangumiRouteProbeFlagsCachedHitWhenOriginTimesOut() async {
        let suiteName = "com.doki.settings-fix.cdn-hit.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let transport = ProgrammableRouteTransport { request in
            if request.url?.query?.contains("_probe=") == true {
                throw URLError(.timedOut)
            }
            return BangumiHTTPResult(
                data: Data(#"{"id":2}"#.utf8),
                statusCode: 200,
                headers: [
                    "content-type": "application/json",
                    "cf-cache-status": "HIT"
                ]
            )
        }
        let environment = PlatformEnvironment.testing(
            credentials: InMemoryCredentialStore(),
            resourceDirectory: Self.sharedResourcesURL,
            transportFactory: StaticTransportFactory(transport: transport)
        )
        let model = AppModel(defaults: defaults, environment: environment)
        model.bangumiRouteMode = .official

        let result = await model.testBangumiRoute()
        #expect(!result.succeeded)
        #expect(result.summary.contains("边缘缓存可达"))
        #expect(result.summary.contains("请求超时"))
    }

    @Test func bangumiRouteProbeChecksAuthenticatedOriginWhenSignedIn() async throws {
        let suiteName = "com.doki.settings-fix.signed-in-probe.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let credentials = InMemoryCredentialStore()
        try credentials.save(Data("synthetic_token_12345678".utf8), name: "bangumi")

        let transport = ProgrammableRouteTransport { request in
            if request.url?.path == "/v0/me" {
                throw URLError(.timedOut)
            }
            return BangumiHTTPResult(
                data: Data(#"{"id":2}"#.utf8),
                statusCode: 200,
                headers: [
                    "content-type": "application/json",
                    "cf-cache-status": "HIT"
                ]
            )
        }
        let environment = PlatformEnvironment.testing(
            credentials: credentials,
            resourceDirectory: Self.sharedResourcesURL,
            transportFactory: StaticTransportFactory(transport: transport)
        )
        let model = AppModel(defaults: defaults, environment: environment)
        model.bangumiRouteMode = .official
        model.activateDirectAccountScope(42)
        model.cachedAccount = CachedBangumiAccount(id: 42, username: "demo", nickname: "Demo", avatar: nil)

        let result = await model.testBangumiRoute()
        #expect(!result.succeeded)
        #expect(result.summary.contains("请求超时"))
        #expect(result.summary.contains("同步暂不可用"))
    }

    @Test func bangumiSyncFailureSurfacesConcreteErrorAndBlocksFalseGreenSummary() async throws {
        let suiteName = "com.doki.settings-fix.sync-error.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let credentials = InMemoryCredentialStore()
        try credentials.save(Data("synthetic_token_12345678".utf8), name: "bangumi")
        let environment = PlatformEnvironment.testing(
            credentials: credentials,
            resourceDirectory: Self.sharedResourcesURL
        )
        let model = AppModel(defaults: defaults, environment: environment)
        model.activateDirectAccountScope(100)
        model.cachedAccount = CachedBangumiAccount(id: 100, username: "demo", nickname: "Demo", avatar: nil)
        model.accountStatus = HubAccountStatus(
            paired: true,
            bangumi: .init(id: 100, username: "demo", nickname: "Demo", avatar: nil),
            binding: "direct:100"
        )
        // Seed a queue item for another account to verify scoping, plus one for the active account.
        model.syncQueue.enqueue(scope: "direct:999", entity: "episode:888", value: 1, parent: "subject:777")
        model.syncQueue.enqueue(scope: "direct:100", entity: "episode:37166", value: 1, parent: "subject:5649")
        #expect(model.bangumiPendingSyncCount == 1)
        #expect(model.settingsStorageValue == "1 项待同步")

        model.directAccount = DirectBangumiClient(http: DirectHTTP { request, _ in
            if request.httpMethod == "PATCH" {
                throw DirectServiceError("请求超时，请稍后重试。", kind: .timeout)
            }
            if request.url?.path == "/v0/me" {
                return DirectResponse(
                    data: Data(#"{"id":100,"username":"demo","nickname":"Demo"}"#.utf8),
                    status: 200,
                    url: request.url!
                )
            }
            return DirectResponse(
                data: Data(#"{"data":[],"total":0,"limit":100,"offset":0}"#.utf8),
                status: 200,
                url: request.url!
            )
        })

        await model.syncAll(trigger: .manual)

        #expect(model.directSyncFailures >= 1)
        #expect(model.directSyncLastError == "请求超时")
        #expect(model.syncStatus.contains("请求超时"))
        #expect(model.bangumiHasSyncFailure)
        #expect(model.unifiedSyncOverviewValue.contains("同步失败"))
        #expect(model.unifiedSyncSummaryText?.contains("Bangumi 已同步") == false)
        #expect(model.unifiedSyncSummaryText?.contains("请求超时") == true)

        let displays = model.bangumiPendingIntentDisplays
        #expect(displays.count == 1)
        #expect(displays[0].title.contains("5649"))
        #expect(displays[0].detail.contains("请求超时"))

        model.discardSyncIntent(id: displays[0].id)
        #expect(model.bangumiPendingSyncCount == 0)
        #expect(!model.bangumiHasSyncFailure)
    }

    @Test func crossDeviceSummarySurfacesPreferenceErrorAndServiceCheckAvoidsTVCopy() {
        let suiteName = "com.doki.settings-fix.cross-device.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let credentials = InMemoryCredentialStore()
        try? credentials.save(Data("synthetic_token_12345678".utf8), name: "bangumi")
        let environment = PlatformEnvironment.testing(
            credentials: credentials,
            resourceDirectory: Self.sharedResourcesURL
        )
        let model = AppModel(defaults: defaults, environment: environment)
        model.activateDirectAccountScope(101)
        model.cachedAccount = CachedBangumiAccount(id: 101, username: "demo", nickname: "Demo", avatar: nil)
        model.progressSyncConfig = ProgressSyncConfiguration(
            isEnabled: true,
            serverURL: "https://sync.example.com"
        )
        model.progressSyncState.lastSyncedAt = .now
        model.progressSyncState.lastError = nil
        model.preferenceSyncState.lastError = "同步服务器超时"

        #expect(model.crossDeviceSyncStatusSummary.contains("同步服务器超时"))

        let networkFailure = ServiceCheckResult.failure(URLError(.notConnectedToInternet))
        #expect(!networkFailure.detail.contains("电视网络"))
        #expect(networkFailure.detail.contains("网络连接"))
    }
}

private final class ProgrammableRouteTransport: BangumiTransport, @unchecked Sendable {
    private let handler: @Sendable (URLRequest) async throws -> BangumiHTTPResult
    init(_ handler: @escaping @Sendable (URLRequest) async throws -> BangumiHTTPResult) {
        self.handler = handler
    }
    func send(_ request: URLRequest) async throws -> BangumiHTTPResult {
        try await handler(request)
    }
    func resetTransportState() {}
}

private final class DelayedRouteProbeTransport: BangumiTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var started = false
    private var finished = false
    private var startWaiters: [CheckedContinuation<Void, Never>] = []
    private var finishWaiters: [CheckedContinuation<Void, Never>] = []

    func waitUntilStarted() async {
        await withCheckedContinuation { cont in
            let alreadyStarted = lock.withLock {
                if started { return true }
                startWaiters.append(cont)
                return false
            }
            if alreadyStarted { cont.resume() }
        }
    }

    func finish() {
        let waiters = lock.withLock { () -> [CheckedContinuation<Void, Never>] in
            finished = true
            let list = finishWaiters
            finishWaiters.removeAll()
            return list
        }
        waiters.forEach { $0.resume() }
    }

    func send(_ request: URLRequest) async throws -> BangumiHTTPResult {
        let waiters = lock.withLock { () -> [CheckedContinuation<Void, Never>] in
            started = true
            let list = startWaiters
            startWaiters.removeAll()
            return list
        }
        waiters.forEach { $0.resume() }

        await withCheckedContinuation { cont in
            let alreadyFinished = lock.withLock {
                if finished { return true }
                finishWaiters.append(cont)
                return false
            }
            if alreadyFinished { cont.resume() }
        }

        return BangumiHTTPResult(
            data: Data(#"{"id":2}"#.utf8),
            statusCode: 200,
            headers: ["content-type": "application/json"]
        )
    }

    func resetTransportState() {}
}

private struct StaticTransportFactory: BangumiTransportFactory {
    let transport: any BangumiTransport
    func makeTransport() -> any BangumiTransport { transport }
}

private final class RouteProbeSpyTransport: BangumiTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var resets = 0
    private var host: String?
    private var userAgent: String?

    var resetCount: Int { lock.withLock { resets } }
    var lastHost: String? { lock.withLock { host } }
    var lastUserAgent: String? { lock.withLock { userAgent } }

    func send(_ request: URLRequest) async throws -> BangumiHTTPResult {
        lock.withLock {
            host = request.url?.host
            userAgent = request.value(forHTTPHeaderField: "User-Agent")
        }
        return BangumiHTTPResult(
            data: Data(#"{"id":2}"#.utf8),
            statusCode: 200,
            headers: ["content-type": "application/json"]
        )
    }

    func resetTransportState() {
        lock.withLock { resets += 1 }
    }
}

private final class ArtworkResetSpyCache: ArtworkCacheControlling, @unchecked Sendable {
    private let lock = NSLock()
    private var resets = 0
    var resetCount: Int { lock.withLock { resets } }

    @MainActor func installRouting(policy: BangumiRoutePolicy) {}
    @MainActor func resetHostPreference() { lock.withLock { resets += 1 } }
    @MainActor func prefetch(_ url: URL, pixelLimit: Int) async throws {}
    @MainActor func prefetch(_ url: URL, orientation: ArtworkOrientation) async throws {}
    @MainActor func prefetchTitleLogo(_ url: URL) async throws {}
    @MainActor func prefetchToDisk(_ url: URL) async {}
    @MainActor func clearMemoryCache() {}
}
