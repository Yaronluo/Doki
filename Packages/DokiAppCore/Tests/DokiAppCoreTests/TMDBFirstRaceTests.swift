import Foundation
import Testing
@testable import DokiAppCore
import DokiCore
import DokiPlayback

private actor RaceBangumiTransport: BangumiTransport {
    let subjectID: Int
    let episodeID: Int
    let detailDelay: Duration
    let episodeDelay: Duration

    init(subjectID: Int, episodeID: Int, detailDelay: Duration, episodeDelay: Duration) {
        self.subjectID = subjectID
        self.episodeID = episodeID
        self.detailDelay = detailDelay
        self.episodeDelay = episodeDelay
    }

    func send(_ request: URLRequest) async throws -> BangumiHTTPResult {
        let path = request.url?.path ?? ""
        if path == "/v0/subjects/\(subjectID)" {
            if detailDelay > .zero { try await Task.sleep(for: detailDelay) }
            let body = """
            {"id":\(subjectID),"type":2,"name":"Race Show","name_cn":"并行竞速测试番","summary":"日本語のあらすじです。","eps":1,"platform":"TV","date":"2026-01-01","rating":{"score":8.0}}
            """
            return .init(data: Data(body.utf8), statusCode: 200, headers: ["Content-Type": "application/json"])
        }
        if path == "/v0/episodes" {
            if episodeDelay > .zero { try await Task.sleep(for: episodeDelay) }
            let body = """
            {"total":1,"limit":100,"offset":0,"data":[
              {"id":\(episodeID),"sort":1,"ep":1,"name":"慢回正式第一话","name_cn":"慢回正式第一话","duration":"00:24:00"}
            ]}
            """
            return .init(data: Data(body.utf8), statusCode: 200, headers: ["Content-Type": "application/json"])
        }
        if path.hasSuffix("/characters") || path.hasSuffix("/persons") || path.hasSuffix("/subjects") {
            return .init(data: Data("[]".utf8), statusCode: 200, headers: ["Content-Type": "application/json"])
        }
        if path.contains("/comments") || path.contains("/recs") {
            return .init(data: Data(#"{"total":0,"data":[]}"#.utf8), statusCode: 200, headers: ["Content-Type": "application/json"])
        }
        return .init(data: Data(#"{"total":0,"data":[]}"#.utf8), statusCode: 200, headers: ["Content-Type": "application/json"])
    }
}

private actor FailingBangumiTransport: BangumiTransport {
    func send(_ request: URLRequest) async throws -> BangumiHTTPResult {
        .init(data: Data("unavailable".utf8), statusCode: 400, headers: ["Content-Type": "text/plain"])
    }
}

@MainActor
@Suite("TMDB-first detail race and anime fallback", .serialized)
struct TMDBFirstRaceTests {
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
        let suite = "com.doki.tmdb-race.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let environment = PlatformEnvironment.testing(
            credentials: InMemoryCredentialStore(),
            resourceDirectory: Self.sharedResourcesURL
        )
        let model = AppModel(defaults: defaults, environment: environment)
        model.usesFixtures = false
        model.bangumiRouteMode = .official
        return (suite, defaults, model)
    }

    private func cleanup(_ model: AppModel, suite: String, defaults: UserDefaults) {
        model.catalogDB.clear()
        model.contentStore.clear()
        defaults.removePersistentDomain(forName: suite)
    }

    private func makeSubject(id: String, bgmID: Int, synopsis: String = "") -> Subject {
        Subject(
            id: id,
            bgmSubjectId: bgmID,
            title: "并行竞速测试番",
            originalTitle: "Race Show",
            tagline: "",
            synopsis: synopsis,
            year: 2026,
            season: "TV",
            genres: [],
            posterAsset: nil,
            backdropAsset: nil,
            accentHex: "#FB7299",
            rating: 8.0,
            totalEpisodes: 1,
            weekday: 1,
            broadcastTime: "",
            followState: .watching,
            updateState: .available,
            isSeasonPick: false,
            posterURL: URL(string: "https://lain.bgm.tv/pic/cover/l/aa/bb/\(bgmID).jpg"),
            airDate: "2026-01-01"
        )
    }

    private func installModel(
        _ model: AppModel,
        subject: Subject,
        bgmSubjectID: Int,
        tvID: Int,
        mapping: MappedArtwork,
        transport: BangumiTransport,
        detailDelay: Duration,
        seasonDelay: Duration
    ) {
        model.cachedCatalogClient = (
            "direct|\(model.bangumiRouteMode.rawValue)|\(model.bangumiCustomRoot)",
            CatalogClient(
                routePolicy: .init(configuration: .init(mode: .official), transport: transport),
                cacheIdentity: UUID().uuidString
            )
        )
        let tvBody = """
        {"name":"Race Show","overview":"TMDB 中文总简介","tagline":"TMDB 标语","status":"Returning Series","first_air_date":"2026-01-01","episode_run_time":[24],"seasons":[{"season_number":1,"name":"第一季","air_date":"2026-01-01"}]}
        """
        let seasonBody = """
        {"season_number":1,"name":"第一季","overview":"本季中文简介","air_date":"2026-01-01","episodes":[{"episode_number":1,"name":"TMDB 抢显第一话","overview":"第一话由 TMDB 提供","air_date":"2026-01-01","runtime":26,"still_path":"/RaceEp1.jpg"}]}
        """
        model.directTMDB = DirectTMDBClient(token: "synthetic", http: DirectHTTP { request, _ in
            let path = request.url?.path ?? ""
            if path == "/3/tv/\(tvID)" {
                if detailDelay > .zero { try? await Task.sleep(for: detailDelay) }
                return .init(data: Data(tvBody.utf8), status: 200, url: request.url!)
            }
            if path == "/3/tv/\(tvID)/season/1" {
                if seasonDelay > .zero { try? await Task.sleep(for: seasonDelay) }
                return .init(data: Data(seasonBody.utf8), status: 200, url: request.url!)
            }
            return .init(data: Data(), status: 404, url: request.url!)
        }, artworkMap: { id in id == bgmSubjectID ? mapping : nil })
    }

    private func waitUntil(
        timeout: Duration = .seconds(2),
        _ condition: @MainActor () -> Bool
    ) async -> Bool {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return condition()
    }

    @Test("Detail race publishes TMDB overview immediately, provisional episodes after 350ms, then reconciles official Bangumi chapters")
    func detailRacePublishesOverviewImmediatelyAndProvisionalEpisodesAfterDelayThenReconciles() async throws {
        let (suite, defaults, model) = makeModel()
        defer { cleanup(model, suite: suite, defaults: defaults) }
        #expect(model.tmdbFastFallbackDelay == .milliseconds(350))
        let bgmID = 5_100_000 + Int.random(in: 1...99_999)
        let tvID = 8_300_000_000 + Int.random(in: 1...89_999_999)
        let episodeID = bgmID * 10 + 1
        let subject = makeSubject(id: "bgm-\(bgmID)", bgmID: bgmID)
        model.catalogSubjects[subject.id] = subject
        model.tmdbLanguageOverride = "zh-CN"
        let mapped = try #require(ArtworkMapParser.parse(
            "# bangumi-tmdb-map v1\n\(bgmID)\ttv/\(tvID)\t/RaceHero.jpg\ttv/\(tvID)\tauto\t1:S1E1\n"
        )[bgmID])
        let transport = RaceBangumiTransport(
            subjectID: bgmID,
            episodeID: episodeID,
            detailDelay: .milliseconds(1_200),
            episodeDelay: .milliseconds(1_400)
        )
        installModel(
            model,
            subject: subject,
            bgmSubjectID: bgmID,
            tvID: tvID,
            mapping: mapped,
            transport: transport,
            detailDelay: .milliseconds(25),
            seasonDelay: .milliseconds(25)
        )

        let started = ContinuousClock.now
        let loadTask = Task { await model.loadDetailMetadataAndEpisodes(subject.id) }

        // TMDB detail lands well before the 350ms fallback window and before Bangumi.
        let overviewArrived = await waitUntil(timeout: .milliseconds(300)) {
            model.subjectEnrichments[subject.id]?.preferredOverview == "本季中文简介"
        }
        #expect(overviewArrived)
        #expect(started.duration(to: .now) < .milliseconds(320))
        #expect(model.displaySynopsis(for: subject) == "本季中文简介")
        #expect(model.displayTagline(for: subject) == "TMDB 标语")
        #expect(model.provisionalEpisodesBySubject[subject.id] == nil)
        model.catalogDB.flush()
        let persistedEarly = try #require(model.catalogDB.subjectEnrichment(for: subject.id))
        #expect(persistedEarly.preferredOverview == "本季中文简介")
        #expect(persistedEarly.tagline == "TMDB 标语")
        #expect(persistedEarly.language == "zh-CN")

        // Provisional episodes appear after the 350ms fallback delay, still before slow Bangumi.
        let degradedArrived = await waitUntil(timeout: .milliseconds(900)) {
            if case .degradedSourceDirect = model.episodesState(for: subject.id) { return true }
            return false
        }
        let degradedAt = started.duration(to: .now)
        #expect(degradedArrived)
        #expect(degradedAt >= .milliseconds(300))
        #expect(degradedAt < .milliseconds(1_000))
        guard case let .degradedSourceDirect(provisional, reason) = model.episodesState(for: subject.id) else {
            Issue.record("Expected provisional TMDB episodes while Bangumi stalls, got \(model.episodesState(for: subject.id))")
            return
        }
        #expect(reason.contains("TMDB"))
        #expect(provisional.count == 1)
        #expect(provisional[0].isProvisional)
        #expect(provisional[0].title == "TMDB 抢显第一话")
        #expect(model.episodeStillURL(subjectID: subject.id, episode: provisional[0])?.lastPathComponent == "RaceEp1.jpg")
        #expect(model.detailErrors[subject.id]?.contains("TMDB") == true)

        // Bangumi arrives and silently replaces provisional episodes while keeping TMDB enrichment.
        _ = await loadTask.value
        guard case let .ready(official, _, _) = model.episodesState(for: subject.id) else {
            Issue.record("Expected official Bangumi episodes after recovery, got \(model.episodesState(for: subject.id))")
            return
        }
        #expect(official.count == 1)
        #expect(official[0].title == "慢回正式第一话")
        #expect(!official[0].isProvisional)
        #expect(model.provisionalEpisodesBySubject[subject.id] == nil)
        #expect(model.provisionalEpisodeStills[subject.id] == nil)
        #expect(model.detailErrors[subject.id] == nil)
        #expect(model.displaySynopsis(for: subject) == "本季中文简介")
        #expect(model.displayTagline(for: subject) == "TMDB 标语")
        #expect(model.subjectEnrichments[subject.id]?.preferredOverview == "本季中文简介")
    }

    @Test("Fast Bangumi episodes discard provisional TMDB episodes but keep TMDB overview, tagline and persistence")
    func fastBangumiDiscardsProvisionalEpisodesButKeepsTMDBEnrichment() async throws {
        let (suite, defaults, model) = makeModel()
        defer { cleanup(model, suite: suite, defaults: defaults) }
        let bgmID = 5_200_000 + Int.random(in: 1...99_999)
        let tvID = 8_400_000_000 + Int.random(in: 1...89_999_999)
        let episodeID = bgmID * 10 + 1
        let subject = makeSubject(id: "bgm-\(bgmID)", bgmID: bgmID)
        model.catalogSubjects[subject.id] = subject
        model.tmdbLanguageOverride = "zh-CN"
        let mapped = try #require(ArtworkMapParser.parse(
            "# bangumi-tmdb-map v1\n\(bgmID)\ttv/\(tvID)\t/RaceHero.jpg\ttv/\(tvID)\tauto\t1:S1E1\n"
        )[bgmID])
        let transport = RaceBangumiTransport(
            subjectID: bgmID,
            episodeID: episodeID,
            detailDelay: .milliseconds(90),
            episodeDelay: .milliseconds(70)
        )
        installModel(
            model,
            subject: subject,
            bgmSubjectID: bgmID,
            tvID: tvID,
            mapping: mapped,
            transport: transport,
            detailDelay: .milliseconds(20),
            seasonDelay: .milliseconds(20)
        )

        _ = await model.loadDetailMetadataAndEpisodes(subject.id)
        let enriched = await waitUntil(timeout: .milliseconds(400)) {
            model.subjectEnrichments[subject.id]?.preferredOverview == "本季中文简介"
        }
        #expect(enriched)
        guard case let .ready(official, _, _) = model.episodesState(for: subject.id) else {
            Issue.record("Expected official Bangumi episodes, got \(model.episodesState(for: subject.id))")
            return
        }
        #expect(official.count == 1)
        #expect(official[0].title == "慢回正式第一话")
        #expect(model.provisionalEpisodesBySubject[subject.id] == nil)
        #expect(model.provisionalEpisodeStills[subject.id] == nil)
        #expect(model.episodeLoadFailures[subject.id] == nil)
        #expect(model.detailErrors[subject.id] == nil)
        #expect(model.displaySynopsis(for: subject) == "本季中文简介")
        #expect(model.displayTagline(for: subject) == "TMDB 标语")
        model.catalogDB.flush()
        let persisted = try #require(model.catalogDB.subjectEnrichment(for: subject.id))
        #expect(persisted.preferredOverview == "本季中文简介")
        #expect(persisted.tagline == "TMDB 标语")
    }

    @Test("Bangumi search failure falls back to mapped TMDB anime hits and persists Chinese enrichment")
    func searchFailureFallsBackToTMDBAnimeSearch() async throws {
        let (suite, defaults, model) = makeModel()
        defer { cleanup(model, suite: suite, defaults: defaults) }
        let query = "进击的巨人"
        model.tmdbLanguageOverride = "search-fixture-\(UUID().uuidString)"
        model.cachedCatalogClient = (
            "direct|\(model.bangumiRouteMode.rawValue)|\(model.bangumiCustomRoot)",
            CatalogClient(
                routePolicy: .init(configuration: .init(mode: .official), transport: FailingBangumiTransport()),
                cacheIdentity: UUID().uuidString
            )
        )
        let tvBody = """
        {"results":[
          {"id":9501,"name":"进击的巨人","original_name":"進撃の巨人","overview":"TV 中文简介","genre_ids":[16],"vote_average":8.7,"popularity":100,"poster_path":"/tv9501.jpg","backdrop_path":"/tv9501b.jpg","first_air_date":"2013-04-07"},
          {"id":9502,"name":"非动画","original_name":"Live","overview":"排除","genre_ids":[10759],"vote_average":9.0,"popularity":900,"first_air_date":"2020-01-01"}
        ]}
        """
        let movieBody = """
        {"results":[
          {"id":9503,"title":"进击的巨人 剧场版","original_title":"進撃の巨人 劇場版","overview":"剧场版中文简介","genre_ids":[16],"vote_average":7.8,"popularity":50,"poster_path":"/mv9503.jpg","backdrop_path":"/mv9503b.jpg","release_date":"2014-11-22"}
        ]}
        """
        model.directTMDB = DirectTMDBClient(token: "synthetic", http: DirectHTTP { request, _ in
            let path = request.url?.path ?? ""
            if path == "/3/search/tv" {
                return .init(data: Data(tvBody.utf8), status: 200, url: request.url!)
            }
            if path == "/3/search/movie" {
                return .init(data: Data(movieBody.utf8), status: 200, url: request.url!)
            }
            return .init(data: Data(), status: 404, url: request.url!)
        }, artworkMap: { _ in nil })
        model.tmdbBangumiLookup = { mediaType, mediaID in
            switch (mediaType, mediaID) {
            case ("tv", 9501): return [7601, 7602, 7603]
            case ("movie", 9503): return [7604]
            default: return []
            }
        }

        model.searchQuery = query
        await model.searchCatalog(debounce: false)

        #expect(model.searchError == "Bangumi 搜索暂不可达 · 当前显示 TMDB 动漫搜索结果")
        #expect(model.completedSearchQuery == query)
        #expect(model.isSearching == false)
        let resultIDs = model.searchResults.map(\.id)
        #expect(Set(resultIDs) == Set(["bgm-7601", "bgm-7604"]))
        #expect(model.searchResults.count == 2)
        #expect(model.remoteSearchResults.count == 2)
        #expect(model.rankedSearchResults.count == 2)
        #expect(!resultIDs.contains("bgm-7602")) // cold-start uncached TMDB hit emits primary Bangumi ID only (no duplicate card)
        #expect(!resultIDs.contains("bgm-7603"))
        #expect(model.hasMoreSearchResults == false)
        #expect(model.searchDisplayTotal == 2)

        let tvSubject = try #require(model.catalogSubjects["bgm-7601"])
        #expect(tvSubject.title == "进击的巨人")
        #expect(tvSubject.originalTitle == "進撃の巨人")
        #expect(tvSubject.year == 2013)
        #expect(tvSubject.rating == 8.7)
        #expect(tvSubject.posterURL?.absoluteString == "https://image.tmdb.org/t/p/w780/tv9501.jpg")
        #expect(tvSubject.backdropURL?.absoluteString == "https://image.tmdb.org/t/p/w1280/tv9501b.jpg")
        #expect(model.displaySynopsis(for: tvSubject) == "TV 中文简介")
        #expect(model.subjectEnrichments["bgm-7601"]?.preferredOverview == "TV 中文简介")
        let movieSubject = try #require(model.catalogSubjects["bgm-7604"])
        #expect(movieSubject.title == "进击的巨人 剧场版")
        #expect(movieSubject.year == 2014)
        #expect(movieSubject.rating == 7.8)
        model.catalogDB.flush()
        let persisted = try #require(model.catalogDB.subjectEnrichment(for: "bgm-7601"))
        #expect(persisted.preferredOverview == "TV 中文简介")
        #expect(persisted.tmdbMediaType == "tv")
        #expect(persisted.tmdbID == 9501)
    }

    @Test("Bangumi popular failure falls back to TMDB trending anime and completes freshness gate")
    func popularFailureFallsBackToTMDBDiscover() async throws {
        let (suite, defaults, model) = makeModel()
        defer { cleanup(model, suite: suite, defaults: defaults) }
        model.tmdbLanguageOverride = "popular-fixture-\(UUID().uuidString)"
        model.cachedCatalogClient = (
            "direct|\(model.bangumiRouteMode.rawValue)|\(model.bangumiCustomRoot)",
            CatalogClient(
                routePolicy: .init(configuration: .init(mode: .official), transport: FailingBangumiTransport()),
                cacheIdentity: UUID().uuidString
            )
        )
        let body = """
        {"results":[
          {"id":9601,"name":"热门动画一","original_name":"Hot One","overview":"热门一中文简介","genre_ids":[16],"vote_average":8.9,"popularity":900,"poster_path":"/hot1.jpg","backdrop_path":"/hot1b.jpg","first_air_date":"2025-01-05"},
          {"id":9602,"name":"热门动画二","original_name":"Hot Two","overview":"热门二中文简介","genre_ids":[16],"vote_average":8.4,"popularity":800,"poster_path":"/hot2.jpg","backdrop_path":"/hot2b.jpg","first_air_date":"2025-04-06"},
          {"id":9603,"name":"热门动画三","original_name":"Hot Three","overview":"热门三中文简介","genre_ids":[16],"vote_average":8.0,"popularity":700,"poster_path":"/hot3.jpg","first_air_date":"2025-07-07"}
        ]}
        """
        model.directTMDB = DirectTMDBClient(token: "synthetic", http: DirectHTTP { request, _ in
            #expect(request.url?.path == "/3/discover/tv")
            return .init(data: Data(body.utf8), status: 200, url: request.url!)
        }, artworkMap: { _ in nil })
        model.tmdbBangumiLookup = { mediaType, mediaID in
            guard mediaType == "tv" else { return [] }
            switch mediaID {
            case 9601: return [7701, 7702]
            case 9602: return [7701] // duplicate first ID is deduplicated
            case 9603: return [7703]
            default: return []
            }
        }
        model.catalogPopular = []
        model.stalePopularBackup = ["bgm-9999"]
        model.staleDiscoveryShelvesBackup = []
        model.staleDarkHorseBackup = ["bgm-9999"]
        model.isDiscoverFreshnessGating = true

        await model.refreshPopular()

        #expect(model.catalogPopular == ["bgm-7701", "bgm-7703"])
        #expect(model.pendingPopular == nil)
        #expect(model.popularError == "Bangumi 热门暂不可达 · 已由 TMDB 动漫热榜兜底")
        #expect(!model.isDiscoverFreshnessGating)
        #expect(model.stalePopularBackup == nil)
        #expect(model.staleDiscoveryShelvesBackup == nil)
        #expect(model.staleDarkHorseBackup == nil)
        #expect(DiscoverFreshnessPolicy.isSnapshotFresh(model.lastRefresh, at: .now))
        let first = try #require(model.catalogSubjects["bgm-7701"])
        #expect(first.title == "热门动画一")
        #expect(first.year == 2025)
        #expect(first.rating == 8.9)
        #expect(model.displaySynopsis(for: first) == "热门一中文简介")
        #expect(model.subjectEnrichments["bgm-7701"]?.preferredOverview == "热门一中文简介")
        let third = try #require(model.catalogSubjects["bgm-7703"])
        #expect(third.title == "热门动画三")
        #expect(third.backdropURL == nil)
        #expect(model.subjectEnrichments["bgm-7702"] == nil) // only the first mapped ID per hit is used
    }
}
