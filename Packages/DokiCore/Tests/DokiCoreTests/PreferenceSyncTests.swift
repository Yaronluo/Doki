import Foundation
import Testing
@testable import DokiCore

@Suite
struct PreferenceSyncTests {
    @Test
    func latePreferenceEchoCannotAcknowledgeMoreRecentEdit() throws {
        let user = "bgm:42"
        let first = Date(timeIntervalSince1970: 1_700_000_000)
        let old = try AnyCodableJSON.encode(BlocklistFixture(blockedKeywords: ["old"]))
        let new = try AnyCodableJSON.encode(BlocklistFixture(blockedKeywords: ["new"]))
        var state = PreferenceSyncState()
        state.markRecorded(kind: .blocklist, recordKey: "global", at: first)
        let snapshot = PreferenceSyncMerger.makePushSnapshot(userKey: user, state: state, allLocal: [
            .init(kind: .blocklist, recordKey: "global", payload: old, updatedAt: first)
        ])
        state.markRecorded(kind: .blocklist, recordKey: "global", at: first)
        var local = new
        PreferenceSyncMerger.applyResponse(userKey: user, snapshot: snapshot, response: .init(
            userKey: user, serverSeq: 1, accepted: 1, entries: [
                .init(kind: .blocklist, recordKey: "global", payload: old,
                      updatedAtMs: ProgressSyncMerger.milliseconds(from: first))
            ]), state: &state, applyEntry: { _, _, payload, _ in local = payload },
            applyDeletion: { _, _, _ in Issue.record("Unexpected deletion") })
        #expect(local == new)
        #expect(state.dirtyKeys.contains("blocklist|global"))
    }

    @Test
    func rejectedPreferenceRemainsPendingAndRecordsFailure() throws {
        let user = "bgm:42"
        var state = PreferenceSyncState()
        state.markRecorded(kind: .blocklist, recordKey: "global")
        let snapshot = PreferenceSyncMerger.makePushSnapshot(userKey: user, state: state, allLocal: [
            .init(kind: .blocklist, recordKey: "global", payload: try AnyCodableJSON([:]), updatedAt: .now)
        ])
        PreferenceSyncMerger.applyResponse(userKey: user, snapshot: snapshot,
            response: .init(userKey: user, serverSeq: 0, rejectedKeys: ["blocklist|global"]),
            state: &state, applyEntry: { _, _, _, _ in }, applyDeletion: { _, _, _ in })
        #expect(state.dirtyKeys.contains("blocklist|global"))
        #expect(state.lastError != nil)
    }

    @Test
    func firstSyncUploadsAllLocalEntriesAndLWWAppliesRemote() throws {
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let t1 = Date(timeIntervalSince1970: 1_700_000_010)
        let local = [
            PreferenceSyncMerger.LocalEntry(
                kind: .danmakuOffset,
                recordKey: "src-a",
                payload: try AnyCodableJSON.encode(OffsetFixture(seconds: -2.5)),
                updatedAt: t0
            ),
            PreferenceSyncMerger.LocalEntry(
                kind: .blocklist,
                recordKey: "global",
                payload: try AnyCodableJSON.encode(BlocklistFixture(blockedKeywords: ["剧透"])),
                updatedAt: t0
            ),
        ]
        var state = PreferenceSyncState()
        let snapshot = PreferenceSyncMerger.makePushSnapshot(
            userKey: "bgm:1001",
            state: state,
            allLocal: local
        )
        #expect(snapshot.sinceSeq == 0)
        #expect(snapshot.entries.count == 2)

        var applied: [String: Double] = [:]
        PreferenceSyncMerger.applyResponse(
            userKey: "bgm:1001",
            snapshot: snapshot,
            response: PreferenceSyncResponseDTO(
                userKey: "bgm:1001",
                serverSeq: 2,
                accepted: 2,
                entries: [
                    PreferenceSyncEntryDTO(
                        kind: .danmakuOffset,
                        recordKey: "src-a",
                        payload: try AnyCodableJSON.encode(OffsetFixture(seconds: -1.0)),
                        updatedAtMs: ProgressSyncMerger.milliseconds(from: t1)
                    )
                ]
            ),
            state: &state,
            applyEntry: { kind, key, payload, _ in
                if kind == .danmakuOffset,
                   let seconds = payload.dictionary?["seconds"] as? Double {
                    applied[key] = seconds
                }
            },
            applyDeletion: { _, _, _ in }
        )
        #expect(applied["src-a"] == -1.0)
        #expect(state.lastServerSeqByUser["bgm:1001"] == 2)
        #expect(state.dirtyKeys.isEmpty)
    }

    @Test
    func dirtyOnlyPushAfterFirstSyncAndTombstoneBlocksStale() throws {
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let t1 = Date(timeIntervalSince1970: 1_700_000_020)
        let allLocal = [
            PreferenceSyncMerger.LocalEntry(
                kind: .manualMemory,
                recordKey: "bgm-1",
                payload: try AnyCodableJSON.encode(RuleFixture(ruleID: "a")),
                updatedAt: t0
            ),
            PreferenceSyncMerger.LocalEntry(
                kind: .manualMemory,
                recordKey: "bgm-2",
                payload: try AnyCodableJSON.encode(RuleFixture(ruleID: "b")),
                updatedAt: t0
            ),
        ]
        var state = PreferenceSyncState(lastServerSeqByUser: ["bgm:1001": 2])
        state.markRecorded(kind: .manualMemory, recordKey: "bgm-2")
        let snapshot = PreferenceSyncMerger.makePushSnapshot(
            userKey: "bgm:1001",
            state: state,
            allLocal: allLocal
        )
        #expect(snapshot.entries.map(\.recordKey) == ["bgm-2"])

        state.markDeleted(kind: .manualMemory, recordKey: "bgm-1", at: t1)
        var deleted: [String] = []
        PreferenceSyncMerger.applyResponse(
            userKey: "bgm:1001",
            snapshot: PreferenceSyncMerger.PushSnapshot(sinceSeq: 2, entries: [], deletions: []),
            response: PreferenceSyncResponseDTO(
                userKey: "bgm:1001",
                serverSeq: 3,
                entries: [
                    PreferenceSyncEntryDTO(
                        kind: .manualMemory,
                        recordKey: "bgm-1",
                        payload: try AnyCodableJSON.encode(RuleFixture(ruleID: "stale")),
                        updatedAtMs: ProgressSyncMerger.milliseconds(from: t0)
                    )
                ],
                deletions: []
            ),
            state: &state,
            applyEntry: { _, key, _, _ in deleted.append("resurrect:\(key)") },
            applyDeletion: { _, key, _ in deleted.append("delete:\(key)") }
        )
        #expect(!deleted.contains("resurrect:bgm-1"))
    }

    @Test
    func anyCodableJSONPreservesPrimitiveFieldsAcrossRoundTrip() throws {
        struct Sample: Codable, Equatable {
            var name: String
            var count: Int
            var ratio: Double
            var flag: Bool
            var tags: [String]
        }
        let original = Sample(name: "剧透", count: 95, ratio: -1.5, flag: true, tags: ["a", "b"])
        let wrapped = try AnyCodableJSON.encode(original)
        let wire = try JSONEncoder().encode(wrapped)
        let decodedWrapped = try JSONDecoder().decode(AnyCodableJSON.self, from: wire)
        let restored = try decodedWrapped.decode(Sample.self)
        #expect(restored == original)
    }

    @Test
    func syncCategoriesLegacyJSONDecodesAIDefaultsSafely() throws {
        // Legacy v1 JSON had only 5 keys; new AI config & chat default cleanly while API keys default false.
        let legacyJSON = #"{"syncProgress":true,"syncSources":false,"syncDanmaku":true,"syncBehavior":true,"syncSearchHistory":false}"#
        let decoded = try JSONDecoder().decode(SyncCategoriesConfig.self, from: Data(legacyJSON.utf8))
        #expect(decoded.syncProgress == true)
        #expect(decoded.syncSources == false)
        #expect(decoded.syncAIConfig == true)
        #expect(decoded.syncAIAPIKeys == false)
        #expect(decoded.allows(.aiSettings) == true)
        #expect(decoded.allows(.aiPersona) == true)
        #expect(decoded.allows(.aiMemory) == true)
        #expect(decoded.allows(.aiTranslation) == true)
        #expect(decoded.allows(.aiAPIKey) == false)

        var optedIn = decoded
        optedIn.syncAIAPIKeys = true
        #expect(optedIn.allows(.aiAPIKey) == true)
    }

    @Test
    func userDBListsRecentTranslationsAndPrunesMessagesByCutoff() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("doki-userdb-ai-sync-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let db = DokiUserDB(fileURL: dir.appendingPathComponent("user.sqlite"))
        let t1 = Date(timeIntervalSince1970: 1_000)
        let t2 = Date(timeIntervalSince1970: 2_000)
        db.upsertAITranslation(entityType: "subjectSummary", entityID: "bgm-1", sourceHash: "h1", translatedText: "旧译文", updatedAt: t1)
        db.upsertAITranslation(entityType: "episodeMeta", entityID: "ep-2", sourceHash: "h2", translatedText: "新译文", updatedAt: t2)
        db.upsertAIMessagePayload(Data("old".utf8), id: "m1", conversationID: "doki-main-timeline", scope: "s1", createdAt: t1)
        db.upsertAIMessagePayload(Data("new".utf8), id: "m2", conversationID: "doki-main-timeline", scope: "s1", createdAt: t2)
        db.flush()

        let recent = db.loadRecentAITranslations(limit: 10)
        #expect(recent.count == 2)
        #expect(recent.first?.syncRecordKey == "episodeMeta|ep-2|h2")

        db.deleteAIMessages(scope: "s1", createdAtOrBefore: Date(timeIntervalSince1970: 1_500))
        db.flush()
        let remaining = db.loadAIMessagePayloads(conversationID: "doki-main-timeline", scope: "s1")
        #expect(remaining.count == 1)
        #expect(String(decoding: remaining[0], as: UTF8.self) == "new")

        db.deleteAITranslation(entityType: "subjectSummary", entityID: "bgm-1", sourceHash: "h1")
        db.flush()
        #expect(db.loadRecentAITranslations(limit: 10).count == 1)
    }
}

private struct OffsetFixture: Codable {
    var seconds: Double
}

private struct RuleFixture: Codable {
    var ruleID: String
}

private struct BlocklistFixture: Codable {
    var blockedKeywords: [String]
    var regexRules: [String] = []
}
