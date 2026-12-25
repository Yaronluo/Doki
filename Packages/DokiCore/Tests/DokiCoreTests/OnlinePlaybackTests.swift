import Foundation
import Testing
@testable import DokiCore

struct OnlinePlaybackTests {
    @Test func deadlineCancelsSlowWork() async throws {
        await #expect(throws: DirectServiceError.self) {
            try await onlinePlaybackDeadline(seconds: 0.02) {
                try await Task.sleep(for: .seconds(60))
                return 1
            }
        }
    }
    @Test func slowSourceDoesNotHoldAReadyCandidate() async throws {
        let http = DirectHTTP { request, _ in
            if request.url?.host == "slow.example" { try await Task.sleep(for: .seconds(60)) }
            let text: String
            switch request.url!.path {
            case "/search": text = "<a href='/show'>Test</a>"
            case "/show": text = "<a href='/play'>第1话</a>"
            case "/play": text = "<video src='https://cdn.example/a.m3u8'></video>"
            case "/sample.ts": text = String(repeating: "synthetic-media-", count: 20)
            default: text = "#EXTM3U\n#EXTINF:6,\nsample.ts\n#EXT-X-ENDLIST"
            }
            return response(request, text)
        }
        let result = try await OnlinePlaybackCoordinator(client: .init(http: http)).find(titles: ["Test"], number: 1,
            rules: [rule("slow.example"), rule("ready.example")])
        #expect(result.candidate.rule.name == "ready.example")
    }
    private func rule(_ host: String, extra: String = "") throws -> OnlineSourceRule {
        let json = """
        {"factoryId":"web-selector","version":2,"arguments":{"name":"\(host)","searchConfig":{"searchUrl":"https://\(host)/search?q={keyword}","requestInterval":1,"subjectFormatId":"a","channelFormatId":"no-channel","selectorSubjectFormatA":{"selectLists":"a"},"selectorChannelFormatNoChannel":{"selectEpisodes":"a","matchEpisodeSortFromName":"第(?<ep>[0-9.]+)话"}\(extra)}}}
        """
        return try JSONDecoder().decode(OnlineSourceRule.self, from: Data(json.utf8))
    }
    private func response(_ request: URLRequest, _ text: String, status: Int = 200, headers: [String: String] = [:]) -> DirectResponse {
        .init(data: Data(text.utf8), status: status, headers: headers, url: request.url!)
    }
    @Test func rateLimitedSourceIsReportedAsRateLimited() async throws {
        let limited = try rule("limited.example")
        let http = DirectHTTP { request, _ in
            response(request, "rate limited", status: 429)
        }
        do {
            _ = try await OnlinePlaybackCoordinator(client: .init(http: http))
                .find(titles: ["Test"], number: 1, rules: [limited])
            Issue.record("a 429 search must not produce a playable candidate")
        } catch let failure as OnlinePlaybackFailure {
            let statuses = failure.outcomes.map(\.status)
            #expect(statuses.contains(.rateLimited),
                    "429 should be surfaced as rate limited, not a generic search failure")
        }
    }

    @Test func failedLineFallsThroughButWrongSeasonNeverBecomesACandidate() async throws {
        let http = DirectHTTP { request, _ in
            switch request.url!.path {
            case "/search": return response(request, "<a href='/show'>Test 2</a><a href='/wrong'>Test 3</a>")
            case "/show": return response(request, "<a href='/wrong-special'>SP 第1话</a><a href='/bad'>第1话</a><a href='/good'>第1话</a><a href='/wrong-episode'>第2话</a>")
            case "/bad": return response(request, "<script>needBrowser()</script>")
            case "/good": return response(request, "<video src='https://cdn.example/one.m3u8'></video>")
            case "/one.m3u8": return response(request, "#EXTM3U\n#EXTINF:6,\nsample.ts\n#EXT-X-ENDLIST")
            case "/sample.ts": return response(request, String(repeating: "synthetic-media-", count: 20))
            default: Issue.record("Wrong subject or episode was requested"); throw DirectServiceError("Unexpected")
            }
        }
        let coordinator = OnlinePlaybackCoordinator(client: .init(http: http))
        let result = try await coordinator.find(titles: ["Test 2"], number: 1, rules: [rule("source.example")])
        #expect(result.candidate.episode.url.path == "/good")
        #expect(result.asset.mediaID == result.candidate.episode.id)
    }
    @Test func ambiguousSameTitlePagesRequireManualChoice() async throws {
        let http = DirectHTTP { request, _ in
            #expect(request.url!.path == "/search")
            return response(request, "<a href='/one'>Test</a><a href='/two'>Test</a>")
        }
        let coordinator = OnlinePlaybackCoordinator(client: .init(http: http))
        await #expect(throws: OnlinePlaybackFailure.self) {
            try await coordinator.find(titles: ["Test"], number: 1, rules: [rule("source.example")])
        }
    }
    @Test func rememberedSubjectMapsNextEpisodeWithoutSearchingAndReparsesMedia() async throws {
        let rule = try rule("source.example")
        let subjects = try OnlineSourceClient.parseSubjects("<a href='/show'>Test</a>", url: URL(string: "https://source.example/search")!, rule: rule)
        let previous = try #require(OnlineSourceClient.parseEpisodes("<a href='/ep13'>第13话</a>", url: subjects[0].url, rule: rule).first)
        let memory = OnlinePlaybackCandidate(rule: rule, subject: subjects[0], episode: previous)
        let http = DirectHTTP { request, _ in
            switch request.url!.path {
            case "/show": return response(request, "<a href='/ep13'>第13话</a><a href='/ep14'>第14话</a>")
            case "/ep14": return response(request, "<video src='https://cdn.example/fresh.m3u8'></video>")
            case "/fresh.m3u8": return response(request, "#EXTM3U\n#EXTINF:6,\nsample.ts\n#EXT-X-ENDLIST")
            case "/sample.ts": return response(request, String(repeating: "synthetic-media-", count: 20))
            default: Issue.record("Remembered source must not search or reuse old episode media"); throw DirectServiceError("Unexpected")
            }
        }
        let result = try await OnlinePlaybackCoordinator(client: .init(http: http)).find(titles: ["Test"], number: 2,
            rules: [rule], remembered: memory, rememberedNumber: 14, rememberedBgmSort: 1)
        #expect(result.candidate.episode.number == 14)
    }
    @Test func excludesAResourceAfterPlayerFailure() async throws {
        let rule = try rule("source.example")
        let subject = try #require(OnlineSourceClient.parseSubjects("<a href='/show'>Test</a>", url: URL(string: "https://source.example/search")!, rule: rule).first)
        let episode = try #require(OnlineSourceClient.parseEpisodes("<a href='/play'>第1话</a>", url: subject.url, rule: rule).first)
        let candidate = OnlinePlaybackCandidate(rule: rule, subject: subject, episode: episode)
        let http = DirectHTTP { request, _ in
            #expect(request.url!.path != "/play")
            return response(request, request.url!.path == "/search" ? "<a href='/show'>Test</a>" : "<a href='/play'>第1话</a>")
        }
        await #expect(throws: OnlinePlaybackFailure.self) {
            try await OnlinePlaybackCoordinator(client: .init(http: http)).find(titles: ["Test"], number: 1,
                rules: [rule], remembered: candidate, excluding: [candidate.key])
        }
    }
    @Test func cancellationCancelsOutstandingSearches() async throws {
        let rule = try rule("source.example")
        let http = DirectHTTP { request, _ in
            try await Task.sleep(for: .seconds(60))
            return response(request, "")
        }
        let task = Task { try await OnlinePlaybackCoordinator(client: .init(http: http)).find(titles: ["Test"], number: 1, rules: [rule]) }
        try await Task.sleep(for: .milliseconds(30)); task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
    }
    @Test func sourceCookiesStayOnSourceOriginAndUserAgentReachesMediaProbe() async throws {
        let rule = try rule("source.example", extra: #", "matchVideo":{"cookies":"quality=1080","addHeadersToVideo":{"userAgent":"SyntheticUA"}}"#)
        let episode = try #require(OnlineSourceClient.parseEpisodes("<a href='/play'>第1话</a>", url: URL(string: "https://source.example/show")!, rule: rule).first)
        let http = DirectHTTP { request, _ in
            if request.url!.host == "source.example" {
                #expect(request.value(forHTTPHeaderField: "Cookie") == "quality=1080")
                return response(request, "<video src='https://cdn.example/a.m3u8'></video>")
            }
            #expect(request.value(forHTTPHeaderField: "Cookie") == nil)
            #expect(request.value(forHTTPHeaderField: "User-Agent") == "SyntheticUA")
            return response(request, "#EXTM3U")
        }
        let asset = try await OnlineSourceClient(http: http).resolve(episode, rule: rule)
        #expect(asset.userAgent == "SyntheticUA")
    }
    @Test func directAPIExtractsNamedEpisodeAndPOSTsWithoutLoadingPage() async throws {
        let config = #", "resolveVideo":{"requestUrl":"https://api.example/issue","matchPageUrl":"/play/(?<episodeId>[0-9]+)","method":"POST","requestHeaders":"Content-Type: application/json","requestBody":"{\"episode_id\":{episodeId}}","selectUrlJsonPath":"$.url"}"#
        let rule = try rule("source.example", extra: config)
        let episode = try #require(OnlineSourceClient.parseEpisodes("<a href='/play/42'>第1话</a>", url: URL(string: "https://source.example/show")!, rule: rule).first)
        let http = DirectHTTP { request, _ in
            if request.url!.host == "api.example" {
                #expect(request.httpMethod == "POST")
                #expect(String(decoding: request.httpBody!, as: UTF8.self) == #"{"episode_id":42}"#)
                #expect(request.value(forHTTPHeaderField: "Cookie") == nil)
                return response(request, #"{"url":"https://cdn.example/a.m3u8"}"#)
            }
            #expect(request.url!.host == "cdn.example")
            return response(request, "#EXTM3U")
        }
        #expect(try await OnlineSourceClient(http: http).resolve(episode, rule: rule).mediaType == "m3u8")
    }
    @Test func videoRuleExtractsNamedURLAndRelativeVideoResolves() throws {
        let rule = try rule("source.example", extra: #", "matchVideo":{"matchVideoUrl":"(?<v>https://cdn.example/stream[^\\\" ]+)"}"#)
        #expect(try OnlineSourceClient.extractMedia(#"<script>const x="https://cdn.example/stream?id=42";</script>"#, rule: rule).path == "/stream")
        #expect(try OnlineSourceClient.extractMedia("<video src='/media/a.mp4'></video>", baseURL: URL(string: "https://source.example/play")).host == "source.example")
    }
}

struct SourceRequestPacingTests {
    private func rule() throws -> OnlineSourceRule {
        try JSONDecoder().decode(OnlineSourceRule.self, from: Data("""
        {"factoryId":"web-selector","version":2,"arguments":{"name":"pacing","searchConfig":{"searchUrl":"https://source.example/search?q={keyword}","requestInterval":3000,"subjectFormatId":"a","channelFormatId":"no-channel","selectorSubjectFormatA":{"selectLists":"a"},"selectorChannelFormatNoChannel":{"selectEpisodes":"a","matchEpisodeSortFromName":"第(?<ep>[0-9.]+)话"}}}}
        """.utf8))
    }

    @Test func pagesOfOneRuleDoNotWaitTheSearchInterval() async throws {
        let http = DirectHTTP { request, _ in
            let text: String
            switch request.url!.path {
            case "/search": text = "<a href='/show'>Test</a>"
            case "/show": text = "<a href='/play'>第1话</a>"
            case "/play": text = "<video src='https://cdn.example/a.m3u8'></video>"
            case "/sample.ts": text = String(repeating: "synthetic-media-", count: 20)
            default: text = "#EXTM3U\n#EXTINF:6,\nsample.ts\n#EXT-X-ENDLIST"
            }
            return .init(data: Data(text.utf8), status: 200, url: request.url!)
        }
        let client = OnlineSourceClient(http: http)
        let rule = try rule()
        let start = ContinuousClock.now
        let subjects = try await client.search("Test", rule: rule)
        let episodes = try await client.episodes(try #require(subjects.first), rule: rule)
        _ = try await client.resolve(try #require(episodes.first), rule: rule)
        let elapsed = ContinuousClock.now - start
        #expect(elapsed < .seconds(2), "search -> page -> resolve must not be serialized by the 3s search interval")
    }
}

struct SourceHealthSelectionTests {
    private func rule(_ host: String) throws -> OnlineSourceRule {
        let json = """
        {"factoryId":"web-selector","version":2,"arguments":{"name":"\(host)","searchConfig":{"searchUrl":"https://\(host)/search?q={keyword}","requestInterval":1,"subjectFormatId":"a","channelFormatId":"no-channel","selectorSubjectFormatA":{"selectLists":"a"},"selectorChannelFormatNoChannel":{"selectEpisodes":"a","matchEpisodeSortFromName":"第(?<ep>[0-9.]+)话"}}}}
        """
        return try JSONDecoder().decode(OnlineSourceRule.self, from: Data(json.utf8))
    }

    @Test func circuitOpenSourceIsNotTried() async throws {
        let healthy = try rule("healthy.example")
        let dead = try rule("dead.example")
        let health = [
            dead.id: SourceHealth(attempts: 2, failures: 2, consecutiveFailures: 2,
                                  circuitOpenUntil: Date().addingTimeInterval(600))
        ]
        let http = DirectHTTP { request, _ in
            if request.url!.host == "dead.example" {
                Issue.record("circuit-open source must not be requested")
                throw DirectServiceError("unexpected")
            }
            let text: String
            switch request.url!.path {
            case "/search": text = "<a href='/show'>Test</a>"
            case "/show": text = "<a href='/play'>第1话</a>"
            case "/play": text = "<video src='https://cdn.example/a.m3u8'></video>"
            case "/sample.ts": text = String(repeating: "synthetic-media-", count: 20)
            default: text = "#EXTM3U\n#EXTINF:6,\nsample.ts\n#EXT-X-ENDLIST"
            }
            return .init(data: Data(text.utf8), status: 200, url: request.url!)
        }
        let result = try await OnlinePlaybackCoordinator(client: .init(http: http))
            .find(titles: ["Test"], number: 1, rules: [dead, healthy], health: health)
        #expect(result.candidate.rule.id == healthy.id)
    }

    @Test func allCoolingSourcesRemainAvailableAsALastResort() async throws {
        let only = try rule("only.example")
        let health = [
            only.id: SourceHealth(attempts: 2, failures: 2, consecutiveFailures: 2,
                                  circuitOpenUntil: Date().addingTimeInterval(600))
        ]
        let http = DirectHTTP { request, _ in
            let text: String
            switch request.url!.path {
            case "/search": text = "<a href='/show'>Test</a>"
            case "/show": text = "<a href='/play'>第1话</a>"
            case "/play": text = "<video src='https://cdn.example/a.m3u8'></video>"
            case "/sample.ts": text = String(repeating: "synthetic-media-", count: 20)
            default: text = "#EXTM3U\n#EXTINF:6,\nsample.ts\n#EXT-X-ENDLIST"
            }
            return .init(data: Data(text.utf8), status: 200, url: request.url!)
        }
        let result = try await OnlinePlaybackCoordinator(client: .init(http: http))
            .find(titles: ["Test"], number: 1, rules: [only], health: health)
        #expect(result.candidate.rule.id == only.id,
                "When every line is cooling down, automatic playback must still try the demoted lines instead of failing for ten minutes")
    }

    @Test func rememberedFallbackDoesNotPlayWrongEpisodeWhenOffsetIsMissing() async throws {
        let rule = try rule("source.example")
        let subject = try #require(OnlineSourceClient.parseSubjects("<a href='/show'>Test</a>", url: URL(string: "https://source.example/search")!, rule: rule).first)
        let ep1 = try #require(OnlineSourceClient.parseEpisodes("<a href='/ep1'>第1话</a>", url: subject.url, rule: rule).first)
        let remembered = OnlinePlaybackCandidate(rule: rule, subject: subject, episode: ep1)
        let http = DirectHTTP { request, _ in
            switch request.url!.path {
            case "/show":
                // Only ep1 exists on the remembered subject; opening ep2 must NOT replay ep1.
                return .init(data: Data("<a href='/ep1'>第1话</a>".utf8), status: 200, url: request.url!)
            case "/search":
                return .init(data: Data("<a href='/show2'>Test</a>".utf8), status: 200, url: request.url!)
            case "/show2":
                return .init(data: Data("<a href='/ep1'>第1话</a><a href='/ep2'>第2话</a>".utf8), status: 200, url: request.url!)
            case "/ep2":
                return .init(data: Data("<video src='https://cdn.example/ep2.m3u8'></video>".utf8), status: 200, url: request.url!)
            case "/ep1":
                Issue.record("Ep 1 must never be played when Ep 2 was requested")
                throw DirectServiceError("wrong episode")
            case "/ep2.m3u8":
                return .init(data: Data("#EXTM3U\n#EXTINF:6,\nsample.ts\n#EXT-X-ENDLIST".utf8), status: 200, url: request.url!)
            default:
                return .init(data: Data(String(repeating: "synthetic-media-", count: 20).utf8), status: 200, url: request.url!)
            }
        }
        let result = try await OnlinePlaybackCoordinator(client: .init(http: http)).find(
            titles: ["Test"],
            number: 2,
            rules: [rule],
            remembered: remembered,
            rememberedBgmSort: 1
        )
        #expect(result.candidate.episode.url.path == "/ep2")
    }

    @Test func cancelledSiblingSearchDoesNotTripCircuitBreaker() async throws {
        let fast = try rule("fast.example")
        let slow = try rule("slow.example")
        let http = DirectHTTP { request, _ in
            if request.url!.host == "slow.example" {
                try await Task.sleep(for: .seconds(5))
                throw URLError(.cancelled)
            }
            let text: String
            switch request.url!.path {
            case "/search": text = "<a href='/show'>Test</a>"
            case "/show": text = "<a href='/play'>第1话</a>"
            case "/play": text = "<video src='https://cdn.example/a.m3u8'></video>"
            case "/sample.ts": text = String(repeating: "synthetic-media-", count: 20)
            default: text = "#EXTM3U\n#EXTINF:6,\nsample.ts\n#EXT-X-ENDLIST"
            }
            return .init(data: Data(text.utf8), status: 200, url: request.url!)
        }
        actor Recorder {
            var slowFailures = 0
            func record(ruleID: String, success: Bool) {
                if !success { slowFailures += 1 }
            }
        }
        let recorder = Recorder()
        _ = try await OnlinePlaybackCoordinator(client: .init(http: http)).find(
            titles: ["Test"],
            number: 1,
            rules: [fast, slow],
            onAttempt: { ruleID, _, success, _ in
                if ruleID == slow.id {
                    await recorder.record(ruleID: ruleID, success: success)
                }
            }
        )
        #expect(await recorder.slowFailures == 0)
    }
}
