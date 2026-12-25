import AVKit
import XCTest
import DokiCore
@testable import Doki
@testable import DokiAppCore

@MainActor
final class MaintainedSourceLiveTests: XCTestCase {
    func testMaintainedSourcesActualPlayback() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["DOKI_LIVE_UI"] == "1", "Opt-in maintained source network and playback")
        let catalogPath = ProcessInfo.processInfo.environment["DOKI_VALIDATION_CATALOG"] ?? ""
        try XCTSkipIf(catalogPath.isEmpty || !FileManager.default.fileExists(atPath: catalogPath), "Provide DOKI_VALIDATION_CATALOG pointing to an external aggregation JSON")
        let report = try SourceRuleCatalog.decodeSubscription(Data(contentsOf: URL(fileURLWithPath: catalogPath)))
        try await runRules(report.rules.filter { $0.isSupported(on: "tvos") })
    }
    func testAnime1SessionAndPlayback() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["DOKI_LIVE_UI"] == "1", "Opt-in Anime1 cookie/session check")
        let catalogPath = ProcessInfo.processInfo.environment["DOKI_VALIDATION_CATALOG"] ?? ""
        try XCTSkipIf(catalogPath.isEmpty || !FileManager.default.fileExists(atPath: catalogPath), "Provide DOKI_VALIDATION_CATALOG pointing to an external aggregation JSON")
        let report = try SourceRuleCatalog.decodeSubscription(Data(contentsOf: URL(fileURLWithPath: catalogPath)))
        let rules = report.rules.filter { $0.factoryId == "anime1-native" }
        try XCTSkipIf(rules.isEmpty, "Anime1 is a research candidate, not a bundled maintained source")
        try await runRules(rules)
    }
    private func runRules(_ rules: [OnlineSourceRule]) async throws {
        let client = OnlineSourceClient()
        var passed: [String] = []
        for rule in rules {
            let titles = rule.factoryId == "anime1-native" ? ["孤独摇滚！", "ぼっち・ざ・ろっく！"] : ["葬送的芙莉莲","葬送のフリーレン"]
            let result = try await OnlinePlaybackCoordinator(client: client).checkSource(titles: titles, number: 1, rule: rule,
                inspect: { asset in
                    if rule.factoryId == "anime1-native" {
                        let names = (asset.headers["Cookie"] ?? "").split(separator:";").map { $0.split(separator:"=").first.map(String.init) ?? "" }
                        var request = URLRequest(url: asset.url); request.httpMethod = "HEAD"
                        for key in ["Referer","Origin","User-Agent"] { request.setValue(asset.headers[key], forHTTPHeaderField:key) }
                        let response = try await DirectHTTP().send(request,maxBytes:1024,sourceRequest:true,sourceCookie:asset.headers["Cookie"])
                        request.httpMethod = "GET"; request.setValue("bytes=0-1023", forHTTPHeaderField:"Range")
                        let prefix = try await DirectHTTP().send(request,maxBytes:1024,sourceRequest:true,sourceCookie:asset.headers["Cookie"])
                        print("ANIME1_RANGE status=\(prefix.status) range=\(prefix.headers["content-range"] ?? "absent") bytes=\(prefix.data.count)")
                        print("ANIME1_DIAGNOSTIC cookieNames=\(names) mediaStatus=\(response.status) type=\(response.headers["content-type"] ?? "unknown")")
                    }
                    return try await NativeSourceMediaInspector.inspect(asset)
                })
            print("MAINTAINED_CHECK source=\(rule.name) title=\(titles[0]) status=\(result.status.rawValue) height=\(result.probe?.height ?? 0) reason=\(result.reason)")
            guard let candidate = result.candidate, result.status == .ready else { continue }
            let resolved = try await client.resolve(candidate.episode, rule: rule)
            let asset = (try? await client.probe(resolved)) ?? resolved
            let player = PlayerViewModel()
            let controller = AVPlayerViewController()
            controller.player = player.player
            let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
            let window = scene.map { UIWindow(windowScene: $0) }
            window?.rootViewController = controller
            window?.makeKeyAndVisible()
            defer {
                player.stop()
                controller.player = nil
                window?.isHidden = true
                window?.rootViewController = nil
            }
            var report: SourcePlaybackReport?
            player.load(url: asset.url, startAt: 0, userAgent: asset.userAgent, headers: asset.headers,
                        mediaTypeHint: asset.mediaType, durationHint: 0,
                        forceProxy: asset.requiresProxy || result.probe?.disguisedTS == true,
                        onQuality: { report = $0 }, onCheckpoint: { _, _, _ in })
            let deadline = Date().addingTimeInterval(50)
            while Date() < deadline, player.phase != .failed, (report?.playedSeconds ?? 0) < 30 {
                player.videoPresentationChanged(controller.isReadyForDisplay)
                try await Task.sleep(for: .milliseconds(250))
            }
            let ok = player.phase != .failed && (report?.playedSeconds ?? 0) >= 30
            let phase = player.phase
            let failure = player.failure?.message ?? "none"
            let stage = report?.failureStage ?? "none"
            print("MAINTAINED_PLAY source=\(rule.name) title=\(titles[0]) seconds=\(Int(report?.playedSeconds ?? 0)) height=\(report?.height ?? 0) stalls=\(report?.stalls ?? 0) phase=\(phase) failure=\(failure) stage=\(stage) success=\(ok)")
            if ok { passed.append(rule.name) }
        }
        print("MAINTAINED_SUMMARY imported=\(rules.count) sustained=\(passed.joined(separator: ","))")
        XCTAssertFalse(rules.isEmpty)
        XCTAssertEqual(passed.count, rules.count, "Every bundled source must sustain video; a partial pass cannot qualify the catalog")
    }
}
