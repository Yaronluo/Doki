import Foundation
import Testing
@testable import DokiCore

struct DirectEpisodeArtworkTests {
    private func episodes(_ rows: [[String: Any]]) throws -> [CatalogEpisode] {
        try JSONDecoder().decode([CatalogEpisode].self, from: JSONSerialization.data(withJSONObject: rows))
    }
    private func client(tv: Int, ref: String, mapping: String, response: String) throws -> DirectTMDBClient {
        let map = try #require(ArtworkMapParser.parse("# bangumi-tmdb-map v1\n42\ttv/\(tv)\t/test.jpg\t\(ref)\tauto\t\(mapping)\n")[42])
        let data = Data(response.utf8)
        return DirectTMDBClient(token: "synthetic", http: DirectHTTP { request, _ in
            #expect(request.url?.host == "api.themoviedb.org")
            let path = request.url?.path ?? ""
            #expect(path == "/3/tv/\(tv)" || path == "/3/tv/\(tv)/season/1")
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer synthetic")
            if path == "/3/tv/\(tv)" {
                let detail = Data(#"{"name":"Show","overview":"Show overview","status":"Ended","seasons":[{"season_number":1,"name":"Season 1","air_date":"2026-10-01"}]}"#.utf8)
                return .init(data: detail, status: 200, url: request.url!)
            }
            return .init(data: data, status: 200, url: request.url!)
        }, artworkMap: { _ in map })
    }
    @Test func wholeSeriesReferenceLoadsMappedSeasonByStableEpisodeIdentity() async throws {
        let client = try client(tv: 900011, ref: "tv/900011", mapping: "SP1:S0E1 1-2:S1E3", response: #"{"season_number":1,"episodes":[{"episode_number":4,"still_path":"/four.jpg"},{"episode_number":3,"still_path":"/three.jpg"}]}"#)
        let entries = try episodes([["id": 82, "sort": 2, "name": "Second"], ["id": 81, "sort": 1, "name": "First"], ["id": 83, "sort": 3, "name": "Unmapped"]])
        let resolved = try await client.episodeImages(subjectID: 42, episodes: entries)
        #expect(resolved.images[81]?.lastPathComponent == "three.jpg")
        #expect(resolved.images[82]?.lastPathComponent == "four.jpg")
        #expect(resolved.images[83] == nil)
        #expect(resolved.language == TMDBLanguage.default)
        #expect(resolved.mapRef?.contains("tv/900011") == true)
    }
    @Test func continuingBangumiSortsResolveWholeSeriesStillsByEpisodeOrder() async throws {
        let rows: [[String: Any]] = (13...25).map { sort in
            ["id": 2000 + sort, "sort": sort, "ep": sort - 12, "name": "E\(sort - 12)"]
        }
        let entries = try episodes(rows)
        let stills = (13...25).map { #"{"episode_number":\#($0),"still_path":"/e\#($0).jpg"}"# }
            .joined(separator: ",")
        let client = try client(
            tv: 910001, ref: "tv/910001", mapping: "S1E13",
            response: #"{"season_number":1,"episodes":[\#(stills)]}"#)
        let resolved = try await client.episodeImages(subjectID: 42, episodes: entries)
        #expect(resolved.images.count == 13)
        // The first season-2 chapter has Bangumi sort 13 but maps to TMDB S1E13,
        // not S1E25 or a nonexistent S1E26.
        #expect(resolved.images[2013]?.lastPathComponent == "e13.jpg")
        #expect(resolved.images[2014]?.lastPathComponent == "e14.jpg")
        #expect(resolved.images[2025]?.lastPathComponent == "e25.jpg")
    }
    @Test func newerEpisodeRequiresAnchoredNumberAndDateOffset() async throws {
        let client = try client(tv: 900012, ref: "tv/900012", mapping: "1:S1E3", response: #"{"season_number":1,"episodes":[{"episode_number":3,"air_date":"2026-10-04","still_path":"/first.jpg"},{"episode_number":4,"air_date":"2026-10-11","still_path":"/second.jpg"},{"episode_number":5,"air_date":"2026-10-20","still_path":"/wrongdate.jpg"},{"episode_number":6,"air_date":"2026-10-25","still_path":null},{"episode_number":7,"air_date":"2026-11-01","still_path":"/nodate.jpg"}]}"#)
        let entries = try episodes([
            ["id": 81, "sort": 1, "name": "Anchor", "airdate": "2026-10-03"],
            ["id": 82, "sort": 2, "name": "New", "airdate": "2026-10-10"],
            ["id": 83, "sort": 3, "name": "Wrong date", "airdate": "2026-10-17"],
            ["id": 84, "sort": 4, "name": "No still", "airdate": "2026-10-24"],
            ["id": 85, "sort": 5, "name": "No date"],
            ["id": 86, "sort": 1.5, "name": "Special", "airdate": "2026-10-10"]])
        let resolved = try await client.episodeImages(subjectID: 42, episodes: entries)
        #expect(resolved.images[81]?.lastPathComponent == "first.jpg")
        #expect(resolved.images[82]?.lastPathComponent == "second.jpg")
        #expect(resolved.images[83] == nil)
        #expect(resolved.images[84] == nil)
    }
    @Test func unmappedEpisodeMatchesByAirDateWithoutExplicitAnchor() async throws {
        let entries = try episodes([
            ["id": 81, "sort": 1, "name": "Anchor", "airdate": "2026-10-03"],
            ["id": 82, "sort": 2, "name": "New", "airdate": "2026-10-10"]
        ])
        let client = try client(
            tv: 900013, ref: "tv/900013/season/1", mapping: "1:S1E1",
            response: #"{"season_number":1,"episodes":[{"episode_number":1,"air_date":"2026-10-03","still_path":"/first.jpg"},{"episode_number":2,"air_date":"2026-10-10","still_path":"/second.jpg"}]}"#)
        let resolved = try await client.episodeImages(subjectID: 42, episodes: entries)
        #expect(resolved.images.count == 2)
        #expect(resolved.images[82]?.lastPathComponent == "second.jpg")
        let restricted = try self.client(tv: 900014, ref: "tv/900014/season/0", mapping: "1:S1E1", response: "{}")
        #expect(try await restricted.episodeImages(subjectID: 42, episodes: entries).images.isEmpty)
    }
    @Test func sameDayOrdinalPairsDualBroadcast() async throws {
        let client = try client(
            tv: 900015, ref: "tv/900015", mapping: "1:S1E1",
            response: #"{"season_number":1,"episodes":[{"episode_number":1,"air_date":"2026-10-03","still_path":"/first.jpg"},{"episode_number":2,"air_date":"2026-10-10","still_path":"/second.jpg"},{"episode_number":3,"air_date":"2026-10-10","still_path":"/third.jpg"},{"episode_number":4,"air_date":"2026-10-17","still_path":"https://wrong.example/third.jpg"}]}"#)
        let entries = try episodes([
            ["id": 81, "sort": 1, "name": "Anchor", "airdate": "2026-10-03"],
            ["id": 82, "sort": 2, "name": "Dual A", "airdate": "2026-10-10"],
            ["id": 83, "sort": 3, "name": "Dual B", "airdate": "2026-10-10"],
            ["id": 84, "sort": 4, "name": "Unsafe", "airdate": "2026-10-17"]
        ])
        let resolved = try await client.episodeImages(subjectID: 42, episodes: entries)
        #expect(resolved.images[81]?.lastPathComponent == "first.jpg")
        #expect(resolved.images[82]?.lastPathComponent == "second.jpg")
        #expect(resolved.images[83]?.lastPathComponent == "third.jpg")
        #expect(resolved.images[84] == nil)
    }
    @Test func stillURLsUseW500AndPublishEachSeasonInParallel() async throws {
        // Large unique TV id avoids cache hits without clearing the shared catalog cache used by parallel tests.
        let tv = 100_000_000 + Int.random(in: 1...899_999_999)
        let map = try #require(ArtworkMapParser.parse(
            "# bangumi-tmdb-map v1\n42\ttv/\(tv)\t/test.jpg\ttv/\(tv)\tauto\t1-2:S1E1 3-4:S2E1\n"
        )[42])
        let season1 = Data(#"{"season_number":1,"episodes":[{"episode_number":1,"still_path":"/s1e1.jpg"},{"episode_number":2,"still_path":"/s1e2.jpg"}]}"#.utf8)
        let season2 = Data(#"{"season_number":2,"episodes":[{"episode_number":1,"still_path":"/s2e1.jpg"},{"episode_number":2,"still_path":"/s2e2.jpg"}]}"#.utf8)
        actor Recorder {
            var batches: [[Int: String]] = []
            var paths: [String] = []
            var languages: [String] = []
            func note(_ batch: [Int: URL]) { batches.append(batch.mapValues(\.absoluteString)) }
            func notePath(_ path: String) { paths.append(path) }
            func noteLanguage(_ value: String?) { if let value { languages.append(value) } }
        }
        let recorder = Recorder()
        let client = DirectTMDBClient(token: "synthetic", http: DirectHTTP { request, _ in
            let path = request.url?.path ?? ""
            await recorder.notePath(path)
            let lang = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?
                .queryItems?.first(where: { $0.name == "language" })?.value
            await recorder.noteLanguage(lang)
            let body: Data
            if path == "/3/tv/\(tv)" {
                body = Data(#"{"name":"Parallel","overview":"Show overview","status":"Returning Series","seasons":[{"season_number":1,"name":"Season 1","air_date":"2026-01-01"},{"season_number":2,"name":"Season 2","air_date":"2026-06-01"}]}"#.utf8)
            } else if path.hasSuffix("/season/1") { body = season1 }
            else if path.hasSuffix("/season/2") { body = season2 }
            else { throw URLError(.badURL) }
            return .init(data: body, status: 200, url: request.url!)
        }, artworkMap: { _ in map })
        let entries = try episodes([
            ["id": 1, "sort": 1, "name": "A"],
            ["id": 2, "sort": 2, "name": "B"],
            ["id": 3, "sort": 3, "name": "C"],
            ["id": 4, "sort": 4, "name": "D"]
        ])
        let resolved = try await client.episodeImages(subjectID: 42, episodes: entries, language: "en-US") { batch in
            await recorder.note(batch)
        }
        #expect(resolved.images.count == 4)
        #expect(resolved.language == "en-US")
        #expect(resolved.showOverview == "Show overview")
        #expect(resolved.subjectTitle == "Parallel")
        #expect(resolved.airing?.showEnded == false)
        #expect(resolved.images[1]?.absoluteString.contains("/t/p/w500/") == true)
        let batches = await recorder.batches
        let paths = await recorder.paths
        let languages = await recorder.languages
        #expect(batches.count == 2)
        #expect(Set(batches.flatMap(\.keys)) == [1, 2, 3, 4])
        #expect(Set(paths) == Set(["/3/tv/\(tv)", "/3/tv/\(tv)/season/1", "/3/tv/\(tv)/season/2"]))
        #expect(Set(languages) == Set(["en-US"]))
    }
    @Test func normalizedEpisodeStillURLRewritesLegacyWidths() throws {
        let legacy = try #require(URL(string: "https://images.tmdb.org/t/p/w780/Still.jpg"))
        let original = try #require(URL(string: "https://image.tmdb.org/t/p/original/Still.jpg"))
        #expect(DirectTMDBClient.normalizedEpisodeStillURL(legacy)?.absoluteString
                == "https://image.tmdb.org/t/p/w500/Still.jpg")
        #expect(DirectTMDBClient.normalizedEpisodeStillURL(original)?.absoluteString
                == "https://image.tmdb.org/t/p/w500/Still.jpg")
    }
    @Test func tmdbLanguageFollowsLocaleLikeIzuko() {
        let zh = Locale(identifier: "zh-Hans")
        let zhTW = Locale(identifier: "zh-Hant-TW")
        let enUS = Locale(identifier: "en_US")
        let ja = Locale(identifier: "ja_JP")
        #expect(TMDBLanguage.fromLocale(zh) == "zh-CN" || TMDBLanguage.fromLocale(zh).hasPrefix("zh"))
        #expect(TMDBLanguage.fromLocale(zhTW).hasPrefix("zh"))
        #expect(TMDBLanguage.fromLocale(enUS).hasPrefix("en"))
        #expect(TMDBLanguage.fromLocale(ja).hasPrefix("ja"))
        #expect(TMDBLanguage.preferred(override: nil, locale: zh).hasPrefix("zh"))
        #expect(TMDBLanguage.preferred(override: "en-US", locale: zh) == "en-US")
        #expect(TMDBLanguage.normalized("en") == "en-US")
        #expect(TMDBLanguage.normalized("ja-JP") == "ja-JP")
        #expect(TMDBLanguage.prefersLocalizedText("en-US"))
        #expect(!TMDBLanguage.prefersLocalizedText("zh-CN"))
        #expect(TMDBLanguage.options.first?.code == "zh-CN")
    }
    @Test func episodeStillRecordRejectsLanguageOrMapMismatch() {
        let record = EpisodeStillRecord(
            language: "zh-CN",
            mapRef: "tv/1\t1:S1E1",
            images: [1: "https://image.tmdb.org/t/p/w500/a.jpg"],
            newestAirDate: "2026-01-01",
            subjectOverview: "季简介",
            airing: TMDBAiring(
                fetchedOn: "2026-01-01",
                showEnded: false,
                seasonAirDates: ["2025-01-01", "2025-01-08"]
            )
        )
        #expect(record.matches(language: "zh-CN", mapRef: "tv/1\t1:S1E1"))
        #expect(!record.matches(language: "en-US", mapRef: "tv/1\t1:S1E1"))
        #expect(!record.matches(language: "zh-CN", mapRef: "tv/2\t1:S1E1"))
        #expect(record.needsRefresh(wantedNewestAirDate: "2026-02-01"))
        #expect(!record.needsRefresh(wantedNewestAirDate: "2025-12-01"))
        #expect(record.airing?.kind(today: "2026-01-10", subjectEpisodeCount: 2) == .completed)
        #expect(record.subjectOverview == "季简介")
    }
    @Test func mappedSeasonsAndPrewarmRespectRestrictedSeasonAndCustomRelay() async throws {
        #expect(DirectTMDBClient.mappedSeasons(in: "SP1:S0E1 1-12:S1E1 13-24:S2E1") == [1, 2])
        #expect(DirectTMDBClient.mappedSeasons(in: "1-12:S1E1 13-24:S2E1", restrictedSeason: 2) == [2])

        let tv = 100_000_000 + Int.random(in: 1...899_999_999)
        let map = try #require(ArtworkMapParser.parse(
            "# bangumi-tmdb-map v1\n42\ttv/\(tv)\t/test.jpg\ttv/\(tv)\tauto\t1-2:S1E1 3-4:S2E1\n"
        )[42])
        actor RequestLog {
            var calls: [(host: String?, path: String, relayKey: String?)] = []
            func append(host: String?, path: String, relayKey: String?) {
                calls.append((host, path, relayKey))
            }
        }
        let log = RequestLog()
        let client = DirectTMDBClient(
            token: "synthetic",
            apiHost: "https://tmdb-relay.example/",
            relayKey: "relay-secret-1",
            http: DirectHTTP { request, _ in
                let path = request.url?.path ?? ""
                await log.append(
                    host: request.url?.host,
                    path: path,
                    relayKey: request.value(forHTTPHeaderField: "X-Doki-Relay-Key")
                )
                let body: Data
                if path == "/3/tv/\(tv)" {
                    body = Data(#"{"name":"Relay","overview":"Overview","status":"Ended","seasons":[]}"#.utf8)
                } else if path.hasSuffix("/season/1") || path.hasSuffix("/season/2") {
                    body = Data(#"{"season_number":\#(path.hasSuffix("/1") ? 1 : 2),"episodes":[]}"#.utf8)
                } else {
                    throw URLError(.badURL)
                }
                return .init(data: body, status: 200, url: request.url!)
            },
            artworkMap: { _ in map }
        )
        await client.prewarmEpisodeMetadata(subjectID: 42, language: "zh-CN")
        let calls = await log.calls
        #expect(Set(calls.map(\.path)) == Set(["/3/tv/\(tv)", "/3/tv/\(tv)/season/1", "/3/tv/\(tv)/season/2"]))
        #expect(calls.allSatisfy { $0.host == "tmdb-relay.example" && $0.relayKey == "relay-secret-1" })
    }

    @Test func animeMovieWithMovieRefResolvesSingleEpisodeStillAndOverview() async throws {
        let movieID = 372058_00 + Int.random(in: 1...99_999)
        let map = try #require(ArtworkMapParser.parse(
            "# bangumi-tmdb-map v1\n160209\tmovie/\(movieID)\t/YourNameMap.jpg\tmovie/\(movieID)\tauto\t\n"
        )[160209])
        actor Log {
            var paths: [String] = []
            var batches: [[Int: URL]] = []
            func notePath(_ p: String) { paths.append(p) }
            func noteBatch(_ b: [Int: URL]) { batches.append(b) }
        }
        let log = Log()
        let client = DirectTMDBClient(token: "synthetic", http: DirectHTTP { request, _ in
            let path = request.url?.path ?? ""
            await log.notePath(path)
            if path == "/3/movie/\(movieID)" {
                let data = Data(#"{"title":"你的名字。","overview":"电影简介","backdrop_path":"/YourNameAPI.jpg","release_date":"2016-08-26"}"#.utf8)
                return .init(data: data, status: 200, url: request.url!)
            }
            throw URLError(.badURL)
        }, artworkMap: { _ in map })

        let entries = try episodes([["id": 5001, "sort": 1, "name": "正片", "airdate": "2016-08-26"]])
        let resolved = try await client.episodeImages(subjectID: 160209, episodes: entries) { batch in
            await log.noteBatch(batch)
        }
        #expect(resolved.images[5001]?.absoluteString == "https://image.tmdb.org/t/p/w500/YourNameMap.jpg")
        #expect(resolved.showOverview == "电影简介")
        #expect(resolved.subjectOverview == "电影简介")
        #expect(await log.batches.count == 1)
        #expect(await log.paths == ["/3/movie/\(movieID)"])
    }

    @Test func animeMovieWithEmptyStillRefsResolvesFromMovieIdentityAndMultiPartUsesBackdrops() async throws {
        let movieID = 413594_00 + Int.random(in: 1...99_999)
        let map = try #require(ArtworkMapParser.parse(
            "# bangumi-tmdb-map v1\n148099\tmovie/\(movieID)\t/Primary.jpg\t\tauto\t\n"
        )[148099])
        #expect(map.stillsBuildKey == "movie/\(movieID)\t")
        let client = DirectTMDBClient(token: "synthetic", http: DirectHTTP { request, _ in
            let path = request.url?.path ?? ""
            if path == "/3/movie/\(movieID)" {
                return .init(data: Data(#"{"title":"Part Movie","overview":"Movie overview","backdrop_path":"/Primary.jpg"}"#.utf8), status: 200, url: request.url!)
            }
            if path == "/3/movie/\(movieID)/images" {
                return .init(data: Data(#"{"backdrops":[{"file_path":"/ShotA.jpg","aspect_ratio":1.78,"width":1920,"vote_count":20},{"file_path":"/ShotB.jpg","aspect_ratio":1.78,"width":1920,"vote_count":10}]}"#.utf8), status: 200, url: request.url!)
            }
            throw URLError(.badURL)
        }, artworkMap: { _ in map })

        let twoParts = try episodes([["id": 7001, "sort": 1, "name": "前篇"], ["id": 7002, "sort": 2, "name": "后篇"]])
        let resolved = try await client.episodeImages(subjectID: 148099, episodes: twoParts)
        #expect(resolved.images[7001]?.lastPathComponent == "Primary.jpg")
        #expect(resolved.images[7002]?.lastPathComponent == "ShotA.jpg")
    }

    @Test func recapMovieWithTVStillReferenceKeepsTVSeasonPath() async throws {
        let tv = 31724_00 + Int.random(in: 1...99_999)
        let map = try #require(ArtworkMapParser.parse(
            "# bangumi-tmdb-map v1\n8\tmovie/1263462\t/MovieHero.jpg\ttv/\(tv)\tauto\tS2E1\n"
        )[8])
        let client = DirectTMDBClient(token: "synthetic", http: DirectHTTP { request, _ in
            let path = request.url?.path ?? ""
            if path == "/3/tv/\(tv)" {
                return .init(data: Data(#"{"name":"TV","overview":"TV overview","status":"Ended","seasons":[]}"#.utf8), status: 200, url: request.url!)
            }
            if path == "/3/tv/\(tv)/season/2" {
                return .init(data: Data(#"{"season_number":2,"episodes":[{"episode_number":1,"still_path":"/RecapStill.jpg"}]}"#.utf8), status: 200, url: request.url!)
            }
            throw URLError(.badURL)
        }, artworkMap: { _ in map })

        let entries = try episodes([["id": 8001, "sort": 1, "name": "特别篇"]])
        let resolved = try await client.episodeImages(subjectID: 8, episodes: entries)
        #expect(resolved.images[8001]?.lastPathComponent == "RecapStill.jpg")
    }

    @Test func searchMatchesMovieWithLocalizedTitlePrefixAndYearTolerance() async throws {
        let client = DirectTMDBClient(token: "synthetic", http: DirectHTTP { request, _ in
            let path = request.url?.path ?? ""
            if path == "/3/search/movie" {
                return .init(data: Data(#"{"results":[{"id":129,"title":"千与千寻","original_title":"千と千尋の神隠し","release_date":"2001-07-20","backdrop_path":"/Spirited.jpg","adult":false}]}"#.utf8), status: 200, url: request.url!)
            }
            return .init(data: Data(#"{"results":[]}"#.utf8), status: 200, url: request.url!)
        })
        let result = try await client.search(title: "剧场版 千与千寻", originalTitle: "千と千尋の神隠し (Alt)", year: 2002)
        #expect(result.selected?.id == 129)
        #expect(result.selected?.mediaType == "movie")
    }

    @Test func fallbackDetailResolvesExplicitAndContinuationSeasonsWithoutCrossingSplitCour() async throws {
        let tv = 410_000_000 + Int.random(in: 1...89_999_999)
        let explicitMap = try #require(ArtworkMapParser.parse(
            "# bangumi-tmdb-map v1\n42\ttv/\(tv)\t/Hero.jpg\ttv/\(tv)\tauto\t1-2:S2E1\n"
        )[42])
        let explicitClient = DirectTMDBClient(token: "synthetic", http: DirectHTTP { request, _ in
            let path = request.url?.path ?? ""
            if path == "/3/tv/\(tv)" {
                return .init(
                    data: Data(#"{"name":"Show","overview":"全剧简介","status":"Ended","episode_run_time":[24],"seasons":[{"season_number":2,"name":"第二季","air_date":"2026-04-01"}]}"#.utf8),
                    status: 200, url: request.url!
                )
            }
            if path == "/3/tv/\(tv)/season/2" {
                return .init(
                    data: Data(#"{"season_number":2,"name":"第二季","overview":"第二季中文简介","air_date":"2026-04-01","episodes":[{"episode_number":1,"name":"旅途再启","overview":"第一话剧情","air_date":"2026-04-01","runtime":25,"still_path":"/S2E1.jpg"},{"episode_number":2,"name":"雪原相遇","overview":"第二话剧情","air_date":"2026-04-08","runtime":24,"still_path":"/S2E2.jpg"},{"episode_number":3,"name":"不应越界","overview":"","air_date":"2026-04-15","runtime":24,"still_path":"/S2E3.jpg"}]}"#.utf8),
                    status: 200, url: request.url!
                )
            }
            throw URLError(.badURL)
        }, artworkMap: { _ in explicitMap })

        let explicitDetail = try #require(try await explicitClient.fallbackDetail(subjectID: 42, language: "zh-CN"))
        #expect(explicitDetail.subjectOverview == "第二季中文简介")
        #expect(explicitDetail.showOverview == "全剧简介")
        #expect(explicitDetail.backdropURL?.lastPathComponent == "Hero.jpg")
        #expect(explicitDetail.episodes.count == 2)
        #expect(explicitDetail.episodes[0].sort == 1)
        #expect(explicitDetail.episodes[0].title == "旅途再启")
        #expect(explicitDetail.episodes[0].durationSeconds == 1500)
        #expect(explicitDetail.episodes[0].stillURL?.lastPathComponent == "S2E1.jpg")
        #expect(explicitDetail.episodes[1].sort == 2)
        #expect(explicitDetail.episodes[1].title == "雪原相遇")

        // Continuation mapping with knownTotalEpisodes caps split-cour episodes cleanly.
        let tv2 = 510_000_000 + Int.random(in: 1...89_999_999)
        let contMap = try #require(ArtworkMapParser.parse(
            "# bangumi-tmdb-map v1\n43\ttv/\(tv2)\t/Hero2.jpg\ttv/\(tv2)\tauto\tS1E13\n"
        )[43])
        let contClient = DirectTMDBClient(token: "synthetic", http: DirectHTTP { request, _ in
            let path = request.url?.path ?? ""
            if path == "/3/tv/\(tv2)" {
                return .init(data: Data(#"{"name":"Cour","overview":"整部简介","status":"Returning Series","seasons":[]}"#.utf8), status: 200, url: request.url!)
            }
            if path == "/3/tv/\(tv2)/season/1" {
                return .init(data: Data(#"{"season_number":1,"episodes":[{"episode_number":12,"name":"旧篇末话"},{"episode_number":13,"name":"新篇一","still_path":"/E13.jpg"},{"episode_number":14,"name":"新篇二","still_path":"/E14.jpg"},{"episode_number":15,"name":"溢出话","still_path":"/E15.jpg"}]}"#.utf8), status: 200, url: request.url!)
            }
            throw URLError(.badURL)
        }, artworkMap: { _ in contMap })

        let contDetail = try #require(try await contClient.fallbackDetail(subjectID: 43, knownTotalEpisodes: 2, language: "zh-CN"))
        #expect(contDetail.episodes.map(\.title) == ["新篇一", "新篇二"])
        #expect(contDetail.episodes.map(\.sort) == [1, 2])
        #expect(contDetail.episodes[0].stillURL?.lastPathComponent == "E13.jpg")
    }

    @Test func fallbackDetailHandlesMovieAndOverviewOnlyTVWithoutGuessingSeasons() async throws {
        let movieID = 610_000_000 + Int.random(in: 1...89_999_999)
        let movieMap = try #require(ArtworkMapParser.parse(
            "# bangumi-tmdb-map v1\n44\tmovie/\(movieID)\t/MovieHero.jpg\tmovie/\(movieID)\tauto\t\n"
        )[44])
        let movieClient = DirectTMDBClient(token: "synthetic", http: DirectHTTP { request, _ in
            let path = request.url?.path ?? ""
            if path == "/3/movie/\(movieID)" {
                return .init(data: Data(#"{"title":"剧场版测试","overview":"剧场版简介","runtime":105,"release_date":"2026-07-01","backdrop_path":"/MovieHero.jpg"}"#.utf8), status: 200, url: request.url!)
            }
            if path == "/3/movie/\(movieID)/images" {
                return .init(data: Data(#"{"backdrops":[{"file_path":"/MovieStill.jpg","aspect_ratio":1.78,"width":1920,"vote_count":5}]}"#.utf8), status: 200, url: request.url!)
            }
            throw URLError(.badURL)
        }, artworkMap: { _ in movieMap })

        let movieDetail = try #require(try await movieClient.fallbackDetail(subjectID: 44, language: "zh-CN"))
        #expect(movieDetail.subjectOverview == "剧场版简介")
        #expect(movieDetail.episodes.count == 1)
        #expect(movieDetail.episodes[0].title == "剧场版测试")
        #expect(movieDetail.episodes[0].durationSeconds == 6300)
        #expect(movieDetail.episodes[0].stillURL?.lastPathComponent == "MovieStill.jpg")

        // Bare TV map without episode mapping or restricted season returns overview only (never guesses S1).
        let bareTV = 710_000_000 + Int.random(in: 1...89_999_999)
        let bareMap = try #require(ArtworkMapParser.parse(
            "# bangumi-tmdb-map v1\n45\ttv/\(bareTV)\t/BareHero.jpg\t\tauto\t\n"
        )[45])
        let bareClient = DirectTMDBClient(token: "synthetic", http: DirectHTTP { request, _ in
            let path = request.url?.path ?? ""
            #expect(path == "/3/tv/\(bareTV)")
            return .init(data: Data(#"{"name":"Bare","overview":"仅整剧简介","first_air_date":"2025-01-01"}"#.utf8), status: 200, url: request.url!)
        }, artworkMap: { _ in bareMap })

        let bareDetail = try #require(try await bareClient.fallbackDetail(subjectID: 45, language: "zh-CN"))
        #expect(bareDetail.showOverview == "仅整剧简介")
        #expect(bareDetail.episodes.isEmpty)
    }

    @Test func episodeImagesCollectsLocalizedEpisodeOverviewsAndTitlesIncludingStilllessEpisodes() async throws {
        let tv = 810_000_000 + Int.random(in: 1...89_999_999)
        let response = #"""
        {
          "season_number": 1,
          "overview": "第一季中文简介",
          "episodes": [
            {"episode_number": 1, "air_date": "2026-10-03", "still_path": "/e1.jpg", "name": "冒险的终点", "overview": "勇者一行打倒魔王归来。"},
            {"episode_number": 2, "air_date": "2026-10-10", "still_path": null, "name": "那根本不必是魔法", "overview": "芙莉莲带着菲伦来到林间小屋。"},
            {"episode_number": 3, "air_date": "2026-10-17", "still_path": "/e3.jpg", "name": "杀人魔法", "overview": "封印多年的魔族即将苏醒。"}
          ]
        }
        """#
        let client = try client(tv: tv, ref: "tv/\(tv)", mapping: "1-2:S1E1", response: response)
        let entries = try episodes([
            ["id": 101, "sort": 1, "name": "冒険の終わり", "airdate": "2026-10-03"],
            ["id": 102, "sort": 2, "name": "別に魔法じゃなくたって…", "airdate": "2026-10-10"],
            ["id": 103, "sort": 3, "name": "人を殺す魔法", "airdate": "2026-10-17"]
        ])
        let resolved = try await client.episodeImages(subjectID: 42, episodes: entries, language: "zh-CN")
        #expect(resolved.images[101]?.lastPathComponent == "e1.jpg")
        #expect(resolved.images[102] == nil)
        #expect(resolved.images[103]?.lastPathComponent == "e3.jpg")
        // Mapped episode with still, mapped episode without still, and anchor-dated episode all keep Chinese metadata.
        #expect(resolved.episodeOverviews[101] == "勇者一行打倒魔王归来。")
        #expect(resolved.episodeOverviews[102] == "芙莉莲带着菲伦来到林间小屋。")
        #expect(resolved.episodeOverviews[103] == "封印多年的魔族即将苏醒。")
        #expect(resolved.episodeTitles[101] == "冒险的终点")
        #expect(resolved.episodeTitles[102] == "那根本不必是魔法")
        #expect(resolved.episodeTitles[103] == "杀人魔法")
        #expect(resolved.record.textVersion == EpisodeStillRecord.textVersion)
        #expect(resolved.record.episodeOverviews[102] == "芙莉莲带着菲伦来到林间小屋。")
    }

    @Test func episodeStillRecordDecodesLegacyV1JSONAndRequestsTextVersionRefresh() throws {
        let legacyJSON = #"""
        {
          "version": 4,
          "language": "zh-CN",
          "mapRef": "tv/1\t1:S1E1",
          "fetchedAt": 0,
          "images": {"101": "https://image.tmdb.org/t/p/w500/e1.jpg"},
          "subjectOverview": "旧版季简介",
          "textVersion": 1
        }
        """#
        let decoded = try JSONDecoder().decode(EpisodeStillRecord.self, from: Data(legacyJSON.utf8))
        #expect(decoded.images[101] == "https://image.tmdb.org/t/p/w500/e1.jpg")
        #expect(decoded.episodeOverviews.isEmpty)
        #expect(decoded.episodeTitles.isEmpty)
        #expect(decoded.textVersion == 1)
        // Legacy textVersion=1 forces one background refresh to populate per-episode metadata.
        #expect(!decoded.matches(language: "zh-CN", mapRef: "tv/1\t1:S1E1"))
    }

    @Test func taglineDecodesFromTVMovieAndFallsBackFromTraditionalChinese() async throws {
        // 1. Movie with direct zh-CN tagline.
        let movieID = 910_000_000 + Int.random(in: 1...89_999_999)
        let movieMap = try #require(ArtworkMapParser.parse(
            "# bangumi-tmdb-map v1\n101\tmovie/\(movieID)\t/FiveCm.jpg\tmovie/\(movieID)\tauto\t\n"
        )[101])
        let movieClient = DirectTMDBClient(token: "synthetic", http: DirectHTTP { request, _ in
            #expect(request.url?.path == "/3/movie/\(movieID)")
            #expect(request.url?.query?.contains("append_to_response=translations") == true)
            return .init(
                data: Data(#"{"title":"秒速五厘米","overview":"电影简介","tagline":"我该用怎样的速度，才能与你相遇？","backdrop_path":"/FiveCm.jpg"}"#.utf8),
                status: 200,
                url: request.url!
            )
        }, artworkMap: { _ in movieMap })
        let movieEntries = try episodes([["id": 9001, "sort": 1, "name": "正片"]])
        let movieResolved = try await movieClient.episodeImages(subjectID: 101, episodes: movieEntries, language: "zh-CN")
        #expect(movieResolved.tagline == "我该用怎样的速度，才能与你相遇？")
        #expect(movieResolved.record.tagline == "我该用怎样的速度，才能与你相遇？")

        // 2. TV show whose zh-CN tagline is empty falls back to zh-TW translation converted to Simplified Chinese.
        let tvID = 920_000_000 + Int.random(in: 1...89_999_999)
        let tvMap = try #require(ArtworkMapParser.parse(
            "# bangumi-tmdb-map v1\n102\ttv/\(tvID)\t/Frieren.jpg\ttv/\(tvID)\tauto\t1-2:S2E1\n"
        )[102])
        let tvClient = DirectTMDBClient(token: "synthetic", http: DirectHTTP { request, _ in
            let path = request.url?.path ?? ""
            if path == "/3/tv/\(tvID)" {
                let body = #"""
                {
                  "name": "葬送的芙莉莲",
                  "overview": "故事简介",
                  "tagline": "",
                  "translations": {
                    "translations": [
                      {"iso_3166_1": "JP", "iso_639_1": "ja", "data": {"tagline": "日本語キャッチコピー"}},
                      {"iso_3166_1": "TW", "iso_639_1": "zh", "data": {"tagline": "我該用怎樣的速度，才能與你相遇？"}}
                    ]
                  }
                }
                """#
                return .init(data: Data(body.utf8), status: 200, url: request.url!)
            }
            if path == "/3/tv/\(tvID)/season/2" {
                return .init(data: Data(#"{"season_number":2,"episodes":[{"episode_number":1,"still_path":"/s2e1.jpg"}]}"#.utf8), status: 200, url: request.url!)
            }
            throw URLError(.badURL)
        }, artworkMap: { _ in tvMap })
        let tvEntries = try episodes([["id": 9002, "sort": 1, "name": "第一话"]])
        let tvResolved = try await tvClient.episodeImages(subjectID: 102, episodes: tvEntries, language: "zh-CN")
        #expect(tvResolved.tagline == "我该用怎样的速度，才能与你相遇？")

        // 3. Non-Chinese language keeps strict primary tagline and does not borrow Chinese fallback.
        let enResolved = try await tvClient.episodeImages(subjectID: 102, episodes: tvEntries, language: "en-US")
        #expect(enResolved.tagline == nil)

        // 4. Bare TV mapping without still references still resolves tagline via episodeImages.
        let bareTV = 930_000_000 + Int.random(in: 1...89_999_999)
        let bareMap = try #require(ArtworkMapParser.parse(
            "# bangumi-tmdb-map v1\n103\ttv/\(bareTV)\t/Bare.jpg\t\tauto\t\n"
        )[103])
        let bareClient = DirectTMDBClient(token: "synthetic", http: DirectHTTP { request, _ in
            #expect(request.url?.path == "/3/tv/\(bareTV)")
            return .init(data: Data(#"{"name":"Bare","overview":"简介","tagline":"跨越时间的约定"}"#.utf8), status: 200, url: request.url!)
        }, artworkMap: { _ in bareMap })
        let bareResolved = try await bareClient.episodeImages(subjectID: 103, episodes: tvEntries, language: "zh-CN")
        #expect(bareResolved.tagline == "跨越时间的约定")

        // 5. V2/V3 records without current overview/tagline rules trigger refresh when current textVersion is 4.
        let v2JSON = #"{"version":4,"language":"zh-CN","mapRef":"tv/1\t1:S1E1","fetchedAt":0,"images":{"101":"https://image.tmdb.org/t/p/w500/e1.jpg"},"textVersion":2}"#
        let v2Record = try JSONDecoder().decode(EpisodeStillRecord.self, from: Data(v2JSON.utf8))
        #expect(v2Record.tagline == nil)
        #expect(!v2Record.matches(language: "zh-CN", mapRef: "tv/1\t1:S1E1"))

        let v3JSON = #"{"version":4,"language":"zh-CN","mapRef":"tv/1\t1:S1E1","fetchedAt":0,"images":{"101":"https://image.tmdb.org/t/p/w500/e1.jpg"},"textVersion":3}"#
        let v3Record = try JSONDecoder().decode(EpisodeStillRecord.self, from: Data(v3JSON.utf8))
        #expect(!v3Record.matches(language: "zh-CN", mapRef: "tv/1\t1:S1E1"))
    }

    @Test func overviewFallsBackFromTraditionalChineseAndNonChinesePrimary() async throws {
        // 1. Movie whose zh-CN overview is empty falls back to zh-TW overview converted to Simplified Chinese.
        let movieID = 940_000_000 + Int.random(in: 1...89_999_999)
        let movieMap = try #require(ArtworkMapParser.parse(
            "# bangumi-tmdb-map v1\n201\tmovie/\(movieID)\t/HelloWorld.jpg\tmovie/\(movieID)\tauto\t\n"
        )[201])
        let movieClient = DirectTMDBClient(token: "synthetic", http: DirectHTTP { request, _ in
            #expect(request.url?.path == "/3/movie/\(movieID)")
            #expect(request.url?.query?.contains("append_to_response=translations") == true)
            let body = #"""
            {
              "title": "HELLO WORLD",
              "overview": "",
              "tagline": "",
              "translations": {
                "translations": [
                  {"iso_3166_1": "JP", "iso_639_1": "ja", "data": {"overview": "日本語あらすじ"}},
                  {"iso_3166_1": "TW", "iso_639_1": "zh", "data": {"overview": "在京都居住的內向男高中生直實面前，突然出現10年後的自己。", "tagline": "即使世界毀滅，我也想再見你一面"}}
                ]
              }
            }
            """#
            return .init(data: Data(body.utf8), status: 200, url: request.url!)
        }, artworkMap: { _ in movieMap })
        let entries = try episodes([["id": 9101, "sort": 1, "name": "正片"]])
        let resolvedMovie = try await movieClient.episodeImages(subjectID: 201, episodes: entries, language: "zh-CN")
        #expect(resolvedMovie.subjectOverview?.contains("内向男高中生直实") == true)
        #expect(resolvedMovie.showOverview == resolvedMovie.subjectOverview)
        #expect(resolvedMovie.tagline == "即使世界毁灭，我也想再见你一面")

        // 2. TV season whose zh-CN overview is English (non-Chinese) falls back to zh-TW season translation;
        //    non-Chinese language ("en-US") stays strict without borrowing Chinese.
        let tvID = 950_000_000 + Int.random(in: 1...89_999_999)
        let tvMap = try #require(ArtworkMapParser.parse(
            "# bangumi-tmdb-map v1\n202\ttv/\(tvID)\t/Show.jpg\ttv/\(tvID)\tauto\t1-2:S2E1\n"
        )[202])
        let tvClient = DirectTMDBClient(token: "synthetic", http: DirectHTTP { request, _ in
            let path = request.url?.path ?? ""
            if path == "/3/tv/\(tvID)" {
                return .init(data: Data(#"{"name":"Test Show","overview":"Show summary"}"#.utf8), status: 200, url: request.url!)
            }
            if path == "/3/tv/\(tvID)/season/2" {
                #expect(request.url?.query?.contains("append_to_response=translations") == true)
                let body = #"""
                {
                  "season_number": 2,
                  "overview": "English placeholder in zh-CN",
                  "translations": {
                    "translations": [
                      {"iso_3166_1": "HK", "iso_639_1": "zh", "data": {"overview": "第二季繁體中文簡介"}}
                    ]
                  },
                  "episodes": [{"episode_number": 1, "still_path": "/s2e1.jpg"}]
                }
                """#
                return .init(data: Data(body.utf8), status: 200, url: request.url!)
            }
            throw URLError(.badURL)
        }, artworkMap: { _ in tvMap })
        let tvEntries = try episodes([["id": 9102, "sort": 1, "name": "第一话"]])
        let resolvedTVZh = try await tvClient.episodeImages(subjectID: 202, episodes: tvEntries, language: "zh-CN")
        #expect(resolvedTVZh.subjectOverview == "第二季繁体中文简介")
        let resolvedTVEn = try await tvClient.episodeImages(subjectID: 202, episodes: tvEntries, language: "en-US")
        #expect(resolvedTVEn.subjectOverview == "English placeholder in zh-CN")
    }
}
