import Foundation
import Testing
@testable import DokiCore

@Suite("Public artwork map", .serialized)
struct ArtworkMapTests {
    @Test("Season and film identities, title logos and manual absence remain explicit")
    func parse() throws {
        let table = "# bangumi-tmdb-map v1\n42\ttv/90\t/Hero.jpg\t\tauto\t\to=ja ja=/Original.png:2.3 zh=/Chinese.png:3.4\n43\tmovie/91\t/Movie.jpg\t\tmanual\n44\t\t\t\tmanual\n"
        let result = try ArtworkMapParser.parse(table)
        #expect(result[42]?.mediaType == "tv")
        #expect(result[42]?.logoPath == "/Chinese.png")
        #expect(result[43]?.mediaType == "movie")
        #expect(result[44]?.backdropURL == nil)
        #expect(result[44]?.manual == true)
    }
    @Test("A poisoned mapping cannot redirect image requests to another origin")
    func reject() throws {
        #expect(ArtworkMapParser.imagePath("//127.0.0.1/private.jpg") == nil)
        #expect(ArtworkMapParser.imagePath("/../file.jpg") == nil)
        #expect(ArtworkMapParser.imagePath("/a.jpg?token=secret") == nil)
        #expect(throws: (any Error).self) { try ArtworkMapParser.parse("<html>challenge</html>") }
    }
    @Test("A discovery portrait requires an unambiguous season or exact film")
    func discoveryPortraitSeason() throws {
        let table = "# bangumi-tmdb-map v1\n42\ttv/90\t/Hero.jpg\ttv/90\tauto\t1-12:S2E1 OP1:S2E1\n43\ttv/90\t/Hero.jpg\ttv/90\tauto\t1-6:S2E1 7-12:S3E1\n44\ttv/90\t/Hero.jpg\ttv/90\tauto\tS2E13\n45\tmovie/91\t/Hero.jpg\tmovie/91\tmanual\n46\ttv/90\t/Hero.jpg\ttv/90/season/1\tauto\tS2E1\n47\tmovie/92\t/Hero.jpg\t\tauto\n"
        let entries = try ArtworkMapParser.parse(table)
        #expect(DirectTMDBClient.discoveryPortraitResource(for: try #require(entries[42])) == "/tv/90/season/2")
        #expect(DirectTMDBClient.discoveryPortraitResource(for: try #require(entries[43])) == nil)
        #expect(DirectTMDBClient.discoveryPortraitResource(for: try #require(entries[44])) == nil)
        #expect(DirectTMDBClient.discoveryPortraitResource(for: try #require(entries[45])) == "/movie/91")
        #expect(DirectTMDBClient.discoveryPortraitResource(for: try #require(entries[46])) == nil)
        #expect(DirectTMDBClient.discoveryPortraitResource(for: try #require(entries[47])) == "/movie/92")
    }

    @Test("A hero portrait selects only a plausible text-free poster")
    func discoveryPosterSelection() throws {
        let json = #"{"posters":[{"iso_639_1":"zh","file_path":"/WithText.jpg","aspect_ratio":0.66,"width":1280,"vote_count":100},{"file_path":"/Wide.jpg","aspect_ratio":1.6,"width":1280,"vote_count":30},{"file_path":"/Thumb.jpg","aspect_ratio":0.66,"width":200,"vote_count":18},{"file_path":"/Valid.jpg","aspect_ratio":0.66,"width":1280,"vote_count":2}]}"#
        let images = try JSONDecoder().decode(DiscoveryPortraitImages.self, from: Data(json.utf8))
        #expect(images.preferredPath == "/Valid.jpg")
    }

    @Test("The bundled discovery artwork accepts known chart IDs and expires")
    func discoveryArtworkSeed() throws {
        let seed = try #require(DiscoveryArtworkSeed.bundled)
        let publication = try #require(ISO8601DateFormatter().date(from: "2026-11-21T00:00:00Z"))
        let entry = try #require(seed.artwork(for: 554779, now: publication))
        #expect(entry.backdropURL?.host == "image.tmdb.org")
        #expect(entry.logoURL?.path.hasSuffix(".png") == true)
        #expect(seed.artwork(for: 1, now: publication) == nil)
        #expect(seed.artwork(for: 554779, now: .distantFuture) == nil)
    }
    @Test("TMDB image routes share a cache identity and reject non-image origins")
    func imageRoutes() throws {
        let old = try #require(URL(string: "https://image.tmdb.org/t/p/w1280/Hero.jpg"))
        let routes = try #require(TMDBImageRoute.candidates(for: old))
        #expect(routes.map(\.host) == ["images.tmdb.org", "image.tmdb.org"])
        #expect(TMDBImageRoute.candidates(for: routes[0]) == routes)
        for raw in ["http://image.tmdb.org/t/p/w500/Hero.jpg",
                    "https://image.tmdb.org.evil.example/t/p/w500/Hero.jpg",
                    "https://image.tmdb.org/t/p/w500/Hero.jpg?token=secret",
                    "https://user:secret@image.tmdb.org/t/p/w500/Hero.jpg",
                    "https://image.tmdb.org:8443/t/p/w500/Hero.jpg",
                    "https://api.themoviedb.org/3/search/tv",
                    "https://hub.example/v1/artwork/tmdb/Hero.jpg"] {
            #expect(TMDBImageRoute.candidates(for: try #require(URL(string: raw))) == nil)
        }
    }
    @Test("TMDB relay host normalization and image candidates preserve canonical cache keys")
    func relayImageRoutes() throws {
        defer { TMDBImageRoute.configureRelay(host: nil, accessKey: nil) }
        #expect(TMDBImageRoute.normalizedRelayHost("  HTTPS://TMDB.EXAMPLE.COM/ ") == "tmdb.example.com")
        for invalid in ["", "http://tmdb.example.com", "tmdb.example.com:8443", "tmdb.example.com/path",
                        "127.0.0.1", "localhost", "box.local", "image.tmdb.org", "images.tmdb.org", "api.themoviedb.org"] {
            #expect(TMDBImageRoute.normalizedRelayHost(invalid) == nil)
        }
        TMDBImageRoute.configureRelay(host: "tmdb.example.com", accessKey: "relay-key")
        let official = try #require(URL(string: "https://image.tmdb.org/t/p/w500/Still.jpg"))
        let routes = try #require(TMDBImageRoute.candidates(for: official))
        #expect(routes.map(\.host) == ["tmdb.example.com", "images.tmdb.org", "image.tmdb.org"])
        #expect(TMDBImageRoute.canonicalCacheURL(for: routes[0])?.absoluteString == "https://images.tmdb.org/t/p/w500/Still.jpg")
        #expect(TMDBImageRoute.relayAccessKey == "relay-key")
    }
    @Test("Real no-token backdrop and logo lookup", .enabled(if: ProcessInfo.processInfo.environment["DOKI_LIVE_METADATA"] == "1"))
    func live() async throws {
        let entry = try #require(await PublicArtworkMap.shared.lookup(554779))
        #expect(entry.backdropURL?.host == "image.tmdb.org")
        #expect(entry.logoURL != nil)
        print("LIVE_ARTWORK subject=\(entry.subjectID) kind=\(entry.mediaType) keyRequired=false backdrop=\(entry.backdropPath ?? "none")")
    }
}
