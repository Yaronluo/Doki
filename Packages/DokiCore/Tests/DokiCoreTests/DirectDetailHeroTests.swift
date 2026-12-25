import Foundation
import Testing
@testable import DokiCore

struct DirectDetailHeroTests {
    private func imageSet(
        posters: [[String: Any]] = [],
        backdrops: [[String: Any]] = []
    ) throws -> Data {
        try JSONSerialization.data(withJSONObject: [
            "posters": posters,
            "backdrops": backdrops,
        ])
    }

    private func entry(
        _ path: String,
        language: String? = nil,
        width: Int = 1_920,
        height: Int = 1_080,
        votes: Int = 3
    ) -> [String: Any] {
        var row: [String: Any] = [
            "file_path": path,
            "iso_639_1": language as Any,
            "aspect_ratio": Double(width) / Double(max(1, height)),
            "width": width,
            "height": height,
            "vote_count": votes,
            "vote_average": 5.5,
        ]
        if language == nil { row["iso_639_1"] = NSNull() }
        return row
    }

    @Test func tvHeroFetchesSeasonPostersAndShowBackdrops() async throws {
        let mediaID = Int.random(in: 1_000_000...9_999_999)
        let seasonData = try imageSet(posters: [entry("/season.jpg", width: 1_500, height: 2_250)])
        let showData = try imageSet(
            posters: [entry("/show.jpg", width: 1_000, height: 1_500)],
            backdrops: [entry("/wide.jpg", width: 3_840, height: 2_160)]
        )
        let client = DirectTMDBClient(token: "synthetic", http: DirectHTTP { request, _ in
            let path = request.url?.path ?? ""
            let query = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems ?? []
            #expect(query.contains { $0.name == "include_image_language" && $0.value == "null" })
            #expect(!query.contains { $0.name == "language" })
            if path == "/3/tv/\(mediaID)/images" {
                return .init(data: showData, status: 200, url: request.url!)
            }
            if path == "/3/tv/\(mediaID)/season/2/images" {
                return .init(data: seasonData, status: 200, url: request.url!)
            }
            Issue.record("unexpected path \(path)")
            return .init(data: Data(), status: 404, url: request.url!)
        })
        let candidates = try await client.detailHeroArtwork(mediaType: "tv", mediaID: mediaID, season: 2)
        #expect(candidates.seasonPosters.count == 1)
        #expect(candidates.showPosters.count == 1)
        #expect(candidates.backdrops.count == 1)
        #expect(candidates.seasonPosters[0].fullURL.absoluteString.hasSuffix("/w1280/season.jpg") == true)
        #expect(candidates.backdrops[0].fullURL.absoluteString.hasSuffix("/original/wide.jpg") == true)
    }

    @Test func movieHeroUsesMovieImages() async throws {
        let mediaID = Int.random(in: 1_000_000...9_999_999)
        let data = try imageSet(
            posters: [entry("/movie.jpg", width: 2_000, height: 3_000)],
            backdrops: [entry("/movie-wide.jpg", width: 3_840, height: 2_160)]
        )
        let client = DirectTMDBClient(token: "synthetic", http: DirectHTTP { request, _ in
            #expect(request.url?.path == "/3/movie/\(mediaID)/images")
            return .init(data: data, status: 200, url: request.url!)
        })
        let candidates = try await client.detailHeroArtwork(mediaType: "movie", mediaID: mediaID, season: nil)
        #expect(candidates.seasonPosters.isEmpty)
        #expect(candidates.moviePosters.count == 1)
        #expect(candidates.backdrops.count == 1)
    }

    @Test func failuresReturnEmptyCandidates() async throws {
        let mediaID = Int.random(in: 1_000_000...9_999_999)
        let client = DirectTMDBClient(token: "synthetic", http: DirectHTTP { request, _ in
            .init(data: Data(), status: 503, url: request.url!)
        })
        await #expect(throws: DirectServiceError.self) {
            try await client.detailHeroArtwork(mediaType: "tv", mediaID: mediaID, season: 1)
        }
    }
}
