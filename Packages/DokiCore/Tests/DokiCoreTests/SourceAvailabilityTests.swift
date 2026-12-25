import Foundation
import Testing
@testable import DokiCore

private actor CheckEvents {
    var statuses: [EpisodeSourceStatus] = []
    func append(_ value: EpisodeSourceCheck) { statuses.append(value.status) }
}
struct SourceAvailabilityTests {
    private func rule(_ extra: String = "") throws -> OnlineSourceRule {
        try JSONDecoder().decode(OnlineSourceRule.self, from: Data("""
        {"factoryId":"web-selector","version":2,"arguments":{"name":"Synthetic","searchConfig":{"searchUrl":"https://source.example/search?q={keyword}","subjectFormatId":"json-path-indexed","channelFormatId":"no-channel","selectorSubjectFormatJsonPathIndexed":{"selectLinks":"$.list[*].id","selectNames":"$.list[*].name","linkTemplate":"/show/{value}"}\(extra)}}}
        """.utf8))
    }
    @Test func structuredSearchBuildsDetailLinksRatherThanTreatingIDsAsPaths() throws {
        let r = try rule()
        let result = try OnlineSourceClient.parseSubjects(#"{"list":[{"id":123,"name":"Test"}]}"#, url: URL(string:"https://source.example/search")!, rule:r)
        #expect(result.first?.url.path == "/show/123")
        #expect(result.first?.sourceID == r.id)
    }
    @Test func traditionalTitlesMatchWithoutDroppingSeasonIdentity() {
        #expect(OnlinePlaybackCoordinator.normalizedTitle("葬送的芙莉蓮") == OnlinePlaybackCoordinator.normalizedTitle("葬送的芙莉莲"))
        #expect(OnlinePlaybackCoordinator.normalizedTitle("葬送的芙莉莲 第二季") != OnlinePlaybackCoordinator.normalizedTitle("葬送的芙莉莲"))
    }
    @Test func sourceGroupsKeepGoodFirstAndFailureLast() {
        let rows: [EpisodeSourceCheck] = [.init(ruleID:"failed",status:.failed), .init(ruleID:"unknown",status:.untested),
            .init(ruleID:"720",status:.ready,probe:.init(height:720)), .init(ruleID:"1080",status:.ready,probe:.init(height:1080))]
        #expect(rows.sorted(by:EpisodeSourceCheck.ordered).map(\.ruleID) == ["1080","720","unknown","failed"])
        #expect(rows[1].summary == "还没检查")
        #expect(!rows[1].summary.contains("失败"))
    }
    @Test func sourceStatusShowsPlainLanguageAndKeepsRawReason() {
        let technical = "服务暂时不可用（HTTP 404）。"
        let failed = EpisodeSourceCheck(ruleID: "media", status: .mediaFailed, reason: technical)
        #expect(failed.summary == "播放链接找不到")
        #expect(failed.reason == technical)
        #expect(EpisodeSourceStatus.searchFailed.userMessage(detail: technical) == "站点页面找不到")
        #expect(EpisodeSourceStatus.mediaFailed.userMessage(detail: "HTTP 403") == "站点拒绝访问")
        let sampled = EpisodeSourceCheck(ruleID: "sampled", status: .sampled,
            probe: .init(height: 1080, declaredBitrate: 2_300_000, codecs: "avc1"))
        #expect(sampled.summary == "1080p · 可尝试播放")
    }

    @Test func anime1NumbersComeFromTokensNotReversePosition() throws {
        let token = try OnlineSourceClient.anime1Token(#"%7B%22e%22%3A%2213%22%2C%22c%22%3A%2242%22%7D"#)
        #expect(token.1 == 13)
        #expect(throws: (any Error).self) { try OnlineSourceClient.anime1Token("not json") }
    }
    @Test func anime1CookiesRespectDomainAndKeepRepeatedHeaders() {
        let cookies = "e=synthetic; Domain=.anime1.me; Path=/; Secure, p=synthetic; Domain=.anime1.me; Path=/; Secure, h=synthetic; Domain=.anime1.me; Path=/; Secure"
        let api = URL(string:"https://v.anime1.me/api")!, media = URL(string:"https://n3.anime1.me/a.mp4")!
        #expect(Set(OnlineSourceClient.anime1MediaCookies(cookies,api:api,media:media).map(\.name)) == ["e","p","h"])
        #expect(OnlineSourceClient.anime1MediaCookies(cookies,api:api,media:URL(string:"https://unrelated.example/a.mp4")!).isEmpty)
        #expect(OnlineSourceClient.anime1EpisodeNumber("Example [28]") == 28)
        #expect(OnlineSourceClient.anime1EpisodeNumber("Example [01-04]") == nil)
    }
    @Test func cancellationDoesNotPublishFailureOrContinueTheQueue() async throws {
        let r = try rule()
        let events = CheckEvents()
        let client = OnlineSourceClient(http: .init { _,_ in try await Task.sleep(for:.seconds(60)); throw CancellationError() })
        let task = Task {
            try await OnlinePlaybackCoordinator(client: client).scan(titles:["Test"],number:1,rules:[r],onUpdate:{ await events.append($0) })
        }
        try await Task.sleep(for:.milliseconds(30)); task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(await events.statuses == [.checking])
    }
    @Test func bundledMaintenanceIdentityAndProvenanceAreRequired() throws {
        let good = """
        {"version":1,"rules":[{"stableID":"doki-maintained-test","provenance":{"reference":"https://example.com/rule","revision":"1","licenseStatus":"synthetic"},"factoryId":"web-selector","version":2,"arguments":{"name":"Test","searchConfig":{"searchUrl":"https://source.example/search?q={keyword}","subjectFormatId":"a","channelFormatId":"no-channel"}}}]}
        """
        let catalog = try SourceRuleCatalog.decode(Data(good.utf8))
        #expect(catalog.rules.first?.id == "doki-maintained-test")
        #expect(throws: (any Error).self) { try SourceRuleCatalog.decode(Data(good.replacingOccurrences(of:"doki-maintained-test",with:"unowned").utf8)) }
        let community = try rule()
        #expect(catalog.merging([community]).count == 2)
    }

    @Test func matchTimeoutWithPartialWorksReportsTimedOutNotUntested() async throws {
        let r = try rule()
        let http = DirectHTTP { request, _ in
            let path = request.url?.path ?? ""
            if path == "/search" {
                return .init(data: Data(#"{"list":[{"id":123,"name":"Test"}]}"#.utf8), status: 200, url: request.url!)
            }
            try await Task.sleep(for: .seconds(5))
            throw CancellationError()
        }
        let check = try await OnlinePlaybackCoordinator(client: .init(http: http)).checkSource(
            titles: ["Test"],
            number: 1,
            rule: r,
            budgetSeconds: 0.25
        )
        #expect(check.status == .timedOut)
        #expect(!check.matches.isEmpty)
    }

    private func strictEpisodeRule(host: String = "source.example") throws -> OnlineSourceRule {
        try JSONDecoder().decode(OnlineSourceRule.self, from: Data("""
        {"factoryId":"web-selector","version":2,"arguments":{"name":"\(host)","searchConfig":{"searchUrl":"https://\(host)/search?q={keyword}","requestInterval":1,"subjectFormatId":"a","channelFormatId":"no-channel","selectorSubjectFormatA":{"selectLists":"a"},"selectorChannelFormatNoChannel":{"selectEpisodes":"a","matchEpisodeSortFromName":"^(?:第\\\\s*)?(?<ep>\\\\d+(?:\\\\.\\\\d+)?)(?:\\\\s*[话話集])?$"}}}}
        """.utf8))
    }

    @Test func qualitySuffixedAndSingleFeatureTitlesSampleAsAvailable() async throws {
        let r = try strictEpisodeRule()
        let http = DirectHTTP { request, _ in
            let text: String
            switch request.url!.path {
            case "/search": text = "<a href='/show'>TestMovie</a>"
            case "/show": text = "<a href='/play'>正片</a>"
            case "/play": text = "<video src='https://cdn.example/movie.m3u8'></video>"
            case "/movie.m3u8": text = "#EXTM3U\n#EXTINF:6,\nsample.ts\n#EXT-X-ENDLIST"
            default: text = String(repeating: "synthetic-media-", count: 20)
            }
            return .init(data: Data(text.utf8), status: 200, url: request.url!)
        }
        let movieCtx = SourceMatchContext(searchNames: ["TestMovie"], totalEpisodes: 1, sort: 1, medium: "剧场版")
        let movieCheck = try await OnlinePlaybackCoordinator(client: .init(http: http)).checkSource(
            titles: ["TestMovie"], number: 1, rule: r, context: movieCtx
        )
        #expect(movieCheck.status == .sampled)
        #expect(movieCheck.candidate?.episode.title == "正片")

        let episodes = try OnlineSourceClient.parseEpisodes(
            "<a href='/p1'>第1话 1080P</a><a href='/p2'>EP02 修正</a><a href='/p3'>03 高清</a>",
            url: URL(string: "https://source.example/show")!,
            rule: r
        )
        #expect(episodes.map(\.number) == [1, 2, 3])
    }

    @Test func pendingSourceProbeSplitsUnplayableFromPlayable() async throws {
        let r = try strictEpisodeRule()
        let deadHTTP = DirectHTTP { request, _ in
            switch request.url!.path {
            case "/search": return .init(data: Data("<a href='/show'>Test 2</a>".utf8), status: 200, url: request.url!)
            case "/show": return .init(data: Data("<a href='/play'>第1话</a>".utf8), status: 200, url: request.url!)
            default: return .init(data: Data("<html>needBrowser()</html>".utf8), status: 200, url: request.url!)
            }
        }
        let deadCheck = try await OnlinePlaybackCoordinator(client: .init(http: deadHTTP)).checkSource(
            titles: ["Test"], number: 1, rule: r
        )
        #expect(deadCheck.status == .mediaFailed)

        let liveHTTP = DirectHTTP { request, _ in
            let text: String
            switch request.url!.path {
            case "/search": text = "<a href='/show'>Test 2</a>"
            case "/show": text = "<a href='/play'>第1话</a>"
            case "/play": text = "<video src='https://cdn.example/live.m3u8'></video>"
            case "/live.m3u8": text = "#EXTM3U\n#EXTINF:6,\nsample.ts\n#EXT-X-ENDLIST"
            default: text = String(repeating: "synthetic-media-", count: 20)
            }
            return .init(data: Data(text.utf8), status: 200, url: request.url!)
        }
        let liveCheck = try await OnlinePlaybackCoordinator(client: .init(http: liveHTTP)).checkSource(
            titles: ["Test"], number: 1, rule: r
        )
        #expect(liveCheck.status == .nameNeedsConfirmation)
        #expect(liveCheck.candidate != nil)
        #expect((liveCheck.probe?.sampledBytes ?? 0) > 0)
        #expect(liveCheck.summary.contains("可试播"))
    }

    @Test func ambiguousSameTitleWorksProbeEpisodesBeforeLeavingPending() async throws {
        let r = try strictEpisodeRule()
        let deadHTTP = DirectHTTP { request, _ in
            switch request.url!.path {
            case "/search": return .init(data: Data("<a href='/one'>Test</a><a href='/two'>Test</a>".utf8), status: 200, url: request.url!)
            case "/one", "/two": return .init(data: Data("<a href='/play'>第1话</a>".utf8), status: 200, url: request.url!)
            default: return .init(data: Data("<html>needBrowser()</html>".utf8), status: 200, url: request.url!)
            }
        }
        let deadCheck = try await OnlinePlaybackCoordinator(client: .init(http: deadHTTP)).checkSource(
            titles: ["Test"], number: 1, rule: r
        )
        #expect(deadCheck.status == .mediaFailed)
    }

    @Test func platformFilteringProxyBiasAndWebKitResolutionBehaveAsDesigned() async throws {
        let tvJSON = """
        {"stableID":"doki-maintained-tv","provenance":{"reference":"https://example.com","revision":"1","licenseStatus":"synthetic"},"factoryId":"web-selector","version":2,"arguments":{"name":"TV Direct","tier":0,"networkHint":"direct","searchConfig":{"searchUrl":"https://direct.example/search?q={keyword}","subjectFormatId":"a","channelFormatId":"no-channel","selectorSubjectFormatA":{"selectLists":"a"},"selectorChannelFormatNoChannel":{"selectEpisodes":"a","matchEpisodeSortFromName":"第(?<ep>[0-9.]+)话"}}}}
        """
        let webKitJSON = """
        {"stableID":"doki-maintained-wk","provenance":{"reference":"https://example.com","revision":"1","licenseStatus":"synthetic"},"factoryId":"web-selector","version":2,"arguments":{"name":"WebKit Only","tier":0,"supportedPlatforms":["ios","macos"],"requiresWebKit":true,"networkHint":"proxy","searchConfig":{"searchUrl":"https://wk.example/search?q={keyword}","subjectFormatId":"a","channelFormatId":"no-channel","selectorSubjectFormatA":{"selectLists":"a"},"selectorChannelFormatNoChannel":{"selectEpisodes":"a","matchEpisodeSortFromName":"第(?<ep>[0-9.]+)话"}}}}
        """
        let tvRule = try JSONDecoder().decode(OnlineSourceRule.self, from: Data(tvJSON.utf8))
        let wkRule = try JSONDecoder().decode(OnlineSourceRule.self, from: Data(webKitJSON.utf8))

        #expect(tvRule.isSupported(on: "tvos"))
        #expect(tvRule.isSupported(on: "ios"))
        #expect(!tvRule.isProxyPreferred)
        #expect(!wkRule.isSupported(on: "tvos"))
        #expect(wkRule.isSupported(on: "ios"))
        #expect(wkRule.isSupported(on: "macos"))
        #expect(wkRule.isProxyPreferred)

        // Catalog accepts up to 50 rules.
        let rules45 = (0..<45).map { idx in
            tvJSON.replacingOccurrences(of: "doki-maintained-tv", with: "doki-maintained-tv-\(idx)")
                .replacingOccurrences(of: "TV Direct", with: "TV Direct \(idx)")
        }.joined(separator: ",")
        let largeCatalog = try SourceRuleCatalog.decode(Data(#"{"version":1,"rules":[\#(rules45)]}"#.utf8))
        #expect(largeCatalog.rules.count == 45)

        // Without WebKit resolver (tvOS), requiresWebKit rule fails explicitly.
        let episode = OnlineSourceEpisode(id: "ep1", number: 1, title: "第1话", channel: "默认", url: URL(string: "https://wk.example/play/1")!)
        await #expect(throws: DirectServiceError.self) {
            try await OnlineSourceClient().resolve(episode, rule: wkRule)
        }

        // With WebKit resolver stub (iOS/macOS), resolves sniffed m3u8 and merges headers.
        struct StubWebKitResolver: WebKitMediaResolving {
            func resolve(pageURL: URL, timeoutSeconds: TimeInterval) async -> WebKitSniffedMedia? {
                WebKitSniffedMedia(
                    url: URL(string: "https://cdn.example/sniffed/index.m3u8")!,
                    mediaType: "m3u8",
                    headers: ["Referer": pageURL.absoluteString, "User-Agent": "WebKitStub/1.0"],
                    userAgent: "WebKitStub/1.0"
                )
            }
        }
        let sniffHTTP = DirectHTTP { request, _ in
            #expect(request.value(forHTTPHeaderField: "Referer") == "https://wk.example/play/1")
            return .init(data: Data("#EXTM3U\n#EXTINF:6,\nseg0.ts\n#EXT-X-ENDLIST".utf8), status: 200, url: request.url!)
        }
        let resolved = try await OnlineSourceClient(http: sniffHTTP, webKitResolver: StubWebKitResolver()).resolve(episode, rule: wkRule)
        #expect(resolved.url.absoluteString == "https://cdn.example/sniffed/index.m3u8")
        #expect(resolved.mediaType == "m3u8")
        #expect(resolved.headers["Referer"] == "https://wk.example/play/1")

        // Direct rule outranks proxy rule when reliability and quality match.
        let directRule = try JSONDecoder().decode(OnlineSourceRule.self, from: Data(tvJSON.utf8))
        let proxyRule = try JSONDecoder().decode(OnlineSourceRule.self, from: Data(
            tvJSON.replacingOccurrences(of: "doki-maintained-tv", with: "doki-maintained-proxy")
                .replacingOccurrences(of: "direct.example", with: "proxy.example")
                .replacingOccurrences(of: "\"networkHint\":\"direct\"", with: "\"networkHint\":\"proxy\"")
                .utf8
        ))
        let rankHTTP = DirectHTTP { request, _ in
            let url = request.url!
            let body: String
            switch url.path {
            case "/search": body = "<a href='/show'>Test</a>"
            case "/show": body = "<a href='/play'>第1话</a>"
            case "/play": body = "<video src='https://\(url.host!)/a.m3u8'></video>"
            case "/a.m3u8": body = "#EXTM3U\n#EXTINF:6,\nsample.ts\n#EXT-X-ENDLIST"
            default: body = String(repeating: "x", count: 1024)
            }
            return .init(data: Data(body.utf8), status: 200, url: url)
        }
        let found = try await OnlinePlaybackCoordinator(client: .init(http: rankHTTP)).find(
            titles: ["Test"], number: 1, rules: [proxyRule, directRule]
        )
        #expect(found.candidate.rule.id == directRule.id)
    }

    @Test func macCMSJsonApiParsesSubjectsChannelsAndPrioritizesDirectStreams() async throws {
        let json = """
        {"stableID":"doki-maintained-maccms-test","provenance":{"reference":"https://api.example/","revision":"2026-11-27","licenseStatus":"test"},"factoryId":"maccms-json-api","version":1,"arguments":{"name":"MacCMS","tier":0,"networkHint":"direct","searchConfig":{"searchUrl":"https://api.example/api.php/provide/vod/?ac=detail&wd={keyword}","subjectFormatId":"a","channelFormatId":"index-grouped"}}}
        """
        let rule = try JSONDecoder().decode(OnlineSourceRule.self, from: Data(json.utf8))
        #expect(rule.supported)
        #expect(rule.isSupported(on: "tvos"))
        #expect(rule.isSupported(on: "ios"))
        #expect(rule.isSupported(on: "macos"))
        let apiPayload = """
        {"code":1,"list":[{"vod_id":42,"vod_name":"Test Anime","vod_play_from":"feifan$$$ffm3u8$$$1080zyk","vod_play_url":"第01集$https://api.example/share/abc#第02集$https://api.example/share/def$$$第01集$https://cdn.example/ff/1.m3u8#第02集$https://cdn.example/ff/2.m3u8$$$第01集$https://cdn.example/1080/1.m3u8"}]}
        """
        let http = DirectHTTP { request, _ in
            guard let url = request.url else { return .init(data: Data(), status: 400, url: URL(string: "https://api.example")!) }
            if url.path.contains("/api.php/") {
                return .init(data: Data(apiPayload.utf8), status: 200, url: url)
            }
            if url.path.hasSuffix(".m3u8") {
                return .init(data: Data("#EXTM3U\n#EXTINF:6,\nseg.ts\n#EXT-X-ENDLIST".utf8), status: 200, url: url)
            }
            return .init(data: Data(repeating: 0x47, count: 1024), status: 200, url: url)
        }
        let client = OnlineSourceClient(http: http)
        let subjects = try await client.search("Test", rule: rule)
        #expect(subjects.count == 1)
        let episodes = try await client.episodes(subjects[0], rule: rule)
        #expect(episodes.count == 2)
        #expect(episodes.allSatisfy { $0.channel == "ffm3u8" })
        let asset = try await client.resolve(episodes[0], rule: rule)
        #expect(asset.url.absoluteString == "https://cdn.example/ff/1.m3u8")
    }

    @Test(arguments: [403, 404])
    func macCMSRefreshesRejectedMediaWithoutPickingTheOtherEpisode(status: Int) async throws {
        let rule = try JSONDecoder().decode(OnlineSourceRule.self, from: Data("""
        {"factoryId":"maccms-json-api","version":1,"arguments":{"name":"MacCMS","searchConfig":{"searchUrl":"https://api.example/api.php/provide/vod/?ac=detail&wd={keyword}","subjectFormatId":"a","channelFormatId":"index-grouped"}}}
        """.utf8))
        let http = DirectHTTP { request, _ in
            let url = request.url!
            if url.host == "api.example" {
                let initial = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.contains { $0.name == "wd" } == true
                let path = initial ? "old" : "fresh"
                let body = """
                {"list":[{"vod_id":42,"vod_name":"Test Movie","vod_play_from":"ffm3u8","vod_play_url":"正片$https://cdn.example/\(path).m3u8#预告$https://cdn.example/trailer.m3u8"}]}
                """
                return .init(data: Data(body.utf8), status: 200, url: url)
            }
            switch url.path {
            case "/old.m3u8":
                return .init(data: Data(), status: status, url: url)
            case "/fresh.m3u8":
                return .init(data: Data("#EXTM3U\n#EXTINF:6,\nmovie.ts\n#EXT-X-ENDLIST".utf8), status: 200, url: url)
            case "/movie.ts":
                return .init(data: Data(repeating: 0x47, count: 1024), status: 200, url: url)
            default:
                Issue.record("Tried an unrelated media URL")
                return .init(data: Data(), status: 404, url: url)
            }
        }
        let client = OnlineSourceClient(http: http)
        let subject = try #require(try await client.search("Test Movie", rule: rule).first)
        let episode = try #require(try await client.episodes(subject, rule: rule).first)
        let resolved = try await client.resolvePlayable(episode, rule: rule, subject: subject)
        #expect(resolved.mediaID == episode.id)
        #expect(resolved.url.path == "/fresh.m3u8")
    }

    @Test func kazumiWebViewRuleReportsMayUseWebKitAndRunsInDedicatedLaneWithoutBlockingFastHTTP() async throws {
        let kzDefaultJSON = """
        {"name":"KazumiDefault","baseURL":"https://kz1.example/","searchURL":"https://kz1.example/search?q=@keyword","searchList":"//a","searchName":"//a","searchResult":"//a/@href","chapterRoads":"//ul","chapterResult":"//a"}
        """
        let kzWebViewJSON = """
        {"name":"KazumiWeb","baseURL":"https://kz2.example/","searchURL":"https://kz2.example/search?q=@keyword","searchList":"//a","searchName":"//a","searchResult":"//a/@href","chapterRoads":"//ul","chapterResult":"//a","useWebview":true}
        """
        let kzDirectJSON = """
        {"name":"KazumiDirect","baseURL":"https://kz3.example/","searchURL":"https://kz3.example/search?q=@keyword","searchList":"//a","searchName":"//a","searchResult":"//a/@href","chapterRoads":"//ul","chapterResult":"//a","useWebview":false}
        """
        let kzDefault = try #require(SourceRuleCatalog.decodeKazumiRule(Data(kzDefaultJSON.utf8)))
        let kzWebView = try #require(SourceRuleCatalog.decodeKazumiRule(Data(kzWebViewJSON.utf8)))
        let kzDirect = try #require(SourceRuleCatalog.decodeKazumiRule(Data(kzDirectJSON.utf8)))
        #expect(kzDefault.mayUseWebKit)
        #expect(kzWebView.mayUseWebKit)
        #expect(!kzDirect.mayUseWebKit)

        let fastRule1 = try strictEpisodeRule(host: "fast1.example")
        let fastRule2 = try strictEpisodeRule(host: "fast2.example")
        #expect(!fastRule1.mayUseWebKit)

        actor Tracker {
            var activeWebKit = 0
            var maxWebKitConcurrency = 0
            var completedOrder: [String] = []
            func enterWebKit() {
                activeWebKit += 1
                maxWebKitConcurrency = max(maxWebKitConcurrency, activeWebKit)
            }
            func leaveWebKit() { activeWebKit -= 1 }
            func recordDone(_ id: String) { completedOrder.append(id) }
        }
        let tracker = Tracker()

        let http = DirectHTTP { request, _ in
            let host = request.url?.host ?? ""
            if host.hasPrefix("kz") {
                await tracker.enterWebKit()
                try await Task.sleep(for: .milliseconds(250))
                await tracker.leaveWebKit()
                return .init(data: Data("<html><body></body></html>".utf8), status: 200, url: request.url!)
            }
            return .init(data: Data("<html><body></body></html>".utf8), status: 200, url: request.url!)
        }

        // Put slow WebKit rules ahead of fast HTTP rules; fast HTTP must still finish first
        // and WebKit lane must remain strictly serialized (max concurrency 1).
        try await OnlinePlaybackCoordinator(client: .init(http: http)).scan(
            titles: ["Test"],
            number: 1,
            rules: [kzDefault, kzWebView, fastRule1, fastRule2],
            options: .init(concurrency: 2, budgetSeconds: 5),
            onUpdate: { check in
                if check.status != .checking {
                    await tracker.recordDone(check.ruleID)
                }
            }
        )

        let maxConcurrent = await tracker.maxWebKitConcurrency
        let order = await tracker.completedOrder
        #expect(maxConcurrent == 1)
        #expect(order.count == 4)
        #expect(Set(order.prefix(2)) == Set([fastRule1.id, fastRule2.id]))
    }

    @Test func scanMediaTimeoutPreservesDiscoveredMatchesAndEpisodes() async throws {
        let r = try strictEpisodeRule(host: "slowmedia.example")
        let http = DirectHTTP { request, _ in
            switch request.url!.path {
            case "/search":
                return .init(data: Data("<a href='/show'>Test</a>".utf8), status: 200, url: request.url!)
            case "/show":
                return .init(data: Data("<a href='/play'>第1话</a>".utf8), status: 200, url: request.url!)
            case "/play":
                try await Task.sleep(for: .seconds(5))
                throw CancellationError()
            default:
                return .init(data: Data(), status: 404, url: request.url!)
            }
        }
        actor Box {
            var last: EpisodeSourceCheck?
            func set(_ c: EpisodeSourceCheck) { last = c }
        }
        let box = Box()
        try await OnlinePlaybackCoordinator(client: .init(http: http)).scan(
            titles: ["Test"],
            number: 1,
            rules: [r],
            options: .init(concurrency: 1, budgetSeconds: 0.4),
            onUpdate: { await box.set($0) }
        )
        let final = try #require(await box.last)
        #expect(final.status == .timedOut)
        #expect(!final.matches.isEmpty)
        #expect(!final.episodes.isEmpty)
    }

}
