import Foundation
import Testing
@testable import DokiAppCore
import DokiCore
import DokiDanmaku

@MainActor
@Suite("OfflinePack host tests")
struct OfflinePackTests {
    private static var sharedResourcesURL: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("App/SharedResources", isDirectory: true)
    }

    @Test func installDemoPackPlayRouteAndRemoveMarksProgressDirty() throws {
        let suiteName = "com.doki.appcore.offline.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("doki-offline-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let env = PlatformEnvironment.testing(
            credentials: InMemoryCredentialStore(),
            resourceDirectory: Self.sharedResourcesURL
        )
        let model = AppModel(defaults: defaults, environment: env)
        model.configureOfflinePackStoreRoot(root)

        let manifest = try model.installDemoOfflinePack()
        #expect(manifest.id == OfflinePackStore.demoPackID)
        #expect(model.listedOfflinePacks().count == 1)
        #expect(model.offlinePackTimelines[manifest.episodeID] != nil)

        model.danmakuPreferences.enabled = false
        model.playOfflinePack(manifest)
        #expect(model.playerRoute?.mediaURL != nil)
        #expect(model.playerRoute?.sourceID == "offline-pack")
        #expect(model.danmakuMappings[manifest.episodeID] == nil)
        #expect(model.danmakuPreferences.enabled == false)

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
        #expect(model.timeline(for: episode) != nil)

        // Simulate a checkpoint writing into the progress sync dirty queue.
        model.progressSyncState.markRecorded(episodeID: manifest.episodeID)
        #expect(model.progressSyncState.dirtyEpisodeIDs.contains(manifest.episodeID))

        try model.removeOfflinePack(id: manifest.id)
        #expect(model.listedOfflinePacks().isEmpty)
        #expect(model.offlinePackTimelines[manifest.episodeID] == nil)
    }

    @Test func offlineDanmakuSnapshotRoundTripsFixture() throws {
        let timeline = DanmakuFixture.demoTimeline
        let snapshot = OfflineDanmakuSnapshot.from(timeline)
        let data = try JSONEncoder().encode(snapshot)
        let decoded = try JSONDecoder().decode(OfflineDanmakuSnapshot.self, from: data)
        #expect(decoded.contentRevision == timeline.contentRevision)
        #expect(decoded.items.count == timeline.items.count)
        #expect(decoded.makeTimeline().items.first?.text == timeline.items.first?.text)
    }

    @Test func installDownloadedHLSPackFiltersAdsAndStripsPNGPrefix() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("doki-offline-hls-\(UUID().uuidString)", isDirectory: true)
        let originDir = root.appendingPathComponent("origin", isDirectory: true)
        try FileManager.default.createDirectory(at: originDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        // Build valid 188-byte TS packets prefixed with a fake PNG header.
        let pngHeader: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
                                  0x49, 0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82]
        var tsPacket = [UInt8](repeating: 0x00, count: 188 * 2)
        tsPacket[0] = 0x47
        tsPacket[188] = 0x47
        let disguisedTS = Data(pngHeader + tsPacket)
        try disguisedTS.write(to: originDir.appendingPathComponent("main_0.ts"))

        let adDir = originDir.appendingPathComponent("ads", isDirectory: true)
        try FileManager.default.createDirectory(at: adDir, withIntermediateDirectories: true)
        try Data(repeating: 0xAA, count: 64).write(to: adDir.appendingPathComponent("promo.ts"))

        let playlist = """
        #EXTM3U
        #EXT-X-VERSION:3
        #EXT-X-TARGETDURATION:10
        #EXT-X-PLAYLIST-TYPE:VOD
        #EXTINF:5.0,
        ads/promo.ts
        #EXT-X-DISCONTINUITY
        #EXTINF:120.0,
        main_0.ts
        #EXT-X-ENDLIST
        """
        let playlistURL = originDir.appendingPathComponent("index.m3u8")
        try Data(playlist.utf8).write(to: playlistURL)

        let store = OfflinePackStore(rootURL: root.appendingPathComponent("store", isDirectory: true))
        let manifest = try await store.installDownloadedHLSPack(
            subjectID: "bgm-99",
            episodeID: "bgm-99-ep-1",
            subjectTitle: "测试番剧",
            episodeNumber: 1,
            episodeTitle: "第一话",
            playlistURL: playlistURL,
            durationSeconds: 120,
            danmakuTimeline: DanmakuFixture.demoTimeline,
            hlsAdFilteringMode: .smart
        )
        #expect(manifest.mediaKind == "hls")
        #expect(manifest.mediaRelativePath == "playlist.m3u8")
        let route = store.playbackRoute(for: manifest)
        #expect(route.mediaType == "m3u8")

        let savedPlaylist = try String(contentsOf: store.mediaURL(for: manifest), encoding: .utf8)
        #expect(savedPlaylist.contains("seg_0000.ts"))
        #expect(!savedPlaylist.contains("promo.ts"))

        let savedSegmentURL = store.mediaURL(for: manifest).deletingLastPathComponent().appendingPathComponent("seg_0000.ts")
        let savedSegment = try Data(contentsOf: savedSegmentURL)
        #expect(savedSegment.first == 0x47)
        #expect(savedSegment.count == 188 * 2)
    }

    @Test func downloadEpisodeOfflinePackInFixtureModeAndConnectPayloads() async throws {
        let suiteName = "com.doki.appcore.offline-dl.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("doki-offline-dl-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let env = PlatformEnvironment.testing(
            credentials: InMemoryCredentialStore(),
            resourceDirectory: Self.sharedResourcesURL
        )
        let model = AppModel(defaults: defaults, environment: env)
        model.configureOfflinePackStoreRoot(root)

        let demoURL = try #require(model.demoMediaURL)
        let subject = try #require(model.library.subjects.first)
        let episode = try #require(model.library.episodes(for: subject).first)
        let asset = DirectResolvedAsset(mediaID: episode.id, url: demoURL, mediaType: "mp4")
        let manifest = await model.downloadEpisodeOfflinePack(subject: subject, episode: episode, sourceAsset: asset)
        let downloaded = try #require(manifest)
        #expect(downloaded.episodeID == episode.id)
        #expect(model.offlineDownloadProgress[episode.id] == 1.0)
        #expect(model.isEpisodeOfflineDownloaded(episode.id))

        // Offline-first playback routes directly to the downloaded pack.
        model.presentPlayer(for: subject, episode: episode)
        #expect(model.playerRoute?.sourceID == "offline-pack")
        #expect(model.playerRoute?.episodeID == episode.id)

        // Offline danmaku snapshot enables local text conversion.
        let snapshot = OfflineDanmakuSnapshot.from(DanmakuFixture.demoTimeline)
        #expect(snapshot.makeTimeline().sourceConversion == .original)
    }
}
