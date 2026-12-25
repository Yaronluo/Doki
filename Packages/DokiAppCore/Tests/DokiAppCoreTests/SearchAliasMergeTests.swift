import Foundation
import Testing
import DokiCore
@testable import DokiAppCore

@MainActor
struct SearchAliasMergeTests {
    private func makeApp() -> (suite: String, defaults: UserDefaults, app: AppModel) {
        let suite = "doki.search-alias.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let app = AppModel(
            defaults: defaults,
            environment: .testing(credentials: InMemoryCredentialStore())
        )
        app.usesFixtures = false
        return (suite, defaults, app)
    }

    private func subject(
        id: Int,
        title: String,
        original: String = "",
        aliases: [String] = [],
        season: String = "TV",
        year: Int = 2020,
        rating: Double? = 8.0
    ) -> Subject {
        Subject(
            id: "bgm-\(id)",
            bgmSubjectId: id,
            title: title,
            originalTitle: original,
            tagline: "",
            synopsis: "",
            year: year,
            season: season,
            genres: [],
            posterAsset: nil,
            backdropAsset: nil,
            accentHex: "8BB8C8",
            rating: rating,
            totalEpisodes: 12,
            weekday: 1,
            broadcastTime: "时间未公布",
            followState: .planned,
            updateState: .scheduled,
            isSeasonPick: false,
            aliases: aliases
        )
    }

    private func install(_ transport: SearchAliasTransport, in app: AppModel) {
        let policy = BangumiRoutePolicy(configuration: .init(mode: .official), transport: transport)
        app.cachedCatalogClient = (
            "direct|\(app.bangumiRouteMode.rawValue)|\(app.bangumiCustomRoot)",
            CatalogClient(routePolicy: policy, cacheIdentity: UUID().uuidString)
        )
    }

    @Test func localAliasRanksBeforeUpstreamFuzzyResults() async throws {
        let (suite, defaults, app) = makeApp()
        defer {
            app.catalogDB.clear()
            app.contentStore.clear()
            defaults.removePersistentDomain(forName: suite)
        }
        let main = subject(id: 1424, title: "轻音少女", original: "けいおん！", aliases: ["K-ON!"], year: 2009, rating: 8.3)
        let sequel = subject(id: 3774, title: "轻音少女 第二季", original: "けいおん！！", aliases: ["K-ON!!"], year: 2010, rating: 8.4)
        let film = subject(id: 12426, title: "轻音少女 剧场版", original: "映画けいおん！", aliases: ["K-ON! 剧场版"], season: "剧场版", year: 2010, rating: 8.2)
        for item in [film, sequel, main] {
            app.catalogSubjects[item.id] = item
        }
        install(SearchAliasTransport(), in: app)

        app.searchQuery = "KON"
        await app.searchCatalog(debounce: false)

        let ids = app.searchResults.map(\.id)
        #expect(ids.prefix(3) == [main.id, sequel.id, film.id])
        #expect(ids.last == "bgm-398922")
        #expect(app.searchDisplayTotal == 6)
    }

    @Test func seedOnlyAliasFetchesDetailAndReturnsASubject() async throws {
        let (suite, defaults, app) = makeApp()
        defer {
            app.catalogDB.clear()
            app.contentStore.clear()
            defaults.removePersistentDomain(forName: suite)
        }
        install(SearchAliasTransport(), in: app)

        app.searchQuery = "onepunchman"
        await app.searchCatalog(debounce: false)

        #expect(app.searchResults.map(\.id) == ["bgm-127563"])
        #expect(app.searchResults.first?.title == "一拳超人")
        #expect(app.searchDisplayTotal == 1)
    }

    @Test func changingAndClearingQueryDropsPreviousRankedResults() async throws {
        let (suite, defaults, app) = makeApp()
        defer {
            app.catalogDB.clear()
            app.contentStore.clear()
            defaults.removePersistentDomain(forName: suite)
        }
        let main = subject(id: 1424, title: "轻音少女", aliases: ["K-ON!"])
        app.catalogSubjects[main.id] = main
        install(SearchAliasTransport(), in: app)

        app.searchQuery = "KON"
        await app.searchCatalog(debounce: false)
        #expect(app.searchResults.contains { $0.id == main.id })

        app.searchQuery = "onepunchman"
        await app.searchCatalog(debounce: false)
        #expect(app.searchResults.map(\.id) == ["bgm-127563"])

        app.searchQuery = ""
        await app.searchCatalog(debounce: false)
        #expect(app.searchResults.isEmpty)
        #expect(app.remoteSearchResults.isEmpty)
        #expect(app.rankedSearchResults.isEmpty)
    }
}

private actor SearchAliasTransport: BangumiTransport {
    func send(_ request: URLRequest) async throws -> BangumiHTTPResult {
        let path = request.url?.path ?? ""
        if path.contains("/v0/search/subjects") {
            let body = (try? JSONSerialization.jsonObject(with: request.httpBody ?? Data())) as? [String: Any]
            let keyword = body?["keyword"] as? String ?? ""
            if keyword == "onepunchman" {
                return .init(data: Data(#"{"total":0,"data":[]}"#.utf8), statusCode: 200,
                             headers: ["Content-Type": "application/json"])
            }
            let data = """
            {"total":3,"data":[
              {"id":398922,"type":2,"nsfw":false,"name":"婚約破棄された令嬢を拾った俺が、イケナイことを教え込む","name_cn":"捡走被人悔婚的千金","platform":"TV","date":"2025-01-01","rating":{"score":5.7}},
              {"id":96633,"type":2,"nsfw":false,"name":"Kong — The Origin","name_cn":"悟空","platform":"剧场版","date":"2017-01-01","rating":{"score":9.0}},
              {"id":137418,"type":2,"nsfw":false,"name":"Koń","name_cn":"马","platform":"剧场版","date":"1967-01-01","rating":{"score":5.5}}
            ]}
            """
            return .init(data: Data(data.utf8), statusCode: 200,
                         headers: ["Content-Type": "application/json"])
        }
        if path.hasSuffix("/v0/subjects/127563") {
            let data = """
            {"id":127563,"type":2,"nsfw":false,"name":"ワンパンマン","name_cn":"一拳超人","platform":"TV","date":"2015-10-05","eps":12,"rating":{"score":8.7,"total":10000}}
            """
            return .init(data: Data(data.utf8), statusCode: 200,
                         headers: ["Content-Type": "application/json"])
        }
        throw URLError(.badURL)
    }
}
