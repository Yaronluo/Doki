import Foundation
import Testing
@testable import DokiCore

private actor EnrichmentRequestLog {
    private var paths: [String] = []

    func append(_ path: String) {
        paths.append(path)
    }

    func snapshot() -> [String] {
        paths
    }
}

@Suite("Subject TMDB enrichment")
struct SubjectEnrichmentTests {
    private func makeRecord(
        language: String = "zh-CN",
        overview: String? = "中文简介",
        showOverview: String? = nil,
        tagline: String? = nil,
        updatedAt: Date = Date(timeIntervalSince1970: 1_700_000_000)
    ) -> SubjectTMDBEnrichment {
        SubjectTMDBEnrichment(
            language: language,
            mapRef: "map-ref",
            tmdbMediaType: "tv",
            tmdbID: 42,
            tmdbSeason: 2,
            subjectOverview: overview,
            showOverview: showOverview,
            tagline: tagline,
            updatedAt: updatedAt
        )
    }

    @Test func matchesChecksVersionNormalizedLanguageAndOptionalMapRef() {
        let record = makeRecord()
        #expect(record.version == SubjectTMDBEnrichment.currentVersion)
        #expect(record.matches(language: "zh-cn"))
        #expect(!record.matches(language: "zh-TW"))
        #expect(record.matches(language: "zh-CN", mapRef: "map-ref"))
        #expect(!record.matches(language: "zh-CN", mapRef: "other-ref"))
        #expect(record.matches(language: "zh-CN", mapRef: nil))

        var stale = record
        stale.version = 0
        #expect(!stale.matches(language: "zh-CN"))
    }

    @Test func preferredOverviewTrimsAndFallsBackToShowOverview() {
        let season = makeRecord(overview: "  第一季简介  ", showOverview: "整部剧简介")
        #expect(season.preferredOverview == "第一季简介")
        let show = makeRecord(overview: "   ", showOverview: "  整部剧简介 ")
        #expect(show.preferredOverview == "整部剧简介")
        let empty = makeRecord(overview: nil, showOverview: nil)
        #expect(empty.preferredOverview == nil)
    }

    @Test func catalogDBPersistsLoadsPrunesPinsAndClearsEnrichments() {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("doki-enrichment-db-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let db = DokiCatalogDB(fileURL: dir.appendingPathComponent("catalog.sqlite"))

        let pinned = makeRecord(overview: "置顶简介", tagline: "置顶标语")
        let old = makeRecord(overview: "旧简介")
        let recent = makeRecord(overview: "新简介")

        db.saveSubjectEnrichment(pinned, for: "bgm-pinned", isPinned: true, sync: true)
        Thread.sleep(forTimeInterval: 0.01)
        db.saveSubjectEnrichment(old, for: "bgm-old", sync: true)
        Thread.sleep(forTimeInterval: 0.01)
        db.saveSubjectEnrichment(recent, for: "bgm-recent", sync: true)

        #expect(db.subjectEnrichment(for: "bgm-pinned") == pinned)
        #expect(db.subjectEnrichment(for: "bgm-recent") == recent)
        let all = db.allSubjectEnrichments()
        #expect(all.count == 3)
        let limited = db.allSubjectEnrichments(limit: 2)
        #expect(Set(limited.keys) == ["bgm-pinned", "bgm-recent"])

        db.prune(
            maxUnpinnedSubjects: 10,
            maxUnpinnedEpisodeLists: 10,
            maxUnpinnedStills: 10,
            maxUnpinnedEnrichments: 1,
            sync: true
        )
        #expect(db.subjectEnrichment(for: "bgm-pinned") != nil)
        #expect(db.subjectEnrichment(for: "bgm-recent") != nil)
        #expect(db.subjectEnrichment(for: "bgm-old") == nil)

        // Re-save old and move the pin to it: updatePinnedIDs must maintain
        // the enrichment table independently of the other cached tables.
        db.saveSubjectEnrichment(old, for: "bgm-old", sync: true)
        db.updatePinnedIDs(["bgm-old"], sync: true)
        db.prune(
            maxUnpinnedSubjects: 10,
            maxUnpinnedEpisodeLists: 10,
            maxUnpinnedStills: 10,
            maxUnpinnedEnrichments: 0,
            sync: true
        )
        #expect(db.subjectEnrichment(for: "bgm-old") != nil)
        #expect(db.subjectEnrichment(for: "bgm-pinned") == nil)
        #expect(db.subjectEnrichment(for: "bgm-recent") == nil)

        db.clear()
        #expect(db.subjectEnrichment(for: "bgm-old") == nil)
        db.saveSubjectEnrichment(recent, for: "bgm-after-clear", sync: true)
        #expect(db.subjectEnrichment(for: "bgm-after-clear") == recent)
    }

    @Test func catalogDBDefaultPruneKeepsFourHundredUnpinnedEnrichments() {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("doki-enrichment-prune-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let db = DokiCatalogDB(fileURL: dir.appendingPathComponent("catalog.sqlite"))

        for index in 0..<402 {
            db.saveSubjectEnrichment(
                makeRecord(overview: "简介 \(index)"),
                for: "bgm-\(index)"
            )
        }
        db.flush()
        db.prune(sync: true)

        let remaining = db.allSubjectEnrichments(limit: 1_000)
        #expect(remaining.count == 400)
    }

    @Test func subjectEnrichmentFetchesMovieOverviewAndTagline() async throws {
        let seed = Int.random(in: 1_000_000...9_999_999)
        let subjectID = seed
        let movieID = seed + 1
        let mapping = try #require(try ArtworkMapParser.parse(
            "# bangumi-tmdb-map v1\n\(subjectID)\tmovie/\(movieID)\t/B.jpg\tmovie/\(movieID)\tauto\t\n"
        )[subjectID])
        let body = """
        {"title":"Movie","overview":"一个关于电影的中文简介。","tagline":"电影标语","translations":{"translations":[]}}
        """
        let client = DirectTMDBClient(token: "synthetic", http: DirectHTTP { request, _ in
            #expect(request.url?.path == "/3/movie/\(movieID)")
            let query = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems ?? []
            #expect(query.contains { $0.name == "append_to_response" && $0.value == "translations" })
            #expect(query.contains { $0.name == "language" && $0.value == "zh-CN" })
            return .init(data: Data(body.utf8), status: 200, url: request.url!)
        }, artworkMap: { id in id == subjectID ? mapping : nil })

        let record = try #require(try await client.subjectEnrichment(subjectID: subjectID, language: "zh-CN"))
        #expect(record.version == SubjectTMDBEnrichment.currentVersion)
        #expect(record.language == "zh-CN")
        #expect(record.tmdbMediaType == "movie")
        #expect(record.tmdbID == movieID)
        #expect(record.tmdbSeason == nil)
        #expect(record.subjectOverview == "一个关于电影的中文简介。")
        #expect(record.showOverview == "一个关于电影的中文简介。")
        #expect(record.tagline == "电影标语")
        #expect(record.preferredOverview == "一个关于电影的中文简介。")
        #expect(record.matches(language: "zh-cn"))
        #expect(record.mapRef == mapping.stillsBuildKey)
    }

    @Test func subjectEnrichmentFetchesTVShowAndSeasonWithTraditionalChineseFallback() async throws {
        let seed = Int.random(in: 1_000_000...9_999_999)
        let subjectID = seed
        let tvID = seed + 1
        let mapping = try #require(try ArtworkMapParser.parse(
            "# bangumi-tmdb-map v1\n\(subjectID)\ttv/\(tvID)\t/T.jpg\ttv/\(tvID)\tauto\t1-12:S2E1\n"
        )[subjectID])
        let log = EnrichmentRequestLog()
        let showBody = """
        {"name":"Show","overview":"整部剧的中文简介。","tagline":"剧集标语","translations":{"translations":[]},"first_air_date":"2020-01-01"}
        """
        let seasonBody = """
        {"season_number":2,"name":"Season 2","overview":"An English fallback overview.","translations":{"translations":[{"iso_3166_1":"TW","iso_639_1":"zh","data":{"overview":"這是一個關於友情與冒險的故事。","tagline":null}}]},"episodes":[]}
        """
        let client = DirectTMDBClient(token: "synthetic", http: DirectHTTP { request, _ in
            let path = request.url?.path ?? ""
            await log.append(path)
            let query = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems ?? []
            #expect(query.contains { $0.name == "append_to_response" && $0.value == "translations" })
            #expect(!path.contains("/episodes"))
            #expect(!path.contains("/images"))
            if path == "/3/tv/\(tvID)" {
                return .init(data: Data(showBody.utf8), status: 200, url: request.url!)
            }
            if path == "/3/tv/\(tvID)/season/2" {
                return .init(data: Data(seasonBody.utf8), status: 200, url: request.url!)
            }
            Issue.record("unexpected path \(path)")
            return .init(data: Data(), status: 404, url: request.url!)
        }, artworkMap: { id in id == subjectID ? mapping : nil })

        let record = try #require(try await client.subjectEnrichment(subjectID: subjectID, language: "zh-CN"))
        #expect(record.tmdbMediaType == "tv")
        #expect(record.tmdbID == tvID)
        #expect(record.tmdbSeason == 2)
        #expect(record.subjectOverview == "这是一个关于友情与冒险的故事。")
        #expect(record.showOverview == "整部剧的中文简介。")
        #expect(record.tagline == "剧集标语")
        #expect(record.preferredOverview == "这是一个关于友情与冒险的故事。")
        #expect(record.mapRef == mapping.stillsBuildKey)
        let paths = await log.snapshot()
        #expect(Set(paths) == ["/3/tv/\(tvID)", "/3/tv/\(tvID)/season/2"])
    }

    @Test func subjectEnrichmentReturnsNilForUnmappedSubjectWithoutNetwork() async throws {
        let subjectID = Int.random(in: 1_000_000...9_999_999)
        let client = DirectTMDBClient(token: "synthetic", http: DirectHTTP { request, _ in
            Issue.record("unexpected request \(request.url?.absoluteString ?? "")")
            return .init(data: Data(), status: 500, url: request.url!)
        }, artworkMap: { _ in nil })

        let record = try await client.subjectEnrichment(subjectID: subjectID, language: "zh-CN")
        #expect(record == nil)
    }
}
