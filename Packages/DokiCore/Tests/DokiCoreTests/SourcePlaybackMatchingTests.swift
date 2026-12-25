import Foundation
import Testing
@testable import DokiCore

private actor MatchCapture {
    var matches: [OnlinePlaybackMatch] = []
    var outcomes: [SourceSearchOutcome] = []
    func add(_ values: [OnlinePlaybackMatch]) {
        for value in values {
            if let index = matches.firstIndex(where: { $0.id == value.id }) { matches[index] = value }
            else { matches.append(value) }
        }
    }
    func add(_ value: SourceSearchOutcome) { outcomes.append(value) }
}

struct SourcePlaybackMatchingTests {
    private func rule(_ host: String = "source.example") throws -> OnlineSourceRule {
        try JSONDecoder().decode(OnlineSourceRule.self, from: Data("""
        {"factoryId":"web-selector","version":2,"arguments":{"name":"\(host)","searchConfig":{"searchUrl":"https://\(host)/search?q={keyword}","requestInterval":1,"subjectFormatId":"a","channelFormatId":"no-channel","selectorSubjectFormatA":{"selectLists":"a"},"selectorChannelNoChannel":{},"selectorChannelFormatNoChannel":{"selectEpisodes":"a","matchEpisodeSortFromName":"第(?<ep>[0-9.]+)话"}}}}
        """.utf8))
    }

    private func response(_ request: URLRequest, _ text: String, status: Int = 200) -> DirectResponse {
        .init(data: Data(text.utf8), status: status, url: request.url!)
    }

    @Test func checkedCandidateOwnsItsResourceList() async throws {
        let rule = try rule()
        let client = OnlineSourceClient(http: DirectHTTP { request, _ in
            let text: String
            switch request.url!.path {
            case "/search": text = "<a href='/one'>Test</a><a href='/two'>Alias</a>"
            case "/one": text = "<a href='/wrong'>第1话</a>"
            case "/two": text = "<a href='/right'>第2话</a>"
            case "/right": text = "<video src='https://cdn.example/fresh.m3u8'></video>"
            case "/fresh.m3u8": text = "#EXTM3U\n#EXTINF:6,\nsample.ts\n#EXT-X-ENDLIST"
            case "/sample.ts": text = String(repeating: "synthetic-media-", count: 20)
            default: throw DirectServiceError("unexpected resource")
            }
            return response(request, text)
        })
        let result = try await OnlinePlaybackCoordinator(client: client).checkSource(
            titles: ["Test", "Alias"], number: 2, rule: rule,
            context: .init(searchNames: ["Test", "Alias"], sort: 2))
        #expect(result.candidate?.subject.url.path == "/two")
        #expect(result.episodes.map(\.url.path) == ["/right"])
    }

    @Test func probableTitleIsRetainedButNeverProbedOrPlayed() async throws {
        let rule = try rule()
        let capture = MatchCapture()
        let http = DirectHTTP { request, _ in
            switch request.url!.path {
            case "/search": return response(request, "<a href='/show'>Test 2</a>")
            case "/show": return response(request, "<a href='/play'>第1话</a>")
            default:
                Issue.record("probable title must not be resolved: \(request.url!.path)")
                throw DirectServiceError("unexpected")
            }
        }
        await #expect(throws: OnlinePlaybackFailure.self) {
            try await OnlinePlaybackCoordinator(client: .init(http: http)).find(
                titles: ["Test"], number: 1, rules: [rule],
                onMatches: { await capture.add($0) },
                onSourceOutcome: { await capture.add($0) }
            )
        }
        #expect(await capture.matches.count == 1)
        #expect(await capture.matches.first?.confidence == .probable)
        #expect(await capture.outcomes.first?.status == .nameNeedsConfirmation)
    }

    @Test func explicitSeasonConflictIsRetainedWithoutOpeningThePage() async throws {
        let rule = try rule()
        let capture = MatchCapture()
        let http = DirectHTTP { request, _ in
            switch request.url!.path {
            case "/search": return response(request, "<a href='/show'>Test 3</a>")
            default:
                Issue.record("conflicting season must not open its page: \(request.url!.path)")
                throw DirectServiceError("unexpected")
            }
        }
        await #expect(throws: OnlinePlaybackFailure.self) {
            try await OnlinePlaybackCoordinator(client: .init(http: http)).find(
                titles: ["Test 2"], number: 1, rules: [rule],
                onMatches: { await capture.add($0) },
                onSourceOutcome: { await capture.add($0) }
            )
        }
        #expect(await capture.matches.first?.confidence == .conflict)
        #expect(await capture.outcomes.first?.status == .seasonConflict)
        #expect(await capture.matches.first?.episodes.isEmpty == true)
    }

    @Test func definiteWorkWithUnmappedEpisodeKeepsEveryChapterForManualChoice() async throws {
        let rule = try rule()
        let capture = MatchCapture()
        let http = DirectHTTP { request, _ in
            switch request.url!.path {
            case "/search": return response(request, "<a href='/show'>Test</a>")
            case "/show": return response(request, "<a href='/play/5'>第5话</a><a href='/play/6'>第6话</a>")
            default:
                Issue.record("unmapped episode must not be probed: \(request.url!.path)")
                throw DirectServiceError("unexpected")
            }
        }
        let context = SourceMatchContext(searchNames: ["Test"], sort: 13, ep: 1)
        await #expect(throws: OnlinePlaybackFailure.self) {
            try await OnlinePlaybackCoordinator(client: .init(http: http)).find(
                titles: ["Test"], number: 13, rules: [rule], context: context,
                onMatches: { await capture.add($0) },
                onSourceOutcome: { await capture.add($0) }
            )
        }
        #expect(await capture.outcomes.first?.status == .episodeUnmapped)
        #expect(await capture.matches.first?.episodes.count == 2)
        #expect(await capture.matches.first?.episodeMapping.numbering.contains("5–6") == true)
    }

    @Test func searchFailureAndNoResultStayDistinct() async throws {
        let broken = try rule("broken.example")
        let empty = try rule("empty.example")
        let capture = MatchCapture()
        let http = DirectHTTP { request, _ in
            if request.url!.host == "broken.example" { throw DirectServiceError("页面解析失败") }
            return response(request, "<html>nothing</html>")
        }
        await #expect(throws: OnlinePlaybackFailure.self) {
            try await OnlinePlaybackCoordinator(client: .init(http: http)).find(
                titles: ["Test"], number: 1, rules: [broken, empty],
                onSourceOutcome: { await capture.add($0) }
            )
        }
        let statuses = Dictionary(uniqueKeysWithValues: await capture.outcomes.map { ($0.ruleID, $0.status) })
        #expect(statuses[broken.id] == .searchFailed)
        #expect(statuses[empty.id] == .noSearchResults)
    }

    @Test func mediaFailureIsNotReportedAsNoMatch() async throws {
        let rule = try rule()
        let capture = MatchCapture()
        let http = DirectHTTP { request, _ in
            switch request.url!.path {
            case "/search": return response(request, "<a href='/show'>Test</a>")
            case "/show": return response(request, "<a href='/play'>第1话</a>")
            case "/play": return response(request, "<html>needBrowser()</html>")
            default: return response(request, "")
            }
        }
        await #expect(throws: OnlinePlaybackFailure.self) {
            try await OnlinePlaybackCoordinator(client: .init(http: http)).find(
                titles: ["Test"], number: 1, rules: [rule],
                onSourceOutcome: { await capture.add($0) }
            )
        }
        #expect(await capture.outcomes.first?.status == .mediaFailed)
        #expect(await capture.outcomes.first?.status != .noSearchResults)
    }

    @Test func checkSourceExposesUnmappedEpisodeAndAllChapters() async throws {
        let rule = try rule()
        let http = DirectHTTP { request, _ in
            switch request.url!.path {
            case "/search": return response(request, "<a href='/show'>Test</a>")
            case "/show": return response(request, "<a href='/play/5'>第5话</a><a href='/play/6'>第6话</a>")
            default: throw DirectServiceError("unexpected")
            }
        }
        let context = SourceMatchContext(searchNames: ["Test"], sort: 13, ep: 1)
        let check = try await OnlinePlaybackCoordinator(client: .init(http: http))
            .checkSource(titles: ["Test"], number: 13, rule: rule, context: context)
        #expect(check.status == .episodeUnmapped)
        #expect(check.matches.count == 1)
        #expect(check.episodes.count == 2)
        #expect(check.candidate == nil)
    }
}
