import Foundation
import Testing
import DokiCore
import DokiAI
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

    @Test func singleChannelPersonFailureInAllScopeSurfacesErrorAndRetriesImmediately() async throws {
        let attempts = AttemptCounter()
        let transport = MockEntitySearchTransport { request in
            let url = request.url!
            if url.path.contains("/v0/search/persons") {
                let n = attempts.next()
                // Exhaust CatalogClient's single internal retry (attempts 1 & 2) so the first
                // search fails on /v0/search/persons while /v0/search/characters returns empty.
                if n <= 2 {
                    throw URLError(.timedOut)
                }
                return Self.jsonResponse(url: url, object: [
                    "total": 1,
                    "data": [
                        [
                            "id": 5119,
                            "name": "中村悠一",
                            "name_cn": "中村悠一",
                            "type": 1,
                            "career": ["seiyu"],
                            "stat": ["collects": 3800, "comments": 70]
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
        app.searchQuery = "中村悠一"
        await app.searchForCurrentScope(debounce: false)

        // First attempt failed on /v0/search/persons while characters returned empty:
        // must surface an error instead of silently claiming "not found".
        #expect(app.displayedEntitySearchResults.isEmpty)
        #expect(app.entitySearchError != nil)

        // Immediate retry must NOT be blocked by a 30s failure backoff.
        await app.searchForCurrentScope(debounce: false)
        #expect(app.entitySearchError == nil)
        #expect(app.displayedEntitySearchResults.contains { $0.bangumiID == 5119 })
    }

    @Test func simplifiedVoiceActorQueryFallsBackToJapaneseKanjiAndUnfilteredSearch() async throws {
        let transport = MockEntitySearchTransport { request in
            let url = request.url!
            guard url.path.contains("/v0/search/persons"),
                  let body = request.httpBody,
                  let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
                  let keyword = json["keyword"] as? String else {
                return Self.jsonResponse(url: url, object: ["total": 0, "data": []])
            }
            let hasCareerFilter = (json["filter"] as? [String: Any])?["career"] != nil
            // Only match when queried with Japanese kanji and without strict seiyu career filter.
            if keyword == "早見沙織" && !hasCareerFilter {
                return Self.jsonResponse(url: url, object: [
                    "total": 1,
                    "data": [
                        [
                            "id": 4895,
                            "name": "早見沙織",
                            "name_cn": "早见沙织",
                            "type": 1,
                            "career": ["artist"],
                            "stat": ["collects": 4200, "comments": 80]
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

        app.searchScope = .voiceActors
        app.searchQuery = "早见沙织"
        await app.searchForCurrentScope(debounce: false)

        #expect(app.displayedEntitySearchResults.contains { $0.bangumiID == 4895 })
    }

    @Test func featuredIdleEntitiesIncludeDynamicArbitraryStudiosAndResolveLogos() async throws {
        let transport = MockEntitySearchTransport { request in
            Self.jsonResponse(url: request.url!, object: ["total": 0, "data": []])
        }
        let (suite, defaults, app) = makeApp(transport: transport)
        defer {
            app.catalogDB.clear()
            app.contentStore.clear()
            defaults.removePersistentDomain(forName: suite)
        }

        let customStudioID = 35711
        let sampleSubject = try #require(app.library.subjects.first)
        app.catalogSubjects[sampleSubject.id] = sampleSubject
        app.catalogPopular = [sampleSubject.id]
        app.staffCredits[sampleSubject.id] = [
            CatalogCredit(
                id: customStudioID,
                name: "Studio KAI",
                type: 2,
                relation: "动画制作",
                images: .init(large: "https://lain.bgm.tv/pic/crt/l/kai.jpg")
            )
        ]
        let tmdbLogo = URL(string: "https://image.tmdb.org/t/p/w780/studiokai.png")!
        app.studioLogoOverrides[customStudioID] = tmdbLogo

        let featured = app.featuredIdleSearchEntities(studioLimit: 6, creatorLimit: 6, rotationSeed: 0)
        let kai = try #require(featured.first { $0.bangumiID == customStudioID })
        #expect(kai.isStudio)
        #expect(kai.imageURL == tmdbLogo)
        #expect(app.studioLogoCandidateURLs(for: kai).first == tmdbLogo)

        let shuffled = app.featuredIdleSearchEntities(studioLimit: 6, creatorLimit: 6, rotationSeed: 1)
        #expect(featured.map(\.id) != shuffled.map(\.id))
    }

    @Test func featuredIdleEntitiesOmitAvatarlessDynamicCreatorsAndLogolessStudios() async throws {
        let transport = MockEntitySearchTransport { request in
            Self.jsonResponse(url: request.url!, object: ["total": 0, "data": []])
        }
        let (suite, defaults, app) = makeApp(transport: transport)
        defer {
            app.catalogDB.clear()
            app.contentStore.clear()
            defaults.removePersistentDomain(forName: suite)
        }

        let sampleSubject = try #require(app.library.subjects.first)
        app.catalogSubjects[sampleSubject.id] = sampleSubject
        app.catalogPopular = [sampleSubject.id]
        app.staffCredits[sampleSubject.id] = [
            CatalogCredit(id: 90101, name: "反田誠二", type: 1, relation: "监督", images: nil),
            CatalogCredit(
                id: 90102,
                name: "有照监督",
                type: 1,
                relation: "监督",
                images: .init(large: "https://lain.bgm.tv/pic/crt/l/director.jpg")
            ),
            CatalogCredit(id: 90201, name: "无标制作委员会", type: 2, relation: "制作", images: nil)
        ]

        let featured = app.featuredIdleSearchEntities(studioLimit: 6, creatorLimit: 6, rotationSeed: 0)
        #expect(!featured.contains { $0.bangumiID == 90101 })
        #expect(!featured.contains { $0.bangumiID == 90201 })
        #expect(featured.contains { $0.bangumiID == 90102 })
        #expect(featured.allSatisfy { $0.imageURL != nil })
    }

    @Test func aiSearchExpandsNicknameGroundsRealVoiceActorAndCachesResult() async throws {
        let expandCalls = AttemptCounter()
        let transport = MockEntitySearchTransport { request in
            let url = request.url!
            if url.path.contains("/v0/search/persons"),
               let body = request.httpBody,
               let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
               let keyword = json["keyword"] as? String,
               keyword.contains("花澤香菜") || keyword.contains("花泽香菜") {
                return Self.jsonResponse(url: url, object: [
                    "total": 1,
                    "data": [
                        [
                            "id": 4765,
                            "name": "花澤香菜",
                            "name_cn": "花泽香菜",
                            "type": 1,
                            "career": ["seiyu"],
                            "stat": ["collects": 8800, "comments": 200]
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

        app.ai.searchExpanderOverride = { query, _ in
            _ = expandCalls.next()
            return AISearchExpansion(
                summary: "「\(query)」→ 声优花泽香菜",
                candidates: [
                    AISearchCandidate(kind: .voiceActor, queries: ["花澤香菜", "花泽香菜"], reason: "知名昵称")
                ]
            )
        }

        // Disabled by default -> no-op.
        app.searchScope = .all
        app.searchQuery = "兵库北"
        await app.searchWithAI(scope: .all, debounce: false)
        #expect(app.displayedAISearchResults.isEmpty)
        #expect(expandCalls.value == 0)

        // Enable AI search -> expands nickname and grounds real Bangumi person #4765.
        app.ai.aiSearchEnabled = true
        await app.searchWithAI(scope: .all, debounce: false)
        #expect(expandCalls.value == 1)
        #expect(app.aiSearchSummary == "「兵库北」→ 声优花泽香菜")
        #expect(app.displayedAISearchResults.count == 1)
        #expect(app.displayedAISearchResults.first?.entity?.bangumiID == 4765)
        #expect(app.displayedAISearchResults.first?.reason == "知名昵称")

        // Second search for the same query hits 7-day cache (zero extra model calls).
        app.completedAISearchKey = ""
        await app.searchWithAI(scope: .all, debounce: false)
        #expect(expandCalls.value == 1)
        #expect(app.ai.aiSearchCacheCount == 1)

        // Explicit revalidate bypasses cache (e.g. user presses Return or taps retry).
        await app.searchWithAI(scope: .all, revalidate: true, debounce: false)
        #expect(expandCalls.value == 2)
    }

    @Test func aiSearchReportsErrorWhenAllGroundingLookupsFail() async throws {
        let transport = MockEntitySearchTransport { _ in
            throw URLError(.timedOut)
        }
        let (suite, defaults, app) = makeApp(transport: transport)
        defer {
            app.catalogDB.clear()
            app.contentStore.clear()
            defaults.removePersistentDomain(forName: suite)
        }

        app.ai.searchExpanderOverride = { query, _ in
            AISearchExpansion(
                summary: "「\(query)」→《擅长捉弄的高木同学》取景地",
                candidates: [
                    AISearchCandidate(
                        kind: .subject,
                        queries: ["からかい上手の高木さん", "擅长捉弄的高木同学"],
                        reason: "取景地"
                    )
                ]
            )
        }

        app.ai.aiSearchEnabled = true
        app.searchScope = .all
        app.searchQuery = "小豆岛"
        await app.searchWithAI(scope: .all, debounce: false)

        #expect(app.displayedAISearchResults.isEmpty)
        #expect(app.aiSearchError == "目录核验暂时失败，请稍后重试。")
    }

    @Test func aiSearchGroundsPilgrimageLocationSubject() async throws {
        let transport = MockEntitySearchTransport { request in
            let url = request.url!
            if url.path.contains("/v0/search/subjects"),
               let body = request.httpBody,
               let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
               let keyword = json["keyword"] as? String,
               keyword.contains("高木") {
                return Self.jsonResponse(url: url, object: [
                    "total": 1,
                    "data": [
                        [
                            "id": 219200,
                            "type": 2,
                            "name": "からかい上手の高木さん",
                            "name_cn": "擅长捉弄的高木同学",
                            "summary": "以香川县小豆岛为舞台的校园日常动画。",
                            "rating": ["score": 7.7, "total": 9800]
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

        app.ai.searchExpanderOverride = { query, _ in
            AISearchExpansion(
                summary: "「\(query)」→《擅长捉弄的高木同学》主要取景地",
                candidates: [
                    AISearchCandidate(
                        kind: .subject,
                        queries: ["からかい上手の高木さん", "擅长捉弄的高木同学"],
                        reason: "取景地"
                    )
                ]
            )
        }

        app.ai.aiSearchEnabled = true
        app.searchScope = .all
        app.searchQuery = "小豆岛"
        await app.searchWithAI(scope: .all, debounce: false)

        #expect(app.aiSearchError == nil)
        #expect(app.displayedAISearchResults.count == 1)
        #expect(app.displayedAISearchResults.first?.subject?.id == "bgm-219200")
        #expect(app.displayedAISearchResults.first?.subject?.title == "擅长捉弄的高木同学")
        #expect(app.displayedAISearchResults.first?.reason == "取景地")
    }

    @Test(
        "Live end-to-end AI search associative recall + Bangumi grounding (opt-in via DOKI_LIVE_AGENT_TEST=1)",
        .enabled(if: ProcessInfo.processInfo.environment["DOKI_LIVE_AGENT_TEST"] == "1")
    )
    func liveAISearchPilgrimageAndAssociativeQueries() async throws {
        guard let apiKey = ProcessInfo.processInfo.environment["DEEPSEEK_API_KEY"]?.trimmingCharacters(in: .whitespacesAndNewlines),
              !apiKey.isEmpty else {
            Issue.record("DEEPSEEK_API_KEY is required when DOKI_LIVE_AGENT_TEST=1")
            return
        }

        let suite = "doki.ai.search.live.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let app = AppModel(
            defaults: defaults,
            environment: .testing(credentials: InMemoryCredentialStore())
        )
        defer {
            app.catalogDB.clear()
            app.contentStore.clear()
            defaults.removePersistentDomain(forName: suite)
        }
        app.usesFixtures = false
        app.ai.selectProvider(.deepseek)
        app.ai.updateActiveProfile { profile in
            profile.modelID = "deepseek-flash"
            profile.thinkingEnabled = true
        }
        _ = app.ai.saveAPIKey(apiKey, for: app.ai.activeProfile)
        app.ai.aiSearchEnabled = true

        let cases: [(query: String, expectedTokens: [String])] = [
            ("小豆岛", ["高木"]),
            ("大洗", ["少女与战车", "ガールズ&パンツァー"]),
            ("秩父", ["未闻花名", "那朵花", "あの日見た花の名前"]),
            ("红莲华", ["鬼灭", "鬼滅"]),
            ("兵库北", ["花泽香菜", "花澤香菜"])
        ]

        for item in cases {
            app.searchScope = .all
            app.searchQuery = item.query
            await app.searchWithAI(scope: .all, revalidate: true, debounce: false)
            let titles = app.displayedAISearchResults.map { result in
                result.subject?.title ?? result.entity?.displayName ?? ""
            }
            let summary = app.aiSearchSummary ?? ""
            print("LIVE_AI_SEARCH query=\(item.query) summary=\(summary) titles=\(titles) error=\(app.aiSearchError ?? "nil")")
            #expect(app.aiSearchError == nil, "AI search error for \(item.query): \(app.aiSearchError ?? "")")
            #expect(!app.displayedAISearchResults.isEmpty, "Expected grounded results for \(item.query)")
            let combined = (titles + [summary]).joined(separator: " ")
            let matched = item.expectedTokens.contains { combined.localizedCaseInsensitiveContains($0) }
            #expect(matched, "Expected one of \(item.expectedTokens) in \(combined)")
        }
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

private final class AttemptCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    func next() -> Int {
        lock.lock()
        defer { lock.unlock() }
        count += 1
        return count
    }

    var value: Int {
        lock.lock()
        defer { lock.unlock() }
        return count
    }
}
