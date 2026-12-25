import XCTest
import DokiCore
@testable import Doki
@testable import DokiAppCore

@MainActor
final class ProgressSyncAppModelTests: XCTestCase {
    private actor MockSyncServerTransport: ProgressSyncTransport {
        struct StoredRecord {
            var entry: ProgressSyncEntryDTO?
            var deletedAtMs: Int64?
            var seq: Int
        }

        private var seqByUser: [String: Int] = [:]
        private var recordsByUser: [String: [String: StoredRecord]] = [:]
        private var requiredToken: String?

        init(requiredToken: String? = nil) {
            self.requiredToken = requiredToken
        }

        func data(for request: URLRequest) async throws -> (Data, URLResponse) {
            let url = request.url!
            if let requiredToken {
                let auth = request.value(forHTTPHeaderField: "Authorization")
                if auth != "Bearer \(requiredToken)" {
                    return (
                        Data(#"{"error":"unauthorized"}"#.utf8),
                        HTTPURLResponse(url: url, statusCode: 401, httpVersion: nil, headerFields: nil)!
                    )
                }
            }
            if url.path == "/health" {
                let payload = #"{"ok":true,"service":"doki-progress-sync","version":1,"users":1,"records":0}"#
                return (
                    Data(payload.utf8),
                    HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
                )
            }
            guard url.path == "/v1/sync/progress" else {
                return (
                    Data(#"{"error":"not_found"}"#.utf8),
                    HTTPURLResponse(url: url, statusCode: 404, httpVersion: nil, headerFields: nil)!
                )
            }
            let req = try JSONDecoder().decode(ProgressSyncRequestDTO.self, from: request.httpBody ?? Data())
            var seq = seqByUser[req.userKey] ?? 0
            var table = recordsByUser[req.userKey] ?? [:]
            var accepted = 0

            for dto in req.entries {
                if let existing = table[dto.episodeID] {
                    if let del = existing.deletedAtMs, dto.updatedAtMs <= del { continue }
                    if let cur = existing.entry, dto.updatedAtMs <= cur.updatedAtMs { continue }
                }
                seq += 1
                table[dto.episodeID] = StoredRecord(entry: dto, deletedAtMs: nil, seq: seq)
                accepted += 1
            }

            for del in req.deletions {
                if let existing = table[del.episodeID] {
                    if let cur = existing.entry, del.deletedAtMs < cur.updatedAtMs { continue }
                    if let prevDel = existing.deletedAtMs, del.deletedAtMs <= prevDel { continue }
                }
                seq += 1
                table[del.episodeID] = StoredRecord(entry: nil, deletedAtMs: del.deletedAtMs, seq: seq)
                accepted += 1
            }

            seqByUser[req.userKey] = seq
            recordsByUser[req.userKey] = table

            let changedEntries = table.values
                .filter { $0.seq > req.sinceSeq && $0.deletedAtMs == nil }
                .sorted { $0.seq < $1.seq }
                .compactMap(\.entry)
            let deletionDTOs: [ProgressSyncDeletionDTO] = table
                .filter { $0.value.seq > req.sinceSeq && $0.value.deletedAtMs != nil }
                .sorted { $0.value.seq < $1.value.seq }
                .compactMap { episodeID, rec in
                    guard let ms = rec.deletedAtMs else { return nil }
                    return ProgressSyncDeletionDTO(
                        deletion: ProgressSyncDeletion(
                            episodeID: episodeID,
                            deletedAt: ProgressSyncMerger.date(fromMilliseconds: ms)
                        )
                    )
                }

            let response = ProgressSyncResponseDTO(
                userKey: req.userKey,
                serverSeq: seq,
                clearBeforeMs: nil,
                accepted: accepted,
                entries: changedEntries,
                deletions: deletionDTOs
            )
            let encoded = try JSONEncoder().encode(response)
            return (encoded, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
    }

    private func makeSignedInModel(
        suite: String,
        credentialNamespace: String,
        bangumiID: Int = 424242,
        transport: MockSyncServerTransport
    ) throws -> AppModel {
        TVCredentialStore.testingNamespace = credentialNamespace
        try TVCredentialStore.save(Data("bgm-token-1234567890".utf8), name: "bangumi")
        let defaults = UserDefaults(suiteName: suite)!
        let model = AppModel(defaults: defaults)
        model.usesFixtures = false
        model.progressSyncClient = ProgressSyncClient(transport: transport)
        model.directAccountID = bangumiID
        model.cachedAccount = CachedBangumiAccount(id: bangumiID, username: "demo", nickname: "Demo", avatar: nil)
        model.accountScope = "direct:\(bangumiID)"
        return model
    }

    func testTwoDevicesSyncProgressContinueWatchingRewindAndDeletion() async throws {
        let server = MockSyncServerTransport(requiredToken: "home-secret")

        let suiteA = "doki.sync.a.\(UUID().uuidString)"
        let nsA = "sync-ns-a-\(UUID().uuidString)"
        let suiteB = "doki.sync.b.\(UUID().uuidString)"
        let nsB = "sync-ns-b-\(UUID().uuidString)"
        defer {
            TVCredentialStore.testingNamespace = nsA; _ = TVCredentialStore.clearAll()
            TVCredentialStore.testingNamespace = nsB; _ = TVCredentialStore.clearAll()
            UserDefaults(suiteName: suiteA)?.removePersistentDomain(forName: suiteA)
            UserDefaults(suiteName: suiteB)?.removePersistentDomain(forName: suiteB)
        }

        let deviceA = try makeSignedInModel(suite: suiteA, credentialNamespace: nsA, transport: server)
        let deviceB = try makeSignedInModel(suite: suiteB, credentialNamespace: nsB, transport: server)

        try deviceA.saveProgressSyncConfiguration(
            enabled: true,
            serverURL: "192.0.2.10:8790",
            fallbackServerURL: "",
            tokenInput: "home-secret"
        )
        try deviceB.saveProgressSyncConfiguration(
            enabled: true,
            serverURL: "http://192.0.2.10:8790",
            fallbackServerURL: "",
            tokenInput: "home-secret"
        )

        // Device A watches a Bangumi show at 640s.
        let t1 = Date(timeIntervalSince1970: 1_700_000_100)
        deviceA.progress.record(
            subjectID: "bgm-400602",
            episodeID: "bgm-ep-123456",
            positionSeconds: 640,
            durationSeconds: 1440,
            sourceID: "girigiri",
            at: t1,
            subjectTitle: "葬送的芙莉莲",
            episodeTitle: "冒险的结束",
            episodeNumber: 1,
            episodeSort: 1,
            posterURL: URL(string: "https://lain.bgm.tv/pic/cover/c/123.jpg"),
            bgmSubjectID: 400602,
            bgmEpisodeID: 123456
        )
        deviceA.progressSyncState.markRecorded(episodeID: "bgm-ep-123456")

        await deviceA.syncPlaybackProgress(reason: .manual)
        XCTAssertNil(deviceA.progressSyncState.lastError)

        // Device B (empty catalog!) pulls and sees it in both history AND continueWatching.
        await deviceB.syncPlaybackProgress(reason: .manual)
        XCTAssertEqual(deviceB.progress.position(for: "bgm-ep-123456")?.positionSeconds, 640)
        XCTAssertEqual(deviceB.playbackHistoryItems.first?.entry.episodeID, "bgm-ep-123456")
        XCTAssertEqual(deviceB.continueWatching.first?.subject.title, "葬送的芙莉莲")
        XCTAssertEqual(deviceB.continueWatching.first?.episode.number, 1)

        // Device B rewinds to 180s at newer t2 -> Device A receives rewind.
        let t2 = Date(timeIntervalSince1970: 1_700_000_200)
        deviceB.progress.record(
            subjectID: "bgm-400602",
            episodeID: "bgm-ep-123456",
            positionSeconds: 180,
            durationSeconds: 1440,
            at: t2
        )
        deviceB.progressSyncState.markRecorded(episodeID: "bgm-ep-123456")
        await deviceB.syncPlaybackProgress(reason: .manual)
        await deviceA.syncPlaybackProgress(reason: .manual)
        XCTAssertEqual(deviceA.progress.position(for: "bgm-ep-123456")?.positionSeconds, 180)

        // Device A deletes the history item -> Device B removes it on sync.
        deviceA.deletePlaybackHistory(episodeID: "bgm-ep-123456")
        try? await Task.sleep(for: .milliseconds(150))
        await deviceA.syncPlaybackProgress(reason: .manual)
        await deviceB.syncPlaybackProgress(reason: .manual)
        XCTAssertNil(deviceB.progress.position(for: "bgm-ep-123456"))
        XCTAssertTrue(deviceB.continueWatching.isEmpty)
    }

    func testProgressSyncConfigurationPersistsAcrossRelaunch() throws {
        let suite = "doki.sync.persist.\(UUID().uuidString)"
        let ns = "sync-persist-\(UUID().uuidString)"
        defer {
            TVCredentialStore.testingNamespace = ns; _ = TVCredentialStore.clearAll()
            UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
        }
        TVCredentialStore.testingNamespace = ns
        let model1 = AppModel(defaults: UserDefaults(suiteName: suite)!)
        try model1.saveProgressSyncConfiguration(
            enabled: true,
            serverURL: "192.0.2.10:8790",
            fallbackServerURL: "http://192.0.2.27:8790",
            tokenInput: "my-token"
        )
        XCTAssertTrue(model1.hasSavedProgressSyncToken)

        let model2 = AppModel(defaults: UserDefaults(suiteName: suite)!)
        XCTAssertTrue(model2.progressSyncConfig.isEnabled)
        XCTAssertEqual(model2.progressSyncConfig.serverURL, "http://192.0.2.10:8790")
        XCTAssertEqual(model2.progressSyncConfig.fallbackServerURL, "http://192.0.2.27:8790")
        XCTAssertTrue(model2.hasSavedProgressSyncToken)
    }

    func testHomeSyncAccountSwitchDoesNotImportPreviousAccountHistory() async throws {
        let suite = "doki.sync.isolation.\(UUID().uuidString)"
        let namespace = "sync-isolation-\(UUID().uuidString)"
        defer {
            TVCredentialStore.testingNamespace = namespace; _ = TVCredentialStore.clearAll()
            UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
        }
        let model = try makeSignedInModel(suite: suite, credentialNamespace: namespace, transport: MockSyncServerTransport())
        try model.saveProgressSyncConfiguration(enabled: false, serverURL: "http://localhost:8790", fallbackServerURL: "")
        model.progress.record(subjectID: "bgm-1", episodeID: "bgm-ep-2", positionSeconds: 300, durationSeconds: 1440)
        model.progressSyncState.markRecorded(episodeID: "bgm-ep-2")
        model.activateDirectAccountScope(101)
        XCTAssertNil(model.progress.position(for: "bgm-ep-2"))
        XCTAssertTrue(model.progressSyncState.dirtyEpisodeIDs.isEmpty)
        model.activateDirectAccountScope(424242)
        XCTAssertEqual(model.progress.position(for: "bgm-ep-2")?.positionSeconds, 300)
        XCTAssertTrue(model.progressSyncState.dirtyEpisodeIDs.contains("bgm-ep-2"))
    }
}
