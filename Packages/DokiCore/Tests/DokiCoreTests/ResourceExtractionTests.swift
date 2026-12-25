import Foundation
import Testing
@testable import DokiCore

struct ResourceExtractionTests {
    func rule() throws -> OnlineSourceRule {
        try JSONDecoder().decode(OnlineSourceRule.self, from: Data(#"{"stableID":"test-resource","factoryId":"web-selector","version":2,"arguments":{"name":"Test","searchConfig":{"searchUrl":"https://source.example/search?q={keyword}","subjectFormatId":"a","channelFormatId":"index-grouped","selectorSubjectFormatA":{"selectLists":"a"},"selectorChannelFormatFlattened":{"selectChannelNames":"h3","selectEpisodeLists":"ul","selectEpisodesFromList":"a","matchEpisodeSortFromName":"(?<ep>[0-9]+)"}}}}"#.utf8))
    }
    @Test func keepsUnknownResourcesAndIsolatesLines() throws {
        let rule = try rule(), url = URL(string: "https://source.example/show")!
        let html = "<h3>线路</h3><ul><a href='/movie'>1080P</a><a href='/event'>Event01</a><a href='/event2'>Event01</a><a href='/event2'>Event01</a><a href='/ch'>第十二话</a><a href='/all'>全集</a><a href='/sp'>SP</a></ul><h3>线路</h3><ul><a href='/movie'>720P</a></ul>"
        let list = try OnlineSourceClient.parseEpisodes(html, url: url, rule: rule)
        #expect(list.count == 7)
        #expect(list[0].number == nil)
        #expect(list[1].number == nil)
        #expect(list[2].number == nil)
        #expect(list[3].number == 12)
        #expect(list[0].id != list[6].id)
        #expect(ManualEpisodeLayout.channels(list).count == 2)
        #expect(Set(list.map(\.id)).count == list.count)
        let mapping = SourceEpisodeMapper().map(list, context: .init(searchNames: ["Test"], sort: 1), verdict: SourceTitleMatcher(context: .init(searchNames: ["Test"], sort: 1)).identify("Test"))
        #expect(mapping.exact.isEmpty)
    }
    @Test func sameURLAcrossSameNamedLinesRemainsTwoCandidates() throws {
        let rule = try rule(), url = URL(string: "https://source.example/show")!
        let list = try OnlineSourceClient.parseEpisodes("<h3>A</h3><ul><a href='/p'>1</a></ul><h3>A</h3><ul><a href='/p'>1</a></ul>", url: url, rule: rule)
        let context = SourceMatchContext(searchNames: ["Test"], sort: 1)
        let mapping = SourceEpisodeMapper().map(list, context: context, verdict: SourceTitleMatcher(context: context).identify("Test"))
        #expect(list.count == 2)
        #expect(mapping.exact.count == 2)
    }
    @Test func legacyMemoryRemainsReadable() throws {
        let rule = try rule()
        let subject = OnlineSourceSubject(id: "work", name: "Test", url: URL(string: "https://source.example/show")!, sourceID: rule.id)
        let memory = ManualSourceMemory(subjectID: "bgm", ruleID: rule.id, ruleHost: "source.example", ruleName: rule.name,
            subject: subject, channelIndex: 0, channelName: "A", episodeIndex: 4, playedAsSort: 5)
        let data = try JSONEncoder().encode(memory)
        let decoded = try JSONDecoder().decode(ManualSourceMemory.self, from: data)
        #expect(decoded.episodeIndex == 4)
        #expect(decoded.playedAsSort == 5)
        #expect(decoded.anchor == nil)
    }
    @Test func ruleChangeDoesNotReuseEmptySearch() async throws {
        actor Responses {
            var count = 0
            func send(_ request: URLRequest) -> DirectResponse {
                count += 1
                return .init(data: Data((count == 1 ? "" : "<a href='/show'>Test</a>").utf8), status: 200, url: request.url!)
            }
        }
        let responses = Responses(), original = try rule()
        let oldData = try JSONEncoder().encode(original)
        let updated = try JSONDecoder().decode(OnlineSourceRule.self, from: Data(String(decoding: oldData, as: UTF8.self).replacingOccurrences(of: "[0-9]+", with: "[0-9.]+").utf8))
        #expect(original.id == updated.id)
        let client = OnlineSourceClient(http: DirectHTTP { request, _ in await responses.send(request) })
        #expect(try await client.search("Test", rule: original).isEmpty)
        #expect(try await client.search("Test", rule: updated).count == 1)
    }

    @Test func oldEpisodePayloadStillDecodes() throws {
        let data = Data(#"{"id":"legacy","number":1,"title":"第1话","channel":"A","url":"https://source.example/play"}"#.utf8)
        let episode = try JSONDecoder().decode(OnlineSourceEpisode.self, from: data)
        #expect(episode.number == 1)
        #expect(episode.channelID == nil)
    }
    @Test func forceRefreshDoesNotReuseEmptySearch() async throws {
        actor Responses {
            var count = 0
            func send(_ request: URLRequest) -> DirectResponse {
                count += 1
                return .init(data: Data((count == 1 ? "" : "<a href='/show'>Test</a>").utf8), status: 200, url: request.url!)
            }
        }
        let responses = Responses(), rule = try rule()
        let client = OnlineSourceClient(http: DirectHTTP { request, _ in await responses.send(request) })
        #expect(try await client.search("Test", rule: rule).isEmpty)
        #expect(try await client.search("Test", rule: rule).isEmpty)
        #expect(try await client.search("Test", rule: rule, forceRefresh: true).count == 1)
    }
}
