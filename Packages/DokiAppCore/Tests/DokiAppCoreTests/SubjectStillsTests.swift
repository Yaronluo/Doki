import Foundation
import Testing
@testable import DokiAppCore
import DokiCore

@MainActor
@Suite("Subject still gallery", .serialized)
struct SubjectStillsTests {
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
        let suite = "com.doki.stills.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let env = PlatformEnvironment.testing(
            credentials: InMemoryCredentialStore(),
            resourceDirectory: Self.sharedResourcesURL
        )
        let model = AppModel(defaults: defaults, environment: env)
        model.usesFixtures = false
        return (suite, defaults, model)
    }

    private func makeSubject(id: String, bgmID: Int) -> Subject {
        Subject(
            id: id,
            bgmSubjectId: bgmID,
            title: "剧照测试",
            originalTitle: "Still Test",
            tagline: "",
            synopsis: "简介",
            year: 2024,
            season: "TV",
            genres: ["奇幻"],
            posterAsset: nil,
            backdropAsset: nil,
            accentHex: "#FF2D55",
            rating: 8.5,
            totalEpisodes: 12,
            weekday: 1,
            broadcastTime: "",
            followState: .watching,
            updateState: .available,
            isSeasonPick: false,
            posterURL: nil,
            airDate: "2024-01-01"
        )
    }

    private func candidate(_ mediaID: Int) throws -> ArtworkCandidate {
        try JSONDecoder().decode(ArtworkCandidate.self, from: Data("""
        {"id":\(mediaID),"mediaType":"tv","title":"剧照测试","originalTitle":"Still Test","year":"2024","backdropURL":"https://image.tmdb.org/t/p/w1280/a.jpg","exactMatch":true}
        """.utf8))
    }

    private func client(
        mediaID: Int,
        payload: String,
        fail: Bool = false
    ) -> DirectTMDBClient {
        DirectTMDBClient(token: "synthetic", http: DirectHTTP { request, _ in
            if fail {
                throw URLError(.cannotConnectToHost)
            }
            #expect(request.url?.path == "/3/tv/\(mediaID)/images")
            let query = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems ?? []
            #expect(!query.contains { $0.name == "language" })
            return .init(data: Data(payload.utf8), status: 200, url: request.url!)
        })
    }

    @Test func manualMappingLoadsOnlyShowLevelBackdrops() async throws {
        let (suite, defaults, model) = makeModel()
        defer {
            model.catalogDB.clear()
            model.contentStore.clear()
            defaults.removePersistentDomain(forName: suite)
        }
        let mediaID = 988101
        let subject = makeSubject(id: "bgm-\(mediaID)", bgmID: mediaID)
        model.catalogSubjects[subject.id] = subject
        model.artworkChoices[subject.id] = try candidate(mediaID)
        model.directTMDB = client(mediaID: mediaID, payload: """
        {"backdrops":[
          {"file_path":"/a.jpg","width":1920,"height":1080,"aspect_ratio":1.778,"vote_count":3,"iso_639_1":null},
          {"file_path":"/b.jpg","width":1280,"height":720,"aspect_ratio":1.778,"vote_count":9,"iso_639_1":"zh"},
          {"file_path":"/small.jpg","width":320,"height":180,"aspect_ratio":1.778,"vote_count":99,"iso_639_1":null}
        ],"posters":[{"file_path":"/poster.jpg"}]}
        """)

        await model.loadSubjectStills(subject.id)

        let stills = model.subjectStills(for: subject.id)
        #expect(stills.count == 2)
        #expect(stills.allSatisfy { $0.id.hasPrefix("tmdb:") })
        #expect(stills.map(\.id) == ["tmdb:/a.jpg", "tmdb:/b.jpg"])
        #expect(stills[0].thumbURL.absoluteString == "https://image.tmdb.org/t/p/w780/a.jpg")
        #expect(stills[0].viewerURL.absoluteString == "https://image.tmdb.org/t/p/w1280/a.jpg")
    }

    @Test func emptyBackdropsLeaveTheRowHidden() async throws {
        let (suite, defaults, model) = makeModel()
        defer {
            model.catalogDB.clear()
            model.contentStore.clear()
            defaults.removePersistentDomain(forName: suite)
        }
        let mediaID = 988102
        let subject = makeSubject(id: "bgm-\(mediaID)", bgmID: mediaID)
        model.catalogSubjects[subject.id] = subject
        model.artworkChoices[subject.id] = try candidate(mediaID)
        model.directTMDB = client(mediaID: mediaID, payload: #"{"backdrops":[]}"#)

        await model.loadSubjectStills(subject.id)

        #expect(model.subjectStills(for: subject.id).isEmpty)
    }

    @Test func failureDoesNotInventStillEntries() async throws {
        let (suite, defaults, model) = makeModel()
        defer {
            model.catalogDB.clear()
            model.contentStore.clear()
            defaults.removePersistentDomain(forName: suite)
        }
        let mediaID = 988103
        let subject = makeSubject(id: "bgm-\(mediaID)", bgmID: mediaID)
        model.catalogSubjects[subject.id] = subject
        model.artworkChoices[subject.id] = try candidate(mediaID)
        model.directTMDB = client(mediaID: mediaID, payload: "", fail: true)

        await model.loadSubjectStills(subject.id)

        #expect(model.subjectStills(for: subject.id).isEmpty)
    }

    @Test func languageChangeInvalidatesTheGallery() async throws {
        let (suite, defaults, model) = makeModel()
        defer {
            model.catalogDB.clear()
            model.contentStore.clear()
            defaults.removePersistentDomain(forName: suite)
        }
        let mediaID = 988104
        let subject = makeSubject(id: "bgm-\(mediaID)", bgmID: mediaID)
        model.catalogSubjects[subject.id] = subject
        model.artworkChoices[subject.id] = try candidate(mediaID)
        model.directTMDB = client(mediaID: mediaID, payload: """
        {"backdrops":[{"file_path":"/a.jpg","width":1920,"height":1080,"aspect_ratio":1.778,"vote_count":1,"iso_639_1":null}]}
        """)
        await model.loadSubjectStills(subject.id)
        #expect(model.subjectStills(for: subject.id).count == 1)

        model.tmdbLanguage = "ja-JP"

        #expect(model.subjectStills(for: subject.id).isEmpty)
    }

    @Test func repeatedLoadsAndShelfReentryDoNotRefetch() async throws {
        let (suite, defaults, model) = makeModel()
        defer {
            model.catalogDB.clear()
            model.contentStore.clear()
            defaults.removePersistentDomain(forName: suite)
        }
        let mediaID = Int.random(in: 1_000_000...9_999_999)
        let subject = makeSubject(id: "bgm-\(mediaID)", bgmID: mediaID)
        model.catalogSubjects[subject.id] = subject
        model.artworkChoices[subject.id] = try candidate(mediaID)
        let counter = StillRequestCounter()
        model.directTMDB = DirectTMDBClient(token: "synthetic", http: DirectHTTP { request, _ in
            await counter.increment()
            return .init(data: Data("""
            {"backdrops":[{"file_path":"/one.jpg","width":1920,"height":1080,"aspect_ratio":1.778,"vote_count":2,"iso_639_1":null}]}
            """.utf8), status: 200, url: request.url!)
        })

        async let first: Void = model.loadSubjectStills(subject.id)
        async let second: Void = model.loadSubjectStills(subject.id)
        _ = await (first, second)
        await model.loadSubjectStills(subject.id)
        await model.loadSubjectStills(subject.id, force: false)

        #expect(model.subjectStills(for: subject.id).count == 1)
        #expect(await counter.value == 1)
    }

    @Test func manualArtworkCorrectionClearsTheOldGallery() async throws {
        let (suite, defaults, model) = makeModel()
        defer {
            model.catalogDB.clear()
            model.contentStore.clear()
            defaults.removePersistentDomain(forName: suite)
        }
        let mediaID = 988105
        let subject = makeSubject(id: "bgm-\(mediaID)", bgmID: mediaID)
        model.catalogSubjects[subject.id] = subject
        model.artworkChoices[subject.id] = try candidate(mediaID)
        model.directTMDB = client(mediaID: mediaID, payload: """
        {"backdrops":[{"file_path":"/a.jpg","width":1920,"height":1080,"aspect_ratio":1.778,"vote_count":1,"iso_639_1":null}]}
        """)
        await model.loadSubjectStills(subject.id)
        #expect(model.subjectStills(for: subject.id).count == 1)

        model.directTMDB = nil
        model.chooseArtwork(try candidate(mediaID + 1), subjectID: subject.id)

        #expect(model.subjectStills(for: subject.id).isEmpty)
    }
}

private actor StillRequestCounter {
    private(set) var value = 0
    func increment() { value += 1 }
}
