import XCTest
import AVKit
import DokiCore
import DokiPlayback
@testable import Doki
@testable import DokiAppCore

/// Explicit opt-in research, separate from production catalog admission. Reports
/// contain stable identities and measurements, never media URLs or source cookies.
@MainActor
final class SourceReliabilityLiveTests: XCTestCase {
    struct Catalog: Decodable { let rules: [OnlineSourceRule] }
    struct Plan: Decodable {
        struct Case: Decodable {
            let ruleID: String
            let titles: [String]
            let episode: Double
            let seconds: Double
            let fullEpisode: Bool?
            let startupOnly: Bool?
        }
        let cases: [Case]
    }
    struct Row: Codable {
        var source: String
        var ruleID: String
        var title: String
        var episode: Double
        var stage: String
        var reason = ""
        var channel = ""
        var mediaHost = ""
        var sourceEpisodeID = ""
        var sourceSubjectID = ""
        var ruleFingerprint = ""
        var implementation = ProcessInfo.processInfo.environment["DOKI_VALIDATION_IMPLEMENTATION"] ?? "unversioned"
        var timestamp = Date()
        var systemVersion = ProcessInfo.processInfo.operatingSystemVersionString
        var simulator = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] ?? "tvOS simulator"
        var benchmarkDNSAllowed = ProcessInfo.processInfo.environment["DOKI_ALLOW_BENCHMARK_DNS"] == "1"
        var elapsed = 0.0
        var played = 0.0
        var height = 0
        var stalls = 0
        var stalledSeconds = 0.0
        var startup: Double?
        var duration = 0.0
        var reachedEnd = false
        var seekPassed: Bool?
        var presented = false
        var startupOnly: Bool?
        var success = false
    }
    private func input() throws -> [OnlineSourceRule] {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["DOKI_LIVE_UI"] == "1", "Explicit network/playback opt-in")
        let path = try XCTUnwrap(ProcessInfo.processInfo.environment["DOKI_VALIDATION_CATALOG"])
        return try JSONDecoder().decode(Catalog.self, from: Data(contentsOf: URL(fileURLWithPath: path))).rules
    }
    private func fingerprint(_ rule: OnlineSourceRule) throws -> String {
        let encoder = JSONEncoder(); encoder.outputFormatting = .sortedKeys
        return OnlineSourceRule.identity(String(decoding: try encoder.encode(rule), as: UTF8.self))
    }
    private func save(_ rows: [Row]) throws {
        let path = try XCTUnwrap(ProcessInfo.processInfo.environment["DOKI_VALIDATION_REPORT"])
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]; encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(rows).write(to: URL(fileURLWithPath: path), options: .atomic)
    }
    func testRealAliasMoviePlayerDiagnostics() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["DOKI_LIVE_UI"] == "1", "Explicit real source diagnostic")
        let catalogPath = ProcessInfo.processInfo.environment["DOKI_VALIDATION_CATALOG"] ?? ""
        try XCTSkipIf(catalogPath.isEmpty || !FileManager.default.fileExists(atPath: catalogPath), "Provide DOKI_VALIDATION_CATALOG pointing to an external aggregation JSON")
        let rule = try XCTUnwrap(SourceRuleCatalog.decodeSubscription(Data(contentsOf: URL(fileURLWithPath: catalogPath))).rules.first { $0.name.contains("girigiri") })
        let client = OnlineSourceClient()
        let works = try await client.search("超时空辉耀姬", rule: rule, forceRefresh: true)
        let work = try XCTUnwrap(works.first { $0.name == "超时空辉耀姬！" })
        let list = try await client.episodes(work, rule: rule)
        for episode in list.filter({ $0.title == "1080P" }) {
            let asset = try await client.resolve(episode, rule: rule)
            let model = PlayerViewModel()
            let controller = AVPlayerViewController(); controller.player = model.player
            let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
            let window = UIWindow(windowScene: scene); window.rootViewController = controller; window.makeKeyAndVisible()
            defer { model.stop(); controller.player = nil; window.isHidden = true; window.rootViewController = nil }
            model.load(url: asset.url, startAt: 0, userAgent: asset.userAgent, headers: asset.headers, durationHint: 0, onCheckpoint: { _, _, _ in })
            let end = Date().addingTimeInterval(35)
            while Date() < end, model.currentTime < 12, model.phase != .failed {
                model.videoPresentationChanged(controller.isReadyForDisplay)
                print("ALIAS_VIDEO line=\(episode.channel) time=\(model.currentTime) ready=\(controller.isReadyForDisplay) rate=\(model.player.rate) tc=\(model.player.timeControlStatus.rawValue) phase=\(model.phase) buffer=\(model.bufferedSecondsAhead) size=\(model.player.currentItem?.presentationSize.height ?? 0) error=\(model.player.currentItem?.errorLog()?.events.last?.errorStatusCode ?? 0)")
                try await Task.sleep(for: .seconds(2))
            }
            XCTAssertGreaterThan(model.currentTime, 10, episode.channel)
            XCTAssertTrue(controller.isReadyForDisplay)
        }
    }

    func testCandidateSurvey() async throws {
        let rules = try input()
        var rows: [Row] = []
        for rule in rules {
            let start = Date()
            let names = rule.factoryId == "anime1-native" ? ["孤独摇滚！", "ぼっち・ざ・ろっく！"] : ["葬送的芙莉莲", "葬送のフリーレン"]
            let result = try await OnlinePlaybackCoordinator(client: OnlineSourceClient()).checkSource(titles: names, number: 1, rule: rule)
            var row = Row(source: rule.name, ruleID: rule.id, title: names[0], episode: 1, stage: result.status.rawValue)
            row.elapsed = Date().timeIntervalSince(start); row.reason = result.reason
            row.ruleFingerprint = try fingerprint(rule)
            row.success = result.status == .sampled; row.height = result.probe?.height ?? 0
            rows.append(row); try save(rows)
            print("RELIABILITY_SURVEY source=\(row.source) stage=\(row.stage) elapsed=\(Int(row.elapsed)) reason=\(row.reason)")
        }
        XCTAssertEqual(rows.count, rules.count, "Every candidate must have an explicit outcome, including failures")
    }
    func testPlaybackMatrix() async throws {
        executionTimeAllowance = 7200
        let rules = try input()
        let path = try XCTUnwrap(ProcessInfo.processInfo.environment["DOKI_VALIDATION_PLAN"])
        let plan = try JSONDecoder().decode(Plan.self, from: Data(contentsOf: URL(fileURLWithPath: path)))
        XCTAssertFalse(plan.cases.isEmpty)
        var rows: [Row] = []
        for sample in plan.cases {
            let rule = try XCTUnwrap(rules.first { $0.id == sample.ruleID })
            let start = Date()
            var row = Row(source: rule.name, ruleID: rule.id, title: sample.titles[0], episode: sample.episode, stage: "preparation")
            row.ruleFingerprint = try fingerprint(rule)
            row.startupOnly = sample.startupOnly
            let client = OnlineSourceClient()
            let result = try await OnlinePlaybackCoordinator(client: client).checkSource(titles: sample.titles, number: sample.episode, rule: rule)
            guard let candidate = result.candidate, result.status == .sampled else {
                row.stage = result.status.rawValue; row.reason = result.reason; row.elapsed = Date().timeIntervalSince(start)
                rows.append(row); try save(rows); continue
            }
            row.channel = candidate.episode.channel; row.sourceEpisodeID = candidate.episode.id
            row.sourceSubjectID = candidate.subject.id
            do {
                let resolved = try await client.resolve(candidate.episode, rule: rule)
                let asset = (try? await client.probe(resolved)) ?? resolved
                row.mediaHost = asset.url.host ?? ""
                let player = PlayerViewModel()
                let controller = AVPlayerViewController()
                controller.player = player.player
                let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
                let window = UIWindow(windowScene: scene)
                window.rootViewController = controller
                window.makeKeyAndVisible()
                defer { player.stop(); controller.player = nil; window.isHidden = true; window.rootViewController = nil }
                var report: SourcePlaybackReport?
                player.load(url: asset.url, startAt: 0, userAgent: asset.userAgent, headers: asset.headers,
                            mediaTypeHint: asset.mediaType, durationHint: 0,
                            forceProxy: asset.requiresProxy || result.probe?.disguisedTS == true,
                            onQuality: { report = $0 }, onCheckpoint: { _, _, _ in })
                let deadline = Date().addingTimeInterval(sample.startupOnly == true ? max(25, sample.seconds + 25) : sample.seconds + 60)
                var lastProgress = Date.distantPast
                while Date() < deadline, player.phase != .failed, player.phase != .ended,
                      (report?.playedSeconds ?? 0) < sample.seconds {
                    player.videoPresentationChanged(controller.isReadyForDisplay)
                    row.presented = row.presented || controller.isReadyForDisplay
                    if sample.startupOnly == true, player.currentTime >= sample.seconds,
                       (player.player.currentItem?.presentationSize.height ?? 0) > 0 { break }
                    try await Task.sleep(for: .milliseconds(250))
                    if let quality = report, quality.stalledSeconds > 30 { break }
                    if Date().timeIntervalSince(lastProgress) >= 30 {
                        lastProgress = Date()
                        var progress = row
                        progress.stage = "in_progress"; progress.played = report?.playedSeconds ?? 0
                        progress.height = report?.height ?? 0; progress.stalls = report?.stalls ?? 0
                        progress.elapsed = Date().timeIntervalSince(start)
                        try save(rows + [progress])
                        print("RELIABILITY_PROGRESS source=\(row.source) played=\(Int(progress.played)) target=\(sample.seconds) phase=\(player.phase) rate=\(player.player.rate) empty=\(player.player.currentItem?.isPlaybackBufferEmpty ?? false)")
                    }
                }
                row.duration = player.duration; row.reachedEnd = player.phase == .ended
                row.success = player.phase != .failed && (report?.playedSeconds ?? 0) >= sample.seconds
                if sample.fullEpisode == true { row.success = row.reachedEnd && row.duration > 600 && (report?.playedSeconds ?? 0) >= row.duration - 5 }
                if row.success, sample.fullEpisode != true, sample.startupOnly != true {
                    player.pause()
                    let forward = await player.seek(to: 90)
                    let backward = await player.seek(to: 30)
                    player.play()
                    let resume = Date().addingTimeInterval(20)
                    while Date() < resume, player.currentTime < 32, player.phase != .failed { try await Task.sleep(for: .milliseconds(250)) }
                    row.seekPassed = forward && backward && player.currentTime >= 32
                    row.success = row.success && row.seekPassed == true
                }
                let failure = player.failure?.message
                print("RELIABILITY_VISUAL source=\(row.ruleID) ready=\(row.presented)")
                try await Task.sleep(for: .seconds(2))
                player.stop()
                row.played = report?.playedSeconds ?? 0; row.height = report?.height ?? 0
                row.stalls = report?.stalls ?? 0; row.stalledSeconds = report?.stalledSeconds ?? 0; row.startup = report?.startupSeconds
                if sample.startupOnly == true {
                    // Quality callbacks are deliberately throttled to 30 seconds;
                    // stop() flushes the final measurement for a shorter trial.
                    row.success = failure == nil && row.played >= sample.seconds
                }
                row.success = row.success && row.height > 0 && row.presented

                if sample.startupOnly != true { row.success = row.success && row.duration > 600 && row.stalledSeconds <= 5 }
                row.stage = row.success ? "played" : "playback_failed"
                row.reason = failure ?? (row.success ? "" : "持续播放、片长或卡顿未达到目标")
            } catch { row.reason = error.localizedDescription; row.stage = "resolve_failed" }
            row.elapsed = Date().timeIntervalSince(start)
            rows.append(row); try save(rows)
            print("RELIABILITY_PLAY source=\(row.source) title=\(row.title) ep=\(row.episode) played=\(Int(row.played)) height=\(row.height) stalls=\(row.stalls) success=\(row.success) reason=\(row.reason)")
        }
        XCTAssertEqual(rows.filter(\.success).count, plan.cases.count, "Every planned sample must pass; partial successes stay in the report")
    }
}
