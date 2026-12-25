import Foundation
import Testing
@testable import DokiCore

struct DirectDetailPortraitTests {
    private func posters(_ rows: [[String: Any]]) throws -> Data {
        try JSONSerialization.data(withJSONObject: ["posters": rows])
    }

    private func poster(
        _ path: String,
        language: String? = nil,
        width: Int = 1000,
        aspect: Double = 0.667
    ) -> [String: Any] {
        var row: [String: Any] = [
            "file_path": path,
            "iso_639_1": language as Any,
            "aspect_ratio": aspect,
            "width": width,
            "vote_count": 4,
        ]
        if language == nil { row["iso_639_1"] = NSNull() }
        return row
    }

    @Test func seasonPosterWinsWhenTextless() async throws {
        let mediaID = Int.random(in: 1_000_000...9_999_999)
        let seasonData = try posters([poster("/season.jpg")])
        let showData = try posters([poster("/show.jpg")])
        let client = DirectTMDBClient(token: "synthetic", http: DirectHTTP { request, _ in
            let path = request.url?.path ?? ""
            if path == "/3/tv/\(mediaID)/season/2/images" {
                return .init(data: seasonData, status: 200, url: request.url!)
            }
            if path == "/3/tv/\(mediaID)/images" {
                return .init(data: showData, status: 200, url: request.url!)
            }
            Issue.record("unexpected path \(path)")
            return .init(data: Data(), status: 404, url: request.url!)
        })
        let url = try await client.detailPortrait(mediaType: "tv", mediaID: mediaID, season: 2)
        #expect(url?.absoluteString == "https://image.tmdb.org/t/p/w1280/season.jpg")
    }

    @Test func localizedSeasonPosterFallsBackToShowPoster() async throws {
        let mediaID = Int.random(in: 1_000_000...9_999_999)
        let seasonData = try posters([poster("/season-en.jpg", language: "en")])
        let showData = try posters([poster("/show.jpg")])
        let client = DirectTMDBClient(token: "synthetic", http: DirectHTTP { request, _ in
            let path = request.url?.path ?? ""
            if path == "/3/tv/\(mediaID)/season/2/images" {
                return .init(data: seasonData, status: 200, url: request.url!)
            }
            if path == "/3/tv/\(mediaID)/images" {
                let query = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems ?? []
                #expect(!query.contains { $0.name == "language" })
                return .init(data: showData, status: 200, url: request.url!)
            }
            Issue.record("unexpected path \(path)")
            return .init(data: Data(), status: 404, url: request.url!)
        })
        let url = try await client.detailPortrait(mediaType: "tv", mediaID: mediaID, season: 2)
        #expect(url?.absoluteString == "https://image.tmdb.org/t/p/w1280/show.jpg")
    }

    @Test func movieUsesTheMoviePosterSet() async throws {
        let mediaID = Int.random(in: 1_000_000...9_999_999)
        let data = try posters([poster("/movie.jpg")])
        let client = DirectTMDBClient(token: "synthetic", http: DirectHTTP { request, _ in
            #expect(request.url?.path == "/3/movie/\(mediaID)/images")
            return .init(data: data, status: 200, url: request.url!)
        })
        let url = try await client.detailPortrait(mediaType: "movie", mediaID: mediaID, season: nil)
        #expect(url?.absoluteString == "https://image.tmdb.org/t/p/w1280/movie.jpg")
    }
}
