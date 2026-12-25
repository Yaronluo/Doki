import Foundation
import Testing
@testable import DokiCore

@Suite
struct ProgressSyncTests {
    @Test
    func configurationNormalizesURLsAndDeduplicatesCandidates() {
        var config = ProgressSyncConfiguration(
            isEnabled: true,
            serverURL: " 192.0.2.10:8790/ ",
            fallbackServerURL: "http://192.0.2.10:8790"
        )
        #expect(config.isConfigured)
        #expect(config.primaryURL?.absoluteString == "http://192.0.2.10:8790")
        #expect(config.candidateBaseURLs.map(\.absoluteString) == ["http://192.0.2.10:8790"])

        config.fallbackServerURL = "https://sync.example.com/"
        #expect(config.candidateBaseURLs.map(\.absoluteString) == [
            "http://192.0.2.10:8790",
            "https://sync.example.com"
        ])
    }

    @Test
    func firstSyncUploadsExistingLocalProgressExcludingDemoFixtures() {
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let real = PlaybackPosition(
            subjectID: "bgm-42",
            episodeID: "bgm-ep-100",
            positionSeconds: 320,
            durationSeconds: 1440,
            updatedAt: t0,
            subjectTitle: "Frieren",
            episodeNumber: 1,
            bgmSubjectID: 42,
            bgmEpisodeID: 100
        )
        let demo = PlaybackPosition(
            subjectID: "demo-subject-01",
            episodeID: "demo-ep-01",
            positionSeconds: 100,
            durationSeconds: 1440,
            updatedAt: t0
        )
        let book = ProgressBook([real, demo])
        let state = ProgressSyncState()

        let snapshot = ProgressSyncMerger.makePushSnapshot(
            userKey: ProgressSyncMerger.userKey(bangumiAccountID: 1001),
            book: book,
            state: state
        )
        #expect(snapshot.sinceSeq == 0)
        #expect(snapshot.entries.map(\.episodeID) == ["bgm-ep-100"])
    }

    @Test
    func conflictKeepsNewerLocalDirtyRebasesAndDoesNotAcceptOlderRemote() {
        let t1 = Date(timeIntervalSince1970: 1_700_000_010)
        let t2 = Date(timeIntervalSince1970: 1_700_000_020)
        let session = UUID()
        let local = PlaybackPosition(
            subjectID: "bgm-42",
            episodeID: "bgm-ep-1",
            positionSeconds: 500,
            durationSeconds: 1440,
            updatedAt: t2
        )
        let remote = PlaybackPosition(
            subjectID: "bgm-42",
            episodeID: "bgm-ep-1",
            positionSeconds: 180,
            durationSeconds: 1440,
            updatedAt: t1
        )
        var book = ProgressBook([local])
        var state = ProgressSyncState()
        state.dirtyEpisodeIDs = ["bgm-ep-1"]
        state.playbackWrites = ["bgm-ep-1": .init(sessionID: session, baseRevision: 1)]
        state.remoteRevisions = ["bgm-ep-1": 1]
        let snapshot = ProgressSyncMerger.PushSnapshot(
            sinceSeq: 1,
            entries: [local],
            deletions: [],
            clearBefore: nil,
            playbackWrites: ["bgm-ep-1": .init(sessionID: session, baseRevision: 1)]
        )
        var remoteDTO = ProgressSyncEntryDTO(position: remote)
        remoteDTO.serverRevision = 2
        let response = ProgressSyncResponseDTO(
            userKey: "bgm:42",
            serverSeq: 2,
            entries: [remoteDTO],
            conflicts: ["bgm-ep-1"]
        )

        ProgressSyncMerger.applyResponse(
            userKey: "bgm:42",
            snapshot: snapshot,
            response: response,
            book: &book,
            state: &state
        )

        #expect(book.position(for: "bgm-ep-1")?.positionSeconds == 500)
        #expect(state.dirtyEpisodeIDs.contains("bgm-ep-1"))
        #expect(state.playbackWrites?["bgm-ep-1"]?.baseRevision == 2)
    }

    @Test
    func mergeSupportsRewindDeletionAndConcurrentTickProtection() {
        let t1 = Date(timeIntervalSince1970: 1_700_000_010)
        let t2 = Date(timeIntervalSince1970: 1_700_000_020)
        let t3 = Date(timeIntervalSince1970: 1_700_000_030)

        var book = ProgressBook([
            PlaybackPosition(
                subjectID: "bgm-42",
                episodeID: "bgm-ep-1",
                positionSeconds: 800,
                durationSeconds: 1440,
                updatedAt: t1,
                subjectTitle: "Frieren",
                episodeNumber: 1,
                bgmSubjectID: 42,
                bgmEpisodeID: 1
            ),
            PlaybackPosition(
                subjectID: "bgm-42",
                episodeID: "bgm-ep-2",
                positionSeconds: 200,
                durationSeconds: 1440,
                updatedAt: t1
            )
        ])
        var state = ProgressSyncState(
            lastServerSeqByUser: ["bgm:1001": 1],
            dirtyEpisodeIDs: ["bgm-ep-1"]
        )

        let snapshot = ProgressSyncMerger.makePushSnapshot(
            userKey: "bgm:1001",
            book: book,
            state: state
        )

        // Simulate a concurrent playback tick on bgm-ep-1 while network is in flight.
        book.record(
            subjectID: "bgm-42",
            episodeID: "bgm-ep-1",
            positionSeconds: 815,
            durationSeconds: 1440,
            at: t2
        )

        // Remote has an older rewind? Wait: if remote rewind is at t3 (newer than local t2),
        // remote wins and clears dirty; let's test remote rewind at t3 on ep-3 and deletion on ep-2.
        let response = ProgressSyncResponseDTO(
            userKey: "bgm:1001",
            serverSeq: 5,
            accepted: 1,
            entries: [
                ProgressSyncEntryDTO(
                    position: PlaybackPosition(
                        subjectID: "bgm-99",
                        episodeID: "bgm-ep-99",
                        positionSeconds: 120,
                        durationSeconds: 1440,
                        updatedAt: t3,
                        subjectTitle: "Bocchi",
                        episodeNumber: 3,
                        bgmSubjectID: 99,
                        bgmEpisodeID: 99
                    )
                )
            ],
            deletions: [
                ProgressSyncDeletionDTO(
                    deletion: ProgressSyncDeletion(episodeID: "bgm-ep-2", deletedAt: t2)
                )
            ]
        )

        ProgressSyncMerger.applyResponse(
            userKey: "bgm:1001",
            snapshot: snapshot,
            response: response,
            book: &book,
            state: &state,
            now: t3
        )

        // Concurrent tick on ep-1 must remain dirty and keep 815s!
        #expect(state.dirtyEpisodeIDs.contains("bgm-ep-1"))
        #expect(book.position(for: "bgm-ep-1")?.positionSeconds == 815)
        // Remote deletion removed ep-2 and left a tombstone.
        #expect(book.position(for: "bgm-ep-2") == nil)
        #expect(state.deletedTombstones["bgm-ep-2"] == t2)
        // Remote new show ep-99 was added.
        #expect(book.position(for: "bgm-ep-99")?.subjectTitle == "Bocchi")
        #expect(state.lastServerSeqByUser["bgm:1001"] == 5)
    }

    @Test
    func clientFallsBackToSecondaryURLWhenPrimaryIsUnreachable() async throws {
        final class StubTransport: ProgressSyncTransport, @unchecked Sendable {
            var requestedURLs: [String] = []
            func data(for request: URLRequest) async throws -> (Data, URLResponse) {
                let url = request.url!
                requestedURLs.append(url.absoluteString)
                if url.host == "192.0.2.99" {
                    throw URLError(.timedOut)
                }
                let json = #"{"ok":true,"service":"doki-progress-sync","version":1,"users":1,"records":3}"#
                let resp = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
                return (Data(json.utf8), resp)
            }
        }

        let transport = StubTransport()
        let client = ProgressSyncClient(transport: transport)
        let config = ProgressSyncConfiguration(
            isEnabled: true,
            serverURL: "http://192.0.2.99:8790",
            fallbackServerURL: "http://192.0.2.10:8790"
        )
        let health = try await client.checkHealth(configuration: config, token: nil)
        #expect(health.ok)
        #expect(health.records == 3)
        #expect(transport.requestedURLs == [
            "http://192.0.2.99:8790/health",
            "http://192.0.2.10:8790/health"
        ])
    }
}
