import Foundation
import Testing
@testable import DokiCore

struct DirectSubjectStillsTests {
    private func backdrop(
        _ path: String,
        width: Int = 1920,
        aspect: Double = 16.0 / 9.0,
        votes: Int = 0,
        language: String? = nil
    ) -> TMDBBackdrop {
        TMDBBackdrop(path: path, width: width, aspectRatio: aspect, voteCount: votes, language: language)
    }

    @Test func pickerPrefersTextlessAndSortsByVotes() {
        let picked = TMDBBackdropPicker.pick([
            backdrop("/zh.jpg", votes: 99, language: "zh"),
            backdrop("/low.jpg", votes: 2),
            backdrop("/top.jpg", votes: 40),
            backdrop("/mid.jpg", votes: 12),
        ])
        #expect(picked.map(\.path) == ["/top.jpg", "/mid.jpg", "/low.jpg", "/zh.jpg"])
    }

    @Test func pickerDropsNarrowTallSmallAndInvalidPaths() {
        let picked = TMDBBackdropPicker.pick([
            backdrop("/ok.jpg"),
            backdrop("/small.jpg", width: 500),
            backdrop("/tall.jpg", aspect: 0.667),
            backdrop("/too-wide.jpg", aspect: 3.2),
            backdrop("/bad path.jpg"),
            backdrop("/ok.jpg", votes: 100),
        ])
        #expect(picked.map(\.path) == ["/ok.jpg"])
    }

    @Test func pickerDeduplicatesAndCapsAtTwentyFour() {
        let entries = (1...40).map { index in
            backdrop(String(format: "/still-%02d.jpg", index), votes: 40 - index)
        } + [backdrop("/still-01.jpg", votes: 999)]
        let picked = TMDBBackdropPicker.pick(entries)
        #expect(picked.count == TMDBBackdropPicker.limit)
        #expect(picked.first?.path == "/still-01.jpg")
        #expect(Set(picked.map(\.path)).count == picked.count)
    }

    @Test func clientRequestsShowImagesWithoutLanguageFilterAtCanonicalWidths() async throws {
        let payload = """
        {"backdrops":[
          {"file_path":"/textless.jpg","width":1920,"height":1080,"aspect_ratio":1.778,"vote_count":9,"iso_639_1":null},
          {"file_path":"/localized.jpg","width":1280,"height":720,"aspect_ratio":1.778,"vote_count":30,"iso_639_1":"en"},
          {"file_path":"/too-small.jpg","width":500,"height":281,"aspect_ratio":1.78,"vote_count":99,"iso_639_1":null}
        ],"posters":[{"file_path":"/poster.jpg"}],"logos":[{"file_path":"/logo.png"}]}
        """
        let client = DirectTMDBClient(token: "synthetic", http: DirectHTTP { request, _ in
            #expect(request.url?.host == "api.themoviedb.org")
            #expect(request.url?.path == "/3/tv/987654/images")
            let query = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems ?? []
            #expect(!query.contains { $0.name == "language" })
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer synthetic")
            return .init(data: Data(payload.utf8), status: 200, url: request.url!)
        })
        let backdrops = try await client.subjectStills(mediaType: "tv", mediaID: 987654)
        #expect(backdrops.map(\.path) == ["/textless.jpg", "/localized.jpg"])
        #expect(backdrops[0].thumbnailURL?.absoluteString == "https://image.tmdb.org/t/p/w780/textless.jpg")
        #expect(backdrops[0].viewerURL?.absoluteString == "https://image.tmdb.org/t/p/w1280/textless.jpg")
    }

    @Test func clientReusesTheCachedImagesResponseAcrossCalls() async throws {
        let mediaID = Int.random(in: 1_000_000...9_999_999)
        let counter = StillRequestCounter()
        let payload = """
        {"backdrops":[{"file_path":"/cached.jpg","width":1920,"height":1080,"aspect_ratio":1.778,"vote_count":4,"iso_639_1":null}]}
        """
        let client = DirectTMDBClient(token: "synthetic", http: DirectHTTP { request, _ in
            await counter.increment()
            #expect(request.url?.path == "/3/tv/\(mediaID)/images")
            return .init(data: Data(payload.utf8), status: 200, url: request.url!)
        })
        let first = try await client.subjectStills(mediaType: "tv", mediaID: mediaID)
        let second = try await client.subjectStills(mediaType: "tv", mediaID: mediaID)
        #expect(first.map(\.path) == ["/cached.jpg"])
        #expect(second.map(\.path) == ["/cached.jpg"])
        #expect(await counter.value == 1)
    }

    @Test func clientRejectsNonTVMovieOrMissingIDsWithoutNetwork() async throws {
        let client = DirectTMDBClient(token: "synthetic", http: DirectHTTP { _, _ in
            Issue.record("unexpected request")
            return .init(data: Data(), status: 500, url: URL(string: "https://api.themoviedb.org")!)
        })
        #expect(try await client.subjectStills(mediaType: "person", mediaID: 1).isEmpty)
        #expect(try await client.subjectStills(mediaType: "tv", mediaID: 0).isEmpty)
    }
}

private actor StillRequestCounter {
    private(set) var value = 0
    func increment() { value += 1 }
}
