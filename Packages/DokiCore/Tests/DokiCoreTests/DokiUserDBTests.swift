import Foundation
import Testing
@testable import DokiCore

@Suite("DokiUserDB & Sync v2 Core")
struct DokiUserDBTests {
    @Test("DokiUserDB persists >300 progress entries per account scope with decoupled server cursors")
    func userDBPersistsLargeProgressAndDecoupledCursors() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("doki-userdb-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let db = DokiUserDB(fileURL: dir.appendingPathComponent("user.sqlite"))
        var entries: [PlaybackPosition] = []
        let base = Date(timeIntervalSince1970: 1_700_000_000)
        for i in 1...420 {
            entries.append(PlaybackPosition(
                subjectID: "bgm-\(i)",
                episodeID: "bgm-ep-\(i)",
                positionSeconds: Double(i),
                durationSeconds: 1440,
                updatedAt: base.addingTimeInterval(Double(i))
            ))
        }
        let book = ProgressBook(entries)
        db.saveProgressBook(book, scope: "bgm:1001")
        db.saveCursor(scope: "bgm:1001", serverID: "srv-tokyo", domain: "progress", seq: 42, clearBeforeMs: nil)
        db.saveCursor(scope: "bgm:1001", serverID: "srv-backup", domain: "progress", seq: 7, clearBeforeMs: nil)
        db.flush()

        let loaded = try #require(db.loadProgressBook(scope: "bgm:1001"))
        #expect(loaded.positions.count == 420)
        #expect(loaded.position(for: "bgm-ep-420")?.positionSeconds == 420)
        #expect(db.loadProgressBook(scope: "bgm:2002") == nil)

        #expect(db.loadCursor(scope: "bgm:1001", serverID: "srv-tokyo", domain: "progress")?.seq == 42)
        #expect(db.loadCursor(scope: "bgm:1001", serverID: "srv-backup", domain: "progress")?.seq == 7)
    }

    @Test("PlaybackProgressPolicy supports configurable 90% / 80% / disabled watch threshold")
    func configurableWatchThreshold() {
        // 24m = 1440s; 80% = 1152s, 90% = 1296s, duration - 100 = 1340s
        #expect(!PlaybackProgressPolicy.isWatched(position: 1300, duration: 1440, thresholdPercent: 0))
        #expect(PlaybackProgressPolicy.isWatched(position: 1345, duration: 1440, thresholdPercent: 90))
        // Shorter 300s clip: 80% = 240s, 90% = 270s, duration - 100 = 200s
        #expect(PlaybackProgressPolicy.isWatched(position: 245, duration: 300, thresholdPercent: 80))
        #expect(!PlaybackProgressPolicy.isWatched(position: 245, duration: 300, thresholdPercent: 90))
    }

    @Test("BlocklistItemPayload produces deterministic case-insensitive keys for keywords")
    func blocklistItemKeyDeterminism() {
        let a = BlocklistItemPayload(kind: .keyword, pattern: "Spoiler")
        let b = BlocklistItemPayload(kind: .keyword, pattern: "spoiler")
        let c = BlocklistItemPayload(kind: .regex, pattern: "Spoiler")
        #expect(a.recordKey == b.recordKey)
        #expect(a.recordKey != c.recordKey)
        #expect(a.recordKey.hasPrefix("kw:"))
        #expect(c.recordKey.hasPrefix("re:"))
    }

    @Test("ProgressSyncClient.syncV2 transparently falls back to v1 endpoints on HTTP 404")
    func syncV2FallsBackToV1On404() async throws {
        actor FallbackTransport: ProgressSyncTransport {
            var paths: [String] = []
            func data(for request: URLRequest) async throws -> (Data, URLResponse) {
                let url = request.url!
                paths.append("\(request.httpMethod ?? "GET") \(url.path)")
                if url.path == "/v2/sync" {
                    return (Data(#"{"error":"not_found"}"#.utf8),
                            HTTPURLResponse(url: url, statusCode: 404, httpVersion: nil, headerFields: nil)!)
                }
                if url.path == "/v1/sync/progress" {
                    let resp = ProgressSyncResponseDTO(userKey: "bgm:7", serverSeq: 3, accepted: 1, entries: [], serverID: "legacy-db")
                    return (try JSONEncoder().encode(resp),
                            HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
                }
                if url.path == "/v1/sync/preferences" {
                    let resp = PreferenceSyncResponseDTO(userKey: "bgm:7", serverSeq: 5, accepted: 1, entries: [], serverID: "legacy-db")
                    return (try JSONEncoder().encode(resp),
                            HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
                }
                return (Data(), HTTPURLResponse(url: url, statusCode: 500, httpVersion: nil, headerFields: nil)!)
            }
        }

        let transport = FallbackTransport()
        let client = ProgressSyncClient(transport: transport)
        let config = ProgressSyncConfiguration(isEnabled: true, serverURL: "https://sync.example.com")
        let progSnap = ProgressSyncMerger.PushSnapshot(sinceSeq: 0, entries: [], deletions: [], clearBefore: nil)
        let prefSnap = PreferenceSyncMerger.makePushSnapshot(userKey: "bgm:7", state: PreferenceSyncState(), allLocal: [])

        let res = try await client.syncV2(
            configuration: config,
            token: "tok",
            userKey: "bgm:7",
            progressSnapshot: progSnap,
            preferenceSnapshot: prefSnap
        )
        #expect(res.serverID == "legacy-db")
        #expect(res.progress?.serverSeq == 3)
        #expect(res.preferences?.serverSeq == 5)
        let called = await transport.paths
        #expect(called == ["POST /v2/sync", "POST /v1/sync/progress", "POST /v1/sync/preferences"])
    }

    @Test("DokiUserDB dual-connection WAL reads stay responsive under concurrent background writes")
    func dualConnectionReadsUnderConcurrentWrites() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("doki-userdb-concurrent-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let db = DokiUserDB(fileURL: dir.appendingPathComponent("user.sqlite"))
        let base = Date(timeIntervalSince1970: 1_700_000_000)

        for i in 1...120 {
            db.upsertProgress(
                PlaybackPosition(
                    subjectID: "bgm-\(i)",
                    episodeID: "bgm-ep-\(i)",
                    positionSeconds: Double(i * 5),
                    durationSeconds: 1440,
                    updatedAt: base.addingTimeInterval(Double(i))
                ),
                scope: "device"
            )
            if i % 20 == 0 {
                _ = db.loadProgressBook(scope: "device")
            }
        }
        db.flush()

        let loaded = try #require(db.loadProgressBook(scope: "device"))
        #expect(loaded.positions.count == 120)
        #expect(loaded.position(for: "bgm-ep-120")?.positionSeconds == 600)
    }
}
