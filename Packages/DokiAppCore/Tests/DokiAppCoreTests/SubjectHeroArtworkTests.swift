import Foundation
import Testing
@testable import DokiAppCore
import DokiCore

@MainActor
@Suite("Subject detail hero artwork", .serialized)
struct SubjectHeroArtworkTests {
    private func makeModel() -> (suite: String, defaults: UserDefaults, model: AppModel) {
        let suite = "com.doki.detail-hero.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let environment = PlatformEnvironment.testing(
            credentials: InMemoryCredentialStore(),
            resourceDirectory: URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent().deletingLastPathComponent()
                .deletingLastPathComponent().deletingLastPathComponent()
                .deletingLastPathComponent()
                .appendingPathComponent("App/SharedResources", isDirectory: true)
        )
        let model = AppModel(defaults: defaults, environment: environment)
        model.usesFixtures = false
        return (suite, defaults, model)
    }

    private func subject(id: Int) -> Subject {
        Subject(
            id: "bgm-\(id)", bgmSubjectId: id, title: "顶图测试", originalTitle: "Hero Test",
            tagline: "", synopsis: "", year: 2024, season: "TV", genres: [], posterAsset: nil,
            backdropAsset: nil, accentHex: "#FF2D55", rating: nil, totalEpisodes: 12, weekday: 1,
            broadcastTime: "", followState: .watching, updateState: .available, isSeasonPick: false,
            posterURL: nil, airDate: "2024-01-01"
        )
    }

    private func mapping(tvID: Int) throws -> MappedArtwork {
        try #require(try ArtworkMapParser.parse(
            "# bangumi-tmdb-map v1\n7101\ttv/\(tvID)\t/Hero.jpg\ttv/\(tvID)\tauto\t1-12:S2E1\n"
        )[7101])
    }

    @Test func loaderStoresSeasonPortraitAndOfficialBackdropAndDoesNotRefetch() async throws {
        let (suite, defaults, model) = makeModel()
        defer {
            model.catalogDB.clear()
            model.contentStore.clear()
            defaults.removePersistentDomain(forName: suite)
        }
        let tvID = Int.random(in: 1_000_000...9_999_999)
        let entry = try mapping(tvID: tvID)
        let subject = subject(id: 7101)
        model.catalogSubjects[subject.id] = subject
        let counter = DetailHeroCounter()
        model.directTMDB = DirectTMDBClient(token: "synthetic", http: DirectHTTP { request, _ in
            await counter.increment()
            let path = request.url?.path ?? ""
            if path == "/3/tv/\(tvID)/images" {
                return .init(data: Data("""
                {"posters":[{"file_path":"/show.jpg","iso_639_1":null,"aspect_ratio":0.667,"width":1000,"vote_count":5}],
                 "backdrops":[{"file_path":"/wide.jpg","iso_639_1":null,"aspect_ratio":1.778,"width":3840,"height":2160,"vote_count":9}]}
                """.utf8), status: 200, url: request.url!)
            }
            if path == "/3/tv/\(tvID)/season/2/images" {
                return .init(data: Data("""
                {"posters":[{"file_path":"/season.jpg","iso_639_1":null,"aspect_ratio":0.667,"width":2000,"vote_count":8}]}
                """.utf8), status: 200, url: request.url!)
            }
            Issue.record("unexpected path \(path)")
            return .init(data: Data(), status: 404, url: request.url!)
        }, artworkMap: { id in id == 7101 ? entry : nil })

        await model.loadDetailHeroArtwork(subject.id)
        await model.loadDetailHeroArtwork(subject.id)

        let hero = try #require(model.detailHeroArtwork(for: subject.id))
        #expect(hero.season == 2)
        #expect(hero.portrait?.fullURL.absoluteString.hasSuffix("/w1280/season.jpg") == true)
        #expect(hero.wide?.fullURL.absoluteString.hasSuffix("/original/wide.jpg") == true)
        #expect(hero.usesPosterLedWide == false)
        let persisted = try #require(model.catalogSubjects[subject.id])
        #expect(persisted.detailHeroSeason == 2)
        #expect(persisted.detailHeroVersion == DetailHeroArtwork.currentVersion)
        #expect(persisted.detailPortraitURL?.absoluteString.hasSuffix("/w1280/season.jpg") == true)
        #expect(persisted.detailWideURL?.absoluteString.hasSuffix("/original/wide.jpg") == true)
        #expect(await counter.value == 2)
    }

    @Test func differentSeasonsPersistDifferentWideBackdrops() async throws {
        let (suite, defaults, model) = makeModel()
        defer {
            model.catalogDB.clear()
            model.contentStore.clear()
            defaults.removePersistentDomain(forName: suite)
        }
        let tvID = Int.random(in: 1_000_000...9_999_999)
        let entries = try ArtworkMapParser.parse("""
        # bangumi-tmdb-map v1
        7101\ttv/\(tvID)\t/Hero.jpg\ttv/\(tvID)\tauto\t1-12:S1E1
        7102\ttv/\(tvID)\t/Hero.jpg\ttv/\(tvID)\tauto\t1-13:S2E1
        """)
        let first = subject(id: 7101)
        let second = subject(id: 7102)
        model.catalogSubjects[first.id] = first
        model.catalogSubjects[second.id] = second
        model.directTMDB = DirectTMDBClient(token: "synthetic", http: DirectHTTP { request, _ in
            let path = request.url?.path ?? ""
            if path == "/3/tv/\(tvID)/images" {
                return .init(data: Data("""
                {"posters":[],
                 "backdrops":[
                  {"file_path":"/wide-a.jpg","iso_639_1":null,"aspect_ratio":1.778,"width":3840,"height":2160,"vote_count":40},
                  {"file_path":"/wide-b.jpg","iso_639_1":null,"aspect_ratio":1.778,"width":3840,"height":2160,"vote_count":30},
                  {"file_path":"/wide-c.jpg","iso_639_1":null,"aspect_ratio":1.778,"width":3840,"height":2160,"vote_count":20}
                 ]}
                """.utf8), status: 200, url: request.url!)
            }
            if path == "/3/tv/\(tvID)/season/1/images" || path == "/3/tv/\(tvID)/season/2/images" {
                return .init(data: Data(#"{"posters":[]}"#.utf8), status: 200, url: request.url!)
            }
            Issue.record("unexpected path \(path)")
            return .init(data: Data(), status: 404, url: request.url!)
        }, artworkMap: { id in
            entries[id]
        })

        await model.loadDetailHeroArtwork(first.id)
        await model.loadDetailHeroArtwork(second.id)

        let firstPersisted = try #require(model.catalogSubjects[first.id])
        let secondPersisted = try #require(model.catalogSubjects[second.id])
        #expect(firstPersisted.detailHeroSeason == 1)
        #expect(secondPersisted.detailHeroSeason == 2)
        #expect(firstPersisted.detailWideURL?.lastPathComponent == "wide-a.jpg")
        #expect(secondPersisted.detailWideURL?.lastPathComponent == "wide-b.jpg")
        #expect(firstPersisted.detailWideURL != secondPersisted.detailWideURL)
        #expect(firstPersisted.detailHeroVersion == DetailHeroArtwork.currentVersion)
        #expect(secondPersisted.detailHeroVersion == DetailHeroArtwork.currentVersion)
    }

    @Test func failureKeepsTheLastSuccessfulHero() async throws {
        let (suite, defaults, model) = makeModel()
        defer {
            model.catalogDB.clear()
            model.contentStore.clear()
            defaults.removePersistentDomain(forName: suite)
        }
        let tvID = Int.random(in: 1_000_000...9_999_999)
        let entry = try mapping(tvID: tvID)
        let subject = subject(id: 7101)
        model.catalogSubjects[subject.id] = subject
        let portrait = URL(string: "https://image.tmdb.org/t/p/w1280/previous.jpg")!
        let wide = URL(string: "https://image.tmdb.org/t/p/original/previous-wide.jpg")!
        model.detailHeroArtworks[subject.id] = DetailHeroArtwork(
            portrait: DetailHeroImage(
                previewURL: portrait, fullURL: portrait, kind: .seasonPoster,
                width: 1_000, height: 1_500, voteCount: 1, voteAverage: 7, isTextless: true
            ),
            wide: DetailHeroImage(
                previewURL: wide, fullURL: wide, kind: .backdrop,
                width: 1_920, height: 1_080, voteCount: 1, voteAverage: 7, isTextless: true
            ),
            identity: .season(2)
        )
        model.directTMDB = DirectTMDBClient(token: "synthetic", http: DirectHTTP { request, _ in
            .init(data: Data(), status: 503, url: request.url!)
        }, artworkMap: { id in id == 7101 ? entry : nil })

        await model.loadDetailHeroArtwork(subject.id, force: true)

        let hero = try #require(model.detailHeroArtwork(for: subject.id))
        #expect(hero.portrait?.fullURL == portrait)
        #expect(hero.wide?.fullURL == wide)
    }

    @Test func noBackdropKeepsASeasonPortraitForPosterLedStages() async throws {
        let (suite, defaults, model) = makeModel()
        defer {
            model.catalogDB.clear()
            model.contentStore.clear()
            defaults.removePersistentDomain(forName: suite)
        }
        let tvID = Int.random(in: 1_000_000...9_999_999)
        let entry = try mapping(tvID: tvID)
        let subject = subject(id: 7101)
        model.catalogSubjects[subject.id] = subject
        model.directTMDB = DirectTMDBClient(token: "synthetic", http: DirectHTTP { request, _ in
            let path = request.url?.path ?? ""
            if path == "/3/tv/\(tvID)/images" {
                return .init(data: Data(#"{"posters":[],"backdrops":[]}"#.utf8), status: 200, url: request.url!)
            }
            if path == "/3/tv/\(tvID)/season/2/images" {
                return .init(data: Data("""
                {"posters":[{"file_path":"/season.jpg","iso_639_1":null,"aspect_ratio":0.667,"width":2000,"vote_count":8}]}
                """.utf8), status: 200, url: request.url!)
            }
            return .init(data: Data(), status: 404, url: request.url!)
        }, artworkMap: { id in id == 7101 ? entry : nil })

        await model.loadDetailHeroArtwork(subject.id)

        let hero = try #require(model.detailHeroArtwork(for: subject.id))
        #expect(hero.wide == nil)
        #expect(hero.portrait != nil)
        #expect(hero.usesPosterLedWide)
        #expect(model.catalogSubjects[subject.id]?.detailWideSource == "poster")
    }

    @Test func discoveryWideUsesDetailHeroInsteadOfTheMapBackdrop() async throws {
        let (suite, defaults, model) = makeModel()
        defer {
            model.catalogDB.clear()
            model.contentStore.clear()
            defaults.removePersistentDomain(forName: suite)
        }
        let tvID = Int.random(in: 1_000_000...9_999_999)
        let entry = try mapping(tvID: tvID)
        var subject = subject(id: 7101)
        let mapBackdrop = URL(string: "https://image.tmdb.org/t/p/w1280/Hero.jpg")!
        subject.backdropURL = mapBackdrop
        subject.titleLogoURL = URL(string: "https://image.tmdb.org/t/p/w500/logo.png")
        model.catalogSubjects[subject.id] = subject
        model.directTMDB = DirectTMDBClient(token: "synthetic", http: DirectHTTP { request, _ in
            let path = request.url?.path ?? ""
            if path == "/3/tv/\(tvID)/images" {
                return .init(data: Data("""
                {"posters":[],
                 "backdrops":[{"file_path":"/wide.jpg","iso_639_1":null,"aspect_ratio":1.778,"width":3840,"height":2160,"vote_count":9}]}
                """.utf8), status: 200, url: request.url!)
            }
            if path == "/3/tv/\(tvID)/season/2/images" {
                return .init(data: Data(#"{"posters":[]}"#.utf8), status: 200, url: request.url!)
            }
            Issue.record("unexpected path \(path)")
            return .init(data: Data(), status: 404, url: request.url!)
        }, artworkMap: { id in id == 7101 ? entry : nil })

        // Until the shared hero resolves, discovery must stay on its poster
        // placeholder and must not paint the mapping's different backdrop.
        #expect(model.wideArtworkState(for: subject) == .resolving)

        await model.prepareWideArtwork(subject.id)

        let hero = try #require(model.detailHeroArtwork(for: subject.id))
        let canonical = try #require(hero.wide?.previewURL)
        #expect(canonical.lastPathComponent == "wide.jpg")
        #expect(model.wideArtworkState(for: subject) == .ready(try #require(hero.wide)))
        #expect(model.wideArtworkState(for: subject).previewURL != mapBackdrop)
    }

    @Test func discoveryWideFallsBackToTheMapBackdropWithoutTMDBOrAWideHero() async throws {
        let (suite, defaults, model) = makeModel()
        defer {
            model.catalogDB.clear()
            model.contentStore.clear()
            defaults.removePersistentDomain(forName: suite)
        }
        var subject = subject(id: 7101)
        let mapBackdrop = URL(string: "https://image.tmdb.org/t/p/w1280/Hero.jpg")!
        subject.backdropURL = mapBackdrop
        subject.titleLogoURL = URL(string: "https://image.tmdb.org/t/p/w500/logo.png")
        model.catalogSubjects[subject.id] = subject

        // No TMDB client: the detail page falls back to the mapping artwork,
        // so discovery matches it immediately instead of waiting forever.
        #expect(model.wideArtworkState(for: subject) == .mapFallback(mapBackdrop))

        let tvID = Int.random(in: 1_000_000...9_999_999)
        let entry = try mapping(tvID: tvID)
        model.directTMDB = DirectTMDBClient(token: "synthetic", http: DirectHTTP { request, _ in
            let path = request.url?.path ?? ""
            if path == "/3/tv/\(tvID)/images" {
                return .init(data: Data(#"{"posters":[],"backdrops":[]}"#.utf8), status: 200, url: request.url!)
            }
            if path == "/3/tv/\(tvID)/season/2/images" {
                return .init(data: Data(#"{"posters":[]}"#.utf8), status: 200, url: request.url!)
            }
            Issue.record("unexpected path \(path)")
            return .init(data: Data(), status: 404, url: request.url!)
        }, artworkMap: { id in id == 7101 ? entry : nil })

        await model.prepareWideArtwork(subject.id)

        let hero = try #require(model.detailHeroArtwork(for: subject.id))
        // The mapping image is only a display fallback; it is not persisted as
        // the canonical hero wide image.
        #expect(hero.wide == nil)
        #expect(model.wideArtworkState(for: subject) == .mapFallback(mapBackdrop))
        #expect(model.catalogSubjects[subject.id]?.detailWideURL == nil)
        #expect(model.catalogSubjects[subject.id]?.detailWideSource == nil)
    }

    @Test func transientHeroFailureStaysResolvingAndRetries() async throws {
        let (suite, defaults, model) = makeModel()
        defer {
            model.catalogDB.clear()
            model.contentStore.clear()
            defaults.removePersistentDomain(forName: suite)
        }
        let tvID = Int.random(in: 1_000_000...9_999_999)
        let entry = try mapping(tvID: tvID)
        var subject = subject(id: 7101)
        let mapBackdrop = URL(string: "https://image.tmdb.org/t/p/w1280/Hero.jpg")!
        subject.backdropURL = mapBackdrop
        subject.titleLogoURL = URL(string: "https://image.tmdb.org/t/p/w500/logo.png")
        model.catalogSubjects[subject.id] = subject
        model.directTMDB = DirectTMDBClient(token: "synthetic", http: DirectHTTP { request, _ in
            .init(data: Data(), status: 500, url: request.url!)
        }, artworkMap: { id in id == 7101 ? entry : nil })

        await model.prepareWideArtwork(subject.id)

        // A transient hero failure must not be mistaken for "confirmed no
        // wide" and must not repaint the mapping backdrop, but it must mark
        // the portrait attempt complete and flag transient failure so hero
        // stages stop spinning.
        #expect(model.wideArtworkState(for: subject) == .resolving)
        #expect(model.isDetailHeroTransientlyFailed(subject.id))
        #expect(model.detailPortraitAttemptedSubjectIDs.contains(subject.id))
        #expect(model.catalogSubjects[subject.id]?.detailWideURL == nil)
        await ResourceCache.catalog.clear()
        model.directTMDB = DirectTMDBClient(token: "synthetic", http: DirectHTTP { request, _ in
            let path = request.url?.path ?? ""
            if path == "/3/tv/\(tvID)/images" {
                return .init(data: Data("""
                {"posters":[],
                 "backdrops":[{"file_path":"/wide.jpg","iso_639_1":null,"aspect_ratio":1.778,"width":3840,"height":2160,"vote_count":9}]}
                """.utf8), status: 200, url: request.url!)
            }
            if path == "/3/tv/\(tvID)/season/2/images" {
                return .init(data: Data(#"{"posters":[]}"#.utf8), status: 200, url: request.url!)
            }
            return .init(data: Data(), status: 404, url: request.url!)
        }, artworkMap: { id in id == 7101 ? entry : nil })

        await model.prepareWideArtwork(subject.id)

        #expect(model.wideArtworkState(for: subject).image?.previewURL.lastPathComponent == "wide.jpg")
        #expect(!model.isDetailHeroTransientlyFailed(subject.id))
    }

    @Test func missingTextlessPortraitMarksPortraitAttemptedForBangumiFallback() async throws {
        let (suite, defaults, model) = makeModel()
        defer {
            model.catalogDB.clear()
            model.contentStore.clear()
            defaults.removePersistentDomain(forName: suite)
        }
        let tvID = Int.random(in: 1_000_000...9_999_999)
        let entry = try mapping(tvID: tvID)
        var subject = subject(id: 7101)
        subject.posterURL = URL(string: "https://lain.bgm.tv/pic/cover/l/fallback.jpg")
        model.catalogSubjects[subject.id] = subject
        model.directTMDB = DirectTMDBClient(token: "synthetic", http: DirectHTTP { request, _ in
            let path = request.url?.path ?? ""
            if path == "/3/tv/\(tvID)/images" {
                return .init(data: Data("""
                {"posters":[{"file_path":"/ja-only.jpg","iso_639_1":"ja","aspect_ratio":0.667,"width":1000,"vote_count":10}],
                 "backdrops":[{"file_path":"/wide.jpg","iso_639_1":null,"aspect_ratio":1.778,"width":3840,"height":2160,"vote_count":9}]}
                """.utf8), status: 200, url: request.url!)
            }
            if path == "/3/tv/\(tvID)/season/2/images" {
                return .init(data: Data(#"{"posters":[]}"#.utf8), status: 200, url: request.url!)
            }
            return .init(data: Data(), status: 404, url: request.url!)
        }, artworkMap: { id in id == 7101 ? entry : nil })

        await model.loadDetailHeroArtwork(subject.id)

        #expect(model.detailPortrait(for: subject.id) == nil)
        #expect(model.catalogSubjects[subject.id]?.detailPortraitURL == nil)
        #expect(model.detailPortraitAttemptedSubjectIDs.contains(subject.id))
        #expect(!model.isDetailHeroTransientlyFailed(subject.id))
    }

    @Test func legacyMapFallbackIsNotTrustedAsACanonicalWide() throws {
        let (suite, defaults, model) = makeModel()
        defer {
            model.catalogDB.clear()
            model.contentStore.clear()
            defaults.removePersistentDomain(forName: suite)
        }
        let mapBackdrop = URL(string: "https://image.tmdb.org/t/p/w1280/Hero.jpg")!
        let canonical = URL(string: "https://image.tmdb.org/t/p/original/wide.jpg")!

        var legacyMap = subject(id: 7101)
        legacyMap.backdropURL = mapBackdrop
        legacyMap.detailWideURL = mapBackdrop
        legacyMap.detailWideSource = "backdrop"
        legacyMap.detailHeroVersion = DetailHeroArtwork.currentVersion
        model.catalogSubjects[legacyMap.id] = legacyMap
        #expect(model.detailHeroArtwork(for: legacyMap.id)?.wide == nil)
        #expect(model.wideArtworkState(for: legacyMap) == .mapFallback(mapBackdrop))

        var legacyCanonical = subject(id: 7102)
        legacyCanonical.backdropURL = mapBackdrop
        legacyCanonical.detailWideURL = canonical
        legacyCanonical.detailWideSource = "backdrop"
        legacyCanonical.detailHeroVersion = DetailHeroArtwork.currentVersion
        model.catalogSubjects[legacyCanonical.id] = legacyCanonical
        #expect(model.detailHeroArtwork(for: legacyCanonical.id)?.wide?.fullURL == canonical)
        #expect(model.wideArtworkState(for: legacyCanonical).previewURL == canonical)
    }
}

private actor DetailHeroCounter {
    private(set) var value = 0
    func increment() { value += 1 }
}
