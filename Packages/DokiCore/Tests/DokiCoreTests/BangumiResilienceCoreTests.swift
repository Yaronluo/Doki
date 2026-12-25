import Foundation
import Testing
@testable import DokiCore

private final class MutableClock: @unchecked Sendable {
    private let lock = NSLock()
    private var current: Date

    init(_ start: Date) { self.current = start }

    var now: Date { lock.withLock { current } }

    func advance(by seconds: TimeInterval) {
        lock.withLock { current = current.addingTimeInterval(seconds) }
    }
}

private final class CountingBangumiTransport: BangumiTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var _calls = 0
    private var handler: @Sendable (URLRequest) async throws -> BangumiHTTPResult

    init(_ handler: @escaping @Sendable (URLRequest) async throws -> BangumiHTTPResult) {
        self.handler = handler
    }

    var calls: Int { lock.withLock { _calls } }

    func setHandler(_ next: @escaping @Sendable (URLRequest) async throws -> BangumiHTTPResult) {
        lock.withLock { handler = next }
    }

    func send(_ request: URLRequest) async throws -> BangumiHTTPResult {
        let current = lock.withLock { () -> (@Sendable (URLRequest) async throws -> BangumiHTTPResult) in
            _calls += 1
            return handler
        }
        return try await current(request)
    }
}

@Suite("Bangumi resilience core: circuit breaker, bgmlist, multi-namespace Subject, TMDB fallback")
struct BangumiResilienceCoreTests {
    @Test("BangumiRoutePolicy opens global circuit after consecutive failures, fast-fails in 0ms, and closes on half-open probe recovery")
    func globalCircuitBreakerLifecycle() async throws {
        let clock = MutableClock(Date(timeIntervalSince1970: 1_750_000_000))
        let transport = CountingBangumiTransport { _ in
            throw URLError(.cannotConnectToHost)
        }
        let policy = BangumiRoutePolicy(
            configuration: BangumiRouteConfiguration(
                mode: .official,
                circuitFailureThreshold: 2,
                circuitInitialOpenDuration: 60,
                circuitMaxOpenDuration: 180
            ),
            transport: transport,
            clock: { clock.now }
        )

        let req = URLRequest(url: URL(string: "https://api.bgm.tv/calendar")!)
        // First failure: still closed
        do {
            _ = try await policy.send(req)
            Issue.record("Expected first failure")
        } catch {
            #expect(policy.circuitSnapshot.state == .closed)
            #expect(policy.circuitSnapshot.consecutiveFailures == 1)
        }
        #expect(transport.calls == 1)

        // Second failure: opens circuit
        do {
            _ = try await policy.send(req)
            Issue.record("Expected second failure")
        } catch {
            #expect(policy.circuitSnapshot.state == .open)
            #expect(policy.circuitSnapshot.isDegraded)
        }
        #expect(transport.calls == 2)

        // Third call during open window: 0ms fast-fail, does NOT touch transport
        do {
            _ = try await policy.send(req)
            Issue.record("Expected circuitOpen")
        } catch let err as BangumiRouteError {
            if case .circuitOpen = err {
                // expected
            } else {
                Issue.record("Unexpected BangumiRouteError: \(err)")
            }
        }
        #expect(transport.calls == 2)

        // Advance past 60s open window -> halfOpen probe succeeds -> circuit closes!
        clock.advance(by: 61)
        #expect(policy.circuitSnapshot.state == .halfOpen)
        transport.setHandler { _ in
            BangumiHTTPResult(data: Data("[]".utf8), statusCode: 200, headers: ["content-type": "application/json"])
        }
        let recovered = try await policy.send(req)
        #expect(recovered.statusCode == 200)
        #expect(transport.calls == 3)
        #expect(policy.circuitSnapshot.state == .closed)
        #expect(!policy.circuitSnapshot.isDegraded)
    }

    @Test("Slow POST /v0/search failures isolate into search circuit without tripping catalog or studio reads")
    func searchCircuitIsolationPreservesCatalogReads() async throws {
        let clock = MutableClock(Date(timeIntervalSince1970: 1_750_000_000))
        let transport = CountingBangumiTransport { request in
            if request.url?.path.hasPrefix("/v0/search/") == true {
                throw URLError(.timedOut)
            }
            return BangumiHTTPResult(data: Data("[]".utf8), statusCode: 200, headers: ["content-type": "application/json"])
        }
        let policy = BangumiRoutePolicy(
            configuration: BangumiRouteConfiguration(
                mode: .official,
                circuitFailureThreshold: 2,
                circuitInitialOpenDuration: 25,
                circuitMaxOpenDuration: 90
            ),
            transport: transport,
            clock: { clock.now }
        )

        var searchReq = URLRequest(url: URL(string: "https://api.bgm.tv/v0/search/subjects?limit=10")!)
        searchReq.httpMethod = "POST"
        searchReq.httpBody = Data(#"{"keyword":"test"}"#.utf8)

        // Trip the search circuit twice
        for _ in 0..<2 {
            _ = try? await policy.send(searchReq)
        }
        // Third search fast-fails in 0ms
        do {
            _ = try await policy.send(searchReq)
            Issue.record("Expected search circuit open")
        } catch let err as BangumiRouteError {
            guard case .circuitOpen = err else {
                Issue.record("Unexpected error: \(err)")
                return
            }
        }
        #expect(transport.calls == 2)

        // Catalog circuit remains closed and studio personWorks succeeds normally!
        #expect(policy.circuitSnapshot.state == .closed)
        let studioReq = URLRequest(url: URL(string: "https://api.bgm.tv/v0/persons/48406/subjects")!)
        let studioResp = try await policy.send(studioReq)
        #expect(studioResp.statusCode == 200)
        #expect(transport.calls == 3)
    }

    @Test("BgmlistSchedule parses full on-air entries with zh-Hans titles, aliases, platforms, and filters ended items")
    func bgmlistOnAirEntries() throws {
        let json = """
        {
          "items": [
            {
              "title": "葬送のフリーレン",
              "titleTranslate": {
                "zh-Hans": ["葬送的芙莉莲"],
                "en": ["Frieren: Beyond Journey's End"]
              },
              "type": "tv",
              "begin": "2026-10-02T14:00:00.000Z",
              "broadcast": "R/2026-10-02T14:00:00.000Z/P7D",
              "sites": [{"site": "bangumi", "id": "400602"}]
            },
            {
              "title": "Ended Show",
              "type": "tv",
              "broadcast": "R/2025-01-01T14:00:00.000Z/P7D",
              "end": "2025-04-01T00:00:00.000Z",
              "sites": [{"site": "bangumi", "id": "999999"}]
            }
          ]
        }
        """
        let schedule = try JSONDecoder().decode(BgmlistSchedule.self, from: Data(json.utf8))
        let now = ISO8601DateFormatter().date(from: "2026-11-01T00:00:00Z")!
        let entries = schedule.onAirEntries(asOf: now)
        #expect(entries.count == 1)
        let first = try #require(entries.first)
        #expect(first.bgmSubjectID == 400602)
        #expect(first.title == "葬送的芙莉莲")
        #expect(first.originalTitle == "葬送のフリーレン")
        #expect(first.aliases.contains("Frieren: Beyond Journey's End"))
        #expect(first.platform == "TV")
        #expect(first.airDate == "2026-10-02")
    }

    @Test("Subject multi-namespace identity distinguishes Bangumi, TMDB, DirectSource, and Demo fixtures")
    func subjectIdentityNamespaces() {
        #expect(Subject.isCatalogSubjectID("bgm-400602"))
        #expect(Subject.isCatalogSubjectID("tmdb-tv-209867"))
        #expect(Subject.isCatalogSubjectID("tmdb-movie-12345"))
        #expect(Subject.isCatalogSubjectID("direct-rule1-abc123"))
        #expect(!Subject.isCatalogSubjectID("demo-01"))

        let tmdb = Subject.parseTMDBID("tmdb-tv-209867")
        #expect(tmdb == Subject.TMDBIdentity(mediaType: "tv", mediaID: 209867))
        let movie = Subject.parseTMDBID("tmdb-movie-77")
        #expect(movie == Subject.TMDBIdentity(mediaType: "movie", mediaID: 77))
        #expect(Subject.parseTMDBID("bgm-42") == nil)
    }

    @Test("DirectTMDBClient supports catalog discoverAnime, direct TV fallbackDetail, and secondary credits/recommendations")
    func directTMDBResilienceEndpoints() async throws {
        let client = DirectTMDBClient(token: "synthetic", http: DirectHTTP { request, _ in
            let path = request.url?.path ?? ""
            switch path {
            case "/3/discover/tv":
                let items = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems ?? []
                #expect(items.contains { $0.name == "with_genres" && $0.value == "16,35" })
                #expect(items.contains { $0.name == "with_origin_country" && $0.value == "JP" })
                #expect(items.contains { $0.name == "first_air_date.gte" && $0.value == "2026-04-01" })
                #expect(items.contains { $0.name == "first_air_date.lte" && $0.value == "2026-06-30" })
                let body = """
                {"page":1,"total_pages":3,"total_results":45,"results":[
                  {"id":555,"name":"春季搞笑番","original_name":"Spring Comedy","overview":"简介","genre_ids":[16,35],"vote_average":8.4,"popularity":200,"poster_path":"/p555.jpg","backdrop_path":"/b555.jpg","first_air_date":"2026-04-05"}
                ]}
                """
                return .init(data: Data(body.utf8), status: 200, url: request.url!)
            case "/3/tv/555":
                let body = """
                {"name":"春季搞笑番","overview":"中文剧情","tagline":"笑着看番","first_air_date":"2026-04-05","backdrop_path":"/b555.jpg","episode_run_time":[24],"seasons":[{"season_number":1,"episode_count":2}],"production_companies":[{"id":9001,"name":"Madhouse","logo_path":"/mad.png"}]}
                """
                return .init(data: Data(body.utf8), status: 200, url: request.url!)
            case "/3/tv/555/season/1":
                let body = """
                {"season_number":1,"episodes":[
                  {"episode_number":1,"name":"第一集标题","overview":"第一集简介","runtime":24,"air_date":"2026-04-05","still_path":"/s1.jpg"},
                  {"episode_number":2,"name":"第二集标题","overview":"第二集简介","runtime":24,"air_date":"2026-04-12","still_path":"/s2.jpg"}
                ]}
                """
                return .init(data: Data(body.utf8), status: 200, url: request.url!)
            case "/3/tv/555/aggregate_credits":
                let body = """
                {"cast":[{"id":701,"name":"种崎敦美","roles":[{"character":"芙莉莲"}],"profile_path":"/va1.jpg"}],"crew":[{"id":801,"name":"斋藤圭一郎","jobs":[{"job":"Director"}],"profile_path":"/st1.jpg"}]}
                """
                return .init(data: Data(body.utf8), status: 200, url: request.url!)
            case "/3/tv/555/recommendations":
                let body = """
                {"results":[{"id":556,"name":"相似动画","original_name":"Similar","overview":"相似简介","genre_ids":[16],"vote_average":8.1,"popularity":120,"poster_path":"/p556.jpg","first_air_date":"2025-10-01"}]}
                """
                return .init(data: Data(body.utf8), status: 200, url: request.url!)
            default:
                throw URLError(.badURL)
            }
        })

        let query = CatalogLibraryQuery(year: 2026, season: .spring, form: .tv, tag: "搞笑", sort: .heat)
        let page = try await client.discoverAnime(query: query, page: 1, language: "zh-CN")
        #expect(page.page == 1)
        #expect(page.hasMore)
        #expect(page.hits.count == 1)
        #expect(page.hits[0].mediaID == 555)

        let detail = try #require(try await client.fallbackDetail(mediaType: "tv", mediaID: 555, language: "zh-CN"))
        #expect(detail.episodes.count == 2)
        #expect(detail.subjectOverview == "中文剧情")
        #expect(detail.episodes[0].title == "第一集标题")

        let secondary = try await client.detailSecondaryFallback(mediaType: "tv", mediaID: 555, language: "zh-CN")
        #expect(secondary.studios.map(\.name) == ["Madhouse"])
        #expect(secondary.characters.first?.name == "芙莉莲")
        #expect(secondary.characters.first?.imageURL?.host == "image.tmdb.org")
        #expect(secondary.staff.first?.name == "斋藤圭一郎")
        #expect(secondary.recommendations.map(\.mediaID) == [556])
    }
}
