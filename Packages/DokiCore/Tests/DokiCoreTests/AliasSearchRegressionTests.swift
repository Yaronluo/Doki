import Foundation
import Testing
@testable import DokiCore

struct AliasSearchRegressionTests {
    // Public Bangumi 604826 infobox shape, not the old synthetic [String] shape.
    let payload = #"{"id":604826,"name":"超かぐや姫！","name_cn":"超辉夜姬！","infobox":[{"key":"别名","value":[{"v":"Chou Kaguya-hime!"},{"v":"Chou Kaguya hime!"},{"v":"Cosmic Princess Kaguya!"},{"v":"超时空辉夜姬！"},{"v":"超時空輝耀姬！"}]}]}"#
    func rule() throws -> OnlineSourceRule {
        try JSONDecoder().decode(OnlineSourceRule.self, from: Data(#"{"factoryId":"web-selector","version":2,"arguments":{"name":"Test","searchConfig":{"searchUrl":"https://source.example/search?q={keyword}","requestInterval":1,"subjectFormatId":"a","channelFormatId":"no-channel","selectorSubjectFormatA":{"selectLists":"a"},"selectorChannelFormatNoChannel":{"selectEpisodes":"a","matchEpisodeSortFromName":"^(?<ep>[0-9]+)$"}}}}"#.utf8))
    }
    @Test func realWireAliasesReachSearchBeforeRomanizationsExhaustBudget() throws {
        let subject = try JSONDecoder().decode(CatalogSubject.self, from: Data(payload.utf8)).subject()
        #expect(subject.aliases?.count == 5)
        let context = SourceMatchContext(searchNames: [subject.title, subject.originalTitle], aliases: subject.aliases ?? [], sort: 1)
        let terms = SourceSearchPlan(context: context).keywords(for: try rule())
        #expect(terms.prefix(3).contains("超时空辉耀姬"))
        #expect(SourceTitleMatcher(context: context).identify("超时空辉耀姬！").confidence == .definite)
    }
    @Test func heterogeneousEntriesDoNotDiscardValidSiblingsAndSparseRefreshKeepsAliases() throws {
        let data = Data(#"{"id":42,"name":"Test","infobox":[{"key":"别名","value":[{"k":"1","v":"有效别名"},null,12,{"unexpected":true},"旧格式",{"v":"最后别名"}]}]}"#.utf8)
        let full = try JSONDecoder().decode(CatalogSubject.self, from: data).subject()
        #expect(full.aliases == ["有效别名", "旧格式", "最后别名"])
        let sparse = try JSONDecoder().decode(CatalogSubject.self, from: Data(#"{"id":42,"name":"Test"}"#.utf8)).subject(fallback: full)
        #expect(sparse.aliases == full.aliases)
        let roundTrip = try JSONDecoder().decode(CatalogSubject.self, from: JSONEncoder().encode(JSONDecoder().decode(CatalogSubject.self, from: data)))
        #expect(roundTrip.aliases == full.aliases)
    }
    @Test func regionalAliasSearchRetainsNonNumberedMovieWithoutAutoplayingIt() async throws {
        let item = try JSONDecoder().decode(CatalogSubject.self, from: Data(payload.utf8)).subject()
        let rule = try rule()
        let client = OnlineSourceClient(http: DirectHTTP { request, _ in
            let query = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems?.first?.value
            let html = request.url!.path == "/show" ? "<a href='/play'>1080P</a>" : (query == "超时空辉耀姬" ? "<a href='/show'>超时空辉耀姬！</a>" : "")
            return .init(data: Data(html.utf8), status: 200, url: request.url!)
        })
        let result = try await OnlinePlaybackCoordinator(client: client).checkSource(titles: [item.title, item.originalTitle], number: 1, rule: rule,
            context: .init(searchNames: [item.title, item.originalTitle], aliases: item.aliases ?? [], sort: 1))
        #expect(result.matches.count == 1)
        #expect(result.matches.first?.episodes.first?.title == "1080P")
        #expect(result.matches.first?.episodes.first?.number == nil)
        #expect(result.candidate == nil)
    }
}
