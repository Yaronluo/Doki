import Foundation
import Testing
@testable import DokiCore

struct DirectServiceTests {
    private func rule() throws -> OnlineSourceRule {
        try JSONDecoder().decode(OnlineSourceRule.self, from: Data(#"{"factoryId":"web-selector","version":2,"arguments":{"name":"Synthetic test source","searchConfig":{"searchUrl":"https://dilidili.online/search?q={keyword}","subjectFormatId":"a","channelFormatId":"index-grouped","selectorSubjectFormatA":{"selectLists":".result a"},"selectorChannelFormatFlattened":{"selectChannelNames":".channel","selectEpisodeLists":".episodes","selectEpisodesFromList":"a","matchEpisodeSortFromName":"第(?<ep>[0-9.]+)话"}}}}"#.utf8))
    }
    @Test func sourceIdentityAndEpisodeMappingDoNotDependOnListPosition() throws {
        let rule = try rule(), url = URL(string: "https://dilidili.online/search?q=test")!
        let subjects = try OnlineSourceClient.parseSubjects("<div class=result><a href=/show/1>Test</a><a href=https://evil.example/1>Wrong origin</a><a href=/show/1>Duplicate</a></div>", url: url, rule: rule)
        #expect(subjects.count == 1)
        #expect(subjects[0].name == "Test")
        let html = "<h3 class=channel>Line A</h3><ul class=episodes><li><a href=/play/13>第13话</a></li><li><a href=/play/12>第12话</a></li><li><a href=/play/sp>特别篇</a></li></ul>"
        let episodes = try OnlineSourceClient.parseEpisodes(html, url: url, rule: rule)
        #expect(episodes.map(\.number) == [13, 12, nil])
        #expect(episodes[0].channel == "Line A")
        #expect(episodes[0].id != episodes[1].id)
    }
    @Test func siteAliasesAreParsedAndCanIdentifyAPage() throws {
        let rule = try JSONDecoder().decode(OnlineSourceRule.self, from: Data(#"""
        {"factoryId":"web-selector","version":2,"arguments":{"name":"Alias test","searchConfig":{
          "searchUrl":"https://source.example/api?q={keyword}","rawBaseUrl":"https://source.example",
          "subjectFormatId":"json-path-indexed",
          "selectorSubjectFormatJsonPathIndexed":{
            "selectLinks":"$.info.rows[*].id","selectNames":"$.info.rows[*].name",
            "selectAliases":"$.info.rows[*].sub","linkTemplate":"/show/{value}"},
          "channelFormatId":"no-channel"}}}
        """#.utf8))
        let json = #"{"info":{"rows":[{"id":7,"name":"站内叫法","sub":"我们条目的名字"}]}}"#
        let subjects = try OnlineSourceClient.parseSubjects(json, url: URL(string: "https://source.example/api?q=x")!, rule: rule)
        #expect(subjects.count == 1)
        #expect(subjects[0].aliases == ["我们条目的名字"])
        let matcher = SourceTitleMatcher(context: .init(searchNames: ["我们条目的名字"], sort: 1))
        #expect(matcher.identify(subjects[0].name, aliases: subjects[0].aliases ?? []).confidence == .definite)
        #expect(matcher.identify("别的番", aliases: ["无关名字"]).confidence == .conflict)
    }

    @Test func oldBindingsWithoutSiteAliasesStillDecode() throws {
        let json = #"{"id":"x","name":"n","url":"https://source.example/a","sourceID":"r"}"#
        let subject = try JSONDecoder().decode(OnlineSourceSubject.self, from: Data(json.utf8))
        #expect(subject.aliases == nil)
    }

    @Test func unsupportedRulesAndBrowserOnlyAssetsCannotPretendToBePlayable() throws {
        let html = #"<script>var player_aaaa={"url":"https://cdn.example/video.m3u8","encrypt":0};</script>"#
        #expect(try OnlineSourceClient.extractMedia(html).host == "cdn.example")
        for raw in [#"<script>var player_aaaa={"url":"https://cdn.example/jx?url=x","encrypt":0};</script>"#, #"<video src="http://127.0.0.1/a.mp4"></video>"#, #"<video src="https://127.0.0.1/a.mp4"></video>"#, #"<script>var player_aaaa={"url":"x","encrypt":3};</script>"#] {
            #expect(throws: (any Error).self) { try OnlineSourceClient.extractMedia(raw) }
        }
        // Some MacCMS players double-encode the URL: base64 -> percent-encoding.
        let encoded = Data("https%3A%2F%2Fcdn.example%2Fa.mp4".utf8).base64EncodedString()
        let nested = #"<script>var player_aaaa={"url":"\#(encoded)","encrypt":2};</script>"#
        #expect(try OnlineSourceClient.extractMedia(nested).absoluteString == "https://cdn.example/a.mp4")
    }
    @Test func signedCommentIDsKeepInt64PrecisionAndInvalidTimelineRowsAreDropped() throws {
        let raw = Data(#"[{"cid":923450000000000105,"p":"1.5,1,16777215,user","m":"Hello"},{"cid":923450000000000105,"p":"2,1,0,user","m":"Duplicate"},{"cid":2,"p":"NaN,1,0,user","m":"Invalid time"},{"cid":3,"p":"1,9,0,user","m":"Unsupported mode"}]"#.utf8)
        let rows = DirectDanmakuClient.normalize(try JSONDecoder().decode([DanmakuRawComment].self, from: raw))
        #expect(rows.count == 1)
        #expect(rows[0].id == "923450000000000105")
        #expect(rows[0].seconds == 1.5)
        #expect(DirectDanmakuClient.signature(appID: "test", timestamp: 123, path: "/api/v2/comment/1", secret: "synthetic") == "VbYtgRj47qLxjyMxmds/yT+01Ns7IBOP2a9Ss7bcNm8=")
    }
    @Test func continuationEpisodeMappingUsesEpisodeOrderWhenBangumiSortContinues() throws {
        let rows: [[String: Any]] = (13...25).map { sort in
            ["id": 1000 + sort, "sort": sort, "ep": sort - 12, "name": "Episode \(sort - 12)"]
        }
        let entries = try JSONDecoder().decode([CatalogEpisode].self, from: JSONSerialization.data(withJSONObject: rows))
        let assignments = DirectTMDBClient.episodeAssignments("S1E13", episodes: entries)
        #expect(assignments.count == 13)
        #expect(assignments[1013]?.season == 1)
        #expect(assignments[1013]?.episode == 13)
        #expect(assignments[1014]?.episode == 14)
        #expect(assignments[1025]?.episode == 25)
        // Explicit ranges still match their written episode numbers.
        #expect(DirectTMDBClient.episodeAssignments("1-12:S2E1", episodes: entries).isEmpty)
        #expect(DirectTMDBClient.episodeAssignments("13-25:S1E13", episodes: entries)[1013]?.episode == 13)
        #expect(DirectTMDBClient.episodeAssignments("13-25:S1E13", episodes: entries)[1025]?.episode == 25)
    }
    @Test func explicitEpisodeMappingRejectsFractionalAndUnmappedEpisodes() {
        #expect(DirectTMDBClient.mappedEpisode("1-12:S1E13", sort: 1)?.episode == 13)
        #expect(DirectTMDBClient.mappedEpisode("1-12:S1E13", sort: 12)?.episode == 24)
        #expect(DirectTMDBClient.mappedEpisode("1-12:S1E13", sort: 13) == nil)
        #expect(DirectTMDBClient.mappedEpisode("1-12:S1E13", sort: 1.5) == nil)
        #expect(DirectTMDBClient.mappedEpisode("unrecognized", sort: 1) == nil)
    }
    @Test func authorizedAccountWritesUseFixedOriginAndAbsoluteDesiredState() async throws {
        let transport = DirectHTTP { request, _ in
            #expect(request.url?.host == "api.bgm.tv")
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer synthetic-token")
            #expect(request.httpMethod == "PUT")
            #expect(request.url?.path == "/v0/users/-/collections/-/episodes/42")
            let payload = try JSONDecoder().decode([String: Int].self, from: request.httpBody!)
            #expect(payload == ["type": 0])
            return .init(data: Data(), status: 204, url: request.url!)
        }
        try await DirectBangumiClient(http: transport).sendIntent(.init(id: "event", scope: "direct:1", entity: "episode:42", value: 0, expectedRevision: "0"), token: "synthetic-token")
    }
    @Test func redirectsNeverAutomaticallyForwardServiceCredentials() async throws {
        let probe = RedirectProbe()
        let http = DirectHTTP { request, _ in
            _ = await probe.next()
            #expect(request.url?.host == "api.dandanplay.net")
            if request.url?.host == "attacker.example" {
                let body = #"{"count":1,"comments":[{"cid":1,"p":"1.5,1,16777215,user","m":"leaked"}]}"#
                return .init(data: Data(body.utf8), status: 200, url: request.url!)
            }
            return .init(data: Data(), status: 302, headers: ["location": "https://attacker.example/comment"], url: request.url!)
        }
        await #expect(throws: (any Error).self) { try await DirectDanmakuClient(appID: "test", secret: "synthetic", http: http).comments(episodeID: "1") }
        let total = await probe.total()
        #expect(total == 1)
    }

    @Test func trustedDanmakuCommentRedirectIsFollowedWithoutForwardingCredentials() async throws {
        let probe = RedirectProbe()
        let http = DirectHTTP { request, _ in
            if await probe.next() == 1 {
                #expect(request.url?.host == "api.dandanplay.net")
                #expect(request.value(forHTTPHeaderField: "X-AppId") == "test")
                #expect(request.value(forHTTPHeaderField: "X-Timestamp") != nil)
                #expect(request.value(forHTTPHeaderField: "X-Signature") != nil)
                return .init(
                    data: Data(),
                    status: 302,
                    headers: ["location": "https://cas2.dandanplay.net/api/comment/1?sign=synthetic"],
                    url: request.url!
                )
            }
            #expect(request.url?.host == "cas2.dandanplay.net")
            #expect(request.value(forHTTPHeaderField: "X-AppId") == nil)
            #expect(request.value(forHTTPHeaderField: "X-Timestamp") == nil)
            #expect(request.value(forHTTPHeaderField: "X-Signature") == nil)
            let body = #"{"count":1,"comments":[{"cid":1,"p":"1.5,1,16777215,user","m":"hello"}]}"#
            return .init(data: Data(body.utf8), status: 200, url: request.url!)
        }
        let comments = try await DirectDanmakuClient(appID: "test", secret: "synthetic", http: http)
            .comments(episodeID: "1")
        #expect(comments.count == 1)
        #expect(comments.first?.seconds == 1.5)
        let total = await probe.total()
        #expect(total == 2)
    }

    /// 2026-11-09 availability pass: source requests follow redirects (many
    /// stations bounce to a CDN or from `/search` to `/search.html`), while
    /// credentials never cross an origin.
    @Test func sourceRequestsFollowRedirectsAndDropCredentialsAcrossOrigins() async throws {
        let probe = RedirectProbe()
        let http = DirectHTTP { request, _ in
            if await probe.next() == 1 {
                #expect(request.url?.absoluteString == "https://sources.example/play/1.m3u8")
                return .init(data: Data(), status: 302,
                             headers: ["location": "https://cdn.example/1.m3u8"],
                             url: request.url!)
            }
            #expect(request.url?.absoluteString == "https://cdn.example/1.m3u8")
            #expect(request.value(forHTTPHeaderField: "Cookie") == nil)
            #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
            #expect(request.value(forHTTPHeaderField: "Referer") == "https://sources.example/")
            return .init(data: Data("ok".utf8), status: 200, url: request.url!)
        }
        var request = URLRequest(url: URL(string: "https://sources.example/play/1.m3u8")!)
        request.setValue("https://sources.example/", forHTTPHeaderField: "Referer")
        let response = try await http.send(request, sourceRequest: true, sourceCookie: "sid=1")
        #expect(response.data == Data("ok".utf8))
        let total = await probe.total()
        #expect(total == 2)
    }

    @Test func sameOriginRedirectKeepsStationSessionCookie() async throws {
        let probe = RedirectProbe()
        let http = DirectHTTP { request, _ in
            if await probe.next() == 1 {
                return .init(data: Data(), status: 302,
                             headers: ["location": "https://sources.example/search.html?wd=x"],
                             url: request.url!)
            }
            #expect(request.value(forHTTPHeaderField: "Cookie") == "sid=1")
            return .init(data: Data("ok".utf8), status: 200, url: request.url!)
        }
        _ = try await http.send(URLRequest(url: URL(string: "https://sources.example/search?wd=x")!),
                                sourceRequest: true, sourceCookie: "sid=1")
        #expect(await probe.total() == 2)
    }

    @Test func serviceRequestsStillRefuseRedirectsAndReportHTTPKind() async throws {
        let probe = RedirectProbe()
        let http = DirectHTTP { request, _ in
            _ = await probe.next()
            return .init(data: Data(), status: 302,
                         headers: ["location": "https://other.example/x"],
                         url: request.url!)
        }
        do {
            _ = try await http.get(URL(string: "https://api.example/x")!)
            Issue.record("service calls must not follow redirects")
        } catch let error as DirectServiceError {
            #expect(error.kind == .http)
            #expect(error.status == 302)
        }
        #expect(await probe.total() == 1)
    }

    @Test func redirectLoopsAndHopLimitsSurfaceStructuredErrors() async throws {
        let loop = DirectHTTP { request, _ in
            let next = request.url?.path == "/a" ? "/b" : "/a"
            return .init(data: Data(), status: 302,
                         headers: ["location": "https://sources.example\(next)"],
                         url: request.url!)
        }
        do {
            _ = try await loop.send(URLRequest(url: URL(string: "https://sources.example/a")!), sourceRequest: true)
            Issue.record("a redirect loop must throw")
        } catch let error as DirectServiceError {
            #expect(error.kind == .redirect)
        }

        let endless = DirectHTTP { request, _ in
            .init(data: Data(), status: 302,
                  headers: ["location": "https://sources.example/\(UUID().uuidString)"],
                  url: request.url!)
        }
        do {
            _ = try await endless.send(URLRequest(url: URL(string: "https://sources.example/start")!), sourceRequest: true)
            Issue.record("exceeding the hop limit must throw")
        } catch let error as DirectServiceError {
            #expect(error.kind == .redirect)
        }
    }

    /// Self-hosted/LAN stations need a literal address and a custom port; API
    /// calls keep the stricter public HTTPS form.
    @Test func literalAddressesAndPortsAreSourceOnly() async throws {
        let http = DirectHTTP { request, _ in .init(data: Data("ok".utf8), status: 200, url: request.url!) }
        let lan = URL(string: "http://192.168.1.10:8096/video")!
        let response = try await http.send(URLRequest(url: lan), sourceRequest: true)
        #expect(response.status == 200)
        do {
            _ = try await http.get(lan)
            Issue.record("service calls must refuse literal LAN addresses")
        } catch let error as DirectServiceError {
            #expect(error.kind == .unsupported)
        }
        do {
            _ = try await http.get(URL(string: "http://example.com/x")!)
            Issue.record("service calls must stay HTTPS-only")
        } catch let error as DirectServiceError {
            #expect(error.kind == .unsupported)
        }
    }
    @Test func episodeTitleMatchOnWrongAnimeDoesNotStopAliasSearch() async throws {
        let http = DirectHTTP { request, _ in
            let name = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?
                .queryItems?.first(where: { $0.name == "anime" })?.value
            let body: String
            switch name {
            case "Primary":
                body = #"{"animes":[{"animeTitle":"Wrong show","episodes":[{"episodeId":1,"episodeTitle":"第1话 废部","episodeNumber":"1"}]}]}"#
            case "Alias":
                body = #"{"animes":[{"animeTitle":"Right show","episodes":[{"episodeId":2,"episodeTitle":"第1话 废部","episodeNumber":"1"}]}]}"#
            default:
                body = #"{"animes":[]}"#
            }
            return .init(data: Data(body.utf8), status: 200, url: request.url!)
        }
        let lookup = DirectDanmakuLookup(
            subjectID: 0,
            title: "Primary",
            aliases: ["Alias"],
            episodeNumbers: [1],
            episodeTitles: ["第1话 废部"]
        )
        let candidates = try await DirectDanmakuClient(appID: "test", secret: "synthetic", http: http)
            .candidates(for: lookup)
        #expect(candidates.contains { $0.animeTitle == "Right show" })
    }

    @Test func forbiddenResponseSurfacesDandanplayDiagnostic() async {
        let http = DirectHTTP { request, _ in
            .init(data: Data(), status: 403,
                  headers: ["x-error-message": "Invalid Signature"],
                  url: request.url!)
        }
        do {
            _ = try await DirectDanmakuClient(appID: "test", secret: "synthetic", http: http)
                .comments(episodeID: "1")
            Issue.record("Expected a 403 error")
        } catch {
            #expect(error.localizedDescription.contains("Invalid Signature"))
        }
    }

    @Test func directQueueAcknowledgementDoesNotDropNewerManualIntent() {
        var queue = AccountIntentQueue()
        queue.enqueue(scope: "direct:1", entity: "episode:42", value: 1)
        let first = queue.items[0]
        queue.enqueue(scope: "direct:1", entity: "episode:42", value: 0)
        queue.enqueue(scope: "direct:2", entity: "episode:42", value: 1)
        queue.acknowledge(first, revision: "1")
        #expect(queue.items.count == 2)
        #expect(queue.items.first?.value == 0)
        #expect(queue.items.last?.scope == "direct:2")
    }
    @Test func nativeLoginKeepsCookiesOnFirstPartyAndConsumesCaptchaOnce() async throws {
        let transport = DirectHTTP { request, _ in
            let url = request.url!
            switch url.path {
            case "/login": return .init(data: Data("<input name=formhash value=synthetic>".utf8), status: 200, headers: ["set-cookie": "chii_session=test; Domain=.bgm.tv; Path=/; Secure"], url: url)
            case "/signup/captcha":
                #expect(request.value(forHTTPHeaderField: "Cookie")?.contains("chii_session=test") == true)
                return .init(data: Data([1,2,3]), status: 200, headers: ["content-type": "image/png"], url: url)
            case "/FollowTheRabbit":
                let form = String(decoding: request.httpBody!, as: UTF8.self)
                #expect(form.contains("password=a%2Bb"))
                #expect(request.value(forHTTPHeaderField: "Origin") == "https://bgm.tv")
                #expect(request.value(forHTTPHeaderField: "Referer") == "https://bgm.tv/login")
                return .init(data: Data(), status: 302, headers: ["set-cookie": "chii_auth=synthetic; Domain=.bgm.tv; Path=/; Secure"], url: url)
            case "/demo/access-token/create":
                #expect(url.host == "next.bgm.tv")
                #expect(request.httpMethod == "GET")
                #expect(request.value(forHTTPHeaderField: "Cookie")?.contains("chii_auth=synthetic") == true)
                return .init(
                    data: Data(#"<form><input type="hidden" name="csrf_token" value="42:abc.sig"></form>"#.utf8),
                    status: 200,
                    headers: [
                        "content-type": "text/html; charset=utf-8",
                        "set-cookie": "csrf-secret=42%3Aabc.sig; Path=/; HttpOnly; Secure; SameSite=Lax",
                    ],
                    url: url
                )
            case "/demo/access-tokens":
                #expect(url.host == "next.bgm.tv")
                let cookieHeader = request.value(forHTTPHeaderField: "Cookie") ?? ""
                #expect(cookieHeader.contains("chii_auth=synthetic"))
                #expect(cookieHeader.contains("csrf-secret=42%3Aabc.sig"))
                #expect(request.value(forHTTPHeaderField: "Origin") == "https://next.bgm.tv")
                #expect(request.value(forHTTPHeaderField: "Referer") == "https://next.bgm.tv/demo/access-token/create")
                #expect(request.value(forHTTPHeaderField: "Sec-Fetch-Site") == "same-origin")
                #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
                let body = try JSONSerialization.jsonObject(with: request.httpBody!) as? [String: Any]
                #expect(body?["csrf_token"] as? String == "42:abc.sig")
                #expect(body?["days"] as? Int == 365)
                return .init(data: Data(#""synthetic_token_123456789""#.utf8), status: 200, url: url)
            default: throw DirectServiceError("Unexpected synthetic endpoint")
            }
        }
        let login = DirectBangumiLogin(http: transport)
        _ = try await login.captcha()
        let token = try await login.login(email: "synthetic@example.com", password: "a+b", captcha: "test")
        #expect(token == "synthetic_token_123456789")
        await #expect(throws: (any Error).self) { try await login.login(email: "a", password: "b", captcha: "c") }
    }

    @Test func nativeLoginReportsClearErrorsForTokenPageAndRejection() async throws {
        // 1. Missing csrf_token on /demo/access-token/create
        let missingCsrf = DirectBangumiLogin(http: DirectHTTP { request, _ in
            let url = request.url!
            switch url.path {
            case "/login": return .init(data: Data("<input name=formhash value=h1>".utf8), status: 200, url: url)
            case "/signup/captcha": return .init(data: Data([1]), status: 200, headers: ["content-type": "image/png"], url: url)
            case "/FollowTheRabbit": return .init(data: Data(), status: 302, headers: ["set-cookie": "chii_auth=ok; Domain=.bgm.tv; Path=/"], url: url)
            case "/demo/access-token/create": return .init(data: Data("<form></form>".utf8), status: 200, headers: ["content-type": "text/html"], url: url)
            default: throw DirectServiceError("Unexpected \(url.path)")
            }
        })
        _ = try await missingCsrf.captcha()
        do {
            _ = try await missingCsrf.login(email: "a@example.com", password: "p", captcha: "c")
            Issue.record("Expected missing csrf_token error")
        } catch {
            #expect(error.localizedDescription.contains("令牌页面已变化"))
        }

        // 2. 302 redirect from /demo/access-token/create (session rejected)
        let sessionRejected = DirectBangumiLogin(http: DirectHTTP { request, _ in
            let url = request.url!
            switch url.path {
            case "/login": return .init(data: Data("<input name=formhash value=h2>".utf8), status: 200, url: url)
            case "/signup/captcha": return .init(data: Data([1]), status: 200, headers: ["content-type": "image/png"], url: url)
            case "/FollowTheRabbit": return .init(data: Data(), status: 302, headers: ["set-cookie": "chii_auth=ok; Domain=.bgm.tv; Path=/"], url: url)
            case "/demo/access-token/create": return .init(data: Data(), status: 302, headers: ["location": "/demo/login"], url: url)
            default: throw DirectServiceError("Unexpected \(url.path)")
            }
        })
        _ = try await sessionRejected.captcha()
        do {
            _ = try await sessionRejected.login(email: "a@example.com", password: "p", captcha: "c")
            Issue.record("Expected session rejection error")
        } catch {
            #expect(error.localizedDescription.contains("令牌页未接受会话"))
        }

        // 3. HTTP 400 from POST /demo/access-tokens does not claim service unavailable
        let rejectedPost = DirectBangumiLogin(http: DirectHTTP { request, _ in
            let url = request.url!
            switch url.path {
            case "/login": return .init(data: Data("<input name=formhash value=h3>".utf8), status: 200, url: url)
            case "/signup/captcha": return .init(data: Data([1]), status: 200, headers: ["content-type": "image/png"], url: url)
            case "/FollowTheRabbit": return .init(data: Data(), status: 302, headers: ["set-cookie": "chii_auth=ok; Domain=.bgm.tv; Path=/"], url: url)
            case "/demo/access-token/create":
                return .init(
                    data: Data(#"<input type="hidden" name="csrf_token" value="tok">"#.utf8),
                    status: 200,
                    headers: ["content-type": "text/html", "set-cookie": "csrf-secret=tok; Path=/"],
                    url: url
                )
            case "/demo/access-tokens":
                return .init(data: Data(#"{"statusCode":400,"message":"Invalid CSRF token"}"#.utf8), status: 400, url: url)
            default: throw DirectServiceError("Unexpected \(url.path)")
            }
        })
        _ = try await rejectedPost.captcha()
        do {
            _ = try await rejectedPost.login(email: "a@example.com", password: "p", captcha: "c")
            Issue.record("Expected 400 rejection error")
        } catch {
            #expect(error.localizedDescription.contains("HTTP 400"))
            #expect(!error.localizedDescription.contains("服务暂时不可用"))
        }
    }

    @Test func jsonSearchPreservesRowIdentityWhenFieldsAreMissing() throws {
        let rule = try JSONDecoder().decode(OnlineSourceRule.self, from: Data(#"{"factoryId":"web-selector","version":2,"arguments":{"name":"Synthetic JSON","searchConfig":{"searchUrl":"http://sources.example/search?q={keyword}","rawBaseUrl":"http://sources.example/video/","subjectFormatId":"json-path-indexed","channelFormatId":"no-channel","selectorSubjectFormatJsonPathIndexed":{"selectLinks":"$.data.videos[*].slug","selectNames":"$.data.videos[*].name"}}}}"#.utf8))
        #expect(rule.supported)
        let json = #"{"data":{"videos":[{"name":"A","slug":"a"},{"name":"Missing link"},{"name":"C","slug":"c"}]}}"#
        let matches = try OnlineSourceClient.parseSubjects(json, url: URL(string: "http://sources.example/search")!, rule: rule)
        #expect(matches.map(\.name) == ["A", "C"])
        #expect(matches.map { $0.url.path } == ["/video/a", "/video/c"])
        #expect(throws: (any Error).self) { try BoundedJSONPath.strings(["data": []], path: "$.data[?(@.enabled)]") }
    }
    @Test func allSourceTransportSupportsHTTPAndPortsWithoutLeakingAccountCredentials() async throws {
        let http = DirectHTTP { request, _ in .init(data: Data(), status: 200, url: request.url!) }
        let url = URL(string: "http://sources.example:8080/search")!
        _ = try await http.send(URLRequest(url: url), sourceRequest: true)
        await #expect(throws: (any Error).self) { try await http.send(URLRequest(url: url)) }
        var secret = URLRequest(url: url); secret.setValue("Bearer synthetic", forHTTPHeaderField: "Authorization")
        await #expect(throws: (any Error).self) { try await http.send(secret, sourceRequest: true) }
    }
    @Test func regularEpisodeNumberDoesNotMatchMiniAnimeOrOpening() async throws {
        let http = DirectHTTP { request, _ in
            let body = #"{"success":true,"bangumi":{"animeTitle":"Synthetic","episodes":[{"episodeId":176170001,"episodeTitle":"第1话 Regular","episodeNumber":"1"},{"episodeId":176179001,"episodeTitle":"S1 迷你动画 第1话","episodeNumber":"S1"},{"episodeId":176179101,"episodeTitle":"C1 Opening 1","episodeNumber":"C1"}]}}"#
            return .init(data: Data(body.utf8), status: 200, url: request.url!)
        }
        let candidates = try await DirectDanmakuClient(appID: "synthetic", secret: "synthetic", http: http).candidates(subjectID: 42, title: "Synthetic", episode: 1)
        #expect(candidates.count == 1)
        #expect(candidates.first?.id == "176170001")
        #expect(candidates.first?.source == .bangumiMapping)
    }

    @Test func splitSeasonKeepsSeasonLocalAndAbsoluteEpisodeNumbers() async throws {
        let http = DirectHTTP { request, _ in
            let body = #"{"success":true,"bangumi":{"animeTitle":"Synthetic Season 2","episodes":[{"episodeId":101,"episodeTitle":"第1话","episodeNumber":"1"},{"episodeId":102,"episodeTitle":"第2话","episodeNumber":"2"},{"episodeId":113,"episodeTitle":"第13话","episodeNumber":"13"}]}}"#
            return .init(data: Data(body.utf8), status: 200, url: request.url!)
        }
        let candidates = try await DirectDanmakuClient(appID: "synthetic", secret: "synthetic", http: http)
            .candidates(subjectID: 42, title: "Synthetic Season 2", episodeNumbers: [1, 13])
        #expect(Set(candidates.map(\.id)) == ["101", "113"])
        #expect(candidates.allSatisfy { $0.source == .bangumiMapping })
    }

    @Test func emptyBangumiMappingFallsBackToTitleSearch() async throws {
        let http = DirectHTTP { request, _ in
            let body: String
            if request.url!.path.contains("/bangumi/bgmtv/") {
                body = #"{"success":true,"bangumi":{"animeTitle":"Mapped page","episodes":[{"episodeId":1,"episodeTitle":"第2话","episodeNumber":"2"}]}}"#
            } else {
                body = #"{"success":true,"animes":[{"animeTitle":"Synthetic","episodes":[{"episodeId":2,"episodeTitle":"第1话","episodeNumber":"1"}]}]}"#
            }
            return .init(data: Data(body.utf8), status: 200, url: request.url!)
        }
        let candidates = try await DirectDanmakuClient(appID: "synthetic", secret: "synthetic", http: http)
            .candidates(subjectID: 42, title: "Synthetic", episodeNumbers: [1])
        #expect(candidates.count == 1)
        #expect(candidates.first?.id == "2")
        #expect(candidates.first?.source == .search)
    }

}

private actor RedirectProbe {
    private var requests = 0

    func next() -> Int {
        requests += 1
        return requests
    }

    func total() -> Int { requests }
}

private actor RequestProbe {
    struct Entry: Sendable {
        let method: String
        let path: String
        let body: Data
    }
    private(set) var entries: [Entry] = []
    func record(_ request: URLRequest) {
        entries.append(Entry(method: request.httpMethod ?? "GET",
                             path: request.url?.path ?? "",
                             body: request.httpBody ?? Data()))
    }
    func all() -> [Entry] { entries }
}

extension DirectServiceTests {
    @Test func subjectCollectionPatchCarriesExistingRatingAndTags() async throws {
        let probe = RequestProbe()
        let http = DirectHTTP { request, _ in
            await probe.record(request)
            if request.httpMethod == "GET" {
                let body = #"{"type":3,"rate":8,"ep_status":5,"vol_status":0,"comment":"keep","private":false,"tags":["tag"]}"#
                return .init(data: Data(body.utf8), status: 200, url: request.url!)
            }
            return .init(data: Data(), status: 204, url: request.url!)
        }
        try await DirectBangumiClient(http: http).updateCollection(subjectID: 42, type: 2, username: "demo_user", token: "synthetic-token")
        let entries = await probe.all()
        #expect(entries.count == 2)
        #expect(entries[0].method == "GET")
        #expect(entries[0].path == "/v0/users/demo_user/collections/42")
        #expect(entries[1].method == "PATCH")
        #expect(entries[1].path == "/v0/users/-/collections/42")
        let payload = try #require(JSONSerialization.jsonObject(with: entries[1].body) as? [String: Any])
        #expect(payload["type"] as? Int == 2)
        #expect(payload["rate"] as? Int == 8)
        #expect(payload["ep_status"] == nil)
        #expect(payload["comment"] as? String == "keep")
        #expect(payload["private"] as? Bool == false)
        #expect(payload["tags"] as? [String] == ["tag"])
    }

    @Test func reviewOnlyIntentCannotCreateACollectionOrOverwriteItsState() async throws {
        let probe = RequestProbe()
        let http = DirectHTTP { request, _ in
            await probe.record(request)
            if request.url!.path == "/v0/me" {
                let body = #"{"id":1,"username":"demo_user","nickname":"Demo"}"#
                return .init(data: Data(body.utf8), status: 200, url: request.url!)
            }
            if request.url!.path.hasSuffix("/43") {
                return .init(data: Data(), status: 404, url: request.url!)
            }
            if request.httpMethod == "GET" {
                #expect(request.url!.path == "/v0/users/demo_user/collections/42")
                let body = #"{"type":3,"rate":8,"comment":"原短评","private":true,"tags":["原标签"]}"#
                return .init(data: Data(body.utf8), status: 200, url: request.url!)
            }
            return .init(data: Data(), status: 204, url: request.url!)
        }
        let client = DirectBangumiClient(http: http)
        var queue = AccountIntentQueue()
        queue.enqueue(scope: "direct:1", entity: "subject:42", value: 2,
                      collectionEdits: .init(rate: 9), changeCollectionStatus: false)
        queue.enqueue(scope: "direct:1", entity: "subject:43", value: 2,
                      collectionEdits: .init(comment: "新短评"), changeCollectionStatus: false)

        try await client.sendIntent(queue.items[0], username: "demo_user", token: "synthetic-token")
        do {
            try await client.sendIntent(queue.items[1], username: "demo_user", token: "synthetic-token")
            Issue.record("Review-only write unexpectedly created a collection")
        } catch let error as DirectServiceError {
            #expect(error.status == 404)
        }

        let entries = await probe.all()
        #expect(entries.map(\.method) == ["GET", "PATCH", "GET"])
        let patch = try #require(entries.first(where: { $0.method == "PATCH" }))
        let payload = try #require(JSONSerialization.jsonObject(with: patch.body) as? [String: Any])
        #expect(payload["type"] as? Int == 3)
        #expect(payload["rate"] as? Int == 9)
        #expect(payload["comment"] as? String == "原短评")
        #expect(payload["private"] as? Bool == true)
    }

    @Test func episodeWatchedWriteBatchesBySubject() async throws {
        let probe = RequestProbe()
        let http = DirectHTTP { request, _ in
            await probe.record(request)
            return .init(data: Data(), status: 204, url: request.url!)
        }
        try await DirectBangumiClient(http: http).setEpisodeWatched(
            subjectID: 42,
            episodeIDs: [101, 102, 101],
            watched: true,
            token: "synthetic-token"
        )
        let entries = await probe.all()
        #expect(entries.count == 1)
        #expect(entries[0].method == "PATCH")
        #expect(entries[0].path == "/v0/users/-/collections/42/episodes")
        let payload = try #require(JSONSerialization.jsonObject(with: entries[0].body) as? [String: Any])
        #expect(payload["type"] as? Int == 2)
        #expect(payload["episode_id"] as? [Int] == [101, 102])
    }

    @Test func directBangumiClientUsesCustomRootForCredentialsAndNeverThirdPartyMirrors() async throws {
        let customTransport = RoutedTransportProbe { request in
            let url = request.url!
            #expect(url.host == "api.bgm.example")
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer synthetic-token")
            if url.path == "/v0/me" {
                return BangumiHTTPResult(
                    data: Data(#"{"id":1,"username":"u","nickname":"n","avatar":null}"#.utf8),
                    statusCode: 200,
                    headers: ["content-type": "application/json"]
                )
            }
            return BangumiHTTPResult(data: Data(), statusCode: 204, headers: [:])
        }
        let customPolicy = BangumiRoutePolicy(
            configuration: .init(mode: .cloud, customRoot: "bgm.example"),
            transport: customTransport
        )
        let customClient = DirectBangumiClient(routePolicy: customPolicy)
        let profile = try await customClient.profile(token: "synthetic-token")
        #expect(profile.id == 1)
        try await customClient.setEpisodeWatched(subjectID: 42, episodeIDs: [101], watched: true, token: "synthetic-token")
        #expect(await customTransport.hosts() == ["api.bgm.example", "api.bgm.example"])

        let officialTransport = RoutedTransportProbe { request in
            #expect(request.url?.host == "api.bgm.tv")
            return BangumiHTTPResult(
                data: Data(#"{"id":2,"username":"m","nickname":"m","avatar":null}"#.utf8),
                statusCode: 200,
                headers: ["content-type": "application/json"]
            )
        }
        let officialPolicy = BangumiRoutePolicy(
            configuration: .init(mode: .official, customRoot: "bgm.example"),
            transport: officialTransport
        )
        let officialClient = DirectBangumiClient(routePolicy: officialPolicy)
        let officialProfile = try await officialClient.profile(token: "synthetic-token")
        #expect(officialProfile.id == 2)
        #expect(await officialTransport.hosts() == ["api.bgm.tv"])
    }

    @Test func directBangumiLoginRoutesThroughCustomRootAndPreservesCookies() async throws {
        let transport = RoutedTransportProbe { request in
            let url = request.url!
            switch url.path {
            case "/login":
                #expect(url.host == "bgm.example")
                return BangumiHTTPResult(
                    data: Data(#"<form><input name="formhash" value="synthetic-hash"></form>"#.utf8),
                    statusCode: 200,
                    headers: ["set-cookie": "chii_session=test; Domain=.bgm.tv; Path=/; HttpOnly"]
                )
            case "/signup/captcha":
                #expect(url.host == "bgm.example")
                #expect(request.value(forHTTPHeaderField: "Cookie")?.contains("chii_session=test") == true)
                return BangumiHTTPResult(
                    data: Data([1, 2, 3]),
                    statusCode: 200,
                    headers: ["content-type": "image/png"]
                )
            case "/FollowTheRabbit":
                #expect(url.host == "bgm.example")
                return BangumiHTTPResult(
                    data: Data(),
                    statusCode: 302,
                    headers: ["set-cookie": "chii_auth=synthetic; Domain=.bgm.tv; Path=/; Secure"]
                )
            case "/demo/access-token/create":
                #expect(url.host == "next.bgm.example")
                #expect(request.value(forHTTPHeaderField: "Cookie")?.contains("chii_auth=synthetic") == true)
                return BangumiHTTPResult(
                    data: Data(#"<form><input type="hidden" name="csrf_token" value="99:csrf.sig"></form>"#.utf8),
                    statusCode: 200,
                    headers: [
                        "content-type": "text/html; charset=utf-8",
                        "set-cookie": "csrf-secret=99%3Acsrf.sig; Path=/; HttpOnly; Secure",
                    ]
                )
            case "/demo/access-tokens":
                #expect(url.host == "next.bgm.example")
                let cookieHeader = request.value(forHTTPHeaderField: "Cookie") ?? ""
                #expect(cookieHeader.contains("chii_auth=synthetic"))
                #expect(cookieHeader.contains("csrf-secret=99%3Acsrf.sig"))
                let body = try JSONSerialization.jsonObject(with: request.httpBody!) as? [String: Any]
                #expect(body?["csrf_token"] as? String == "99:csrf.sig")
                return BangumiHTTPResult(
                    data: Data(#""synthetic_custom_token_123""#.utf8),
                    statusCode: 200,
                    headers: ["content-type": "application/json"]
                )
            default:
                throw DirectServiceError("Unexpected routed endpoint: \(url.absoluteString)")
            }
        }
        let policy = BangumiRoutePolicy(
            configuration: .init(mode: .cloud, customRoot: "bgm.example"),
            transport: transport
        )
        let login = DirectBangumiLogin(routePolicy: policy)
        _ = try await login.captcha()
        let token = try await login.login(email: "synthetic@example.com", password: "a+b", captcha: "test")
        #expect(token == "synthetic_custom_token_123")
        #expect(await transport.hosts() == ["bgm.example", "bgm.example", "bgm.example", "next.bgm.example", "next.bgm.example"])
    }

    @Test func serverSignedRelayModeOmitsUpstreamSecretsAndSetsRelayHeaders() async throws {
        final class HeaderRecorder: @unchecked Sendable {
            private let lock = NSLock()
            var requests: [URLRequest] = []
            func append(_ request: URLRequest) {
                lock.withLock { requests.append(request) }
            }
        }
        let recorder = HeaderRecorder()
        let http = DirectHTTP { request, _ in
            recorder.append(request)
            let url = request.url!
            if url.path == "/3/configuration" {
                return .init(data: Data(#"{"images":{}}"#.utf8), status: 200, url: url)
            }
            return .init(
                data: Data(#"{"success":true,"animes":[{"animeTitle":"Relay Test","episodes":[]}]}"#.utf8),
                status: 200,
                url: url
            )
        }

        let tmdbClient = DirectTMDBClient(
            token: "",
            apiHost: "tmdb.example.com",
            relayKey: "relay-tier-key",
            http: http
        )
        #expect(tmdbClient.isConfigured)
        #expect(tmdbClient.usesServerSignedRelay)
        try await tmdbClient.verify()

        let danmakuClient = DirectDanmakuClient(
            relayHost: "dandan.example.com",
            relayKey: "relay-tier-key",
            http: http
        )
        #expect(danmakuClient.isConfigured)
        #expect(danmakuClient.usesServerSignedRelay)
        let count = try await danmakuClient.verifyConnection()
        #expect(count == 1)

        let requests = recorder.requests
        #expect(requests.count == 2)
        let tmdbReq = requests[0]
        #expect(tmdbReq.url?.host == "tmdb.example.com")
        #expect(tmdbReq.url?.path == "/3/configuration")
        #expect(tmdbReq.value(forHTTPHeaderField: "Authorization") == nil)
        #expect(tmdbReq.value(forHTTPHeaderField: "X-Doki-Relay-Key") == "relay-tier-key")
        #expect(tmdbReq.value(forHTTPHeaderField: "X-Doki-No-Cache") == "1")

        let dandanReq = requests[1]
        #expect(dandanReq.url?.host == "dandan.example.com")
        #expect(dandanReq.url?.path == "/api/v2/search/episodes")
        #expect(dandanReq.value(forHTTPHeaderField: "X-AppId") == nil)
        #expect(dandanReq.value(forHTTPHeaderField: "X-Timestamp") == nil)
        #expect(dandanReq.value(forHTTPHeaderField: "X-Signature") == nil)
        #expect(dandanReq.value(forHTTPHeaderField: "X-Doki-Relay-Key") == "relay-tier-key")
        #expect(dandanReq.value(forHTTPHeaderField: "X-Doki-No-Cache") == "1")
    }
}

private actor RoutedTransportProbe: BangumiTransport {
    private let handler: @Sendable (URLRequest) async throws -> BangumiHTTPResult
    private var requestedHosts: [String] = []
    init(handler: @escaping @Sendable (URLRequest) async throws -> BangumiHTTPResult) {
        self.handler = handler
    }
    func send(_ request: URLRequest) async throws -> BangumiHTTPResult {
        requestedHosts.append(request.url?.host ?? "")
        return try await handler(request)
    }
    func hosts() -> [String] { requestedHosts }
}
