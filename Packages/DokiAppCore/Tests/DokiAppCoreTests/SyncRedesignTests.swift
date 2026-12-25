import Foundation
import Testing
import DokiCore
import DokiDanmaku
import DokiPlayback
@testable import DokiAppCore

@MainActor
@Suite("Sync Redesign End-to-End")
struct SyncRedesignTests {
    private actor UnifiedMockServer: ProgressSyncTransport {
        struct ProgRow {
            var dto: ProgressSyncEntryDTO?
            var deletedAtMs: Int64?
            var seq: Int
        }
        struct PrefRow {
            var dto: PreferenceSyncEntryDTO?
            var deletedAtMs: Int64?
            var seq: Int
        }

        let serverID: String
        var progSeq: [String: Int] = [:]
        var prefSeq: [String: Int] = [:]
        var progRows: [String: [String: ProgRow]] = [:]
        var prefRows: [String: [String: PrefRow]] = [:]
        var requestLog: [String] = []

        init(serverID: String = "mock-srv-v4") {
            self.serverID = serverID
        }

        func data(for request: URLRequest) async throws -> (Data, URLResponse) {
            let url = request.url!
            requestLog.append("\(request.httpMethod ?? "GET") \(url.path)")

            if url.path == "/health" {
                let body = #"{"ok":true,"service":"doki-progress-sync","version":4,"users":1,"records":0,"preferences":0,"serverID":"\#(serverID)"}"#
                return (Data(body.utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            }

            if request.httpMethod == "GET", url.path == "/v2/sync" {
                let comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
                let userKey = comps?.queryItems?.first(where: { $0.name == "user_key" })?.value ?? ""
                let pSince = comps?.queryItems?.first(where: { $0.name == "progress_since_seq" })?.value.flatMap(Int.init)
                let prefSince = comps?.queryItems?.first(where: { $0.name == "preferences_since_seq" })?.value.flatMap(Int.init)
                let resp = UnifiedSyncResponseDTO(
                    userKey: userKey,
                    serverID: serverID,
                    version: 4,
                    progress: pSince.map { readProgress(userKey: userKey, sinceSeq: $0) },
                    preferences: prefSince.map { readPreferences(userKey: userKey, sinceSeq: $0) }
                )
                return (try JSONEncoder().encode(resp), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            }

            if request.httpMethod == "POST", url.path == "/v2/sync" {
                let req = try JSONDecoder().decode(UnifiedSyncRequestDTO.self, from: request.httpBody ?? Data())
                let progResp = req.progress.map { applyProgress(userKey: req.userKey, part: $0) }
                let prefResp = req.preferences.map { applyPreferences(userKey: req.userKey, part: $0) }
                let resp = UnifiedSyncResponseDTO(
                    userKey: req.userKey,
                    serverID: serverID,
                    version: 4,
                    progress: progResp,
                    preferences: prefResp
                )
                return (try JSONEncoder().encode(resp), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            }

            return (Data(#"{"error":"not_found"}"#.utf8), HTTPURLResponse(url: url, statusCode: 404, httpVersion: nil, headerFields: nil)!)
        }

        private func applyProgress(userKey: String, part: UnifiedSyncProgressPartDTO) -> ProgressSyncResponseDTO {
            var seq = progSeq[userKey] ?? 0
            var table = progRows[userKey] ?? [:]
            var accepted = 0
            var conflicts = Set<String>()
            for dto in part.entries {
                if let existing = table[dto.episodeID] {
                    if let del = existing.deletedAtMs, dto.updatedAtMs <= del { continue }
                    if dto.playbackSessionID != nil, dto.baseRevision != nil {
                        // Mirror SyncServer's optimistic concurrency: a write
                        // from a different playback session must carry the
                        // current row revision or it is a conflict.
                        let sameSession = dto.playbackSessionID == existing.dto?.playbackSessionID
                        if !sameSession, dto.baseRevision != existing.seq {
                            conflicts.insert(dto.episodeID)
                            continue
                        }
                        if sameSession, let cur = existing.dto, dto.updatedAtMs <= cur.updatedAtMs {
                            continue
                        }
                    } else if let cur = existing.dto, dto.updatedAtMs <= cur.updatedAtMs {
                        continue
                    }
                }
                seq += 1
                table[dto.episodeID] = ProgRow(dto: dto, deletedAtMs: nil, seq: seq)
                accepted += 1
            }
            for del in part.deletions {
                if let existing = table[del.episodeID] {
                    if let cur = existing.dto, del.deletedAtMs < cur.updatedAtMs { continue }
                    if let prevDel = existing.deletedAtMs, del.deletedAtMs <= prevDel { continue }
                }
                seq += 1
                table[del.episodeID] = ProgRow(dto: nil, deletedAtMs: del.deletedAtMs, seq: seq)
                accepted += 1
            }
            progSeq[userKey] = seq
            progRows[userKey] = table
            var resp = readProgress(userKey: userKey, sinceSeq: part.sinceSeq)
            var entries = resp.entries
            for episodeID in conflicts {
                guard let row = table[episodeID], var dto = row.dto else { continue }
                dto.serverRevision = row.seq
                if !entries.contains(where: { $0.episodeID == episodeID }) {
                    entries.append(dto)
                }
            }
            resp = ProgressSyncResponseDTO(
                userKey: resp.userKey, serverSeq: resp.serverSeq, clearBeforeMs: resp.clearBeforeMs,
                accepted: accepted, entries: entries, deletions: resp.deletions,
                conflicts: Array(conflicts).sorted(), serverID: serverID
            )
            return resp
        }

        private func readProgress(userKey: String, sinceSeq: Int) -> ProgressSyncResponseDTO {
            let seq = progSeq[userKey] ?? 0
            let table = progRows[userKey] ?? [:]
            let entries = table.values
                .filter { $0.seq > sinceSeq && $0.deletedAtMs == nil }
                .sorted { $0.seq < $1.seq }
                .compactMap { row -> ProgressSyncEntryDTO? in
                    guard var dto = row.dto else { return nil }
                    dto.serverRevision = row.seq
                    return dto
                }
            let dels = table.filter { $0.value.seq > sinceSeq && $0.value.deletedAtMs != nil }
                .sorted { $0.value.seq < $1.value.seq }
                .compactMap { epID, row -> ProgressSyncDeletionDTO? in
                    guard let ms = row.deletedAtMs else { return nil }
                    return ProgressSyncDeletionDTO(deletion: .init(episodeID: epID, deletedAt: ProgressSyncMerger.date(fromMilliseconds: ms)))
                }
            return ProgressSyncResponseDTO(userKey: userKey, serverSeq: seq, entries: entries, deletions: dels, serverID: serverID)
        }

        private func applyPreferences(userKey: String, part: UnifiedSyncPreferencesPartDTO) -> PreferenceSyncResponseDTO {
            var seq = prefSeq[userKey] ?? 0
            var table = prefRows[userKey] ?? [:]
            var accepted = 0
            for dto in part.entries {
                let key = "\(dto.kind)|\(dto.recordKey)"
                if let existing = table[key] {
                    if let del = existing.deletedAtMs, dto.updatedAtMs <= del { continue }
                    if let cur = existing.dto, dto.updatedAtMs <= cur.updatedAtMs { continue }
                }
                seq += 1
                table[key] = PrefRow(dto: dto, deletedAtMs: nil, seq: seq)
                accepted += 1
            }
            for del in part.deletions {
                let key = "\(del.kind)|\(del.recordKey)"
                if let existing = table[key] {
                    if let cur = existing.dto, del.deletedAtMs < cur.updatedAtMs { continue }
                    if let prevDel = existing.deletedAtMs, del.deletedAtMs <= prevDel { continue }
                }
                seq += 1
                table[key] = PrefRow(dto: nil, deletedAtMs: del.deletedAtMs, seq: seq)
                accepted += 1
            }
            prefSeq[userKey] = seq
            prefRows[userKey] = table
            var resp = readPreferences(userKey: userKey, sinceSeq: part.sinceSeq)
            resp = PreferenceSyncResponseDTO(
                userKey: resp.userKey, serverSeq: resp.serverSeq, accepted: accepted,
                entries: resp.entries, deletions: resp.deletions, serverID: serverID
            )
            return resp
        }

        private func readPreferences(userKey: String, sinceSeq: Int) -> PreferenceSyncResponseDTO {
            let seq = prefSeq[userKey] ?? 0
            let table = prefRows[userKey] ?? [:]
            let entries = table.values.filter { $0.seq > sinceSeq && $0.deletedAtMs == nil }
                .sorted { $0.seq < $1.seq }.compactMap(\.dto)
            let dels = table.filter { $0.value.seq > sinceSeq && $0.value.deletedAtMs != nil }
                .sorted { $0.value.seq < $1.value.seq }
                .compactMap { key, row -> PreferenceSyncDeletionDTO? in
                    guard let ms = row.deletedAtMs, let parsed = PreferenceSyncState.parseStorageKey(key) else { return nil }
                    return PreferenceSyncDeletionDTO(deletion: .init(kind: parsed.kind, recordKey: parsed.recordKey, deletedAt: ProgressSyncMerger.date(fromMilliseconds: ms)))
                }
            return PreferenceSyncResponseDTO(userKey: userKey, serverSeq: seq, entries: entries, deletions: dels, serverID: serverID)
        }
    }

    private final class SpyBackgroundTaskRunner: BackgroundTaskRunning {
        var names: [String] = []
        func run(name: String, operation: @escaping @MainActor () async -> Void) {
            names.append(name)
            Task { @MainActor in await operation() }
        }
    }

    private func makeSignedInApp(
        bangumiID: Int = 7777,
        transport: UnifiedMockServer? = nil,
        bgRunner: SpyBackgroundTaskRunner? = nil
    ) throws -> (AppModel, String) {
        let suite = "com.doki.sync-redesign.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let creds = InMemoryCredentialStore()
        try creds.save(Data("bgm-token-1234567890".utf8), name: "bangumi")
        var env = PlatformEnvironment.testing(credentials: creds)
        if let bgRunner { env.backgroundTaskRunner = bgRunner }
        let app = AppModel(defaults: defaults, environment: env)
        app.usesFixtures = false
        app.demoAccountID = nil
        if let transport {
            app.progressSyncClient = ProgressSyncClient(transport: transport)
            app.preferenceSyncClient = PreferenceSyncClient(transport: transport)
        }
        app.cachedAccount = .init(id: bangumiID, username: "demo", nickname: "Demo", avatar: nil)
        app.accountStatus = HubAccountStatus(
            paired: true,
            bangumi: .init(id: bangumiID, username: "demo", nickname: "Demo", avatar: nil),
            binding: "direct:\(bangumiID)"
        )
        app.directAccountID = bangumiID
        app.activateDirectAccountScope(bangumiID)
        return (app, suite)
    }

    @Test("Bangumi auto-collects uncollected show as watching and advances planned/paused -> watching -> completed")
    func bangumiAutoCollectAdvanceAndComplete() throws {
        let (app, suite) = try makeSignedInApp()
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }

        let subject = try JSONDecoder().decode(
            CatalogSubject.self,
            from: Data(#"{"id":400602,"type":2,"name":"芙莉莲","eps":2}"#.utf8)
        ).subject()
        let ep1 = CatalogEpisode(id: 1001, sort: 1, airdate: "2023-09-29", duration: "24:00").episode(subjectID: subject.id)
        let ep2 = CatalogEpisode(id: 1002, sort: 2, airdate: "2023-10-06", duration: "24:00").episode(subjectID: subject.id)
        app.catalogSubjects[subject.id] = subject
        app.catalogEpisodes[subject.id] = [ep1, ep2]

        // 1. Uncollected show -> marking Ep 1 watched auto-enqueues subject=3 (watching) BEFORE episode=1001.
        app.markWatched(ep1, watched: true)
        #expect(app.resolvedFollowState(for: subject.id) == .watching)
        let subjectIdx = app.syncQueue.items.firstIndex { $0.entity == "subject:400602" && $0.value == 3 }
        let ep1Idx = app.syncQueue.items.firstIndex { $0.entity == "episode:1001" && $0.value == 1 }
        #expect(subjectIdx != nil && ep1Idx != nil && subjectIdx! < ep1Idx!)

        // 2. Marking final main episode watched auto-promotes watching -> completed (2).
        app.markWatched(ep2, watched: true)
        #expect(app.resolvedFollowState(for: subject.id) == .completed)
        let latestSubjectIntent = app.syncQueue.items.last { $0.entity == "subject:400602" }
        #expect(latestSubjectIntent?.value == 2)
    }

    @Test("Bangumi HTTP 400 self-heals on watched episode batch by collecting as watching and retrying once")
    func bangumi400SelfHealsForWatchedEpisodes() async throws {
        let (app, suite) = try makeSignedInApp()
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }

        actor BangumiStub {
            var collected = false
            var calls: [String] = []
            func handle(_ req: URLRequest) -> DirectResponse {
                let url = req.url!
                calls.append("\(req.httpMethod ?? "GET") \(url.path)")
                if url.path == "/v0/users/demo/collections/500" && req.httpMethod == "GET" {
                    return .init(data: Data("{}".utf8), status: collected ? 200 : 404, url: url)
                }
                if url.path == "/v0/users/-/collections/500" && req.httpMethod == "POST" {
                    collected = true
                    return .init(data: Data("{}".utf8), status: 202, url: url)
                }
                if url.path == "/v0/users/-/collections/500/episodes" && req.httpMethod == "PATCH" {
                    return .init(data: Data("{}".utf8), status: collected ? 204 : 400, url: url)
                }
                return .init(data: Data("{}".utf8), status: 200, url: url)
            }
        }

        let stub = BangumiStub()
        app.directAccount = DirectBangumiClient(http: DirectHTTP { req, _ in await stub.handle(req) })
        // Enqueue episode intent directly (simulating stale local collection cache).
        app.syncQueue.enqueue(scope: "direct:7777", entity: "episode:9001", value: 1, parent: "subject:500")
        await app.flushSyncIntents()

        #expect(app.syncQueue.items.isEmpty)
        #expect(app.bangumiFailedSyncCount == 0)
        #expect(app.accountCollectionTypes["bgm-500"] == 3)
        #expect(app.remoteEpisodeStates["bgm-ep-9001"] == true)
    }

    @Test("Bangumi refreshAccount persists ep_status for library cards and triggers delta episode fetch")
    func bangumiEpStatusPersistsAndTriggersDeltaSync() async throws {
        let (app, suite) = try makeSignedInApp()
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }

        actor StubBangumi {
            var epStatus = 4
            var episodeFetchCount = 0
            func handle(_ req: URLRequest) -> DirectResponse {
                let url = req.url!
                if url.path == "/v0/me" {
                    return .init(data: Data(#"{"id":7777,"username":"demo","nickname":"Demo"}"#.utf8), status: 200, url: url)
                }
                if url.path.contains("/collections/888/episodes") {
                    episodeFetchCount += 1
                    let body = #"{"total":1,"data":[{"episode":{"id":8881},"type":2}]}"#
                    return .init(data: Data(body.utf8), status: 200, url: url)
                }
                let body = """
                {"total":1,"data":[{"subject_id":888,"type":3,"ep_status":\(epStatus),"updated_at":"2026-12-05T10:00:00Z","subject":{"id":888,"type":2,"name":"测试番","eps":12}}]}
                """
                return .init(data: Data(body.utf8), status: 200, url: url)
            }
            func bumpEpStatus(_ value: Int) { epStatus = value }
        }

        let stub = StubBangumi()
        app.directAccount = DirectBangumiClient(http: DirectHTTP { req, _ in await stub.handle(req) })
        await app.refreshAccount()

        #expect(app.accountCollectionEpStatus["bgm-888"] == 4)
        let entry = try #require(app.libraryEntries(filter: .watching).first { $0.subject.id == "bgm-888" })
        #expect(entry.watchedCount == 4)
        #expect(entry.statusLine == "已看 4 / 12 话")

        // Remote advances ep_status to 5 -> next refreshAccount triggers delta episode fetch!
        await stub.bumpEpStatus(5)
        await app.refreshAccount()
        try? await Task.sleep(for: .milliseconds(100))
        #expect(app.accountCollectionEpStatus["bgm-888"] == 5)
        #expect(await stub.episodeFetchCount >= 1)
        #expect(app.remoteEpisodeStates["bgm-ep-8881"] == true)
    }

    @Test("Local-First storage decoupling: changing SyncServer URL or toggling sync keeps all local progress & preferences")
    func changingSyncServerURLPreservesLocalData() throws {
        let server1 = UnifiedMockServer(serverID: "srv-1")
        let (app, suite) = try makeSignedInApp(transport: server1)
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }

        app.progress.record(subjectID: "bgm-1", episodeID: "bgm-ep-1", positionSeconds: 420, durationSeconds: 1440)
        app.danmakuPreferences.blockedKeywords = ["剧透"]
        app.disabledOnlineRuleIDs.insert("bad-rule")

        // Enable SyncServer pointing to server A -> data must NOT be wiped!
        try app.saveProgressSyncConfiguration(enabled: true, serverURL: "https://sync-a.example.com", fallbackServerURL: "")
        #expect(app.progress.position(for: "bgm-ep-1")?.positionSeconds == 420)
        #expect(app.danmakuPreferences.blockedKeywords == ["剧透"])
        #expect(app.disabledOnlineRuleIDs.contains("bad-rule"))

        // Switch SyncServer to a new domain -> data STILL 100% preserved, cursor reset!
        app.progressSyncState.lastServerSeqByUser["bgm:7777"] = 99
        try app.saveProgressSyncConfiguration(enabled: true, serverURL: "https://sync-b.example.com", fallbackServerURL: "")
        #expect(app.progress.position(for: "bgm-ep-1")?.positionSeconds == 420)
        #expect(app.danmakuPreferences.blockedKeywords == ["剧透"])
        #expect(app.progressSyncState.lastServerSeqByUser.isEmpty)

        // Disable SyncServer -> data STILL 100% preserved!
        try app.saveProgressSyncConfiguration(enabled: false, serverURL: "https://sync-b.example.com", fallbackServerURL: "")
        #expect(app.progress.position(for: "bgm-ep-1")?.positionSeconds == 420)
        #expect(app.danmakuPreferences.blockedKeywords == ["剧透"])
    }

    @Test("Unified v2 sync: per-item blocklist union, custom rule deletion tombstone, and extended resources sync cleanly")
    func unifiedV2SyncBlocklistUnionRuleDeletionAndExtendedResources() async throws {
        let server = UnifiedMockServer(serverID: "srv-unified")
        let (devA, suiteA) = try makeSignedInApp(bangumiID: 9001, transport: server)
        let (devB, suiteB) = try makeSignedInApp(bangumiID: 9001, transport: server)
        defer {
            UserDefaults(suiteName: suiteA)?.removePersistentDomain(forName: suiteA)
            UserDefaults(suiteName: suiteB)?.removePersistentDomain(forName: suiteB)
        }

        try devA.saveProgressSyncConfiguration(enabled: true, serverURL: "https://sync.example.com", fallbackServerURL: "")
        try devB.saveProgressSyncConfiguration(enabled: true, serverURL: "https://sync.example.com", fallbackServerURL: "")
        // Let initial save sync settle.
        await devA.syncServerUnified(reason: .manual, suppressToast: true)
        await devB.syncServerUnified(reason: .manual, suppressToast: true)

        // 1. Device A adds keyword "剧透", Device B independently adds "刷屏" -> union merge!
        devA.danmakuPreferences.blockedKeywords = ["剧透"]
        devB.danmakuPreferences.blockedKeywords = ["刷屏"]
        // Also verify visual UI prefs stay device-local while logical prefs sync!
        devA.danmakuPreferences.fontScale = 1.4
        devA.danmakuPreferences.showsTop = false
        devB.danmakuPreferences.fontScale = 0.85

        // 2. Device A configures source policy, playback behavior, subject track, search history, and custom rule.
        devA.disabledOnlineRuleIDs.insert("slow-source")
        devA.sourceSelectionPreferences.orderedRuleIDs = ["xifan", "girigiri"]
        devA.playbackPreferences.opEdSkipSeconds = 95
        devA.playbackPreferences.autoPlayNext = true
        devA.bangumiSyncPolicy.watchThresholdPercent = 80
        devA.saveTrackPreference(subjectID: "bgm-42", audioCode: "ja", audioName: "日语", subtitleCode: "zh", subtitleName: "中字", subtitlesDisabled: false)
        devA.rememberSearch("葬送的芙莉莲")

        let customRuleJSON = """
        {"factoryId":"web-selector","version":2,"arguments":{"name":"自建源","searchConfig":{"searchUrl":"https://custom.example.com/s/{keyword}","subjectFormatId":"a","channelFormatId":"no-channel"}}}
        """
        _ = try devA.importCustomOnlineRules(from: Data(customRuleJSON.utf8))
        let customRuleID = try #require(devA.customOnlineRules.first?.id)

        await devA.syncServerUnified(reason: .manual, suppressToast: true)
        await devB.syncServerUnified(reason: .manual, suppressToast: true)
        await devA.syncServerUnified(reason: .manual, suppressToast: true)

        // Both devices have the union of keywords!
        #expect(Set(devA.danmakuPreferences.blockedKeywords) == Set(["剧透", "刷屏"]))
        #expect(Set(devB.danmakuPreferences.blockedKeywords) == Set(["剧透", "刷屏"]))
        // Logical danmaku pref synced, visual fontScale remained device-local!
        #expect(devB.danmakuPreferences.showsTop == false)
        #expect(devB.danmakuPreferences.fontScale == 0.85)
        // Extended resources synced!
        #expect(devB.disabledOnlineRuleIDs.contains("slow-source"))
        #expect(devB.sourceSelectionPreferences.orderedRuleIDs == ["xifan", "girigiri"])
        #expect(devB.playbackPreferences.opEdSkipSeconds == 95)
        #expect(devB.playbackPreferences.autoPlayNext == true)
        #expect(devB.bangumiSyncPolicy.watchThresholdPercent == 80)
        #expect(devB.trackPreference(for: "bgm-42")?.audioLanguageCode == "ja")
        #expect(devB.searchHistory.contains("葬送的芙莉莲"))
        #expect(devB.customOnlineRules.contains { $0.id == customRuleID })

        // 3. Device A deletes custom rule AND deletes keyword "剧透" -> Device B deletes them (no resurrection!).
        devA.removeCustomOnlineRule(id: customRuleID)
        devA.danmakuPreferences.blockedKeywords.removeAll { $0 == "剧透" }
        await devA.syncServerUnified(reason: .manual, suppressToast: true)
        await devB.syncServerUnified(reason: .manual, suppressToast: true)

        #expect(!devB.customOnlineRules.contains { $0.id == customRuleID })
        #expect(devB.danmakuPreferences.blockedKeywords == ["刷屏"])
    }

    @Test("Pre-play micro-sync pulls latest cross-device position & background flush uses BackgroundTaskRunner")
    func prePlayMicroSyncAndBackgroundRunner() async throws {
        let server = UnifiedMockServer(serverID: "srv-preplay")
        let bgSpy = SpyBackgroundTaskRunner()
        let (devA, suiteA) = try makeSignedInApp(bangumiID: 5555, transport: server)
        let (devB, suiteB) = try makeSignedInApp(bangumiID: 5555, transport: server, bgRunner: bgSpy)
        defer {
            UserDefaults(suiteName: suiteA)?.removePersistentDomain(forName: suiteA)
            UserDefaults(suiteName: suiteB)?.removePersistentDomain(forName: suiteB)
        }

        try devA.saveProgressSyncConfiguration(enabled: true, serverURL: "https://sync.example.com", fallbackServerURL: "")
        try devB.saveProgressSyncConfiguration(enabled: true, serverURL: "https://sync.example.com", fallbackServerURL: "")
        await devA.syncServerUnified(reason: .manual, suppressToast: true)
        await devB.syncServerUnified(reason: .manual, suppressToast: true)

        devA.progress.record(subjectID: "bgm-10", episodeID: "bgm-ep-10", positionSeconds: 777, durationSeconds: 1440)
        devA.progressSyncState.markRecorded(episodeID: "bgm-ep-10")
        await devA.syncServerUnified(reason: .manual, suppressToast: true)

        // Device B performs lightweight pre-play micro-sync via GET /v2/sync.
        await devB.prePlayMicroSync(timeoutMilliseconds: 800)
        #expect(devB.progress.position(for: "bgm-ep-10")?.positionSeconds == 777)

        // Background flush wraps sync inside platform backgroundTaskRunner.
        devB.progress.record(subjectID: "bgm-10", episodeID: "bgm-ep-10", positionSeconds: 800, durationSeconds: 1440)
        devB.progressSyncState.markRecorded(episodeID: "bgm-ep-10")
        devB.flushPendingWrites()
        #expect(bgSpy.names.contains("doki.sync.background"))
    }

    @Test("A stale base revision rebases and retries instead of dropping the newer local progress")
    func staleBaseRevisionRebasesAndRetries() async throws {
        let server = UnifiedMockServer(serverID: "srv-conflict")
        let (devA, suiteA) = try makeSignedInApp(bangumiID: 8888, transport: server)
        let (devB, suiteB) = try makeSignedInApp(bangumiID: 8888, transport: server)
        defer {
            UserDefaults(suiteName: suiteA)?.removePersistentDomain(forName: suiteA)
            UserDefaults(suiteName: suiteB)?.removePersistentDomain(forName: suiteB)
        }
        try devA.saveProgressSyncConfiguration(enabled: true, serverURL: "https://sync.example.com", fallbackServerURL: "")
        try devB.saveProgressSyncConfiguration(enabled: true, serverURL: "https://sync.example.com", fallbackServerURL: "")

        let sessionA = UUID()
        let sessionA2 = UUID()
        let sessionB = UUID()
        let t1 = Date(timeIntervalSince1970: 1_700_100_000)
        let t2 = Date(timeIntervalSince1970: 1_700_200_000)
        let t3 = Date(timeIntervalSince1970: 1_700_300_000)

        devA.progress.record(subjectID: "bgm-90", episodeID: "bgm-ep-900", positionSeconds: 900,
                             durationSeconds: 1440, at: t1)
        devA.progressSyncState.markRecorded(episodeID: "bgm-ep-900", sessionID: sessionA)
        await devA.syncServerUnified(reason: .manual, suppressToast: true)
        #expect(devA.progressSyncState.dirtyEpisodeIDs.isEmpty)

        await devB.syncServerUnified(reason: .manual, suppressToast: true)
        #expect(devB.progress.position(for: "bgm-ep-900")?.positionSeconds == 900)

        // Device A rewinds from a fresh playback session, advancing the server.
        devA.progress.record(subjectID: "bgm-90", episodeID: "bgm-ep-900", positionSeconds: 180,
                             durationSeconds: 1440, at: t2)
        devA.progressSyncState.markRecorded(episodeID: "bgm-ep-900", sessionID: sessionA2)
        await devA.syncServerUnified(reason: .manual, suppressToast: true)

        // Device B still holds A's older revision. Its newer rewind must not be
        // silently marked synced; the client rebases and retries.
        devB.progress.record(subjectID: "bgm-90", episodeID: "bgm-ep-900", positionSeconds: 500,
                             durationSeconds: 1440, at: t3)
        devB.progressSyncState.markRecorded(episodeID: "bgm-ep-900", sessionID: sessionB)
        await devB.syncServerUnified(reason: .manual, suppressToast: true)
        #expect(devB.progressSyncState.dirtyEpisodeIDs.isEmpty)
        #expect(devB.progress.position(for: "bgm-ep-900")?.positionSeconds == 500)

        await devA.syncServerUnified(reason: .manual, suppressToast: true)
        #expect(devA.progress.position(for: "bgm-ep-900")?.positionSeconds == 500)
    }

    @Test("Per-subject source binding syncs to another device and is available before selection")
    func subjectSourceBindingSyncsAcrossDevices() async throws {
        let server = UnifiedMockServer(serverID: "srv-source-binding")
        let (devA, suiteA) = try makeSignedInApp(bangumiID: 9999, transport: server)
        let (devB, suiteB) = try makeSignedInApp(bangumiID: 9999, transport: server)
        defer {
            UserDefaults(suiteName: suiteA)?.removePersistentDomain(forName: suiteA)
            UserDefaults(suiteName: suiteB)?.removePersistentDomain(forName: suiteB)
        }
        try devA.saveProgressSyncConfiguration(enabled: true, serverURL: "https://sync.example.com", fallbackServerURL: "")
        try devB.saveProgressSyncConfiguration(enabled: true, serverURL: "https://sync.example.com", fallbackServerURL: "")

        let ruleJSON = #"{"factoryId":"web-selector","version":2,"arguments":{"name":"SameLine","searchConfig":{"searchUrl":"https://source.example/search?q={keyword}","subjectFormatId":"a","channelFormatId":"no-channel","selectorSubjectFormatA":{"selectLists":"a"},"selectorChannelFormatNoChannel":{"selectEpisodes":"a"}}}}"#
        let rule = try JSONDecoder().decode(OnlineSourceRule.self, from: Data(ruleJSON.utf8))
        let sourceSubject = OnlineSourceSubject(
            id: "source-show",
            name: "Test Show",
            url: URL(string: "https://source.example/show")!,
            sourceID: rule.id
        )
        let sourceEpisode = OnlineSourceEpisode(
            id: "source-ep-1",
            number: 1,
            title: "第 1 话",
            channel: "主线",
            url: URL(string: "https://source.example/show/1")!
        )
        let playedAt = Date(timeIntervalSince1970: 1_700_400_000)
        devA.noteSourceBinding(
            episodeID: "bgm-ep-400",
            subjectID: "bgm-400",
            bgmEpisodeID: 400,
            bgmSort: 1,
            rule: rule,
            sourceSubject: sourceSubject,
            sourceEpisode: sourceEpisode,
            provenance: .auto,
            at: playedAt
        )
        #expect(devA.preferenceSyncState.dirtyKeys.contains("source_policy|binding:bgm-400"))

        await devA.syncServerUnified(reason: .manual, suppressToast: true)
        // Playback preparation uses the lightweight pre-play pull, not a full
        // manual sync. The binding must be available from that path too.
        await devB.prePlayMicroSync(timeoutMilliseconds: 2_000)

        #expect(devB.subjectSourceBindings["bgm-400"]?.binding.ruleID == rule.id)
        #expect(devB.sourceBindings["bgm-ep-400"]?.ruleID == rule.id)
        #expect(devB.subjectSourceBindings["bgm-400"]?.updatedAt != nil)
    }

    @Test("Manual source selection marks both manual memory and last-used binding dirty")
    func manualSourceSelectionMarksSyncStateDirty() throws {
        let (app, suite) = try makeSignedInApp(bangumiID: 4444)
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }

        let subject = try JSONDecoder().decode(
            CatalogSubject.self,
            from: Data(#"{"id":400,"type":2,"name":"Source Test","platform":"TV","eps":1}"#.utf8)
        ).subject()
        let episode = Episode(
            id: "bgm-ep-40001", bgmEpisodeId: 40001, subjectID: subject.id,
            number: 1, sort: 1, title: "第 1 话", synopsis: "",
            durationSeconds: 1440, airDate: nil, availability: .available
        )
        let ruleJSON = #"{"factoryId":"web-selector","version":2,"arguments":{"name":"SameLine","searchConfig":{"searchUrl":"https://source.example/search?q={keyword}","subjectFormatId":"a","channelFormatId":"no-channel","selectorSubjectFormatA":{"selectLists":"a"},"selectorChannelFormatNoChannel":{"selectEpisodes":"a"}}}}"#
        let rule = try JSONDecoder().decode(OnlineSourceRule.self, from: Data(ruleJSON.utf8))
        let sourceSubject = OnlineSourceSubject(
            id: "source-show", name: "Source Test",
            url: URL(string: "https://source.example/show")!, sourceID: rule.id
        )
        let sourceEpisode = OnlineSourceEpisode(
            id: "source-ep-1", number: 1, title: "第 1 话", channel: "主线",
            url: URL(string: "https://source.example/show/1")!
        )
        let selection = DirectSourceSelection(subject: subject, episode: episode, startAt: 0)
        app.sourceSelection = selection
        app.presentDirectAsset(
            DirectResolvedAsset(
                mediaID: sourceEpisode.id,
                url: URL(string: "https://media.example/1.m3u8")!,
                mediaType: "m3u8"
            ),
            selection: selection,
            source: rule,
            sourceEpisode: sourceEpisode,
            sourceSubject: sourceSubject,
            provenance: .manual,
            rememberManual: true,
            manualEpisodes: [sourceEpisode]
        )

        #expect(app.manualMemories[subject.id] != nil)
        #expect(app.preferenceSyncState.dirtyKeys.contains("manual_memory|" + subject.id))
        #expect(app.preferenceSyncState.dirtyKeys.contains(
            "source_policy|" + AppModel.sourceBindingRecordKey(subjectID: subject.id)
        ))
    }

    @Test("Backup import marks restored progress and preferences dirty for cloud sync")
    func backupImportMarksDataDirtyForSync() throws {
        let (source, suiteSrc) = try makeSignedInApp(bangumiID: 3333)
        let (target, suiteDst) = try makeSignedInApp(bangumiID: 3333)
        defer {
            UserDefaults(suiteName: suiteSrc)?.removePersistentDomain(forName: suiteSrc)
            UserDefaults(suiteName: suiteDst)?.removePersistentDomain(forName: suiteDst)
        }

        source.progress.record(subjectID: "bgm-77", episodeID: "bgm-ep-77", positionSeconds: 600, durationSeconds: 1440)
        source.danmakuPreferences.blockedKeywords = ["备份屏蔽词"]
        source.bangumiSyncPolicy.watchThresholdPercent = 80
        let archiveData = try source.exportFullBackupData()

        try target.importFullBackupData(archiveData)
        #expect(target.progress.position(for: "bgm-ep-77")?.positionSeconds == 600)
        #expect(target.progressSyncState.dirtyEpisodeIDs.contains("bgm-ep-77"))
        #expect(target.bangumiSyncPolicy.watchThresholdPercent == 80)
        #expect(target.preferenceSyncState.dirtyKeys.contains("source_policy|global"))
        #expect(target.preferenceSyncState.dirtyKeys.contains("playback_behavior|global"))
        #expect(target.preferenceSyncState.dirtyKeys.contains("danmaku_logic|global"))
    }

    @Test("Local-only history clear keeps cloud intact, receives new remote watches, and restores full cloud history on manual sync")
    func localClearAllowsManualSyncToRestoreCloudHistoryAndStillAcceptsNewWatches() async throws {
        let server = UnifiedMockServer(serverID: "srv-local-clear")
        let (devA, suiteA) = try makeSignedInApp(bangumiID: 6666, transport: server)
        let (devB, suiteB) = try makeSignedInApp(bangumiID: 6666, transport: server)
        defer {
            UserDefaults(suiteName: suiteA)?.removePersistentDomain(forName: suiteA)
            UserDefaults(suiteName: suiteB)?.removePersistentDomain(forName: suiteB)
        }

        try devA.saveProgressSyncConfiguration(enabled: true, serverURL: "https://sync.example.com", fallbackServerURL: "")
        try devB.saveProgressSyncConfiguration(enabled: true, serverURL: "https://sync.example.com", fallbackServerURL: "")
        await devA.syncServerUnified(reason: .manual, suppressToast: true)
        await devB.syncServerUnified(reason: .manual, suppressToast: true)

        // Device B records two episodes and syncs to cloud; Device A receives both.
        let t1 = Date(timeIntervalSince1970: 1_700_010_000)
        devB.progress.record(subjectID: "bgm-101", episodeID: "bgm-ep-1011", positionSeconds: 320, durationSeconds: 1440, at: t1)
        devB.progress.record(subjectID: "bgm-102", episodeID: "bgm-ep-1021", positionSeconds: 640, durationSeconds: 1440, at: t1)
        devB.progressSyncState.markRecorded(episodeID: "bgm-ep-1011")
        devB.progressSyncState.markRecorded(episodeID: "bgm-ep-1021")
        await devB.syncServerUnified(reason: .manual, suppressToast: true)
        await devA.syncServerUnified(reason: .manual, suppressToast: true)
        #expect(devA.progress.positions.count == 2)

        // 1. Device A clears local-only history (NOT shared cloud clear).
        devA.clearPlaybackHistory(shared: false)
        #expect(devA.progress.positions.isEmpty)
        #expect(devA.progressSyncState.pendingClearBefore == nil)

        // 2. Background auto-sync does not wipe Device B and does not immediately undo local clear.
        await devA.syncServerUnified(reason: .activation, suppressToast: true)
        await devB.syncServerUnified(reason: .activation, suppressToast: true)
        #expect(devA.progress.positions.isEmpty)
        #expect(devB.progress.positions.count == 2)

        // 3. Device B plays episode 1011 again at newer t2 -> Device A receives the new update (not blackholed!).
        let t2 = Date(timeIntervalSince1970: 1_700_020_000)
        devB.progress.record(subjectID: "bgm-101", episodeID: "bgm-ep-1011", positionSeconds: 900, durationSeconds: 1440, at: t2)
        devB.progressSyncState.markRecorded(episodeID: "bgm-ep-1011")
        await devB.syncServerUnified(reason: .manual, suppressToast: true)
        await devA.syncServerUnified(reason: .activation, suppressToast: true)
        #expect(devA.progress.position(for: "bgm-ep-1011")?.positionSeconds == 900)
        #expect(devA.progress.position(for: "bgm-ep-1021") == nil)

        // 4. Device A taps manual sync -> resets cursor and restores ALL active cloud records (including 1021!).
        await devA.syncServerUnified(reason: .manual, suppressToast: true)
        #expect(devA.progress.position(for: "bgm-ep-1011")?.positionSeconds == 900)
        #expect(devA.progress.position(for: "bgm-ep-1021")?.positionSeconds == 640)
        #expect(devA.progressSyncState.localClearNeedsFullPull == nil)

        // 5. Legacy self-healing: even if a device already had persisted hiddenEpisodeIDs from an older build,
        // manual sync clears hiddenEpisodeIDs and pulls everything back cleanly.
        devA.progress.clearAll()
        devA.progressSyncState.hideLocally(episodeIDs: ["bgm-ep-1011", "bgm-ep-1021"])
        await devA.syncServerUnified(reason: .manual, suppressToast: true)
        #expect(devA.progress.position(for: "bgm-ep-1011")?.positionSeconds == 900)
        #expect(devA.progress.position(for: "bgm-ep-1021")?.positionSeconds == 640)
        #expect(devA.progressSyncState.hiddenEpisodeIDs == nil)
    }
}
