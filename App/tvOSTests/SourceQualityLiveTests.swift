import XCTest
import DokiCore
@testable import Doki
@testable import DokiAppCore

@MainActor
final class SourceQualityLiveTests: XCTestCase {
    func testRealAutomaticSelectionPlaybackAndTelemetry() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["DOKI_LIVE_UI"] == "1", "Opt-in real source and AVPlayer checks")
        let source = OnlineSourceClient()
        let catalogPath = ProcessInfo.processInfo.environment["DOKI_VALIDATION_CATALOG"] ?? ""
        try XCTSkipIf(catalogPath.isEmpty || !FileManager.default.fileExists(atPath: catalogPath), "Provide DOKI_VALIDATION_CATALOG pointing to an external aggregation JSON")
        let rules = try SourceRuleCatalog.decodeSubscription(Data(contentsOf: URL(fileURLWithPath: catalogPath))).rules
        XCTAssertFalse(rules.isEmpty)
        print("QUALITY_MAINTAINED imported=\(rules.count) supported=\(rules.filter(\.supported).count)")
        let titles = [("葬送的芙莉莲", "葬送のフリーレン", 1560.0), ("孤独摇滚！", "ぼっち・ざ・ろっく！", 1440.0), ("轻音少女", "けいおん!", 1440.0)]
        var played = 0
        for (title, original, duration) in titles {
            var excluded = Set<String>()
            var succeeded = false
            for _ in 0..<2 where !succeeded {
                do {
                    let result = try await OnlinePlaybackCoordinator(client: source).find(titles: [title, original], number: 1,
                        rules: rules, excluding: excluded, onSourceState: { name, state in
                            print("QUALITY_STAGE title=\(title) source=\(name) state=\(state)")
                        })
                    excluded.insert(result.candidate.key)
                    let asset = result.asset
                    let player = PlayerViewModel()
                    var report: SourcePlaybackReport?
                    player.load(url: asset.url, startAt: 0, userAgent: asset.userAgent, headers: asset.headers,
                        durationHint: duration, onQuality: { report = $0 }, onCheckpoint: { _, _, _ in })
                    let deadline = Date().addingTimeInterval(70)
                    while Date() < deadline, player.phase != .failed, (report?.playedSeconds ?? 0) < 30 {
                        try await Task.sleep(for: .milliseconds(250))
                    }
                    if player.phase != .failed, (report?.playedSeconds ?? 0) >= 30 {
                        player.pause()
                        let forward = await player.seek(to: 90)
                        let backward = await player.seek(to: 30)
                        XCTAssertTrue(forward); XCTAssertTrue(backward)
                        player.play()
                        let resumeDeadline = Date().addingTimeInterval(15)
                        while Date() < resumeDeadline, player.currentTime < 32, player.phase != .failed { try await Task.sleep(for: .milliseconds(250)) }
                        XCTAssertGreaterThan(player.currentTime, 31)
                        succeeded = true; played += 1
                    }
                    player.stop()
                    let final = try XCTUnwrap(report)
                    print("QUALITY_PLAY title=\(title) source=\(result.candidate.rule.name) episode=1 sampledBytes=\(asset.probe?.sampledBytes ?? 0) played=\(Int(final.playedSeconds)) height=\(final.height) startup=\(String(format: "%.2f", final.startupSeconds ?? -1)) stalls=\(final.stalls) failure=\(final.failureStage ?? "none") success=\(succeeded)")
                    if succeeded {
                        XCTAssertTrue(final.isFinal)
                        var health = SourceHealth(); health.recordPlayback(final)
                        XCTAssertEqual(health.successes, 1)
                        XCTAssertEqual(health.sustainedPlaybacks, 1)
                    }
                } catch is CancellationError { throw CancellationError() }
                catch { print("QUALITY_UNAVAILABLE title=\(title) reason=\(error.localizedDescription)") }
            }
            if !succeeded { print("QUALITY_NO_PLAYABLE_RESULT title=\(title)") }
        }
        XCTAssertEqual(played, titles.count, "Every planned title must sustain playback; failures remain explicit evidence")
        print("QUALITY_SUMMARY sustainedTitles=\(played)/\(titles.count) durationThreshold=30s fullEpisode=false")
    }
}
