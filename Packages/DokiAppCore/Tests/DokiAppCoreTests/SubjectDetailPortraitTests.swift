import Foundation
import Testing
@testable import DokiAppCore
import DokiCore

@MainActor
@Suite("Subject detail portrait", .serialized)
struct SubjectDetailPortraitTests {
    private func mapping(_ line: String) throws -> MappedArtwork {
        let table = "# bangumi-tmdb-map v1\n" + line + "\n"
        return try #require(try ArtworkMapParser.parse(table)[42])
    }

    @Test func explicitSeasonReferenceWins() throws {
        let entry = try mapping("42\ttv/900\t/test.jpg\ttv/900/season/2\tauto\t1-12:S2E1")
        #expect(SubjectDetailPortrait.season(for: entry) == 2)
    }

    @Test func singlePrimarySeasonStartingAtEpisodeOne() throws {
        let entry = try mapping("42\ttv/900\t/test.jpg\ttv/900\tauto\t1-12:S1E1 13:S0E1 SP14:S0E8")
        #expect(SubjectDetailPortrait.season(for: entry) == 1)
    }

    @Test func continuationInsideTheSameTMDBSeasonUsesTheShowPoster() throws {
        let entry = try mapping("42\ttv/900\t/test.jpg\ttv/900\tauto\t13-24:S1E13")
        #expect(SubjectDetailPortrait.season(for: entry) == nil)
    }

    @Test func multipleMappedSeasonsUseTheShowPoster() throws {
        let entry = try mapping("42\ttv/900\t/test.jpg\ttv/900\tauto\t1-12:S1E1 13-24:S2E1")
        #expect(SubjectDetailPortrait.season(for: entry) == nil)
    }

    @Test func movieUsesTheShowLevelPoster() throws {
        let entry = try mapping("42\tmovie/900\t/test.jpg\t\tmanual\t")
        #expect(SubjectDetailPortrait.season(for: entry) == nil)
    }

    @Test func loaderStoresTheTextlessPortraitAndDoesNotRefetch() async throws {
        let suite = "com.doki.detail-portrait.tests.\(UUID().uuidString)"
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
        defer {
            model.catalogDB.clear()
            model.contentStore.clear()
            defaults.removePersistentDomain(forName: suite)
        }
        let mediaID = Int.random(in: 1_000_000...9_999_999)
        let subject = Subject(
            id: "bgm-\(mediaID)", bgmSubjectId: mediaID, title: "剧照测试", originalTitle: "Still Test",
            tagline: "", synopsis: "", year: 2024, season: "TV", genres: [], posterAsset: nil,
            backdropAsset: nil, accentHex: "#FF2D55", rating: nil, totalEpisodes: 12, weekday: 1,
            broadcastTime: "", followState: .watching, updateState: .available, isSeasonPick: false,
            posterURL: nil, airDate: "2024-01-01"
        )
        model.catalogSubjects[subject.id] = subject
        model.artworkChoices[subject.id] = try JSONDecoder().decode(ArtworkCandidate.self, from: Data("""
        {"id":\(mediaID),"mediaType":"tv","title":"剧照测试","originalTitle":"Still Test","year":"2024","backdropURL":"https://image.tmdb.org/t/p/w1280/a.jpg","exactMatch":true}
        """.utf8))
        let counter = DetailPortraitCounter()
        model.directTMDB = DirectTMDBClient(token: "synthetic", http: DirectHTTP { request, _ in
            await counter.increment()
            #expect(request.url?.path == "/3/tv/\(mediaID)/images")
            return .init(data: Data("""
            {"posters":[{"file_path":"/textless.jpg","iso_639_1":null,"aspect_ratio":0.667,"width":1000,"vote_count":4}]}
            """.utf8), status: 200, url: request.url!)
        })

        await model.loadDetailPortrait(subject.id)
        await model.loadDetailPortrait(subject.id)

        let expected = "https://image.tmdb.org/t/p/w1280/textless.jpg"
        #expect(model.detailPortrait(for: subject.id)?.absoluteString == expected)
        #expect(model.catalogSubjects[subject.id]?.detailPortraitURL?.absoluteString == expected)
        #expect(model.detailPortraitAttemptedSubjectIDs.contains(subject.id))
        // A later visit uses the persisted URL; it must not refetch the API.
        model.detailPortraits.removeValue(forKey: subject.id)
        await model.loadDetailPortrait(subject.id)
        #expect(model.detailPortrait(for: subject.id)?.absoluteString == expected)
        #expect(await counter.value == 1)
    }
}

private actor DetailPortraitCounter {
    private(set) var value = 0
    func increment() { value += 1 }
}
