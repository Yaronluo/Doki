import Foundation
import Testing
@testable import DokiCore

struct MifunSourceTests {
    @Test func nativeLookupIsBoundToSiteAndDoesNotForwardSourceCookiesToParser() async throws {
        let rule = try JSONDecoder().decode(OnlineSourceRule.self, from: Data(#"{"factoryId":"web-selector","version":2,"arguments":{"name":"Synthetic","searchConfig":{"searchUrl":"https://ios.mifun.org/search/{keyword}","subjectFormatId":"a","channelFormatId":"index-grouped","nativeResolver":"mifun-player-api","matchVideo":{"cookies":"source=value"}}}}"#.utf8))
        let http = DirectHTTP { request, _ in
            let url = request.url!
            if url.host == "ios.mifun.org" {
                #expect(request.value(forHTTPHeaderField: "Cookie") == "source=value")
                return .init(data: Data(#"<script>var player_aaaa={"url":"synthetic-token","encrypt":0};</script>"#.utf8), status: 200, url: url)
            }
            #expect(url.host == "data.m3u8.in")
            #expect(request.value(forHTTPHeaderField: "Cookie") == nil)
            #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
            if !url.path.hasSuffix("api.php") { return .init(data: Data(#"const Sign = "synthetic-sign";"#.utf8), status: 200, url: url) }
            #expect(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.contains(.init(name: "sign", value: "synthetic-sign")) == true)
            return .init(data: Data(#"{"url":"https://cdn.example/video.m3u8"}"#.utf8), status: 200, url: url)
        }
        let client = OnlineSourceClient(http: http)
        let episode = OnlineSourceEpisode(id: "synthetic", number: 1, title: "第1集", channel: "main", url: URL(string: "https://ios.mifun.org/vodplay/1/")!)
        let media = try await client.mifunMediaURL(episode, rule: rule)
        #expect(media.host == "cdn.example")
        let wrong = OnlineSourceEpisode(id: "other", number: 1, title: "第1集", channel: "main", url: URL(string: "https://other.example/play/1")!)
        await #expect(throws: DirectServiceError.self) { try await client.mifunMediaURL(wrong, rule: rule) }
    }

    @Test func dm84UsesOnlyTheFixedPlayerAndKeepsSiteCookiesAtTheirOrigin() async throws {
        let rule = try JSONDecoder().decode(OnlineSourceRule.self, from: Data(#"{"factoryId":"web-selector","version":2,"arguments":{"name":"Synthetic","searchConfig":{"searchUrl":"https://dmbus.cc/search/{keyword}","subjectFormatId":"a","channelFormatId":"index-grouped","matchVideo":{"cookies":"site=value"}}}}"#.utf8))
        let http = DirectHTTP { request, _ in
            let url = request.url!
            #expect(request.value(forHTTPHeaderField: "User-Agent") == "Mozilla/5.0")
            let body: String
            if url.host == "dmbus.cc" {
                #expect(request.value(forHTTPHeaderField: "Cookie") == "site=value")
                body = #"<iframe src="https://hhjx.hhplayer.com/index.php?url=synthetic"></iframe>"#
            } else {
                #expect(url.host == "hhjx.hhplayer.com")
                #expect(request.value(forHTTPHeaderField: "Cookie") == nil)
                #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
                if url.path == "/api/parse" {
                    let json = try JSONSerialization.jsonObject(with: request.httpBody!) as? [String: Any]
                    #expect(json?["client_fallback"] as? Bool == false)
                    body = #"{"url":"https://cdn.example/main.m3u8"}"#
                } else {
                    body = #"window.__HHJX_BOOTSTRAP__={"url":"synthetic","t":123,"key":"synthetic-key","failure_html":"a;b"};"#
                }
            }
            return .init(data: Data(body.utf8), status: 200, url: url)
        }
        let episode = OnlineSourceEpisode(id: "synthetic", number: 1, title: "1", channel: "main", url: URL(string: "https://dmbus.cc/p/1-1-1.html")!)
        let result = try await OnlineSourceClient(http: http).dm84MediaURL(episode, rule: rule)
        #expect(result.absoluteString == "https://cdn.example/main.m3u8")
    }

    @Test func titleAttributeAndUnnamedChannelPreserveExactEpisodeIdentity() throws {
        let rule = try JSONDecoder().decode(OnlineSourceRule.self, from: Data(#"{"factoryId":"web-selector","version":2,"arguments":{"name":"Synthetic","searchConfig":{"searchUrl":"https://site.example/search/{keyword}","subjectFormatId":"indexed","channelFormatId":"index-grouped","selectorSubjectFormatIndexed":{"selectLinks":"a","selectNames":"img","nameAttribute":"alt"},"selectorChannelFormatFlattened":{"selectChannelNames":"","selectEpisodeLists":"ul","selectEpisodesFromList":"a","matchEpisodeSortFromName":"^(?<ep>[0-9]+)$"}}}}"#.utf8))
        let url = URL(string: "https://site.example/search/a")!
        let subjects = try OnlineSourceClient.parseSubjects(#"<a href="/subject/1"><img alt="Synthetic Show"></a>"#, url: url, rule: rule)
        #expect(subjects.map(\.name) == ["Synthetic Show"])
        let episodes = try OnlineSourceClient.parseEpisodes(#"<ul><li><a href="/play/1">01</a></li></ul>"#, url: url, rule: rule)
        #expect(episodes.count == 1)
        #expect(episodes[0].number == 1)
        #expect(episodes[0].channel == "线路 1")
    }
}
