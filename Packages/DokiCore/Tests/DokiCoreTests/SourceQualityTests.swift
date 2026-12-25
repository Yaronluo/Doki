import Foundation
import Testing
@testable import DokiCore

struct SourceQualityTests {
    @Test func parsingAndSamplingNeverCountAsPlayback() throws {
        var health = SourceHealth()
        for stage in [SourceAttemptStage.search, .episodes, .resolution, .probe] { health.recordStage(stage, success: true) }
        #expect(health.successes == 0)
        #expect(health.lastSuccessAt == nil)
        #expect(health.qualitySummary.contains("实播待验证"))
        let restored = try JSONDecoder().decode(SourceHealth.self, from: JSONEncoder().encode(health))
        #expect(restored == health)
    }
    @Test func playbackSnapshotsAreIdempotentAndFailureIsNotSuccess() {
        var health = SourceHealth()
        var report = SourcePlaybackReport(sessionID: UUID(), startupSeconds: 2, playedSeconds: 1)
        health.recordPlayback(report); health.recordPlayback(report)
        #expect(health.successes == 1)
        report.playedSeconds = 32; report.stalls = 2; report.stalledSeconds = 6
        health.recordPlayback(report); health.recordPlayback(report)
        #expect(health.sustainedPlaybacks == 1)
        report.failureStage = "playback"; report.isFinal = true
        health.recordPlayback(report); health.recordPlayback(report)
        #expect(health.failures == 1)
        #expect(health.lastStalls == 2)
        var failed = SourceHealth()
        failed.recordPlayback(.init(sessionID: UUID(), failureStage: "firstFrame", isFinal: true))
        #expect(failed.successes == 0)
        #expect(failed.failures == 1)
        var cancelled = SourceHealth()
        cancelled.recordPlayback(.init(sessionID: UUID(), isFinal: true))
        #expect(cancelled.attempts == 0)
    }
    @Test func reliabilityOutranksResolutionAndStaleHistoryDecays() {
        var good = SourceHealth(), bad = SourceHealth()
        good.recordPlayback(.init(sessionID: UUID(), startupSeconds: 1, playedSeconds: 60, height: 720))
        bad.recordPlayback(.init(sessionID: UUID(), startupSeconds: 12, playedSeconds: 3, stalls: 3, stalledSeconds: 20, height: 2160, failureStage: "playback"))
        #expect(good.qualityScore() > bad.qualityScore())
        #expect(SourceHealth(attempts: 10, successes: 10, lastSuccessAt: .now.addingTimeInterval(-30 * 86400)).qualityScore() < good.qualityScore())
    }
    @Test func masterPlaylistPreservesQuotedCodecsAndRelativeVariant() throws {
        let list = try SourceProbePlaylist.parse("""
        #EXTM3U
        #EXT-X-STREAM-INF:BANDWIDTH=800000,RESOLUTION=640x360,CODECS="avc1.4d401e,mp4a.40.2"
        low/index.m3u8
        #EXT-X-STREAM-INF:BANDWIDTH=4000000,AVERAGE-BANDWIDTH=3000000,RESOLUTION=1920x1080,CODECS="avc1.640028,mp4a.40.2"
        high/index.m3u8
        """, baseURL: URL(string: "https://cdn.example/root/master.m3u8")!)
        #expect(list.variant?.url.path == "/root/high/index.m3u8")
        #expect(list.variant?.height == 1080)
        #expect(list.variant?.bitrate == 3000000)
        #expect(list.variant?.codecs == "avc1.640028,mp4a.40.2")
    }
    @Test func probeRejectsHTMLAndCrossDomainCookies() async throws {
        let client = OnlineSourceClient(http: .init { request, limit in
            let url = request.url!
            if url.host == "cdn.example" {
                #expect(request.value(forHTTPHeaderField: "Cookie") == "synthetic=1")
                return .init(data: Data("#EXTM3U\n#EXTINF:6,\nhttps://segment.example/a.ts\n#EXT-X-ENDLIST".utf8), status: 200, url: url)
            }
            #expect(limit == 65536)
            #expect(request.value(forHTTPHeaderField: "Range") == "bytes=0-65535")
            #expect(request.value(forHTTPHeaderField: "Cookie") == nil)
            return .init(data: Data("<html>Cloud challenge</html>".utf8), status: 200, headers: ["content-type": "text/html"], url: url)
        })
        await #expect(throws: DirectServiceError.self) {
            try await client.probe(.init(mediaID: "a", url: URL(string: "https://cdn.example/a.m3u8")!, mediaType: "m3u8", headers: ["Cookie": "synthetic=1"]))
        }
    }
    @Test func slightlySlowerGoodSourceBeatsFastUnreliableSource() async throws {
        func rule(_ host: String) throws -> OnlineSourceRule {
            try JSONDecoder().decode(OnlineSourceRule.self, from: Data("""
            {"factoryId":"web-selector","version":2,"arguments":{"name":"\(host)","searchConfig":{"searchUrl":"https://\(host)/search?q={keyword}","subjectFormatId":"a","channelFormatId":"no-channel","selectorSubjectFormatA":{"selectLists":"a"},"selectorChannelFormatNoChannel":{"selectEpisodes":"a","matchEpisodeSortFromName":"第(?<ep>[0-9.]+)话"}}}}
            """.utf8))
        }
        let fast = try rule("fast.example"), good = try rule("good.example")
        var healthy = SourceHealth()
        healthy.recordPlayback(.init(sessionID: UUID(), startupSeconds: 1, playedSeconds: 100, height: 1080))
        let client = OnlineSourceClient(http: .init { request, _ in
            let url = request.url!
            if url.host == "good.example", url.path == "/search" { try await Task.sleep(for: .milliseconds(200)) }
            let text: String
            switch url.path {
            case "/search": text = "<a href='/show'>Test</a>"
            case "/show": text = "<a href='/play'>第1话</a>"
            case "/play": text = "<video src='https://\(url.host!)/a.m3u8'></video>"
            case "/a.m3u8": text = "#EXTM3U\n#EXTINF:6,\nsample.ts\n#EXT-X-ENDLIST"
            default: text = String(repeating: "synthetic media", count: 20)
            }
            return .init(data: Data(text.utf8), status: 200, url: url)
        })
        let result = try await OnlinePlaybackCoordinator(client: client).find(titles: ["Test"], number: 1, rules: [fast, good], health: [good.id: healthy])
        #expect(result.candidate.rule.id == good.id)
        #expect(result.asset.probe?.sampledBytes ?? 0 > 0)
    }

    @Test func fasterDirectSourceOutranksThrottledSourceWhenReliabilityMatches() async throws {
        func rule(_ host: String) throws -> OnlineSourceRule {
            try JSONDecoder().decode(OnlineSourceRule.self, from: Data("""
            {"factoryId":"web-selector","version":2,"arguments":{"name":"\(host)","tier":0,"searchConfig":{"searchUrl":"https://\(host)/search?q={keyword}","subjectFormatId":"a","channelFormatId":"no-channel","selectorSubjectFormatA":{"selectLists":"a"},"selectorChannelFormatNoChannel":{"selectEpisodes":"a","matchEpisodeSortFromName":"第(?<ep>[0-9.]+)话"}}}}
            """.utf8))
        }
        let slowRule = try rule("slow-cdn.example")
        let fastRule = try rule("fast-cdn.example")
        let mediaPayload = Data(repeating: 0xAB, count: 64 * 1024)
        let client = OnlineSourceClient(http: .init { request, _ in
            let url = request.url!
            if url.host == "slow-cdn.example", url.path == "/sample.ts" {
                try await Task.sleep(for: .milliseconds(700))
            }
            switch url.path {
            case "/search":
                return .init(data: Data("<a href='/show'>Test</a>".utf8), status: 200, url: url)
            case "/show":
                return .init(data: Data("<a href='/play'>第1话</a>".utf8), status: 200, url: url)
            case "/play":
                return .init(data: Data("<video src='https://\(url.host!)/a.m3u8'></video>".utf8), status: 200, url: url)
            case "/a.m3u8":
                return .init(data: Data("#EXTM3U\n#EXTINF:6,\nsample.ts\n#EXT-X-ENDLIST".utf8), status: 200, url: url)
            default:
                return .init(data: mediaPayload, status: 200, url: url)
            }
        })
        let result = try await OnlinePlaybackCoordinator(client: client).find(titles: ["Test"], number: 1, rules: [slowRule, fastRule])
        #expect(result.candidate.rule.id == fastRule.id)
        #expect((result.asset.probe?.sampleBytesPerSecond ?? 0) > 100_000)
        #expect(!result.asset.preloadedPlaylists.isEmpty)
    }

    @Test func probeSuccessResetsConsecutiveFailuresAndExtractMediaHandlesEmptyVideoSrc() throws {
        var health = SourceHealth()
        health.recordStage(.resolution, success: false)
        health.recordStage(.resolution, success: false)
        #expect(health.isCircuitOpen)
        health.recordStage(.probe, success: true)
        #expect(!health.isCircuitOpen)
        #expect(health.consecutiveFailures == 0)

        let ruleJSON = #"{"factoryId":"web-selector","version":2,"arguments":{"name":"S","searchConfig":{"searchUrl":"https://s.example/search?q={keyword}","subjectFormatId":"a","channelFormatId":"no-channel","matchVideo":{"matchVideoUrl":"\\.m3u8"}}}}"#
        let rule = try JSONDecoder().decode(OnlineSourceRule.self, from: Data(ruleJSON.utf8))
        let html = #"<video src=""></video><script>var u="https://192.168.1.10/live/stream.m3u8";</script>"#
        let extracted = try OnlineSourceClient.extractMedia(html, baseURL: URL(string: "https://s.example/play")!, rule: rule)
        #expect(extracted.absoluteString == "https://192.168.1.10/live/stream.m3u8")
    }
}
