import Foundation
import Testing
@testable import DokiAppCore
@testable import DokiCore

private final class AlwaysFailBangumiTransport: BangumiTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var _calls = 0
    var calls: Int { lock.withLock { _calls } }

    func send(_ request: URLRequest) async throws -> BangumiHTTPResult {
        lock.withLock { _calls += 1 }
        throw URLError(.cannotConnectToHost)
    }
}

private struct FixedTransportFactory: BangumiTransportFactory {
    let transport: any BangumiTransport
    func makeTransport() -> any BangumiTransport { transport }
}

@MainActor
@Suite("Bangumi resilience AppModel: bgmlist calendar, unmapped TMDB, catalog fallback, reconciliation, SyncServer")
struct BangumiResilienceModelTests {
    private func makeModel(transport: (any BangumiTransport)? = nil) -> AppModel {
        let suite = "doki.resilience.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        let env = transport.map { PlatformEnvironment.testing(transportFactory: FixedTransportFactory(transport: $0)) }
            ?? PlatformEnvironment.testing()
        let model = AppModel(defaults: defaults, environment: env)
        model.usesFixtures = false
        model.demoAccountID = nil
        model.tmdbBangumiLookup = { _, _ in [] }
        return model
    }

    @Test("Independent bgmlist fallback builds 7-day calendar without Bangumi")
    func bgmlistIndependentCalendar() async throws {
        let model = makeModel()
        let schedule = BgmlistSchedule(items: [
            .init(
                title: "葬送のフリーレン",
                titleTranslate: ["zh-Hans": ["葬送的芙莉莲"]],
                type: "tv",
                begin: "2026-10-02T14:00:00.000Z",
                broadcast: "R/2026-10-02T14:00:00.000Z/P7D",
                sites: [.init(site: "bangumi", id: "400602")]
            ),
            .init(
                title: "新作オリジナル",
                titleTranslate: ["zh-Hans": ["无BGM映射原创番"]],
                type: "web",
                begin: "2026-10-04T15:00:00.000Z",
                broadcast: "R/2026-10-04T15:00:00.000Z/P7D",
                sites: []
            )
        ])

        let applied = await model.applyBgmlistCalendarFallback(schedule: schedule)
        #expect(applied)
        #expect(model.catalogSubjects["bgm-400602"]?.title == "葬送的芙莉莲")
        #expect(model.calendarAirings[400602] != nil)
        let totalItems = model.catalogDays.values.flatMap { $0 }.count
        #expect(totalItems == 2)
        #expect(model.catalogError?.contains("bgmlist") == true)
    }

    @Test("Unmapped TMDB subjects survive as tmdb-tv-* and reconcile cleanly into bgm-* once mapped")
    func unmappedTMDBAndLateReconciliation() async throws {
        let model = makeModel()
        let hit = TMDBAnimeSearchHit(
            mediaType: "tv",
            mediaID: 209867,
            title: "葬送的芙莉莲",
            originalTitle: "葬送のフリーレン",
            overview: "勇者一行打倒魔王之后的旅程",
            year: 2023,
            airDate: "2023-09-29",
            posterURL: URL(string: "https://image.tmdb.org/t/p/w780/p.jpg"),
            backdropURL: URL(string: "https://image.tmdb.org/t/p/w1280/b.jpg"),
            rating: 8.9,
            popularity: 500
        )

        let unmapped = await model.subjectFromTMDBHitOrUnmapped(hit)
        #expect(unmapped.id == "tmdb-tv-209867")
        #expect(unmapped.isRealCatalog)
        #expect(!unmapped.isBangumiBacked)
        #expect(unmapped.tmdbIdentity == Subject.TMDBIdentity(mediaType: "tv", mediaID: 209867))

        // Real danmaku is enabled for TMDB subjects via title/season search
        let ep = Episode.provisional(subjectID: unmapped.id, number: 3)
        #expect(model.usesRealDanmaku(for: ep))

        // Record follow state, watched override, and playback progress on the unmapped TMDB subject
        model.setFollowState(unmapped, state: .watching)
        model.progress.record(
            subjectID: unmapped.id,
            episodeID: ep.id,
            positionSeconds: 615,
            durationSeconds: 1440,
            sourceID: "rule-a",
            subjectTitle: unmapped.title,
            episodeTitle: "第 3 话",
            episodeNumber: 3,
            episodeSort: 3
        )
        model.manualWatchOverrides[ep.id] = true

        // Later, PublicArtworkMap resolves tv:209867 -> bgm-400602
        model.tmdbBangumiLookup = { _, _ in [400602] }
        let mapped = await model.subjectFromTMDBHitOrUnmapped(hit)
        #expect(mapped.id == "bgm-400602")
        #expect(model.followOverrides["bgm-400602"] == .watching)
        #expect(model.followOverrides["tmdb-tv-209867"] == nil)

        let migrated = model.progress.position(for: "provisional-bgm-400602-sort-3")
        #expect(migrated?.subjectID == "bgm-400602")
        #expect(migrated?.positionSeconds == 615)
        #expect(migrated?.bgmSubjectID == 400602)
        #expect(model.progress.position(for: ep.id) == nil)
        #expect(model.manualWatchOverrides["provisional-bgm-400602-sort-3"] == true)
    }

    @Test("Detail, credits, recommendations, and catalog library fall back to TMDB with 0 Bangumi calls when circuit is open")
    func fullTMDBFallbackWhenCircuitOpen() async throws {
        let failingTransport = AlwaysFailBangumiTransport()
        let model = makeModel(transport: failingTransport)
        model.bangumiRoutePolicy.update(
            configuration: BangumiRouteConfiguration(mode: .official, circuitFailureThreshold: 1, circuitInitialOpenDuration: 120)
        )
        model.directTMDB = DirectTMDBClient(token: "synthetic", http: DirectHTTP { request, _ in
            let path = request.url?.path ?? ""
            switch path {
            case "/3/discover/tv":
                let body = """
                {"page":1,"total_pages":2,"total_results":25,"results":[
                  {"id":888,"name":"兜底热番","original_name":"Fallback Anime","overview":"简介","genre_ids":[16],"vote_average":8.6,"popularity":320,"poster_path":"/p888.jpg","backdrop_path":"/b888.jpg","first_air_date":"2026-07-01"}
                ]}
                """
                return .init(data: Data(body.utf8), status: 200, url: request.url!)
            case "/3/tv/888":
                let body = """
                {"name":"兜底热番","overview":"中文详述","first_air_date":"2026-07-01","backdrop_path":"/b888.jpg","episode_run_time":[24],"seasons":[{"season_number":1,"episode_count":2}],"production_companies":[{"id":50,"name":"Bones"}]}
                """
                return .init(data: Data(body.utf8), status: 200, url: request.url!)
            case "/3/tv/888/season/1":
                let body = """
                {"season_number":1,"episodes":[
                  {"episode_number":1,"name":"序章","overview":"第一话","runtime":24,"air_date":"2026-07-01","still_path":"/e1.jpg"}
                ]}
                """
                return .init(data: Data(body.utf8), status: 200, url: request.url!)
            case "/3/tv/888/aggregate_credits":
                let body = """
                {"cast":[{"id":11,"name":"花泽香菜","roles":[{"character":"女主"}]}],"crew":[{"id":22,"name":"渡边信一郎","jobs":[{"job":"Director"}]}]}
                """
                return .init(data: Data(body.utf8), status: 200, url: request.url!)
            case "/3/tv/888/recommendations":
                let body = """
                {"results":[{"id":889,"name":"相似番","original_name":"Rec Anime","overview":"推荐","genre_ids":[16],"vote_average":8.0,"popularity":100,"poster_path":"/p889.jpg","first_air_date":"2025-01-01"}]}
                """
                return .init(data: Data(body.utf8), status: 200, url: request.url!)
            default:
                throw URLError(.badURL)
            }
        })

        // Trip circuit once
        _ = try? await model.bangumiRoutePolicy.send(URLRequest(url: URL(string: "https://api.bgm.tv/calendar")!))
        model.syncBangumiCircuitState()
        #expect(model.isBangumiDegraded)
        let callsAfterTrip = failingTransport.calls

        // 1. Catalog library falls back to TMDB /discover without calling Bangumi
        let browser = CatalogLibraryModel(
            app: model,
            fetch: { _, _ in throw CatalogError.unavailable },
            snapshotsEnabled: false
        )
        browser.apply(.initial)
        for _ in 0..<40 where browser.subjects.isEmpty {
            try? await Task.sleep(for: .milliseconds(25))
        }
        #expect(browser.subjects.map(\.id) == ["tmdb-tv-888"])
        #expect(browser.refreshNotice?.contains("TMDB") == true)

        // 2. Detail, episodes, credits, and recommendations load cleanly from TMDB with 0 Bangumi calls
        let phase = await model.loadDetailMetadataAndEpisodes("tmdb-tv-888")
        #expect(phase != nil)
        #expect(model.provisionalEpisodesBySubject["tmdb-tv-888"]?.count == 1)
        await model.loadCredits("tmdb-tv-888")
        await model.loadRecommendations("tmdb-tv-888")
        #expect(model.characterCredits["tmdb-tv-888"]?.first?.name == "女主")
        #expect(model.staffCredits["tmdb-tv-888"]?.contains(where: { $0.name == "Bones" }) == true)
        #expect(model.recommendations(for: "tmdb-tv-888").map(\.id) == ["tmdb-tv-889"])
        #expect(failingTransport.calls == callsAfterTrip)
    }

    @Test("Independent SyncServer collectionState and watchedEpisode round-trip locally without Bangumi")
    func independentSyncServerCollectionsAndWatched() throws {
        let model = makeModel()
        let subject = Subject(
            id: "tmdb-tv-777",
            bgmSubjectId: 0,
            title: "纯TMDB追番测试",
            originalTitle: "TMDB Follow Test",
            tagline: "",
            synopsis: "简介",
            year: 2026,
            season: "TV",
            genres: [],
            posterAsset: nil,
            backdropAsset: nil,
            accentHex: "8BB8C8",
            rating: 8.5,
            totalEpisodes: 12,
            weekday: 0,
            broadcastTime: "",
            followState: .planned,
            updateState: .available,
            isSeasonPick: false
        )
        model.catalogSubjects[subject.id] = subject
        model.setFollowState(subject, state: .watching)
        let ep = Episode.provisional(subjectID: subject.id, number: 2)
        model.markWatched(ep, watched: true)

        let entries = model.collectLocalPreferenceEntries()
        #expect(entries.contains { $0.kind == .collectionState && $0.recordKey == "tmdb-tv-777" })
        #expect(entries.contains { $0.kind == .watchedEpisode && $0.recordKey == ep.id })

        // Apply onto a fresh second device model (no Bangumi needed)
        let device2 = makeModel()
        for entry in entries where entry.kind == .collectionState || entry.kind == .watchedEpisode {
            device2.applyRemotePreference(
                kind: entry.kind,
                recordKey: entry.recordKey,
                payload: entry.payload,
                updatedAt: entry.updatedAt
            )
        }
        #expect(device2.followOverrides["tmdb-tv-777"] == .watching)
        #expect(device2.catalogSubjects["tmdb-tv-777"]?.title == "纯TMDB追番测试")
        #expect(device2.manualWatchOverrides[ep.id] == true)
    }

    @Test("Cold-start TMDB search fallback deduplicates multi-season Bangumi mappings and hydrates bgmlist posters")
    func coldStartSearchDedupAndBgmlistPosterHydration() async throws {
        let failingTransport = AlwaysFailBangumiTransport()
        let model = makeModel(transport: failingTransport)
        model.bangumiRoutePolicy.update(
            configuration: BangumiRouteConfiguration(mode: .official, circuitFailureThreshold: 1, circuitInitialOpenDuration: 120)
        )
        model.directTMDB = DirectTMDBClient(token: "synthetic", http: DirectHTTP { request, _ in
            let path = request.url?.path ?? ""
            if path.hasSuffix("/search/tv") {
                return .init(data: Data("""
                {"results":[{"id":209867,"name":"葬送的芙莉莲","original_name":"葬送のフリーレン","overview":"打倒魔王之后的故事","first_air_date":"2023-09-29","poster_path":"/frieren.jpg","backdrop_path":"/frieren_bg.jpg","vote_average":8.8,"popularity":500,"genre_ids":[16],"origin_country":["JP"]}]}
                """.utf8), status: 200, url: request.url!)
            }
            if path.hasSuffix("/search/movie") {
                return .init(data: Data(#"{"results":[]}"#.utf8), status: 200, url: request.url!)
            }
            if path.hasSuffix("/tv/209867") {
                return .init(data: Data("""
                {"name":"葬送的芙莉莲","original_name":"葬送のフリーレン","overview":"打倒魔王之后的故事","first_air_date":"2023-09-29","poster_path":"/frieren.jpg","backdrop_path":"/frieren_bg.jpg","vote_average":8.8,"popularity":500}
                """.utf8), status: 200, url: request.url!)
            }
            return .init(data: Data("{}".utf8), status: 200, url: request.url!)
        })
        // Multi-season mapping: one TMDB TV maps to two uncached Bangumi season IDs
        model.tmdbBangumiLookup = { _, _ in [400602, 515759] }

        model.searchQuery = "葬送的芙莉莲"
        await model.searchCatalog(debounce: false)
        // Cold start must emit only 1 card instead of 2 identical cards
        #expect(model.remoteSearchResults.count == 1)
        #expect(model.remoteSearchResults.first?.id == "bgm-400602")

        // Hydrating a cold-start bgmlist subject without posterURL pulls poster + synopsis + rating from TMDB
        let formatter = ISO8601DateFormatter()
        let nowISO = formatter.string(from: .now)
        let schedule = BgmlistSchedule(items: [
            .init(
                title: "葬送のフリーレン",
                titleTranslate: ["zh-Hans": ["葬送的芙莉莲"]],
                type: "tv",
                begin: nowISO,
                broadcast: "R/\(nowISO)/P7D",
                sites: [.init(site: "bangumi", id: "999001")]
            )
        ])
        let applied = await model.applyBgmlistCalendarFallback(schedule: schedule)
        #expect(applied)
        #expect(model.catalogSubjects["bgm-999001"]?.posterURL?.absoluteString == "https://image.tmdb.org/t/p/w780/frieren.jpg")
        #expect(model.catalogSubjects["bgm-999001"]?.synopsis == "打倒魔王之后的故事")
        #expect(model.catalogSubjects["bgm-999001"]?.rating == 8.8)
    }
}
