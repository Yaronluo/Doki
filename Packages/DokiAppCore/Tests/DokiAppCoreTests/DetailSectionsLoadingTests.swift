import Foundation
import Testing
@testable import DokiAppCore
import DokiCore
import DokiPlayback

@MainActor
@Suite("Detail Two-Stage Coalesced Loading", .serialized)
struct DetailSectionsLoadingTests {
    private static var sharedResourcesURL: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("App/SharedResources", isDirectory: true)
    }

    private func makeModel() -> (suite: String, defaults: UserDefaults, model: AppModel) {
        let suite = "com.doki.detail.loading.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let env = PlatformEnvironment.testing(
            credentials: InMemoryCredentialStore(),
            resourceDirectory: Self.sharedResourcesURL
        )
        let model = AppModel(defaults: defaults, environment: env)
        model.usesFixtures = false
        model.bangumiRouteMode = .official
        return (suite, defaults, model)
    }

    private func makeSubject(id: Int = 7100, genres: [String] = ["奇幻", "冒险"]) -> Subject {
        Subject(
            id: "bgm-\(id)",
            bgmSubjectId: id,
            title: "测试作品 \(id)",
            originalTitle: "Test \(id)",
            tagline: "",
            synopsis: "测试简介",
            year: 2024,
            season: "TV",
            genres: genres,
            posterAsset: nil,
            backdropAsset: nil,
            accentHex: "#FB7299",
            rating: 8.6,
            totalEpisodes: 12,
            weekday: 1,
            broadcastTime: "",
            followState: .watching,
            updateState: .available,
            isSeasonPick: false,
            posterURL: URL(string: "https://lain.bgm.tv/pic/cover/l/aa/bb/\(id).jpg"),
            airDate: "2024-04-01"
        )
    }

    @Test("Frame 0 stays loadingInitial, coalesces secondary sections without waiting on slow TMDB stills, and opens instantaneously on revisit")
    func twoStageRevealDoesNotBlockOnSlowEpisodeStills() async throws {
        let (suite, defaults, model) = makeModel()
        defer {
            model.catalogDB.clear()
            model.contentStore.clear()
            defaults.removePersistentDomain(forName: suite)
        }
        let subject = makeSubject(id: 7101)
        model.catalogSubjects[subject.id] = subject
        #expect(model.detailLowerSectionsState(for: subject.id) == .loadingInitial)

        actor FastBangumiTransport: BangumiTransport {
            func send(_ request: URLRequest) async throws -> BangumiHTTPResult {
                let path = request.url?.path ?? ""
                let body: String
                if path == "/v0/subjects/7101" {
                    body = #"{"id":7101,"type":2,"name":"Test 7101","name_cn":"测试作品 7101","summary":"详细简介","eps":12}"#
                } else if path == "/v0/episodes" {
                    body = #"{"total":1,"limit":100,"offset":0,"data":[{"id":91001,"sort":1,"ep":1,"name":"第一话","name_cn":"第一话","duration":"00:24:00"}]}"#
                } else if path == "/v0/subjects/7101/characters" {
                    body = #"[{"id":501,"name":"主角","type":1,"relation":"主角","actors":[{"id":601,"name":"声优A"}]}]"#
                } else if path == "/v0/subjects/7101/persons" {
                    body = #"[{"id":701,"name":"京都动画","type":2,"relation":"动画制作"}]"#
                } else if path == "/p1/subjects/7101/comments" {
                    body = #"{"total":1,"data":[{"id":11,"user":{"username":"u1","nickname":"观众1"},"rate":9,"comment":"很好看","updatedAt":1700000000}]}"#
                } else if path == "/v0/subjects/7101/subjects" {
                    body = #"[]"#
                } else if path == "/p1/subjects/7101/recs" {
                    body = #"{"total":0,"data":[]}"#
                } else {
                    body = #"{"total":0,"data":[]}"#
                }
                return BangumiHTTPResult(data: Data(body.utf8), statusCode: 200, headers: ["content-type": "application/json"])
            }
        }
        model.cachedCatalogClient = (
            "direct|\(model.bangumiRouteMode.rawValue)|\(model.bangumiCustomRoot)",
            CatalogClient(
                routePolicy: .init(configuration: .init(mode: .official), transport: FastBangumiTransport()),
                cacheIdentity: UUID().uuidString
            )
        )

        // Slow TMDB (600ms) must NOT delay lower sections from settling.
        let tvID = 830_000_000 + Int.random(in: 1...89_999_999)
        let mapped = try #require(ArtworkMapParser.parse(
            "# bangumi-tmdb-map v1\n7101\ttv/\(tvID)\t/Hero.jpg\ttv/\(tvID)\tauto\t1:S1E1\n"
        )[7101])
        model.directTMDB = DirectTMDBClient(token: "synthetic", http: DirectHTTP { request, _ in
            try? await Task.sleep(for: .milliseconds(600))
            let path = request.url?.path ?? ""
            if path == "/3/tv/\(tvID)" {
                return .init(data: Data(#"{"name":"Test","overview":"TMDB","status":"Ended","seasons":[]}"#.utf8), status: 200, url: request.url!)
            }
            if path == "/3/tv/\(tvID)/season/1" {
                return .init(data: Data(#"{"season_number":1,"episodes":[{"episode_number":1,"name":"Ep1","still_path":"/S1E1.jpg"}]}"#.utf8), status: 200, url: request.url!)
            }
            if path == "/3/tv/\(tvID)/images" {
                return .init(data: Data(#"{"backdrops":[],"posters":[]}"#.utf8), status: 200, url: request.url!)
            }
            throw URLError(.badURL)
        }, artworkMap: { id in id == 7101 ? mapped : nil })

        let loadTask = Task { await model.loadDetailPage(subject.id) }
        try await Task.sleep(for: .milliseconds(250))

        // By 250ms, all Bangumi secondary sections are ready even though TMDB stills take 600ms.
        #expect(model.detailLowerSectionsState(for: subject.id) == .ready(isLoadingMore: false))
        #expect(model.characterCredits[subject.id]?.count == 1)
        #expect(model.comments(for: subject.id).count == 1)

        await loadTask.value
        #expect(model.detailLowerSectionsState(for: subject.id) == .ready(isLoadingMore: false))
        #expect(model.detailLowerSettledIdentities[subject.id] == model.catalogReadIdentity)
    }

    @Test("Aggregation window opens after timeout for slow stragglers with isLoadingMore, then finishes cleanly")
    func aggregationWindowAndStragglerIndicator() async throws {
        let (suite, defaults, model) = makeModel()
        defer {
            model.catalogDB.clear()
            model.contentStore.clear()
            defaults.removePersistentDomain(forName: suite)
        }
        model.detailLowerAggregationWindow = .milliseconds(80)
        let subject = makeSubject(id: 7102)
        model.catalogSubjects[subject.id] = subject

        actor SlowSeriesTransport: BangumiTransport {
            func send(_ request: URLRequest) async throws -> BangumiHTTPResult {
                let path = request.url?.path ?? ""
                if path == "/v0/subjects/7102/subjects" {
                    try await Task.sleep(for: .milliseconds(260))
                    return BangumiHTTPResult(data: Data("[]".utf8), statusCode: 200, headers: ["content-type": "application/json"])
                }
                let body: String
                switch path {
                case "/v0/subjects/7102":
                    body = #"{"id":7102,"type":2,"name":"Test 7102","name_cn":"慢系列测试","eps":12}"#
                case "/v0/episodes":
                    body = #"{"total":1,"limit":100,"offset":0,"data":[{"id":92001,"sort":1,"ep":1,"name":"Ep1","duration":"00:24:00"}]}"#
                case "/v0/subjects/7102/characters":
                    body = #"[{"id":502,"name":"角色B","type":1,"relation":"主角"}]"#
                case "/v0/subjects/7102/persons":
                    body = #"[]"#
                case "/p1/subjects/7102/comments":
                    body = #"{"total":0,"data":[]}"#
                default:
                    body = #"{"total":0,"data":[]}"#
                }
                return BangumiHTTPResult(data: Data(body.utf8), statusCode: 200, headers: ["content-type": "application/json"])
            }
        }
        model.cachedCatalogClient = (
            "direct|\(model.bangumiRouteMode.rawValue)|\(model.bangumiCustomRoot)",
            CatalogClient(
                routePolicy: .init(configuration: .init(mode: .official), transport: SlowSeriesTransport()),
                cacheIdentity: UUID().uuidString
            )
        )

        let task = Task { await model.loadDetailPage(subject.id) }
        try await Task.sleep(for: .milliseconds(160))

        // Window (80ms) already opened, while 260ms series relation is still in flight.
        #expect(model.detailLowerSectionsState(for: subject.id) == .ready(isLoadingMore: true))
        #expect(model.characterCredits[subject.id]?.count == 1)

        await task.value
        #expect(model.detailLowerSectionsState(for: subject.id) == .ready(isLoadingMore: false))
    }

    @Test("Wave-concurrent loadSeries preserves graph order and keeps failed queue head for retry")
    func waveConcurrentSeriesPreservesOrderAndRetry() async {
        let (suite, defaults, model) = makeModel()
        defer {
            model.catalogDB.clear()
            model.contentStore.clear()
            defaults.removePersistentDomain(forName: suite)
        }
        let root = makeSubject(id: 7201)
        model.catalogSubjects[root.id] = root

        actor GraphTransport: BangumiTransport {
            var failNode2 = true
            func clearFail() { failNode2 = false }
            func send(_ request: URLRequest) async throws -> BangumiHTTPResult {
                let path = request.url?.path ?? ""
                if path == "/v0/subjects/7202" || path == "/v0/subjects/7202/subjects" {
                    if failNode2 { throw URLError(.timedOut) }
                }
                let body: String
                switch path {
                case "/v0/subjects/7201":
                    body = #"{"id":7201,"type":2,"name":"S1","name_cn":"第一季","date":"2020-01-01"}"#
                case "/v0/subjects/7201/subjects":
                    body = #"[{"id":7202,"type":2,"name":"S2","relation":"续集"},{"id":7203,"type":2,"name":"Spin","relation":"衍生"}]"#
                case "/v0/subjects/7202":
                    body = #"{"id":7202,"type":2,"name":"S2","name_cn":"第二季","date":"2021-01-01"}"#
                case "/v0/subjects/7202/subjects":
                    body = #"[{"id":7204,"type":2,"name":"S3","relation":"续集"}]"#
                case "/v0/subjects/7203":
                    body = #"{"id":7203,"type":2,"name":"Spin","name_cn":"外传","date":"2022-01-01"}"#
                case "/v0/subjects/7203/subjects":
                    body = #"[]"#
                case "/v0/subjects/7204":
                    body = #"{"id":7204,"type":2,"name":"S3","name_cn":"第三季","date":"2023-01-01"}"#
                case "/v0/subjects/7204/subjects":
                    body = #"[]"#
                default:
                    body = #"[]"#
                }
                return BangumiHTTPResult(data: Data(body.utf8), statusCode: 200, headers: ["content-type": "application/json"])
            }
        }
        let transport = GraphTransport()
        model.cachedCatalogClient = (
            "direct|\(model.bangumiRouteMode.rawValue)|\(model.bangumiCustomRoot)",
            CatalogClient(
                routePolicy: .init(configuration: .init(mode: .official), transport: transport),
                cacheIdentity: UUID().uuidString
            )
        )

        await model.loadSeries(root.id)
        #expect(model.relatedErrors["series:\(root.id)"] != nil)
        #expect(model.subjectSeries[root.id]?.nextCandidate == .main(7202))

        await transport.clearFail()
        model.cachedCatalogClient = (
            "direct|\(model.bangumiRouteMode.rawValue)|\(model.bangumiCustomRoot)",
            CatalogClient(
                routePolicy: .init(configuration: .init(mode: .official), transport: transport),
                cacheIdentity: UUID().uuidString
            )
        )
        await model.loadSeries(root.id)
        #expect(model.relatedErrors["series:\(root.id)"] == nil)
        #expect(model.series(for: root.id).map(\.bgmSubjectId) == [7201, 7202, 7203, 7204])
        #expect(model.seasonSeries(for: root.id).map(\.bgmSubjectId) == [7201, 7202, 7204])
    }

    @Test("Concurrent loadRecommendations merges similar fallback when editorial < 6 and suppresses it when >= 6")
    func concurrentRecommendationsFallbackBehavior() async {
        let (suite, defaults, model) = makeModel()
        defer {
            model.catalogDB.clear()
            model.contentStore.clear()
            defaults.removePersistentDomain(forName: suite)
        }
        let sparseRoot = makeSubject(id: 7301, genres: ["奇幻"])
        let richRoot = makeSubject(id: 7302, genres: ["奇幻"])
        model.catalogSubjects[sparseRoot.id] = sparseRoot
        model.catalogSubjects[richRoot.id] = richRoot

        actor RecsTransport: BangumiTransport {
            func send(_ request: URLRequest) async throws -> BangumiHTTPResult {
                let path = request.url?.path ?? ""
                let query = request.url?.query ?? ""
                let body: String
                if path == "/p1/subjects/7301/recs" {
                    if query.contains("offset=0") {
                        body = #"{"total":12,"data":[{"subject":{"id":8101,"type":2,"name":"E1","nameCN":"编辑1"}}]}"#
                    } else {
                        body = #"{"total":12,"data":[{"subject":{"id":8102,"type":2,"name":"E2","nameCN":"编辑2"}}]}"#
                    }
                } else if path == "/p1/subjects/7302/recs" {
                    if query.contains("offset=0") {
                        body = #"{"total":14,"data":[{"subject":{"id":8201,"type":2,"name":"R1"}},{"subject":{"id":8202,"type":2,"name":"R2"}},{"subject":{"id":8203,"type":2,"name":"R3"}}]}"#
                    } else {
                        body = #"{"total":14,"data":[{"subject":{"id":8204,"type":2,"name":"R4"}},{"subject":{"id":8205,"type":2,"name":"R5"}},{"subject":{"id":8206,"type":2,"name":"R6"}},{"subject":{"id":8207,"type":2,"name":"R7"}}]}"#
                    }
                } else if path == "/v0/search/subjects" {
                    body = #"{"total":1,"data":[{"id":8999,"type":2,"name":"Fallback","name_cn":"相似兜底","rating":{"score":7.8,"total":500},"tags":[{"name":"奇幻","count":100}]}]}"#
                } else {
                    body = #"{"total":0,"data":[]}"#
                }
                return BangumiHTTPResult(data: Data(body.utf8), statusCode: 200, headers: ["content-type": "application/json"])
            }
        }
        model.cachedCatalogClient = (
            "direct|\(model.bangumiRouteMode.rawValue)|\(model.bangumiCustomRoot)",
            CatalogClient(
                routePolicy: .init(configuration: .init(mode: .official), transport: RecsTransport()),
                cacheIdentity: UUID().uuidString
            )
        )

        await model.loadRecommendations(sparseRoot.id)
        #expect(model.recommendations(for: sparseRoot.id).map(\.bgmSubjectId) == [8101, 8102, 8999])

        await model.loadRecommendations(richRoot.id)
        #expect(model.recommendations(for: richRoot.id).map(\.bgmSubjectId) == [8201, 8202, 8203, 8204, 8205, 8206, 8207])
    }
}
