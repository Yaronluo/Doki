import AVKit
import CoreImage
import CoreVideo
import Foundation
import UniformTypeIdentifiers
import XCTest
import DokiCore
import DokiPlayback
@testable import DokiiOS
@testable import DokiAppCore

@MainActor
final class SourceAuditLiveTests: XCTestCase {
    struct Catalog: Decodable {
        let rules: [OnlineSourceRule]
    }

    struct AuditRow: Codable {
        var ruleID: String
        var name: String
        var requiresWebKit: Bool
        var networkHint: String
        var attempts: Int
        var success: Bool
        var matchedTitle: String?
        var channel: String?
        var mediaType: String?
        var mediaHost: String?
        var width: Int
        var height: Int
        var meets1080p: Bool
        var startupSeconds: Double?
        var playedSeconds: Double
        var rawM3U8AdSignal: String
        var capturedFrames: [String]
        var failureReason: String
    }

    private let testShows: [(titles: [String], episode: Double)] = [
        (["葬送的芙莉莲", "葬送のフリーレン"], 1),
        (["孤独摇滚！", "ぼっち・ざ・ろっく！"], 1),
        (["咒术回战", "呪術廻戦"], 1)
    ]

    func testAuditCatalog() async throws {
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment["DOKI_LIVE_UI"] == "1",
            "Opt-in live source audit"
        )
        executionTimeAllowance = 7200

        let rules = try loadRules()
        XCTAssertFalse(rules.isEmpty, "Audit catalog must not be empty")

        let client = OnlineSourceClient(webKitResolver: WebKitMediaResolverAdapter())
        let coordinator = OnlinePlaybackCoordinator(client: client)
        var rows: [AuditRow] = []

        for rule in rules {
            let row = await auditSingleRule(rule, client: client, coordinator: coordinator)
            rows.append(row)
            print(
                "AUDIT_ROW id=\(row.ruleID) name=\(row.name) ok=\(row.success) " +
                "res=\(row.width)x\(row.height) 1080p=\(row.meets1080p) " +
                "ad=\(row.rawM3U8AdSignal) frames=\(row.capturedFrames.count) " +
                "attempts=\(row.attempts) err=\(row.failureReason)"
            )
            attachReport(rows)
        }

        attachReport(rows)
        XCTAssertEqual(rows.count, rules.count)
    }

    func testWeatheringWithYouSwitchKeepsPosition() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["DOKI_LIVE_UI"] == "1", "Opt-in live film playback")
        executionTimeAllowance = 240
        let keys = ["ryzy", "360zy", "modudm"].map { "doki-maintained-" + $0 }
        let catalog = try loadRules()
        let names = ["天气之子", "天気の子", "Weathering with You"]
        let context = SourceMatchContext(searchNames: names, year: 2019, totalEpisodes: 1, sort: 1, medium: "剧场版")
        let coordinator = OnlinePlaybackCoordinator(client: OnlineSourceClient())
        let player = PlayerViewModel()
        defer { player.stop() }
        var played = 0
        var checked = 0

        for key in keys {
            let rule = try XCTUnwrap(catalog.first { $0.id == key })
            let result: OnlinePlaybackResult
            do {
                result = try await coordinator.find(titles: names, number: 1, rules: [rule], context: context)
            } catch {
                let statuses = (error as? OnlinePlaybackFailure)?.outcomes.map { $0.summary }.joined(separator: ", ")
                XCTFail("\(rule.name) could not resolve the film: \(statuses ?? "request failed")")
                continue
            }

            let asset = result.asset
            let previousItem = player.player.currentItem
            let previousTime = player.playbackPosition
            var installed = false
            var rejected = false
            var needsConfirmation = false
            let replacement: PlayerViewModel.SourceReplacement? = played == 0 ? nil : .init(
                sourceName: rule.name,
                start: .resume,
                onCannotResume: {
                    rejected = true
                    needsConfirmation = true
                    XCTAssertTrue(player.player.currentItem === previousItem)
                    XCTAssertGreaterThanOrEqual(player.playbackPosition, previousTime - 0.5)
                },
                onInstall: { installed = true },
                onFailure: { _ in
                    rejected = true
                    XCTAssertTrue(player.player.currentItem === previousItem)
                    XCTFail("\(rule.name) failed to prepare its replacement")
                }
            )
            player.load(url: asset.url, startAt: played == 0 ? 165 : previousTime, userAgent: asset.userAgent,
                        headers: asset.headers, mediaTypeHint: asset.mediaType, durationHint: 6770,
                        forceProxy: asset.requiresProxy, preloadedPlaylists: asset.preloadedPlaylists,
                        sourceReplacement: replacement, onCheckpoint: { _, _, _ in })
            let deadline = ContinuousClock.now + .seconds(45)
            let advanceFrom = max(165, previousTime)
            while !rejected, player.phase != .failed, ContinuousClock.now < deadline {
                if (replacement == nil || installed), player.phase == .playing,
                   player.playbackPosition > advanceFrom + 1, player.player.currentItem?.presentationSize.height ?? 0 > 0 {
                    break
                }
                try await Task.sleep(for: .milliseconds(150))
            }
            if needsConfirmation {
                let preview = PlayerViewModel()
                preview.player.isMuted = true
                defer { preview.stop() }
                preview.load(url: asset.url, startAt: 165, userAgent: asset.userAgent, headers: asset.headers,
                             mediaTypeHint: asset.mediaType, durationHint: 6770, forceProxy: asset.requiresProxy,
                             preloadedPlaylists: asset.preloadedPlaylists, onCheckpoint: { _, _, _ in })
                let limit = ContinuousClock.now + .seconds(15)
                while ![.playing, .failed].contains(preview.phase), ContinuousClock.now < limit {
                    try await Task.sleep(for: .milliseconds(150))
                }
                let nativeDuration = preview.player.currentItem?.duration.seconds ?? .nan
                print("FILM_CONFIRM source=\(rule.name) retained=\(player.playbackPosition) oldDuration=\(player.duration) candidateDuration=\(nativeDuration)")
                if preview.phase == .playing,
                   PlayerViewModel.sourceSwitchResumePosition(previousTime, oldDuration: player.duration, newDuration: nativeDuration) == nil {
                    checked += 1
                } else {
                    XCTFail("\(rule.name) could not verify why the current film position did not carry over")
                }
                continue
            }
            if rejected { continue }
            let time = player.playbackPosition
            let successful = (replacement == nil || installed) && player.phase == .playing && time > advanceFrom + 1
                && (player.player.currentItem?.presentationSize.height ?? 0) > 0
            XCTAssertTrue(successful, "\(rule.name) did not play and advance at the expected film position")
            if successful {
                print("FILM_SWITCH source=\(rule.name) previous=\(previousTime) current=\(time) duration=\(player.duration)")
                played += 1
                checked += 1
            } else if played == 0 {
                player.stop()
            }
        }
        XCTAssertEqual(checked, keys.count)
    }

    private func loadRules() throws -> [OnlineSourceRule] {
        let env = ProcessInfo.processInfo.environment
        let data: Data
        if let path = env["DOKI_AUDIT_CATALOG_PATH"],
           FileManager.default.fileExists(atPath: path) {
            data = try Data(contentsOf: URL(fileURLWithPath: path))
        } else if let b64 = env["DOKI_AUDIT_CATALOG_B64"],
                  let decoded = Data(base64Encoded: b64) {
            data = decoded
        } else {
            throw XCTSkip("Provide DOKI_AUDIT_CATALOG_PATH or DOKI_AUDIT_CATALOG_B64 for external source audit")
        }
        var rules = try JSONDecoder().decode(Catalog.self, from: data).rules
        if let filter = env["DOKI_AUDIT_RULE_IDS"], !filter.isEmpty {
            let wanted = Set(filter.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) })
            rules = rules.filter { wanted.contains($0.id) }
        }
        if let skip = env["DOKI_AUDIT_SKIP_RULES"], !skip.isEmpty {
            let skipped = Set(skip.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) })
            rules = rules.filter { !skipped.contains($0.id) }
        }
        return rules
    }

    private func auditSingleRule(
        _ rule: OnlineSourceRule,
        client: OnlineSourceClient,
        coordinator: OnlinePlaybackCoordinator
    ) async -> AuditRow {
        var row = AuditRow(
            ruleID: rule.id,
            name: rule.name,
            requiresWebKit: rule.arguments.requiresWebKit ?? false,
            networkHint: rule.arguments.networkHint ?? "unset",
            attempts: 0,
            success: false,
            matchedTitle: nil,
            channel: nil,
            mediaType: nil,
            mediaHost: nil,
            width: 0,
            height: 0,
            meets1080p: false,
            startupSeconds: nil,
            playedSeconds: 0,
            rawM3U8AdSignal: "none",
            capturedFrames: [],
            failureReason: ""
        )

        let showsOrder: [(titles: [String], episode: Double)] = if rule.factoryId == "anime1-native" {
            [testShows[1], testShows[0], testShows[2]]
        } else {
            testShows
        }

        var lastError = ""
        for attempt in 0..<3 {
            row.attempts = attempt + 1
            let show = showsOrder[attempt % showsOrder.count]
            do {
                let check = try await coordinator.checkSource(
                    titles: show.titles,
                    number: show.episode,
                    rule: rule,
                    budgetSeconds: 20,
                    maxKeywords: 4,
                    maxCandidates: 3
                )
                guard let candidate = check.candidate else {
                    lastError = "match:\(check.status.rawValue):\(check.reason)"
                    continue
                }
                let resolved = try await client.resolve(candidate.episode, rule: rule)
                let asset = (try? await client.probe(resolved)) ?? resolved
                let adSignal = await inspectRawM3U8AdSignals(asset: asset, client: client)
                row.rawM3U8AdSignal = adSignal
                row.matchedTitle = candidate.subject.name
                row.channel = candidate.episode.channel
                row.mediaType = asset.mediaType
                row.mediaHost = asset.url.host

                let outcome = await playAndCaptureFrames(
                    rule: rule,
                    asset: asset,
                    probe: asset.probe
                )
                row.width = outcome.width
                row.height = outcome.height
                row.meets1080p = outcome.height >= 1080 || outcome.width >= 1920
                row.startupSeconds = outcome.startupSeconds
                row.playedSeconds = outcome.playedSeconds
                row.capturedFrames = outcome.frameNames

                if outcome.success {
                    row.success = true
                    row.failureReason = ""
                    return row
                } else {
                    lastError = "play:\(outcome.error)"
                }
            } catch {
                lastError = error.localizedDescription
            }
        }
        row.failureReason = lastError
        return row
    }

    private func inspectRawM3U8AdSignals(asset: DirectResolvedAsset, client: OnlineSourceClient) async -> String {
        var signals: [String] = []
        if MediaHostReputation.isAdHeavyOrDemoted(asset.url.host) {
            signals.append("adHeavyHost:\(asset.url.host ?? "")")
        }
        guard asset.mediaType == "m3u8" else {
            return signals.isEmpty ? "none" : signals.joined(separator: ";")
        }
        var playlistText = asset.preloadedPlaylists[asset.url]?.text
        var playlistBase = asset.preloadedPlaylists[asset.url]?.finalURL ?? asset.url
        if playlistText == nil {
            var req = URLRequest(url: asset.url)
            for (k, v) in asset.headers { req.setValue(v, forHTTPHeaderField: k) }
            if let resp = try? await DirectHTTP().send(req, maxBytes: 1024 * 1024, sourceRequest: true, sourceCookie: asset.headers["Cookie"], timeout: 6),
               let text = try? HLSManifestDecoder.text(resp.checked()) {
                playlistText = text
                playlistBase = resp.url
            }
        }
        if let text = playlistText,
           let parsed = try? SourceProbePlaylist.parse(text, baseURL: playlistBase),
           let variant = parsed.variant {
            var req = URLRequest(url: variant.url)
            for (k, v) in asset.headers { req.setValue(v, forHTTPHeaderField: k) }
            if let resp = try? await DirectHTTP().send(req, maxBytes: 1024 * 1024, sourceRequest: true, sourceCookie: asset.headers["Cookie"], timeout: 6),
               let sub = try? HLSManifestDecoder.text(resp.checked()) {
                playlistText = sub
                playlistBase = resp.url
            }
        }
        guard let text = playlistText else {
            return signals.isEmpty ? "unfetched" : signals.joined(separator: ";")
        }
        let filtered = HLSManifestFilter.filter(text, baseURL: playlistBase, mode: .smart)
        if filtered.removedSegments > 0 {
            signals.append("discontinuityAd:\(filtered.removedSegments)segs/\(Int(filtered.removedDuration))s")
        }
        var discontinuities = 0
        var elapsed = 0.0
        var hosts = Set<String>()
        let lines = text.split(whereSeparator: \.isNewline).map(String.init)
        for line in lines {
            if line.hasPrefix("#EXT-X-DISCONTINUITY") && elapsed <= 120 {
                discontinuities += 1
            } else if line.hasPrefix("#EXTINF:"),
                      let val = Double(line.dropFirst(8).split(separator: ",").first ?? "") {
                elapsed += val
            } else if !line.hasPrefix("#"), elapsed <= 120,
                      let segURL = URL(string: line, relativeTo: playlistBase)?.absoluteURL,
                      let host = segURL.host?.lowercased() {
                hosts.insert(host)
                if MediaHostReputation.isAdHeavyOrDemoted(host) {
                    signals.append("segAdHost:\(host)")
                }
            }
        }
        if discontinuities > 0 {
            signals.append("introDiscontinuity:\(discontinuities)")
        }
        if hosts.count > 1 {
            signals.append("multiIntroHosts:\(hosts.sorted().joined(separator: ","))")
        }
        return signals.isEmpty ? "none" : signals.joined(separator: ";")
    }

    private struct PlayOutcome {
        var success: Bool
        var width: Int
        var height: Int
        var startupSeconds: Double?
        var playedSeconds: Double
        var frameNames: [String]
        var error: String
    }

    private func playAndCaptureFrames(
        rule: OnlineSourceRule,
        asset: DirectResolvedAsset,
        probe: SourceMediaProbe?
    ) async -> PlayOutcome {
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
        player.load(
            url: asset.url,
            startAt: 0,
            userAgent: asset.userAgent,
            headers: asset.headers,
            mediaTypeHint: asset.mediaType,
            durationHint: 0,
            forceProxy: asset.requiresProxy || probe?.disguisedTS == true,
            hlsAdFilteringMode: .off,
            preloadedPlaylists: asset.preloadedPlaylists,
            onQuality: { report = $0 },
            onCheckpoint: { _, _, _ in }
        )

        let ciContext = CIContext()
        var videoOutput: AVPlayerItemVideoOutput?
        var attachedItem: AVPlayerItem?
        let targets: [Double] = [0.5, 3.0, 8.0, 15.0, 25.0]
        var nextTargetIdx = 0
        var captured: [String] = []
        let deadline = Date().addingTimeInterval(48)

        while Date() < deadline, player.phase != .failed {
            player.videoPresentationChanged(controller.isReadyForDisplay)
            if let item = player.player.currentItem, item !== attachedItem {
                let out = AVPlayerItemVideoOutput(pixelBufferAttributes: [
                    kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
                ])
                item.add(out)
                videoOutput = out
                attachedItem = item
            }

            let mediaSec = player.player.currentTime().seconds
            if controller.isReadyForDisplay,
               mediaSec.isFinite,
               let out = videoOutput,
               nextTargetIdx < targets.count,
               mediaSec >= targets[nextTargetIdx] {
                let t = targets[nextTargetIdx]
                let itemTime = player.player.currentTime()
                if let pb = out.copyPixelBuffer(forItemTime: itemTime, itemTimeForDisplay: nil) {
                    let ci = CIImage(cvPixelBuffer: pb)
                    let rect = CGRect(x: 0, y: 0, width: CVPixelBufferGetWidth(pb), height: CVPixelBufferGetHeight(pb))
                    if let cg = ciContext.createCGImage(ci, from: rect),
                       let jpeg = UIImage(cgImage: cg).jpegData(compressionQuality: 0.65) {
                        let label = t < 1 ? "0s" : "\(Int(t))s"
                        let frameName = "\(rule.id)_\(label).jpg"
                        let att = XCTAttachment(data: jpeg, uniformTypeIdentifier: UTType.jpeg.identifier)
                        att.name = frameName
                        att.lifetime = .keepAlways
                        add(att)
                        captured.append(frameName)
                    }
                }
                nextTargetIdx += 1
            }

            let played = report?.playedSeconds ?? 0
            if played >= 10 && nextTargetIdx >= targets.count {
                break
            }
            if played >= 26 && mediaSec >= 26 {
                break
            }
            try? await Task.sleep(for: .milliseconds(250))
        }

        let size = player.player.currentItem?.presentationSize ?? .zero
        let width = Int(size.width > 0 ? size.width : Double(probe?.width ?? 0))
        let height = Int(size.height > 0 ? size.height : Double(report?.height ?? probe?.height ?? 0))
        let played = report?.playedSeconds ?? 0
        let ok = player.phase != .failed && played >= 10 && controller.isReadyForDisplay
        let err = player.failure?.message ?? report?.failureStage ?? (ok ? "" : "played=\(Int(played))s ready=\(controller.isReadyForDisplay)")
        return PlayOutcome(
            success: ok,
            width: width,
            height: height,
            startupSeconds: report?.startupSeconds,
            playedSeconds: played,
            frameNames: captured,
            error: err
        )
    }

    private func attachReport(_ rows: [AuditRow]) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(rows) else { return }
        let att = XCTAttachment(data: data, uniformTypeIdentifier: UTType.json.identifier)
        att.name = "audit-report.json"
        att.lifetime = .keepAlways
        add(att)
    }
}
