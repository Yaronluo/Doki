import Foundation
import Testing
@testable import DokiCore

@Suite("Episode artwork boundary")
struct EpisodeArtworkTests {
    @Test("Only same-Hub still paths keyed by Bangumi episode IDs are accepted")
    func scope() throws {
        let data = Data(#"{"state":"ready","data":[{"bgmEpisodeId":101,"stillURL":"/v1/artwork/tmdb-still/Real_Path.jpg"},{"bgmEpisodeId":102,"stillURL":"https://evil.example/image.jpg"},{"bgmEpisodeId":103,"stillURL":"//evil.example/a.jpg"},{"bgmEpisodeId":104,"stillURL":"/v1/artwork/tmdb-still/../secret.jpg"},{"bgmEpisodeId":105,"stillURL":"/v1/artwork/tmdb-still/a.jpg?token=secret"}]}"#.utf8)
        let response = try JSONDecoder().decode(CatalogEpisodeArtwork.self, from: data)
        let hub = try #require(URL(string: "http://127.0.0.1:18080"))
        let urls = response.imageURLs(hubURL: hub)
        #expect(urls.count == 1)
        #expect(urls[101]?.absoluteString == "http://127.0.0.1:18080/v1/artwork/tmdb-still/Real_Path.jpg")
        #expect(CatalogEpisodeArtwork(state: "unavailable", data: response.data).imageURLs(hubURL: hub).isEmpty)
    }
    @Test("Direct public browsing never calls TMDB with an app credential")
    func direct() async throws {
        let response = try await CatalogClient().episodeArtwork(779)
        #expect(response.state == "notConfigured")
        #expect(response.data.isEmpty)
    }
}
