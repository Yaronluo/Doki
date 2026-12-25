import Foundation
import Testing
@testable import DokiAppCore
import DokiCore
import DokiPlayback

@MainActor
@Suite("Episode Resilience, Emergency Playback, and External Quick Play", .serialized)
struct EpisodeResilienceTests {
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
        let suite = "com.doki.resilience.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let env = PlatformEnvironment.testing(
            credentials: InMemoryCredentialStore(),
            resourceDirectory: Self.sharedResourcesURL
        )
        let model = AppModel(defaults: defaults, environment: env)
        model.usesFixtures = false
        return (suite, defaults, model)
    }

    private func makeSubject(id: String = "bgm-4242", bgmID: Int = 4242, totalEpisodes: Int = 12, updateState: Subject.UpdateState = .available, airDate: String? = "2024-01-01") -> Subject {
        Subject(
            id: id,
            bgmSubjectId: bgmID,
            title: "测试番剧",
            originalTitle: "Test Anime",
            tagline: "",
            synopsis: "简介",
            year: 2024,
            season: "TV",
            genres: ["奇幻"],
            posterAsset: nil,
            backdropAsset: nil,
            accentHex: "#FF2D55",
            rating: 8.5,
            totalEpisodes: totalEpisodes,
            weekday: 1,
            broadcastTime: "",
            followState: .watching,
            updateState: updateState,
            isSeasonPick: false,
            posterURL: URL(string: "https://lain.bgm.tv/pic/cover/l/aa/bb/4242.jpg"),
            airDate: airDate
        )
    }

    @Test("Frame 0 for unloaded real subject reports loadingInitial instead of empty")
    func frameZeroNeverFlashesEmpty() {
        let (suite, defaults, model) = makeModel()
        defer {
            model.catalogDB.clear()
            model.contentStore.clear()
            defaults.removePersistentDomain(forName: suite)
        }
        let subject = makeSubject()
        model.catalogSubjects[subject.id] = subject

        #expect(model.episodesState(for: subject.id) == .loadingInitial)
    }

    @Test("Bangumi outage degrades to provisional episodes, blocks remote sync, and reconciles on recovery")
    func outageEmergencyPlaybackAndReconciliation() async {
        let (suite, defaults, model) = makeModel()
        defer {
            model.catalogDB.clear()
            model.contentStore.clear()
            defaults.removePersistentDomain(forName: suite)
        }
        let subject = makeSubject(id: "bgm-5100", bgmID: 5100, totalEpisodes: 6)
        model.catalogSubjects[subject.id] = subject
        model.accountScope = "direct:999"
        model.bangumiRouteMode = .official

        actor FailingTransport: BangumiTransport {
            func send(_ request: URLRequest) async throws -> BangumiHTTPResult {
                throw URLError(.cannotConnectToHost)
            }
        }
        model.cachedCatalogClient = (
            "direct|\(model.bangumiRouteMode.rawValue)|\(model.bangumiCustomRoot)",
            CatalogClient(
                routePolicy: .init(configuration: .init(mode: .official), transport: FailingTransport()),
                cacheIdentity: UUID().uuidString
            )
        )

        await model.loadDetail(subject.id, includeCredits: false)

        let degraded = model.episodesState(for: subject.id)
        guard case let .degradedSourceDirect(provisional, _) = degraded else {
            Issue.record("Expected degradedSourceDirect, got \(degraded)")
            return
        }
        #expect(provisional.count == 6)
        #expect(provisional[0].isProvisional)
        #expect(provisional[0].bgmEpisodeId == 0)

        // Simulate watching provisional Ep 2 and marking watched locally.
        let provEp2 = provisional[1]
        model.progress.record(
            subjectID: subject.id,
            episodeID: provEp2.id,
            positionSeconds: 1320,
            durationSeconds: 1440,
            at: .now,
            subjectTitle: subject.title,
            episodeTitle: provEp2.title,
            episodeNumber: 2,
            episodeSort: 2,
            bgmSubjectID: 5100,
            bgmEpisodeID: 0
        )
        model.manualWatchOverrides[provEp2.id] = true
        model.enqueueWatch(provEp2, watched: true)
        // Guardrail: provisional episode must NEVER enter Bangumi sync queue.
        #expect(model.syncQueue.items.isEmpty)

        // Now Bangumi recovers and returns official episodes.
        actor RecoveredTransport: BangumiTransport {
            func send(_ request: URLRequest) async throws -> BangumiHTTPResult {
                let path = request.url?.path ?? ""
                if path.contains("/v0/episodes") {
                    let body = """
                    {"total":2,"limit":100,"offset":0,"data":[
                      {"id":88001,"sort":1,"ep":1,"name":"第一话","name_cn":"第一话","duration":"00:24:00"},
                      {"id":88002,"sort":2,"ep":2,"name":"第二话","name_cn":"第二话","duration":"00:24:00"}
                    ]}
                    """
                    return BangumiHTTPResult(data: Data(body.utf8), statusCode: 200, headers: ["content-type": "application/json"])
                }
                let subjectBody = #"{"id":5100,"type":2,"name":"Test Anime","name_cn":"测试番剧","eps":6}"#
                return BangumiHTTPResult(data: Data(subjectBody.utf8), statusCode: 200, headers: ["content-type": "application/json"])
            }
        }
        model.cachedCatalogClient = (
            "direct|\(model.bangumiRouteMode.rawValue)|\(model.bangumiCustomRoot)",
            CatalogClient(
                routePolicy: .init(configuration: .init(mode: .official), transport: RecoveredTransport()),
                cacheIdentity: UUID().uuidString
            )
        )

        await model.loadDetail(subject.id, includeCredits: false, force: true)

        guard case let .ready(episodes, _, _) = model.episodesState(for: subject.id) else {
            Issue.record("Expected ready state after recovery")
            return
        }
        #expect(episodes.count == 2)
        #expect(model.progress.position(for: provEp2.id) == nil)
        #expect(model.progress.position(for: "bgm-ep-88002")?.positionSeconds == 1320)
        #expect(model.manualWatchOverrides["bgm-ep-88002"] == true)
        #expect(model.syncQueue.items.contains { $0.entity == "episode:88002" && $0.value == 1 })
    }

    @Test("Unknown totalEpisodes during Bangumi outage yields empty provisional list for direct source search")
    func unknownCountDegradesToDirectSourceSearch() async {
        let (suite, defaults, model) = makeModel()
        defer {
            model.catalogDB.clear()
            model.contentStore.clear()
            defaults.removePersistentDomain(forName: suite)
        }
        let subject = makeSubject(id: "bgm-5200", bgmID: 5200, totalEpisodes: 0)
        model.catalogSubjects[subject.id] = subject
        model.bangumiRouteMode = .official

        actor FailingTransport: BangumiTransport {
            func send(_ request: URLRequest) async throws -> BangumiHTTPResult {
                throw URLError(.notConnectedToInternet)
            }
        }
        model.cachedCatalogClient = (
            "direct|\(model.bangumiRouteMode.rawValue)|\(model.bangumiCustomRoot)",
            CatalogClient(
                routePolicy: .init(configuration: .init(mode: .official), transport: FailingTransport()),
                cacheIdentity: UUID().uuidString
            )
        )

        await model.loadDetail(subject.id, includeCredits: false)
        guard case let .degradedSourceDirect(provisional, _) = model.episodesState(for: subject.id) else {
            Issue.record("Expected degradedSourceDirect")
            return
        }
        #expect(provisional.isEmpty)

        model.openEmergencySourceSearch(for: subject)
        #expect(model.sourceSelection?.subject.id == subject.id)
        #expect(model.sourceSelection?.autoStart == false)
        #expect(model.sourceSelection?.episode.isProvisional == true)
    }

    @Test("ExternalPlayIntent returns optimisticFirstEpisode for aired subjects and unavailable for upcoming")
    func externalPlayIntentAndOptimisticStart() {
        let (suite, defaults, model) = makeModel()
        defer {
            model.catalogDB.clear()
            model.contentStore.clear()
            defaults.removePersistentDomain(forName: suite)
        }
        let aired = makeSubject(id: "bgm-6001", bgmID: 6001, updateState: .available, airDate: "2024-10-01")
        let upcoming = makeSubject(id: "bgm-6002", bgmID: 6002, updateState: .scheduled, airDate: "2099-04-01")
        model.catalogSubjects[aired.id] = aired
        model.catalogSubjects[upcoming.id] = upcoming

        #expect(model.externalPlayIntent(for: aired) == .optimisticFirstEpisode)
        #expect(model.externalPlayIntent(for: upcoming) == .unavailable)

        model.playSubjectExternally(aired)
        #expect(model.sourceSelection?.subject.id == aired.id)
        #expect(model.sourceSelection?.episode.number == 1)
    }

    @Test("Switching Bangumi route mode preserves catalogReadIdentity and canonical subject image URLs")
    func routeSwitchPreservesIdentityAndCanonicalURLs() {
        let (suite, defaults, model) = makeModel()
        defer {
            model.catalogDB.clear()
            model.contentStore.clear()
            defaults.removePersistentDomain(forName: suite)
        }
        let subject = makeSubject(id: "bgm-7001", bgmID: 7001)
        model.catalogSubjects[subject.id] = subject
        let beforeIdentity = model.catalogReadIdentity

        model.bangumiRouteMode = .official
        #expect(model.catalogReadIdentity == beforeIdentity)
        #expect(model.catalogSubjects[subject.id]?.posterURL?.host == "lain.bgm.tv")
    }

    @Test("Bangumi outage enriches provisional episodes, stills, and overview from TMDB and reconciles on recovery")
    func bangumiOutageFallsBackToTMDBEpisodesStillsAndOverview() async throws {
        let (suite, defaults, model) = makeModel()
        defer {
            model.catalogDB.clear()
            model.contentStore.clear()
            defaults.removePersistentDomain(forName: suite)
        }
        let subject = Subject(
            id: "bgm-5300",
            bgmSubjectId: 5300,
            title: "TMDB 兜底测试番",
            originalTitle: "TMDB Fallback Anime",
            tagline: "",
            synopsis: "",
            year: 2026,
            season: "TV",
            genres: ["冒险"],
            posterAsset: nil,
            backdropAsset: nil,
            accentHex: "#FF2D55",
            rating: nil,
            totalEpisodes: 0,
            weekday: 1,
            broadcastTime: "",
            followState: .watching,
            updateState: .available,
            isSeasonPick: false,
            posterURL: URL(string: "https://lain.bgm.tv/pic/cover/l/aa/bb/5300.jpg"),
            airDate: nil
        )
        model.catalogSubjects[subject.id] = subject
        model.accountScope = "direct:999"
        model.bangumiRouteMode = .official

        actor FailingBangumiTransport: BangumiTransport {
            func send(_ request: URLRequest) async throws -> BangumiHTTPResult {
                throw URLError(.cannotConnectToHost)
            }
        }
        model.cachedCatalogClient = (
            "direct|\(model.bangumiRouteMode.rawValue)|\(model.bangumiCustomRoot)",
            CatalogClient(
                routePolicy: .init(configuration: .init(mode: .official), transport: FailingBangumiTransport()),
                cacheIdentity: UUID().uuidString
            )
        )

        let tvID = 810_000_000 + Int.random(in: 1...89_999_999)
        let mapped = try #require(ArtworkMapParser.parse(
            "# bangumi-tmdb-map v1\n5300\ttv/\(tvID)\t/FallbackHero.jpg\ttv/\(tvID)\tauto\t1-2:S1E1\n"
        )[5300])
        model.directTMDB = DirectTMDBClient(token: "synthetic", http: DirectHTTP { request, _ in
            let path = request.url?.path ?? ""
            if path == "/3/tv/\(tvID)" {
                return .init(
                    data: Data(#"{"name":"TMDB Fallback","overview":"来自 TMDB 的中文简介","status":"Returning Series","episode_run_time":[24],"seasons":[{"season_number":1,"name":"第一季","air_date":"2026-01-01"}]}"#.utf8),
                    status: 200, url: request.url!
                )
            }
            if path == "/3/tv/\(tvID)/season/1" {
                return .init(
                    data: Data(#"{"season_number":1,"name":"第一季","overview":"来自 TMDB 的本季简介","air_date":"2026-01-01","episodes":[{"episode_number":1,"name":"启程之日","overview":"第一话由 TMDB 提供","air_date":"2026-01-01","runtime":26,"still_path":"/FallbackEp1.jpg"},{"episode_number":2,"name":"未来篇章","overview":"尚未开播","air_date":"2099-01-01","runtime":24,"still_path":"/FallbackEp2.jpg"}]}"#.utf8),
                    status: 200, url: request.url!
                )
            }
            throw URLError(.badURL)
        }, artworkMap: { id in id == 5300 ? mapped : nil })

        await model.loadDetail(subject.id, includeCredits: false)

        guard case let .degradedSourceDirect(provisional, reason) = model.episodesState(for: subject.id) else {
            Issue.record("Expected degradedSourceDirect with TMDB episodes, got \(model.episodesState(for: subject.id))")
            return
        }
        #expect(reason.contains("TMDB"))
        #expect(provisional.count == 2)
        #expect(provisional[0].isProvisional)
        #expect(provisional[0].bgmEpisodeId == 0)
        #expect(provisional[0].title == "启程之日")
        #expect(provisional[0].synopsis == "第一话由 TMDB 提供")
        #expect(provisional[0].durationSeconds == 1560)
        #expect(provisional[0].availability == .available)
        #expect(provisional[1].availability == .scheduled)
        #expect(model.episodeStillURL(subjectID: subject.id, episode: provisional[0])?.lastPathComponent == "FallbackEp1.jpg")
        #expect(model.displaySynopsis(for: subject) == "来自 TMDB 的本季简介")
        #expect(model.catalogSubjects[subject.id]?.backdropURL?.lastPathComponent == "FallbackHero.jpg")
        #expect(model.catalogDB.episodeRecord(for: subject.id) == nil)

        // Watching a TMDB provisional episode stays local and never enters Bangumi remote sync queue.
        model.progress.record(
            subjectID: subject.id,
            episodeID: provisional[0].id,
            positionSeconds: 1500,
            durationSeconds: 1560,
            at: .now,
            subjectTitle: subject.title,
            episodeTitle: provisional[0].title,
            episodeNumber: 1,
            episodeSort: 1,
            bgmSubjectID: 5300,
            bgmEpisodeID: 0
        )
        model.enqueueWatch(provisional[0], watched: true)
        #expect(model.syncQueue.items.isEmpty)

        // Once Bangumi recovers, official episodes replace TMDB fallback, provisional stills clear, and progress reconciles.
        actor RecoveredBangumiTransport: BangumiTransport {
            func send(_ request: URLRequest) async throws -> BangumiHTTPResult {
                let path = request.url?.path ?? ""
                if path.contains("/v0/episodes") {
                    let body = """
                    {"total":2,"limit":100,"offset":0,"data":[
                      {"id":99001,"sort":1,"ep":1,"name":"正式第一话","name_cn":"正式第一话","duration":"00:24:00"},
                      {"id":99002,"sort":2,"ep":2,"name":"正式第二话","name_cn":"正式第二话","duration":"00:24:00"}
                    ]}
                    """
                    return BangumiHTTPResult(data: Data(body.utf8), statusCode: 200, headers: ["content-type": "application/json"])
                }
                let subjectBody = #"{"id":5300,"type":2,"name":"TMDB Fallback Anime","name_cn":"TMDB 兜底测试番","summary":"Bangumi 正式简介","eps":2}"#
                return BangumiHTTPResult(data: Data(subjectBody.utf8), statusCode: 200, headers: ["content-type": "application/json"])
            }
        }
        model.cachedCatalogClient = (
            "direct|\(model.bangumiRouteMode.rawValue)|\(model.bangumiCustomRoot)",
            CatalogClient(
                routePolicy: .init(configuration: .init(mode: .official), transport: RecoveredBangumiTransport()),
                cacheIdentity: UUID().uuidString
            )
        )

        await model.loadDetail(subject.id, includeCredits: false, force: true)

        guard case let .ready(official, _, _) = model.episodesState(for: subject.id) else {
            Issue.record("Expected ready state after Bangumi recovery")
            return
        }
        #expect(official.count == 2)
        #expect(official[0].title == "正式第一话")
        #expect(model.provisionalEpisodeStills[subject.id] == nil)
        #expect(model.progress.position(for: provisional[0].id) == nil)
        #expect(model.progress.position(for: "bgm-ep-99001")?.positionSeconds == 1500)
        #expect(model.syncQueue.items.contains { $0.entity == "episode:99001" && $0.value == 1 })
    }

    @Test("Slow Bangumi triggers optimistic TMDB fallback before Bangumi times out, then silently upgrades on arrival")
    func slowBangumiFastFallsBackToTMDBAndSilentlyUpgrades() async throws {
        let (suite, defaults, model) = makeModel()
        defer {
            model.catalogDB.clear()
            model.contentStore.clear()
            defaults.removePersistentDomain(forName: suite)
        }
        let subject = makeSubject(id: "bgm-5400", bgmID: 5400, totalEpisodes: 0)
        model.catalogSubjects[subject.id] = subject
        model.bangumiRouteMode = .official
        model.tmdbFastFallbackDelay = .milliseconds(60)

        actor SlowBangumiTransport: BangumiTransport {
            func send(_ request: URLRequest) async throws -> BangumiHTTPResult {
                let path = request.url?.path ?? ""
                if path.contains("/v0/episodes") {
                    try await Task.sleep(for: .milliseconds(350))
                    let body = """
                    {"total":1,"limit":100,"offset":0,"data":[
                      {"id":99101,"sort":1,"ep":1,"name":"慢回正式第一话","name_cn":"慢回正式第一话","duration":"00:24:00"}
                    ]}
                    """
                    return BangumiHTTPResult(data: Data(body.utf8), statusCode: 200, headers: ["content-type": "application/json"])
                }
                let subjectBody = #"{"id":5400,"type":2,"name":"Slow Show","name_cn":"慢回测试番","eps":1}"#
                return BangumiHTTPResult(data: Data(subjectBody.utf8), statusCode: 200, headers: ["content-type": "application/json"])
            }
        }
        model.cachedCatalogClient = (
            "direct|\(model.bangumiRouteMode.rawValue)|\(model.bangumiCustomRoot)",
            CatalogClient(
                routePolicy: .init(configuration: .init(mode: .official), transport: SlowBangumiTransport()),
                cacheIdentity: UUID().uuidString
            )
        )

        let tvID = 820_000_000 + Int.random(in: 1...89_999_999)
        let mapped = try #require(ArtworkMapParser.parse(
            "# bangumi-tmdb-map v1\n5400\ttv/\(tvID)\t/FastHero.jpg\ttv/\(tvID)\tauto\t1:S1E1\n"
        )[5400])
        model.directTMDB = DirectTMDBClient(token: "synthetic", http: DirectHTTP { request, _ in
            let path = request.url?.path ?? ""
            if path == "/3/tv/\(tvID)" {
                return .init(data: Data(#"{"name":"Fast","overview":"TMDB 抢显简介","status":"Returning Series","seasons":[]}"#.utf8), status: 200, url: request.url!)
            }
            if path == "/3/tv/\(tvID)/season/1" {
                return .init(data: Data(#"{"season_number":1,"episodes":[{"episode_number":1,"name":"TMDB 抢显第一话","air_date":"2026-01-01","runtime":24,"still_path":"/FastEp1.jpg"}]}"#.utf8), status: 200, url: request.url!)
            }
            throw URLError(.badURL)
        }, artworkMap: { id in id == 5400 ? mapped : nil })

        let loadTask = Task { await model.loadDetail(subject.id, includeCredits: false) }

        // Before slow Bangumi returns (350ms), TMDB fast fallback should already be visible.
        try await Task.sleep(for: .milliseconds(180))
        if case let .degradedSourceDirect(provisional, reason) = model.episodesState(for: subject.id) {
            #expect(reason.contains("TMDB"))
            #expect(provisional.count == 1)
            #expect(provisional[0].title == "TMDB 抢显第一话")
            #expect(model.episodeStillURL(subjectID: subject.id, episode: provisional[0])?.lastPathComponent == "FastEp1.jpg")
        } else {
            Issue.record("Expected optimistic TMDB fallback while Bangumi is slow, got \(model.episodesState(for: subject.id))")
        }

        // Once slow Bangumi finishes, official episodes silently replace provisional ones.
        await loadTask.value
        guard case let .ready(official, _, _) = model.episodesState(for: subject.id) else {
            Issue.record("Expected ready state after slow Bangumi finished, got \(model.episodesState(for: subject.id))")
            return
        }
        #expect(official.count == 1)
        #expect(official[0].title == "慢回正式第一话")
        #expect(model.provisionalEpisodeStills[subject.id] == nil)
        #expect(model.detailErrors[subject.id] == nil)
    }

    @Test func displayEpisodeSynopsisAndTitleComplementBangumiAndTMDB() throws {
        let (suite, defaults, model) = try makeModel()
        defer { defaults.removePersistentDomain(forName: suite) }
        let subjectID = "bgm-5500"
        let jpEp = Episode(
            id: "bgm-ep-55001", bgmEpisodeId: 55001, subjectID: subjectID, number: 1, sort: 1,
            title: "冒険の終わり",
            synopsis: "魔王を倒した勇者一行のその後を描く、フリーレンの新たな旅が始まる。",
            durationSeconds: 1440, airDate: nil, availability: .available
        )
        let zhEp = Episode(
            id: "bgm-ep-55002", bgmEpisodeId: 55002, subjectID: subjectID, number: 2, sort: 2,
            title: "那根本不必是魔法",
            synopsis: "芙莉莲带着菲伦造访海塔，开始教导她控制魔力与使用一般攻击魔法。",
            durationSeconds: 1440, airDate: nil, availability: .available
        )
        let creditsEp = Episode(
            id: "bgm-ep-55003", bgmEpisodeId: 55003, subjectID: subjectID, number: 3, sort: 3,
            title: "第 3 话",
            synopsis: "脚本：铃木智寻\n分镜：斋藤圭一郎\n演出：斋藤圭一郎",
            durationSeconds: 1440, airDate: nil, availability: .available
        )
        let provisional = Episode.provisional(subjectID: subjectID, number: 4, title: "TMDB 临时标题", synopsis: "TMDB 临时简介")

        // Before TMDB metadata arrives, Bangumi text is returned as-is.
        #expect(model.displayEpisodeTitle(for: jpEp) == "冒険の終わり")
        #expect(model.displayEpisodeSynopsis(for: jpEp) == jpEp.synopsis)

        // Publishing an episode-only TMDB record (even with nil show/season overview) updates observed maps.
        let record = EpisodeStillRecord(
            language: "zh-CN",
            images: [:],
            episodeOverviews: [
                55001: "打倒魔王的勇者一行凯旋归来，精灵魔法使芙莉莲踏上了解人类之旅。",
                55002: "TMDB 另一版简介。",
                55003: "封印多年的魔族库瓦尔苏醒，芙莉莲与菲伦共同迎战。"
            ],
            episodeTitles: [
                55001: "冒险的终点",
                55002: "第 2 集",
                55003: "杀人魔法"
            ]
        )
        model.publishTMDBOverview(from: record, subjectID: subjectID)

        // Bangumi Japanese → TMDB Chinese wins for both title and synopsis.
        #expect(model.displayEpisodeTitle(for: jpEp) == "冒险的终点")
        #expect(model.displayEpisodeSynopsis(for: jpEp) == "打倒魔王的勇者一行凯旋归来，精灵魔法使芙莉莲踏上了解人类之旅。")
        // Bangumi already has good Chinese → Bangumi stays primary; TMDB generic "第 2 集" never overrides.
        #expect(model.displayEpisodeTitle(for: zhEp) == "那根本不必是魔法")
        #expect(model.displayEpisodeSynopsis(for: zhEp) == zhEp.synopsis)
        // Bangumi generic title + credits-only desc → TMDB real Chinese title and synopsis win.
        #expect(model.displayEpisodeTitle(for: creditsEp) == "杀人魔法")
        #expect(model.displayEpisodeSynopsis(for: creditsEp) == "封印多年的魔族库瓦尔苏醒，芙莉莲与菲伦共同迎战。")
        // Provisional episodes keep their own synthesized TMDB metadata untouched.
        #expect(model.displayEpisodeTitle(for: provisional) == "TMDB 临时标题")
        #expect(model.displayEpisodeSynopsis(for: provisional) == "TMDB 临时简介")

        // Changing TMDB language clears observed episode metadata maps cleanly.
        model.tmdbLanguage = "en-US"
        #expect(model.tmdbEpisodeOverviewsBySubject.isEmpty)
        #expect(model.tmdbEpisodeTitlesBySubject.isEmpty)
    }

    @Test func continuationSeasonCoordinatesDisplayAndDanmakuBindingPersist() {
        let (suite, defaults, model) = makeModel()
        defer { defaults.removePersistentDomain(forName: suite) }

        let subject = Subject(
            id: "bgm-552001", bgmSubjectId: 552001,
            title: "正相反的你与我 第二季", originalTitle: "正反対な君と僕 第2期",
            tagline: "", synopsis: "", year: 2026, season: "TV", genres: ["恋爱"],
            posterAsset: nil, backdropAsset: nil, accentHex: "#FB7299", rating: 8.1,
            totalEpisodes: 13, weekday: 1, broadcastTime: "23:00",
            followState: .watching, updateState: .available, isSeasonPick: false
        )
        // Simulate dirty Bangumi data where `ep` equals `sort` (13..25).
        let eps = (13...25).map { sort in
            Episode(
                id: "bgm-ep-\(552000 + sort)", bgmEpisodeId: 552000 + sort,
                subjectID: subject.id, number: sort, sort: Double(sort),
                title: sort == 13 ? "平安夜" : "第 \(sort) 话",
                synopsis: "", durationSeconds: 1440, airDate: nil, availability: .available
            )
        }
        model.catalogSubjects[subject.id] = subject
        model.catalogEpisodes[subject.id] = eps

        let first = eps[0]
        let ctx = model.sourceMatchContext(for: subject, episode: first)
        #expect(ctx.sort == 13)
        #expect(ctx.ep == 1)
        #expect(ctx.isContinuationSeason)
        #expect(ctx.seasonSpan?.minSort == 13)
        #expect(ctx.seasonSpan?.maxSort == 25)
        #expect(model.episodeShortLabel(for: first, in: subject) == "第 13 话")
        #expect(model.episodeBadge(for: first, in: subject) == "EP 13")
        #expect(model.episodeFullLine(for: first, in: subject) == "第 13 话 · 平安夜")
        #expect(model.episodeMatchingLabel(for: first, in: subject) == "第 13 话（本季第 1 话）")

        // Confirming a real danmaku candidate records per-subject offset binding (-12).
        let candidate = DanmakuCandidate(
            id: "180000001",
            danmakuEpisodeID: "180000001",
            title: "正相反的你与我 第二季 · 第1话 平安夜",
            detail: "弹弹play · 按本季第 1 集对应",
            isRecommended: true,
            confidence: .definite,
            animeID: 18000,
            animeTitle: "正相反的你与我 第二季",
            parsedEpisodeNumber: 1,
            coordinateSystem: .seasonRestarted
        )
        model.confirmDanmaku(candidate, for: first)
        let savedBinding = model.subjectTrackPreferences[subject.id]?.danmakuBinding
        #expect(savedBinding?.animeID == 18000)
        #expect(savedBinding?.episodeOffset == -12)
        #expect(savedBinding?.targetEpisodeNumber(for: 14) == 2)
    }

    @Test func japaneseBangumiMovieAndSequelUseChineseTMDBOverview() {
        let (suite, defaults, model) = makeModel()
        defer { defaults.removePersistentDomain(forName: suite) }

        let movie = Subject(
            id: "bgm-269090", bgmSubjectId: 269090,
            title: "你好世界", originalTitle: "HELLO WORLD",
            tagline: "2019-09-20 · 剧场版",
            synopsis: "「お前は今日から三か月後、一行瑠璃と恋人同士になる」",
            year: 2019, season: "剧场版", genres: ["恋爱", "科幻"],
            posterAsset: nil, backdropAsset: nil, accentHex: "#4D88FF", rating: 6.8,
            totalEpisodes: 1, weekday: 0, broadcastTime: "00:00",
            followState: .planned, updateState: .available, isSeasonPick: false
        )
        let movieZh = "在京都居住的内向男高中生直实面前，突然出现从10年后穿越而来26岁的自己。"
        model.publishTMDBOverview(
            from: EpisodeStillRecord(
                language: "zh-CN",
                images: [:],
                showOverview: movieZh,
                subjectOverview: movieZh,
                tagline: "即使世界毁灭，我也想再见你一面"
            ),
            subjectID: movie.id
        )
        #expect(model.displayTagline(for: movie) == "即使世界毁灭，我也想再见你一面")
        #expect(model.displaySynopsis(for: movie) == movieZh)

        let sequel = Subject(
            id: "bgm-269091", bgmSubjectId: 269091,
            title: "续篇", originalTitle: "Sequel",
            tagline: "", synopsis: "別の物語が始まる。",
            year: 2024, season: "TV", genres: ["剧情"],
            posterAsset: nil, backdropAsset: nil, accentHex: "#4D88FF", rating: 7.5,
            totalEpisodes: 12, weekday: 1, broadcastTime: "00:00",
            followState: .planned, updateState: .available, isSeasonPick: false
        )
        model.publishTMDBOverview(
            from: EpisodeStillRecord(language: "zh-CN", images: [:], showOverview: "整部作品中文总简介"),
            subjectID: sequel.id
        )
        #expect(model.displaySynopsis(for: sequel) == "整部作品中文总简介")
    }
}
