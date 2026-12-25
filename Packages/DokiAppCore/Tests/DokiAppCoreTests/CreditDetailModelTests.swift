import Foundation
import Testing
@testable import DokiAppCore
import DokiCore

@MainActor
@Suite("Credit detail cast grouping")
struct CreditDetailModelTests {
    private static var sharedResourcesURL: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("App/SharedResources", isDirectory: true)
    }

    @Test("Shirogane keeps the two anime voice actors and excludes the live-action actor")
    func shiroganeCast() async throws {
        let suiteName = "com.doki.appcore.credit.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let model = AppModel(
            defaults: defaults,
            environment: PlatformEnvironment.testing(
                credentials: InMemoryCredentialStore(),
                resourceDirectory: Self.sharedResourcesURL
            )
        )
        model.usesFixtures = false
        model.bangumiRouteMode = .official
        model.cachedCatalogClient = (
            "direct|\(model.bangumiRouteMode.rawValue)|\(model.bangumiCustomRoot)",
            CatalogClient(
                routePolicy: .init(
                    configuration: .init(mode: .official),
                    transport: ShiroganeTransport()
                ),
                cacheIdentity: UUID().uuidString
            )
        )

        let detail = CreditDetailModel()
        await detail.load(model: model, id: 66900, character: true)

        #expect(detail.error == nil)
        #expect(detail.hasCastMetadata)
        #expect(detail.voiceActors.map(\.name) == ["古川慎", "大地葉"])
        #expect(detail.voiceActors.map(\.animeCount) == [7, 2])
        #expect(detail.liveActionActors.map(\.name) == ["平野紫耀"])
        #expect(detail.liveActionActors.map(\.liveActionCount) == [3])
        #expect(detail.actors.map(\.name).contains("平野紫耀"))
    }

    @Test("A proxy response without subject metadata keeps the legacy flat list")
    func legacyProxyFallback() async throws {
        let suiteName = "com.doki.appcore.credit.legacy.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let model = AppModel(
            defaults: defaults,
            environment: PlatformEnvironment.testing(
                credentials: InMemoryCredentialStore(),
                resourceDirectory: Self.sharedResourcesURL
            )
        )
        model.usesFixtures = false
        model.bangumiRouteMode = .official
        model.cachedCatalogClient = (
            "direct|\(model.bangumiRouteMode.rawValue)|\(model.bangumiCustomRoot)",
            CatalogClient(
                routePolicy: .init(
                    configuration: .init(mode: .official),
                    transport: LegacyProxyTransport()
                ),
                cacheIdentity: UUID().uuidString
            )
        )

        let detail = CreditDetailModel()
        await detail.load(model: model, id: 66900, character: true)

        #expect(detail.hasCastMetadata == false)
        #expect(detail.voiceActors.isEmpty)
        #expect(detail.liveActionActors.isEmpty)
        #expect(detail.actors.map(\.name) == ["大地葉", "古川慎", "平野紫耀"])
    }

    @Test("Same identity reload is idempotent and only force refetches")
    func idempotentReloadAndForceRefresh() async throws {
        let suiteName = "com.doki.appcore.credit.idempotent.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let model = AppModel(
            defaults: defaults,
            environment: PlatformEnvironment.testing(
                credentials: InMemoryCredentialStore(),
                resourceDirectory: Self.sharedResourcesURL
            )
        )
        model.usesFixtures = false
        model.bangumiRouteMode = .official
        let transport = CountingCreditTransport()
        model.cachedCatalogClient = (
            "direct|\(model.bangumiRouteMode.rawValue)|\(model.bangumiCustomRoot)",
            CatalogClient(
                routePolicy: .init(
                    configuration: .init(mode: .official),
                    transport: transport
                ),
                cacheIdentity: UUID().uuidString
            )
        )

        let detail = CreditDetailModel()
        await detail.load(model: model, id: 66900, character: true)
        let firstRequests = await transport.totalRequests
        let firstWorks = detail.works.map(\.id)
        #expect(firstRequests > 0)
        #expect(detail.error == nil)
        #expect(detail.detail?.id == 66900)
        #expect(!detail.loading)

        await detail.load(model: model, id: 66900, character: true)
        let secondRequests = await transport.totalRequests
        #expect(secondRequests == firstRequests)
        #expect(detail.detail?.id == 66900)
        #expect(detail.works.map(\.id) == firstWorks)
        #expect(!detail.loading)

        await detail.load(model: model, id: 66900, character: true, force: true)
        let forcedRequests = await transport.totalRequests
        #expect(forcedRequests > secondRequests)
        #expect(detail.detail?.id == 66900)
        #expect(detail.works.map(\.id) == firstWorks)
        #expect(!detail.loading)
    }

    @Test("Character load fetches actors concurrently with detail and works")
    func concurrentCharacterLoad() async throws {
        actor ConcurrentTransport: BangumiTransport {
            private var inFlightPaths: Set<String> = []
            private(set) var overlappedSubjectsAndPersons = false

            func send(_ request: URLRequest) async throws -> BangumiHTTPResult {
                let path = request.url?.path ?? ""
                inFlightPaths.insert(path)
                if inFlightPaths.contains("/v0/characters/66900/subjects"),
                   inFlightPaths.contains("/v0/characters/66900/persons") {
                    overlappedSubjectsAndPersons = true
                }
                if path == "/v0/characters/66900/subjects" || path == "/v0/characters/66900/persons" {
                    try await Task.sleep(for: .milliseconds(150))
                }
                inFlightPaths.remove(path)

                let payload: Any
                switch path {
                case "/v0/characters/66900":
                    payload = ["id": 66900, "name": "白銀御行", "summary": "测试角色"]
                case "/v0/characters/66900/subjects":
                    payload = [[
                        "id": 248175, "type": 2, "name": "かぐや様は告らせたい～天才たちの恋愛頭脳戦～",
                        "name_cn": "辉夜大小姐想让我告白", "image": NSNull()
                    ]]
                case "/v0/characters/66900/persons":
                    payload = ShiroganeTransport.rows
                default:
                    throw URLError(.badURL)
                }
                return BangumiHTTPResult(
                    data: try JSONSerialization.data(withJSONObject: payload),
                    statusCode: 200
                )
            }
        }

        let suiteName = "com.doki.appcore.credit.concurrent.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let model = AppModel(
            defaults: defaults,
            environment: PlatformEnvironment.testing(
                credentials: InMemoryCredentialStore(),
                resourceDirectory: Self.sharedResourcesURL
            )
        )
        let transport = ConcurrentTransport()
        model.usesFixtures = false
        model.bangumiRouteMode = .official
        model.cachedCatalogClient = (
            "direct|\(model.bangumiRouteMode.rawValue)|\(model.bangumiCustomRoot)",
            CatalogClient(
                routePolicy: .init(
                    configuration: .init(mode: .official),
                    transport: transport
                ),
                cacheIdentity: UUID().uuidString
            )
        )

        let detail = CreditDetailModel()
        await detail.load(model: model, id: 66900, character: true)

        let overlapped = await transport.overlappedSubjectsAndPersons
        #expect(overlapped)
        #expect(detail.error == nil)
        #expect(detail.works.count == 1)
        #expect(detail.voiceActors.map(\.name) == ["古川慎", "大地葉"])
    }

    @Test("Person load aggregates multi-role staff, enriches dates/scores, and builds chronological timeline")
    func personRoleAggregationAndTimeline() async throws {
        actor DirectorTransport: BangumiTransport {
            func send(_ request: URLRequest) async throws -> BangumiHTTPResult {
                let path = request.url?.path ?? ""
                let payload: Any
                switch path {
                case "/v0/persons/2064":
                    payload = [
                        "id": 2064,
                        "name": "新海誠",
                        "summary": "日本动画导演与编剧。",
                        "career": ["director", "writer", "producer"]
                    ]
                case "/v0/persons/2064/subjects":
                    payload = [
                        ["id": 362577, "type": 2, "name": "すずめの戸締まり", "name_cn": "铃芽之旅", "staff": "脚本"],
                        ["id": 362577, "type": 2, "name": "すずめの戸締まり", "name_cn": "铃芽之旅", "staff": "导演"],
                        ["id": 362577, "type": 2, "name": "すずめの戸締まり", "name_cn": "铃芽之旅", "staff": "原作"],
                        ["id": 269235, "type": 2, "name": "天気の子", "name_cn": "天气之子", "staff": "导演"],
                        ["id": 160209, "type": 2, "name": "君の名は。", "name_cn": "你的名字。", "staff": "原作"],
                        ["id": 927, "type": 2, "name": "秒速5センチメートル", "name_cn": "秒速5厘米", "staff": "分镜"]
                    ]
                case "/v0/persons/2064/characters":
                    payload = []
                case "/v0/subjects/362577":
                    payload = [
                        "id": 362577, "type": 2, "name": "すずめの戸締まり", "name_cn": "铃芽之旅",
                        "date": "2022-11-11", "platform": "剧场版",
                        "rating": ["score": 7.6], "tags": [["name": "奇幻"], ["name": "公路"]]
                    ]
                case "/v0/subjects/269235":
                    payload = [
                        "id": 269235, "type": 2, "name": "天気の子", "name_cn": "天气之子",
                        "date": "2019-07-19", "platform": "剧场版",
                        "rating": ["score": 7.3], "tags": [["name": "恋爱"], ["name": "奇幻"]]
                    ]
                case "/v0/subjects/160209":
                    payload = [
                        "id": 160209, "type": 2, "name": "君の名は。", "name_cn": "你的名字。",
                        "date": "2016-08-26", "platform": "剧场版",
                        "rating": ["score": 8.4], "tags": [["name": "恋爱"], ["name": "奇幻"]]
                    ]
                case "/v0/subjects/927":
                    payload = [
                        "id": 927, "type": 2, "name": "秒速5センチメートル", "name_cn": "秒速5厘米",
                        "date": "2007-03-03", "platform": "剧场版",
                        "rating": ["score": 8.0], "tags": [["name": "恋爱"], ["name": "写实"]]
                    ]
                default:
                    throw URLError(.badURL)
                }
                return BangumiHTTPResult(
                    data: try JSONSerialization.data(withJSONObject: payload),
                    statusCode: 200
                )
            }
        }

        let suiteName = "com.doki.appcore.credit.director.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let model = AppModel(
            defaults: defaults,
            environment: PlatformEnvironment.testing(
                credentials: InMemoryCredentialStore(),
                resourceDirectory: Self.sharedResourcesURL
            )
        )
        model.usesFixtures = false
        model.bangumiRouteMode = .official
        model.followOverrides["bgm-160209"] = .completed
        model.cachedCatalogClient = (
            "direct|\(model.bangumiRouteMode.rawValue)|\(model.bangumiCustomRoot)",
            CatalogClient(
                routePolicy: .init(
                    configuration: .init(mode: .official),
                    transport: DirectorTransport()
                ),
                cacheIdentity: UUID().uuidString
            )
        )

        let detail = CreditDetailModel()
        await detail.load(model: model, id: 2064, character: false)

        // Wait briefly for bounded background enrichment to merge real air dates & scores.
        for _ in 0..<25 where detail.isEnrichingMetadata {
            try await Task.sleep(for: .milliseconds(25))
        }

        #expect(detail.error == nil)
        #expect(detail.localizedCareers == ["导演", "编剧", "制片人"])
        #expect(detail.roles(for: "bgm-362577") == ["导演", "原作", "脚本"])
        #expect(detail.roleSummary(for: "bgm-362577") == "导演 · 原作 · 脚本")
        #expect(detail.availableRoleFilters.contains("导演"))
        #expect(detail.availableRoleFilters.contains("原作"))

        let newest = detail.timelineEntries(model: model)
        #expect(newest.map(\.subject.id) == ["bgm-362577", "bgm-269235", "bgm-160209", "bgm-927"])
        #expect(newest.first?.dateParts.yearLabel == "2022")
        #expect(newest.first?.dateParts.monthLabel == "11月")
        #expect(newest.first?.showYearLabel == true)
        #expect(detail.cardSubtitle(for: newest[0].subject) == "2022 · 导演 / 原作")

        detail.sortMode = .rating
        let byRating = detail.timelineEntries(model: model)
        #expect(byRating.first?.subject.id == "bgm-160209")

        // Popularity sort ranks by Bangumi follower count (`collected + watching + wish`, fallback `ratingCount`).
        var popularWorks = detail.works
        for idx in popularWorks.indices {
            switch popularWorks[idx].id {
            case "bgm-927":
                popularWorks[idx].statistics = SubjectStatistics(rank: 200, ratingCount: 15000, distribution: [:], watching: 1000, wish: 4000, collected: 40000)
            case "bgm-160209":
                popularWorks[idx].statistics = SubjectStatistics(rank: 80, ratingCount: 30000, distribution: [:], watching: 2000, wish: 8000, collected: 85000)
            case "bgm-362577":
                popularWorks[idx].statistics = SubjectStatistics(rank: 500, ratingCount: 10000, distribution: [:], watching: 500, wish: 1500, collected: 18000)
            default:
                popularWorks[idx].statistics = SubjectStatistics(rank: nil, ratingCount: 5000, distribution: [:], watching: 100, wish: 400, collected: 4500)
            }
        }
        detail.works = popularWorks
        detail.sortMode = .popularity
        let byPopularity = detail.timelineEntries(model: model)
        #expect(byPopularity.map(\.subject.id) == ["bgm-160209", "bgm-927", "bgm-362577", "bgm-269235"])
        #expect(detail.timelineYearGroups(model: model).first?.yearLabel == "按追番人数")

        detail.roleFilter = "导演"
        #expect(detail.filteredWorks(model: model).map(\.id) == ["bgm-362577", "bgm-269235"])

        detail.roleFilter = nil
        detail.watchedOnly = true
        #expect(detail.filteredWorks(model: model).map(\.id) == ["bgm-160209"])
        #expect(detail.watchedCount(model: model) == 1)
    }

    @Test("Voice actor person load merges character voice roles with staff credits")
    func voiceActorPersonMergesCharacterAndStaffRoles() async throws {
        actor VoiceActorTransport: BangumiTransport {
            func send(_ request: URLRequest) async throws -> BangumiHTTPResult {
                let path = request.url?.path ?? ""
                let payload: Any
                switch path {
                case "/v0/persons/20701":
                    payload = [
                        "id": 20701,
                        "name": "富田美憂",
                        "summary": "日本女性声优、歌手。",
                        "type": 1,
                        "career": ["artist", "seiyu"]
                    ]
                case "/v0/persons/20701/subjects":
                    payload = [[
                        "id": 543360,
                        "type": 2,
                        "name": "上伊那ぼたん、酔へる姿は百合の花",
                        "name_cn": "上伊那牡丹，酒醉身姿似百合花般",
                        "image": "https://lain.bgm.tv/pic/cover/l/aa/bb/543360.jpg",
                        "staff": "主题歌演出"
                    ]]
                case "/v0/persons/20701/characters":
                    payload = [
                        [
                            "id": 133201, "name": "陸奥こまろ", "type": 1,
                            "subject_id": 554779, "subject_name": "生徒会にも穴はある！",
                            "subject_name_cn": "学生会也有洞！", "subject_type": 2, "staff": "主角"
                        ],
                        [
                            "id": 172740, "name": "北杜やえか", "type": 1,
                            "subject_id": 543360, "subject_name": "上伊那ぼたん、酔へる姿は百合の花",
                            "subject_name_cn": "上伊那牡丹，酒醉身姿似百合花般", "subject_type": 2, "staff": "主角"
                        ],
                        [
                            "id": 32679, "name": "土間大平", "type": 1,
                            "subject_id": 120187, "subject_name": "干物妹! うまるちゃん",
                            "subject_name_cn": "干物妹！小埋", "subject_type": 2, "staff": "主角"
                        ],
                        [
                            "id": 133202, "name": "学生会会长", "type": 1,
                            "subject_id": 554779, "subject_name": "生徒会にも穴はある！",
                            "subject_name_cn": "学生会也有洞！", "subject_type": 2, "staff": "主角"
                        ],
                        [
                            "id": 68273, "name": "砂塚あきら", "type": 1,
                            "subject_id": 35615, "subject_name": "アイドルマスター",
                            "subject_name_cn": "偶像大师", "subject_type": 4, "staff": "配角"
                        ],
                        [
                            "id": 99999, "name": "真人角色", "type": 1,
                            "subject_id": 999001, "subject_name": "真人剧",
                            "subject_name_cn": "真人剧", "subject_type": 6, "staff": "主演"
                        ]
                    ]
                case "/v0/subjects/554779":
                    payload = [
                        "id": 554779, "type": 2, "name": "生徒会にも穴はある！",
                        "name_cn": "学生会也有洞！", "date": "2026-10-04", "platform": "TV",
                        "rating": ["score": 7.8], "tags": [["name": "校园"], ["name": "漫画改"]]
                    ]
                case "/v0/subjects/543360":
                    payload = [
                        "id": 543360, "type": 2, "name": "上伊那ぼたん、酔へる姿は百合の花",
                        "name_cn": "上伊那牡丹，酒醉身姿似百合花般", "date": "2026-04-05", "platform": "TV",
                        "rating": ["score": 7.1], "tags": [["name": "百合"], ["name": "日常"]]
                    ]
                case "/v0/subjects/120187":
                    payload = [
                        "id": 120187, "type": 2, "name": "干物妹! うまるちゃん",
                        "name_cn": "干物妹！小埋", "date": "2015-07-09", "platform": "TV",
                        "rating": ["score": 7.5], "tags": [["name": "日常"]]
                    ]
                default:
                    throw URLError(.badURL)
                }
                return BangumiHTTPResult(
                    data: try JSONSerialization.data(withJSONObject: payload),
                    statusCode: 200
                )
            }
        }

        let suiteName = "com.doki.appcore.credit.voiceactor.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let model = AppModel(
            defaults: defaults,
            environment: PlatformEnvironment.testing(
                credentials: InMemoryCredentialStore(),
                resourceDirectory: Self.sharedResourcesURL
            )
        )
        model.usesFixtures = false
        model.bangumiRouteMode = .official
        model.cachedCatalogClient = (
            "direct|\(model.bangumiRouteMode.rawValue)|\(model.bangumiCustomRoot)",
            CatalogClient(
                routePolicy: .init(
                    configuration: .init(mode: .official),
                    transport: VoiceActorTransport()
                ),
                cacheIdentity: UUID().uuidString
            )
        )

        let detail = CreditDetailModel()
        await detail.load(model: model, id: 20701, character: false)
        for _ in 0..<25 where detail.isEnrichingMetadata {
            try await Task.sleep(for: .milliseconds(25))
        }

        #expect(detail.error == nil)
        #expect(detail.localizedCareers == ["音乐人", "声优"])
        #expect(detail.works.count == 3)
        #expect(Set(detail.works.map(\.id)) == ["bgm-554779", "bgm-543360", "bgm-120187"])
        #expect(detail.roles(for: "bgm-554779") == ["主角"])
        #expect(detail.roles(for: "bgm-543360") == ["主角", "主题歌演出"])
        #expect(detail.roleSummary(for: "bgm-543360") == "主角 · 主题歌演出")
        #expect(detail.availableRoleFilters.contains("主角"))
        #expect(detail.availableRoleFilters.contains("音乐 · 音响"))

        let timeline = detail.timelineEntries(model: model)
        #expect(timeline.map(\.subject.id) == ["bgm-554779", "bgm-543360", "bgm-120187"])
        #expect(timeline.first?.dateParts.yearLabel == "2026")
        #expect(timeline.first?.dateParts.monthLabel == "10月")
        #expect(timeline.first?.subject.rating == 7.8)
    }

    @Test("Person character lookup failure keeps staff-only works without error")
    func personCharactersFailureFallsBackToStaffWorks() async throws {
        actor StaffOnlyTransport: BangumiTransport {
            func send(_ request: URLRequest) async throws -> BangumiHTTPResult {
                let path = request.url?.path ?? ""
                let payload: Any
                switch path {
                case "/v0/persons/2064":
                    payload = ["id": 2064, "name": "新海誠", "summary": "导演", "type": 1]
                case "/v0/persons/2064/subjects":
                    payload = [[
                        "id": 927, "type": 2, "name": "秒速5センチメートル",
                        "name_cn": "秒速5厘米", "staff": "导演"
                    ]]
                case "/v0/persons/2064/characters":
                    throw URLError(.notConnectedToInternet)
                case "/v0/subjects/927":
                    payload = [
                        "id": 927, "type": 2, "name": "秒速5センチメートル",
                        "name_cn": "秒速5厘米", "date": "2007-03-03", "rating": ["score": 8.0]
                    ]
                default:
                    throw URLError(.badURL)
                }
                return BangumiHTTPResult(
                    data: try JSONSerialization.data(withJSONObject: payload),
                    statusCode: 200
                )
            }
        }

        let suiteName = "com.doki.appcore.credit.voiceactorfallback.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let model = AppModel(
            defaults: defaults,
            environment: PlatformEnvironment.testing(
                credentials: InMemoryCredentialStore(),
                resourceDirectory: Self.sharedResourcesURL
            )
        )
        model.usesFixtures = false
        model.bangumiRouteMode = .official
        model.cachedCatalogClient = (
            "direct|\(model.bangumiRouteMode.rawValue)|\(model.bangumiCustomRoot)",
            CatalogClient(
                routePolicy: .init(
                    configuration: .init(mode: .official),
                    transport: StaffOnlyTransport()
                ),
                cacheIdentity: UUID().uuidString
            )
        )

        let detail = CreditDetailModel()
        await detail.load(model: model, id: 2064, character: false)

        #expect(detail.error == nil)
        #expect(detail.works.map(\.id) == ["bgm-927"])
        #expect(detail.roles(for: "bgm-927") == ["导演"])
    }

    @Test("Background enrichment caps at 48 works and prioritizes newer subject IDs")
    func enrichmentCapsAndPrioritizesNewerSubjects() async throws {
        actor CapTransport: BangumiTransport {
            private(set) var subjectRequests: [Int] = []

            func send(_ request: URLRequest) async throws -> BangumiHTTPResult {
                let path = request.url?.path ?? ""
                let payload: Any
                switch path {
                case "/v0/persons/30001":
                    payload = ["id": 30001, "name": "高产声优", "summary": "", "type": 1, "career": ["seiyu"]]
                case "/v0/persons/30001/subjects":
                    payload = []
                case "/v0/persons/30001/characters":
                    payload = (880001...880050).map { subjectID in
                        [
                            "id": subjectID, "name": "角色\(subjectID)", "type": 1,
                            "subject_id": subjectID, "subject_name": "作品\(subjectID)",
                            "subject_name_cn": "作品\(subjectID)", "subject_type": 2, "staff": "配角"
                        ] as [String: Any]
                    }
                default:
                    if path.hasPrefix("/v0/subjects/"), let id = Int(path.split(separator: "/").last ?? "") {
                        subjectRequests.append(id)
                        payload = [
                            "id": id, "type": 2, "name": "作品\(id)", "name_cn": "作品\(id)",
                            "date": "2016-01-01", "rating": ["score": 7.0]
                        ]
                    } else {
                        throw URLError(.badURL)
                    }
                }
                return BangumiHTTPResult(
                    data: try JSONSerialization.data(withJSONObject: payload),
                    statusCode: 200
                )
            }
        }

        let suiteName = "com.doki.appcore.credit.voiceactorcap.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let model = AppModel(
            defaults: defaults,
            environment: PlatformEnvironment.testing(
                credentials: InMemoryCredentialStore(),
                resourceDirectory: Self.sharedResourcesURL
            )
        )
        model.usesFixtures = false
        model.bangumiRouteMode = .official
        let transport = CapTransport()
        model.cachedCatalogClient = (
            "direct|\(model.bangumiRouteMode.rawValue)|\(model.bangumiCustomRoot)",
            CatalogClient(
                routePolicy: .init(
                    configuration: .init(mode: .official),
                    transport: transport
                ),
                cacheIdentity: UUID().uuidString
            )
        )

        let detail = CreditDetailModel()
        await detail.load(model: model, id: 30001, character: false)
        for _ in 0..<60 where detail.isEnrichingMetadata {
            try await Task.sleep(for: .milliseconds(25))
        }

        #expect(detail.works.count == 50)
        #expect(detail.roles(for: "bgm-880001") == ["配角"])
        let initialRequested = await transport.subjectRequests
        #expect(initialRequested.count == 48)
        #expect(Set(initialRequested) == Set(880003...880050))
        #expect(initialRequested.contains(880001) == false)
        #expect(initialRequested.contains(880002) == false)
        #expect(detail.pendingEnrichmentCount == 2)
        #expect(detail.hasPendingEnrichment)

        // Scrolling into the un-enriched tail triggers the next bounded batch.
        let triggered = detail.enrichNextBatchIfNeeded(model: model, limit: 24)
        #expect(triggered)
        for _ in 0..<60 where detail.isEnrichingMetadata {
            try await Task.sleep(for: .milliseconds(25))
        }
        let allRequested = await transport.subjectRequests
        #expect(allRequested.count == 50)
        #expect(Set(allRequested) == Set(880001...880050))
        #expect(detail.pendingEnrichmentCount == 0)
        #expect(detail.hasPendingEnrichment == false)
    }

    @Test("Scroll enrichment does not loop on subjects that have no air date")
    func scrollEnrichmentSkipsTbdSubjects() async throws {
        actor TbdTransport: BangumiTransport {
            private(set) var subjectRequests = 0

            func send(_ request: URLRequest) async throws -> BangumiHTTPResult {
                let path = request.url?.path ?? ""
                let payload: Any
                switch path {
                case "/v0/persons/30002":
                    payload = ["id": 30002, "name": "待定角色声优", "summary": "", "type": 1]
                case "/v0/persons/30002/subjects":
                    payload = []
                case "/v0/persons/30002/characters":
                    payload = [[
                        "id": 990001, "name": "角色", "type": 1,
                        "subject_id": 990001, "subject_name": "未定档作品",
                        "subject_name_cn": "未定档作品", "subject_type": 2, "staff": "主角"
                    ] as [String: Any]]
                case "/v0/subjects/990001":
                    subjectRequests += 1
                    payload = [
                        "id": 990001, "type": 2, "name": "未定档作品",
                        "name_cn": "未定档作品", "date": NSNull(), "rating": NSNull()
                    ]
                default:
                    throw URLError(.badURL)
                }
                return BangumiHTTPResult(
                    data: try JSONSerialization.data(withJSONObject: payload),
                    statusCode: 200
                )
            }
        }

        let suiteName = "com.doki.appcore.credit.tbd.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let model = AppModel(
            defaults: defaults,
            environment: PlatformEnvironment.testing(
                credentials: InMemoryCredentialStore(),
                resourceDirectory: Self.sharedResourcesURL
            )
        )
        model.usesFixtures = false
        model.bangumiRouteMode = .official
        let transport = TbdTransport()
        model.cachedCatalogClient = (
            "direct|\(model.bangumiRouteMode.rawValue)|\(model.bangumiCustomRoot)",
            CatalogClient(
                routePolicy: .init(
                    configuration: .init(mode: .official),
                    transport: transport
                ),
                cacheIdentity: UUID().uuidString
            )
        )

        let detail = CreditDetailModel()
        await detail.load(model: model, id: 30002, character: false)
        for _ in 0..<25 where detail.isEnrichingMetadata {
            try await Task.sleep(for: .milliseconds(25))
        }

        #expect(detail.works.count == 1)
        #expect(detail.pendingEnrichmentCount == 0)
        #expect(detail.hasPendingEnrichment == false)
        #expect(detail.enrichNextBatchIfNeeded(model: model) == false)
        #expect(await transport.subjectRequests == 1)
    }

    @Test("Misclassified type-2 individual seiyuu still merges voiced anime")
    func misclassifiedTypeTwoSeiyuuMergesVoicedAnime() async throws {
        actor TypeTwoSeiyuuTransport: BangumiTransport {
            func send(_ request: URLRequest) async throws -> BangumiHTTPResult {
                let path = request.url?.path ?? ""
                let payload: Any
                switch path {
                case "/v0/persons/41073":
                    payload = [
                        "id": 41073,
                        "name": "梅田修一朗",
                        "summary": "日本男性声优。",
                        "type": 2,
                        "career": ["seiyu"]
                    ]
                case "/v0/persons/41073/subjects":
                    payload = [[
                        "id": 503675, "type": 3, "name": "「負けヒロインが多すぎる！」マケイン応援！カバーソングコレクション",
                        "name_cn": "败犬女主太多了！翻唱曲集", "staff": "艺术家"
                    ]]
                case "/v0/persons/41073/characters":
                    payload = [[
                        "id": 111327, "name": "温水和彦", "type": 1,
                        "subject_id": 464376, "subject_name": "負けヒロインが多すぎる！",
                        "subject_name_cn": "败犬女主太多了！", "subject_type": 2, "staff": "主角"
                    ]] as [[String: Any]]
                case "/v0/subjects/464376":
                    payload = [
                        "id": 464376, "type": 2, "name": "負けヒロインが多すぎる！",
                        "name_cn": "败犬女主太多了！", "date": "2024-07-13", "platform": "TV",
                        "rating": ["score": 8.0], "tags": [["name": "恋爱"], ["name": "校园"]]
                    ]
                default:
                    throw URLError(.badURL)
                }
                return BangumiHTTPResult(
                    data: try JSONSerialization.data(withJSONObject: payload),
                    statusCode: 200
                )
            }
        }

        let suiteName = "com.doki.appcore.credit.typetwo.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let model = AppModel(
            defaults: defaults,
            environment: PlatformEnvironment.testing(
                credentials: InMemoryCredentialStore(),
                resourceDirectory: Self.sharedResourcesURL
            )
        )
        model.usesFixtures = false
        model.bangumiRouteMode = .official
        model.cachedCatalogClient = (
            "direct|\(model.bangumiRouteMode.rawValue)|\(model.bangumiCustomRoot)",
            CatalogClient(
                routePolicy: .init(
                    configuration: .init(mode: .official),
                    transport: TypeTwoSeiyuuTransport()
                ),
                cacheIdentity: UUID().uuidString
            )
        )

        let detail = CreditDetailModel()
        await detail.load(model: model, id: 41073, character: false)
        for _ in 0..<25 where detail.isEnrichingMetadata {
            try await Task.sleep(for: .milliseconds(25))
        }

        #expect(detail.error == nil)
        #expect(detail.works.map(\.id) == ["bgm-464376"])
        #expect(detail.roles(for: "bgm-464376") == ["主角"])
        #expect(detail.works.first?.title == "败犬女主太多了！")
        #expect(detail.works.first?.rating == 8.0)
    }

    @Test("A persistently failing subject stops retrying after two attempts")
    func persistentSubjectFailureStopsRetrying() async throws {
        actor PartialFailureTransport: BangumiTransport {
            private(set) var badRequests = 0
            private(set) var goodRequests = 0

            func send(_ request: URLRequest) async throws -> BangumiHTTPResult {
                let path = request.url?.path ?? ""
                let payload: Any
                switch path {
                case "/v0/persons/30003":
                    payload = ["id": 30003, "name": "失败条目测试声优", "summary": "", "type": 1]
                case "/v0/persons/30003/subjects":
                    payload = []
                case "/v0/persons/30003/characters":
                    payload = [
                        [
                            "id": 991002, "name": "角色B", "type": 1,
                            "subject_id": 991002, "subject_name": "正常作品",
                            "subject_name_cn": "正常作品", "subject_type": 2, "staff": "主角"
                        ] as [String: Any],
                        [
                            "id": 991001, "name": "角色A", "type": 1,
                            "subject_id": 991001, "subject_name": "已删除作品",
                            "subject_name_cn": "已删除作品", "subject_type": 2, "staff": "配角"
                        ] as [String: Any]
                    ]
                case "/v0/subjects/991002":
                    goodRequests += 1
                    payload = [
                        "id": 991002, "type": 2, "name": "正常作品",
                        "name_cn": "正常作品", "date": "2024-01-01", "rating": ["score": 7.0]
                    ]
                case "/v0/subjects/991001":
                    badRequests += 1
                    throw URLError(.cannotParseResponse)
                default:
                    throw URLError(.badURL)
                }
                return BangumiHTTPResult(
                    data: try JSONSerialization.data(withJSONObject: payload),
                    statusCode: 200
                )
            }
        }

        let suiteName = "com.doki.appcore.credit.partialfailure.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let model = AppModel(
            defaults: defaults,
            environment: PlatformEnvironment.testing(
                credentials: InMemoryCredentialStore(),
                resourceDirectory: Self.sharedResourcesURL
            )
        )
        model.usesFixtures = false
        model.bangumiRouteMode = .official
        let transport = PartialFailureTransport()
        model.cachedCatalogClient = (
            "direct|\(model.bangumiRouteMode.rawValue)|\(model.bangumiCustomRoot)",
            CatalogClient(
                routePolicy: .init(
                    configuration: .init(mode: .official),
                    transport: transport
                ),
                cacheIdentity: UUID().uuidString
            )
        )

        let detail = CreditDetailModel()
        await detail.load(model: model, id: 30003, character: false)
        for _ in 0..<25 where detail.isEnrichingMetadata {
            try await Task.sleep(for: .milliseconds(25))
        }
        #expect(detail.pendingEnrichmentCount == 1)

        // First retry fails again; the second failure retires the broken subject.
        #expect(detail.enrichNextBatchIfNeeded(model: model))
        for _ in 0..<25 where detail.isEnrichingMetadata {
            try await Task.sleep(for: .milliseconds(25))
        }
        #expect(detail.pendingEnrichmentCount == 0)
        #expect(detail.enrichNextBatchIfNeeded(model: model) == false)
        // The second attempt is locally short-circuited by ResourceCache's 30s
        // failure backoff and counts toward retiring the broken subject.
        #expect(await transport.badRequests == 1)
        #expect(await transport.goodRequests == 1)
    }
}

private struct ShiroganeTransport: BangumiTransport {
    func send(_ request: URLRequest) async throws -> BangumiHTTPResult {
        let path = request.url?.path ?? ""
        let payload: Any
        switch path {
        case "/v0/characters/66900":
            payload = ["id": 66900, "name": "白銀御行", "summary": "测试角色"]
        case "/v0/characters/66900/subjects":
            payload = [[
                "id": 248175, "type": 2, "name": "かぐや様は告らせたい～天才たちの恋愛頭脳戦～",
                "name_cn": "辉夜大小姐想让我告白", "image": NSNull()
            ]]
        case "/v0/characters/66900/persons":
            payload = ShiroganeTransport.rows
        default:
            throw URLError(.badURL)
        }
        return BangumiHTTPResult(
            data: try JSONSerialization.data(withJSONObject: payload),
            statusCode: 200
        )
    }

    fileprivate static var rows: [[String: Any]] { [
        cast(10869, "大地葉", subject: 293049, type: 2),
        cast(10869, "大地葉", subject: 317614, type: 2),
        cast(12483, "古川慎", subject: 185359, type: 4),
        cast(12483, "古川慎", subject: 248175, type: 2),
        cast(12483, "古川慎", subject: 250372, type: 4),
        cast(12483, "古川慎", subject: 293049, type: 2),
        cast(12483, "古川慎", subject: 317613, type: 2),
        cast(12483, "古川慎", subject: 317614, type: 2),
        cast(12483, "古川慎", subject: 389474, type: 2),
        cast(12483, "古川慎", subject: 425211, type: 2),
        cast(12483, "古川慎", subject: 565802, type: 2),
        cast(34187, "平野紫耀", subject: 275397, type: 6),
        cast(34187, "平野紫耀", subject: 324629, type: 6),
        cast(34187, "平野紫耀", subject: 338079, type: 6)
    ] }

    fileprivate static func cast(_ id: Int, _ name: String, subject: Int, type: Int) -> [String: Any] {
        [
            "id": id, "name": name, "type": 1, "images": NSNull(),
            "subject_id": subject, "subject_name": "作品\(subject)",
            "subject_name_cn": "作品\(subject)", "subject_type": type, "staff": "主角"
        ]
    }
}

private actor CountingCreditTransport: BangumiTransport {
    private(set) var totalRequests = 0

    func send(_ request: URLRequest) async throws -> BangumiHTTPResult {
        totalRequests += 1
        let path = request.url?.path ?? ""
        let payload: Any
        switch path {
        case "/v0/characters/66900":
            payload = ["id": 66900, "name": "白銀御行", "summary": "测试角色"]
        case "/v0/characters/66900/subjects":
            payload = [[
                "id": 248175, "type": 2, "name": "かぐや様は告らせたい～天才たちの恋愛頭脳戦～",
                "name_cn": "辉夜大小姐想让我告白", "image": NSNull()
            ]]
        case "/v0/characters/66900/persons":
            payload = ShiroganeTransport.rows
        default:
            return BangumiHTTPResult(data: Data("{}".utf8), statusCode: 404)
        }
        return BangumiHTTPResult(
            data: try JSONSerialization.data(withJSONObject: payload),
            statusCode: 200
        )
    }
}

private struct LegacyProxyTransport: BangumiTransport {
    func send(_ request: URLRequest) async throws -> BangumiHTTPResult {
        let path = request.url?.path ?? ""
        let payload: Any
        switch path {
        case "/v0/characters/66900":
            payload = ["id": 66900, "name": "白銀御行", "summary": "测试角色"]
        case "/v0/characters/66900/subjects":
            payload = [[
                "id": 248175, "type": 2, "name": "かぐや様は告らせたい～天才たちの恋愛頭脳戦～",
                "name_cn": "辉夜大小姐想让我告白", "image": NSNull()
            ]]
        case "/v0/characters/66900/persons":
            payload = [
                ["id": 10869, "name": "大地葉", "images": NSNull()],
                ["id": 12483, "name": "古川慎", "images": NSNull()],
                ["id": 34187, "name": "平野紫耀", "images": NSNull()]
            ]
        default:
            throw URLError(.badURL)
        }
        return BangumiHTTPResult(
            data: try JSONSerialization.data(withJSONObject: payload),
            statusCode: 200
        )
    }
}
