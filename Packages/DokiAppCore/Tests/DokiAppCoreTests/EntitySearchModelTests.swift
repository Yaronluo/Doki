import Foundation
import Testing
import DokiCore
@testable import DokiAppCore

@MainActor
@Suite("EntitySearchModel")
struct EntitySearchModelTests {
    private func makeApp(transport: any BangumiTransport) -> (suite: String, defaults: UserDefaults, app: AppModel) {
        let suite = "doki.entity-search.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let app = AppModel(
            defaults: defaults,
            environment: .testing(credentials: InMemoryCredentialStore())
        )
        app.usesFixtures = false
        let policy = BangumiRoutePolicy(configuration: .init(mode: .official), transport: transport)
        app.cachedCatalogClient = (
            "direct|\(app.bangumiRouteMode.rawValue)|\(app.bangumiCustomRoot)",
            CatalogClient(routePolicy: policy, cacheIdentity: UUID().uuidString)
        )
        return (suite, defaults, app)
    }

    @Test func searchAllRunsSubjectsPersonsAndCharactersInParallel() async throws {
        let transport = MockEntitySearchTransport { request in
            let url = request.url!
            let path = url.path
            if path.contains("/v0/search/subjects") {
                return Self.jsonResponse(url: url, object: [
                    "total": 1,
                    "data": [
                        [
                            "id": 400602,
                            "type": 2,
                            "name": "葬送のフリーレン",
                            "name_cn": "葬送的芙莉莲",
                            "nsfw": false,
                            "date": "2023-09-29"
                        ]
                    ]
                ])
            } else if path.contains("/v0/search/persons") {
                return Self.jsonResponse(url: url, object: [
                    "total": 2,
                    "data": [
                        [
                            "id": 2481,
                            "name": "京都アニメーション",
                            "name_cn": "京都动画",
                            "type": 2,
                            "career": ["producer"],
                            "short_summary": "动画公司",
                            "stat": ["collects": 9000, "comments": 100]
                        ],
                        [
                            "id": 5001,
                            "name": "種﨑敦美",
                            "name_cn": "种崎敦美",
                            "type": 1,
                            "career": ["seiyu"],
                            "short_summary": "日本女性声优",
                            "stat": ["collects": 1200, "comments": 30]
                        ]
                    ]
                ])
            } else if path.contains("/v0/search/characters") {
                return Self.jsonResponse(url: url, object: [
                    "total": 1,
                    "data": [
                        [
                            "id": 80452,
                            "name": "フリーレン",
                            "name_cn": "芙莉莲",
                            "type": 1,
                            "summary": "精灵魔法使",
                            "stat": ["collects": 5000, "comments": 80]
                        ]
                    ]
                ])
            }
            return Self.jsonResponse(url: url, object: ["total": 0, "data": []])
        }

        let (suite, defaults, app) = makeApp(transport: transport)
        defer {
            app.catalogDB.clear()
            app.contentStore.clear()
            defaults.removePersistentDomain(forName: suite)
        }

        app.searchScope = .all
        app.searchQuery = "芙莉莲"
        await app.searchForCurrentScope(debounce: false)

        #expect(app.searchResults.map(\.id) == ["bgm-400602"])
        #expect(app.displayedEntitySearchResults.contains { $0.id == "character-80452" && $0.displayName == "芙莉莲" })
        #expect(app.displayedEntitySearchResults.contains { $0.curatedStudioID == "kyoani" })
        #expect(app.displayedEntitySearchResults.contains { $0.bangumiID == 5001 && $0.kind == .voiceActor })
        #expect(app.shouldPromoteEntitiesAboveSubjects)
        #expect(app.route(for: try #require(app.displayedEntitySearchResults.first { $0.curatedStudioID == "kyoani" })) == .discoveryStudio("kyoani"))
        #expect(app.route(for: try #require(app.displayedEntitySearchResults.first { $0.id == "character-80452" })) == .credit(80452, true))
        #expect(app.route(for: try #require(app.displayedEntitySearchResults.first { $0.bangumiID == 5001 })) == .credit(5001, false))
    }

    @Test func studioScopeFiltersCompaniesAndSupportsNonCuratedStudioRoute() async throws {
        let transport = MockEntitySearchTransport { request in
            let url = request.url!
            if url.path.contains("/v0/search/persons") {
                return Self.jsonResponse(url: url, object: [
                    "total": 2,
                    "data": [
                        [
                            "id": 48406,
                            "name": "ジェイアール東日本企画",
                            "name_cn": "JR东日本企划",
                            "type": 2,
                            "career": ["producer"],
                            "stat": ["collects": 40, "comments": 1]
                        ],
                        [
                            "id": 99999,
                            "name": "普通个人",
                            "type": 1,
                            "career": ["seiyu"],
                            "stat": ["collects": 100, "comments": 1]
                        ]
                    ]
                ])
            }
            return Self.jsonResponse(url: url, object: ["total": 0, "data": []])
        }

        let (suite, defaults, app) = makeApp(transport: transport)
        defer {
            app.catalogDB.clear()
            app.contentStore.clear()
            defaults.removePersistentDomain(forName: suite)
        }

        app.searchScope = .studios
        app.searchQuery = "JR东日本"
        await app.searchForCurrentScope(debounce: false)

        #expect(app.displayedEntitySearchResults.count == 1)
        let studio = try #require(app.displayedEntitySearchResults.first)
        #expect(studio.bangumiID == 48406)
        #expect(studio.displayName == "JR东日本企划")
        #expect(app.route(for: studio) == .studioPerson(personID: 48406, fallbackName: "JR东日本企划"))
    }

    @Test func networkFailureFallsBackToLocalCuratedStudioMatches() async {
        let transport = MockEntitySearchTransport { _ in
            throw URLError(.notConnectedToInternet)
        }
        let (suite, defaults, app) = makeApp(transport: transport)
        defer {
            app.catalogDB.clear()
            app.contentStore.clear()
            defaults.removePersistentDomain(forName: suite)
        }

        app.searchScope = .studios
        app.searchQuery = "京阿尼"
        await app.searchForCurrentScope(debounce: false)

        #expect(app.displayedEntitySearchResults.first?.curatedStudioID == "kyoani")
        #expect(app.entitySearchError != nil)
    }

    private nonisolated static func jsonResponse(url: URL, object: Any) -> BangumiHTTPResult {
        let data = (try? JSONSerialization.data(withJSONObject: object)) ?? Data("{}".utf8)
        return BangumiHTTPResult(
            data: data,
            statusCode: 200,
            headers: ["Content-Type": "application/json; charset=utf-8"]
        )
    }
}

private struct MockEntitySearchTransport: BangumiTransport {
    let handler: @Sendable (URLRequest) throws -> BangumiHTTPResult

    func send(_ request: URLRequest) async throws -> BangumiHTTPResult {
        try handler(request)
    }
}
