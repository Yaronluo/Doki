import Foundation
import Testing
@testable import DokiCore

struct XifanNextTests {
    @Test func nativeJSONAPIMapsEpisodesAndPrefersHLS() async throws {
        let rule = try JSONDecoder().decode(OnlineSourceRule.self, from: Data(#"{"stableID":"doki-maintained-xifan-next","factoryId":"xifan-next-native","version":1,"arguments":{"name":"Synthetic Xifan Next","searchConfig":{"searchUrl":"https://api.xifanacg.com","subjectFormatId":"a","channelFormatId":"no-channel"}}}"#.utf8))
        #expect(rule.supported)

        let http = DirectHTTP { request, _ in
            let body: String
            switch request.url?.path {
            case "/rest/v1/rpc/search_animes":
                body = #"[{"id":26,"title":"葬送的芙莉莲"}]"#
            case "/rest/v1/rpc/get_anime_detail":
                body = #"{"sources":[{"id":5,"name":"主线","episodes":[{"id":329,"title":"第1话","episode_number":1}]}]}"#
            case "/functions/v1/issue-web-playback":
                body = #"{"url":"https://cdn.example/a.mp4","candidates":[{"url":"https://cdn.example/a.mp4","source_name":"mp4"},{"url":"https://cdn.example/a.m3u8","source_name":"hls"}]}"#
            default:
                throw DirectServiceError("unexpected path")
            }
            return .init(data: Data(body.utf8), status: 200, url: request.url!)
        }
        let client = OnlineSourceClient(http: http)
        let subjects = try await client.search("葬送的芙莉莲", rule: rule)
        #expect(subjects.map(\.name) == ["葬送的芙莉莲"])

        let episodes = try await client.episodes(subjects[0], rule: rule)
        #expect(episodes.count == 1)
        #expect(episodes[0].number == 1)
        #expect(episodes[0].channel == "主线")

        let asset = try await client.resolve(episodes[0], rule: rule)
        #expect(asset.mediaType == "m3u8")
        #expect(asset.url.absoluteString == "https://cdn.example/a.m3u8")
        #expect(asset.headers["Referer"] == "https://next.xifanacg.com/")
    }
}
