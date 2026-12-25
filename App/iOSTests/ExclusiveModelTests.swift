import XCTest
import AVFoundation
@testable import DokiiOS
import DokiCore
import DokiAppCore
import DokiDanmaku
import DokiPlayback

final class ExclusiveModelTests: XCTestCase {
    @MainActor
    func testOfflinePackInstallAndDeepLinkParse() throws {
        let suite = "com.doki.ios.exclusive.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ios-offline-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let resources = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("SharedResources", isDirectory: true)
        let env = PlatformEnvironment.testing(
            credentials: InMemoryCredentialStore(),
            resourceDirectory: resources
        )
        let model = AppModel(defaults: defaults, environment: env)
        model.configureOfflinePackStoreRoot(root)

        let manifest = try model.installDemoOfflinePack()
        XCTAssertEqual(manifest.subjectID, OfflinePackStore.demoSubjectID)
        XCTAssertEqual(model.listedOfflinePacks().count, 1)
        XCTAssertTrue(model.isEpisodeOfflineDownloaded(manifest.episodeID))
        model.playOfflinePack(manifest)
        XCTAssertEqual(model.playerRoute?.episodeID, OfflinePackStore.demoEpisodeID)
        XCTAssertNotNil(model.offlinePackTimelines[manifest.episodeID])

        try model.removeOfflinePack(id: manifest.id)
        XCTAssertTrue(model.listedOfflinePacks().isEmpty)
        XCTAssertFalse(model.isEpisodeOfflineDownloaded(manifest.episodeID))

        let playURL = DokiDeepLink.playURL(subjectID: "demo-subject-01", episodeID: "demo-subject-01-ep-01")!
        XCTAssertEqual(DokiDeepLink.parse(playURL), .play(subjectID: "demo-subject-01", episodeID: "demo-subject-01-ep-01"))
    }

    func testCompositedScreenshotWritesPNG() async {
        let player = AVPlayer()
        let emptyResult = await PlaybackScreenshotComposer.captureResult(
            player: player,
            includeDanmaku: true,
            mediaTime: 1.5,
            timeline: DanmakuFixture.demoTimeline,
            preferences: DanmakuPreferences(enabled: true)
        )
        XCTAssertNil(emptyResult.fileURL)

        let resources = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("SharedResources", isDirectory: true)
        let demoURL = resources.appendingPathComponent("DemoMedia/doki-demo-24min.mp4")
        if FileManager.default.fileExists(atPath: demoURL.path) {
            let item = AVPlayerItem(url: demoURL)
            let itemPlayer = AVPlayer(playerItem: item)
            let realResult = await PlaybackScreenshotComposer.captureResult(
                player: itemPlayer,
                includeDanmaku: true,
                mediaTime: 1.5,
                timeline: DanmakuFixture.demoTimeline,
                preferences: DanmakuPreferences(enabled: true)
            )
            XCTAssertNotNil(realResult.fileURL)
            if let url = realResult.fileURL {
                XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
                try? FileManager.default.removeItem(at: url)
            }
        }
    }

    @MainActor
    func testHandoffActivityRoundTrips() {
        let suite = "com.doki.ios.handoff.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = AppModel(
            defaults: defaults,
            environment: .testing(credentials: InMemoryCredentialStore())
        )
        guard let subject = model.library.subjects.first,
              let episode = model.library.episodes(for: subject).first else {
            XCTFail("demo library required")
            return
        }
        let activity = DokiHandoffActivity.makePlayActivity(
            subjectID: subject.id,
            episodeID: episode.id,
            title: subject.title,
            positionSeconds: 45
        )
        XCTAssertTrue(DokiHandoffActivity.handle(activity, model: model))
        XCTAssertEqual(model.playerRoute?.episodeID, episode.id)
        XCTAssertEqual(model.playerRoute?.startAtSeconds, 45)
    }
}
