import Foundation
import Testing
@testable import DokiCore

struct HLSManifestDecoderTests {
    @Test func fixedWireFixtureUsesOriginalOffsetAndPreservesInput() throws {
        let input = Data(base64Encoded: "ZW5ja9SH/+L19BgKAWfVgOiz1chhN0BXucrVyMS9bVcnQ+Gu1cTUxWc7J0v8p6qkmrNwIidL/a+qpLyaXQ4HcsDTv7/z9FtUFnrShOD89b9FGwF2nZ3jmrPVbS5eWp6s3tTc2WYueQ==")!
        let original = input
        let text = try HLSManifestDecoder.text(input)
        #expect(text == "#EXTM3U\n#EXT-X-TARGETDURATION:4\n#EXTINF:4,\nhttps://cdn.example/part.ts\n#EXT-X-ENDLIST\n")
        #expect(input == original)
        let playlist = try SourceProbePlaylist.parse(text, baseURL: URL(string: "https://source.example/main.m3u8")!)
        #expect(playlist.segment?.host == "cdn.example")
    }
    @Test func plainTextIsUnchangedAndCorruptBinaryCannotBecomeAPlaylist() throws {
        let plain = "#EXTM3U\n#EXT-X-ENDLIST\n"
        #expect(try HLSManifestDecoder.text(Data(plain.utf8)) == plain)
        for bytes: [UInt8] in [[101, 110, 99], [101, 110, 99, 0, 0, 0, 0], [255, 255]] {
            #expect(throws: DirectServiceError.self) { try HLSManifestDecoder.text(Data(bytes)) }
        }
        #expect(throws: DirectServiceError.self) { try HLSManifestDecoder.text(Data(repeating: 0, count: 1024 * 1024 + 1)) }
    }
}

struct AnimoeSourceTests {
    @Test func aRelabeledUnverifiedLineCannotReplaceTheMaintainedPlayer() async throws {
        let rule = try JSONDecoder().decode(OnlineSourceRule.self, from: Data(#"{"factoryId":"web-selector","version":2,"arguments":{"name":"Synthetic","searchConfig":{"searchUrl":"https://animoe.org/search/{keyword}","subjectFormatId":"a","channelFormatId":"index-grouped"}}}"#.utf8))
        let episode = OnlineSourceEpisode(id: "synthetic", number: 1, title: "第1集", channel: "字幕组", url: URL(string: "https://animoe.org/play/1-1-1.html")!)
        let wrong = OnlineSourceClient(http: .init { request, _ in
            .init(data: Data(#"<script>var player_aaaa={"from":"baha","url":"https://cdn.example/video.m3u8"};</script>"#.utf8), status: 200, url: request.url!)
        })
        await #expect(throws: DirectServiceError.self) { try await wrong.animoeBGMediaURL(episode, rule: rule) }
        let correct = OnlineSourceClient(http: .init { request, _ in
            .init(data: Data(#"<script>var player_aaaa={"from":"bg","url":"https://cdn.example/video.m3u8"};</script>"#.utf8), status: 200, url: request.url!)
        })
        #expect(try await correct.animoeBGMediaURL(episode, rule: rule).host == "cdn.example")
    }
}

struct AnimoeEpisodeDiscoveryTests {
    @Test func episodeChoicesPreserveAllGroupsForManualSelection() async throws {
        let rule = try JSONDecoder().decode(OnlineSourceRule.self, from: Data(#"{"factoryId":"web-selector","version":2,"arguments":{"name":"Synthetic","searchConfig":{"nativeResolver":"animoe-bg-native","searchUrl":"https://animoe.org/search/{keyword}","subjectFormatId":"a","channelFormatId":"index-grouped","selectorChannelFormatFlattened":{"selectChannelNames":"h3","selectEpisodeLists":"ul","selectEpisodesFromList":"a","matchEpisodeSortFromName":"^(?<ep>[0-9]+)$"}}}}"#.utf8))
        let client = OnlineSourceClient(http: .init { request, _ in
            let body: String
            switch request.url?.path {
            case "/subject/1": body = #"<h3>标签甲</h3><h3>标签乙</h3><ul><a href="/play/baha">1</a></ul><ul><a href="/play/bg1">1</a><a href="/play/bg2">2</a></ul>"#
            case "/play/baha": body = #"<script>var player_aaaa={"from":"baha","url":"https://cdn.example/a.m3u8"};</script>"#
            case "/play/bg1": body = #"<script>var player_aaaa={"from":"bg","url":"https://cdn.example/b.m3u8"};</script>"#
            default: throw DirectServiceError("Discovery must not fetch media or every episode")
            }
            return .init(data: Data(body.utf8), status: 200, url: request.url!)
        })
        let work = OnlineSourceSubject(id: "synthetic", name: "Synthetic", url: URL(string: "https://animoe.org/subject/1")!, sourceID: rule.id)
        let episodes = try await client.episodes(work, rule: rule)
        #expect(episodes.map(\.number) == [1, 1, 2])
        #expect(ManualEpisodeLayout.channels(episodes).count == 2)
    }
}
