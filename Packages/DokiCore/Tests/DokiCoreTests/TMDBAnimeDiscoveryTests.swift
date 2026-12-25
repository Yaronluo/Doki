import Foundation
import Testing
@testable import DokiCore

private actor PathRecorder {
    private var paths: [String] = []
    func append(_ path: String) { paths.append(path) }
    func value() -> [String] { paths }
}

@Suite("TMDB anime discovery and artwork reverse index", .serialized)
struct TMDBAnimeDiscoveryTests {
    private let table = """
    # bangumi-tmdb-map v1
    43\tmovie/91\t/Movie.jpg\t\tmovie/91\tmanual\t
    50\ttv/90\t/Hero.jpg\t\ttv/90\tauto\t1-12:S2E1
    42\ttv/90\t/Hero.jpg\t\ttv/90\tauto\t1-12:S1E1
    44\ttv/91\t/Other.jpg\t\ttv/91\tauto\tS1E1
    45\tcollection/90\t/Collection.jpg\t\tcollection/90\tauto\t
    47\t\t\t\tmanual\t
    42\ttv/90\t/Hero.jpg\t\ttv/90\tauto\t1-12:S1E1
    """

    @Test("ArtworkMapIndex reverse lookup returns deduplicated ascending Bangumi IDs for tv and movie")
    func artworkMapReverseLookup() throws {
        let index = try ArtworkMapIndex.build(from: Data(table.utf8))
        #expect(index.lookupBangumiIDs(mediaType: "tv", mediaID: 90) == [42, 50])
        #expect(index.lookupBangumiIDs(mediaType: "TV", mediaID: 90) == [42, 50])
        #expect(index.lookupBangumiIDs(mediaType: "movie", mediaID: 91) == [43])
        #expect(index.lookupBangumiIDs(mediaType: "tv", mediaID: 91) == [44])
        #expect(index.lookupBangumiIDs(mediaType: "collection", mediaID: 90).isEmpty)
        #expect(index.lookupBangumiIDs(mediaType: "tv", mediaID: 999).isEmpty)
        #expect(index.lookupBangumiIDs(mediaType: "tv", mediaID: 0).isEmpty)
    }

    @Test("PublicArtworkMap exposes the reverse lookup from its local index")
    func publicArtworkMapReverseLookup() async throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { root.deleteLastPathComponent() }
        let directory = root.appendingPathComponent(
            ".local/artifacts/CEL-LOADING-TMDB-001/map-tests/\(UUID().uuidString)"
        )
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let cacheURL = directory.appendingPathComponent("map.tsv")
        try Data(table.utf8).write(to: cacheURL)
        let map = PublicArtworkMap(
            cacheURL: cacheURL,
            sources: [URL(string: "https://map.example/table.tsv")!],
            fetch: { _ in throw URLError(.notConnectedToInternet) }
        )
        #expect(await map.lookupBangumiIDs(mediaType: "tv", mediaID: 90) == [42, 50])
        #expect(await map.lookupBangumiIDs(mediaType: "movie", mediaID: 91) == [43])
        #expect(await map.lookupBangumiIDs(mediaType: "tv", mediaID: 404).isEmpty)
    }

    @Test("searchAnime filters Animation genre 16, merges TV and movies, and sorts exact then prefix then popularity")
    func animeSearchFiltersAndRanks() async throws {
        let language = "zh-CN"
        let query = "进击的巨人 \(String(UUID().uuidString.prefix(6)))"
        let recorder = PathRecorder()
        let tvBody = """
        {"results":[
          {"id":100,"name":"\(query)","original_name":"進撃の巨人","overview":"tv 中文简介","genre_ids":[16,10759],"vote_average":8.7,"popularity":150,"poster_path":"/tv100.jpg","backdrop_path":"/tv100b.jpg","first_air_date":"2013-04-07"},
          {"id":101,"name":"非动画剧","original_name":"Live Action","overview":"排除","genre_ids":[10759],"vote_average":9.9,"popularity":999,"poster_path":"/live.jpg","first_air_date":"2020-01-01"},
          {"id":102,"name":"\(query) 最终季","original_name":"進撃の巨人 The Final Season","overview":"最终季","genre_ids":[16],"vote_average":9.0,"popularity":400,"poster_path":"/tv102.jpg","backdrop_path":"/tv102b.jpg","first_air_date":"2020-12-07"},
          {"id":103,"name":"无关动画","original_name":"Other Anime","overview":"其他","genre_ids":[16],"vote_average":7.0,"popularity":900,"poster_path":"/tv103.jpg","first_air_date":"2022-01-01"}
        ]}
        """
        let movieBody = """
        {"results":[
          {"id":200,"title":"\(query) 剧场版","original_title":"進撃の巨人 劇場版","overview":"movie 中文简介","genre_ids":[16],"vote_average":7.8,"popularity":300,"poster_path":"/movie200.jpg","backdrop_path":"/movie200b.jpg","release_date":"2014-11-22"}
        ]}
        """
        let client = DirectTMDBClient(token: "synthetic", http: DirectHTTP { request, _ in
            let path = request.url?.path ?? ""
            await recorder.append(path)
            let items = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems ?? []
            #expect(items.contains { $0.name == "query" && $0.value == query })
            #expect(items.contains { $0.name == "include_adult" && $0.value == "false" })
            #expect(items.contains { $0.name == "language" && $0.value == language })
            if path == "/3/search/tv" {
                return .init(data: Data(tvBody.utf8), status: 200, url: request.url!)
            }
            if path == "/3/search/movie" {
                return .init(data: Data(movieBody.utf8), status: 200, url: request.url!)
            }
            throw URLError(.badURL)
        })
        let hits = try await client.searchAnime(query: query, language: language, limit: 3)
        #expect(Set(await recorder.value()) == ["/3/search/tv", "/3/search/movie"])
        // exact (rank 0) → prefix by popularity descending (rank 1) → capped at 3
        #expect(hits.map { "\($0.mediaType):\($0.mediaID)" } == ["tv:100", "tv:102", "movie:200"])
        #expect(!hits.contains { $0.mediaID == 101 })
        #expect(!hits.contains { $0.mediaID == 103 })

        let exact = hits[0]
        #expect(exact.mediaType == "tv")
        #expect(exact.title == query)
        #expect(exact.originalTitle == "進撃の巨人")
        #expect(exact.overview == "tv 中文简介")
        #expect(exact.year == 2013)
        #expect(exact.airDate == "2013-04-07")
        #expect(exact.posterURL?.absoluteString == "https://image.tmdb.org/t/p/w780/tv100.jpg")
        #expect(exact.backdropURL?.absoluteString == "https://image.tmdb.org/t/p/w1280/tv100b.jpg")
        #expect(exact.rating == 8.7)
        #expect(exact.popularity == 150)
    }

    @Test("searchAnime merges movie hits, applies prefix ranking, and honors limit")
    func animeSearchMovieMergeAndLimit() async throws {
        let language = "zh-CN"
        let exactTitle = "进击的巨人 \(String(UUID().uuidString.prefix(6)))"
        let query = exactTitle
        let tvBody = """
        {"results":[
          {"id":100,"name":"\(exactTitle)","original_name":"進撃の巨人","overview":"exact","genre_ids":[16],"vote_average":8.7,"popularity":100,"poster_path":"/a.jpg","first_air_date":"2013-04-07"},
          {"id":101,"name":"\(exactTitle) 最终季","original_name":"Final","overview":"prefix","genre_ids":[16],"vote_average":9.0,"popularity":500,"poster_path":"/b.jpg","first_air_date":"2020-12-07"},
          {"id":102,"name":"其他动画","original_name":"Other","overview":"rank2","genre_ids":[16],"vote_average":7.0,"popularity":900,"poster_path":"/c.jpg","first_air_date":"2022-01-01"}
        ]}
        """
        let movieBody = """
        {"results":[
          {"id":200,"title":"\(exactTitle) 剧场版","original_title":"Movie Original","overview":"movie prefix","genre_ids":[16],"vote_average":7.8,"popularity":300,"poster_path":"/m.jpg","backdrop_path":"/mb.jpg","release_date":"2014-11-22"}
        ]}
        """
        let client = DirectTMDBClient(token: "synthetic", http: DirectHTTP { request, _ in
            let path = request.url?.path ?? ""
            if path == "/3/search/tv" {
                return .init(data: Data(tvBody.utf8), status: 200, url: request.url!)
            }
            if path == "/3/search/movie" {
                return .init(data: Data(movieBody.utf8), status: 200, url: request.url!)
            }
            throw URLError(.badURL)
        })
        let hits = try await client.searchAnime(query: query, language: language, limit: 3)
        #expect(hits.map { "\($0.mediaType):\($0.mediaID)" } == ["tv:100", "tv:101", "movie:200"])
        let movie = try #require(hits.last)
        #expect(movie.mediaType == "movie")
        #expect(movie.mediaID == 200)
        #expect(movie.title == "\(exactTitle) 剧场版")
        #expect(movie.originalTitle == "Movie Original")
        #expect(movie.year == 2014)
        #expect(movie.airDate == "2014-11-22")
        #expect(movie.posterURL?.absoluteString == "https://image.tmdb.org/t/p/w780/m.jpg")
        #expect(movie.backdropURL?.absoluteString == "https://image.tmdb.org/t/p/w1280/mb.jpg")
        #expect(movie.rating == 7.8)
        #expect(movie.popularity == 300)
    }

    @Test("discoverTrendingAnime requests Japanese animation popularity and normalizes capped hits")
    func discoverTrendingAnime() async throws {
        let language = "fixture-\(UUID().uuidString)"
        let body = """
        {"results":[
          {"id":301,"name":"葬送的芙莉莲","original_name":"葬送のフリーレン","overview":"旅程","genre_ids":[16],"vote_average":9.2,"popularity":800,"poster_path":"/frieren.jpg","backdrop_path":"/frierenb.jpg","first_air_date":"2023-09-29"},
          {"id":302,"name":"胆大党","original_name":"ダンダダン","overview":"外星","genre_ids":[16],"vote_average":8.1,"popularity":700,"poster_path":"/dandadan.jpg","first_air_date":"2024-10-04"},
          {"id":303,"name":"第三部","original_name":"Third","overview":"第三","genre_ids":[16],"vote_average":7.0,"popularity":600,"first_air_date":"2025-01-01"}
        ]}
        """
        let client = DirectTMDBClient(token: "synthetic", http: DirectHTTP { request, _ in
            #expect(request.url?.path == "/3/discover/tv")
            let items = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems ?? []
            #expect(items.contains { $0.name == "with_genres" && $0.value == "16" })
            #expect(items.contains { $0.name == "with_origin_country" && $0.value == "JP" })
            #expect(items.contains { $0.name == "sort_by" && $0.value == "popularity.desc" })
            #expect(items.contains { $0.name == "include_adult" && $0.value == "false" })
            #expect(items.contains { $0.name == "language" && $0.value == language })
            return .init(data: Data(body.utf8), status: 200, url: request.url!)
        })
        let hits = try await client.discoverTrendingAnime(language: language, limit: 2)
        #expect(hits.count == 2)
        #expect(hits[0].mediaType == "tv")
        #expect(hits[0].mediaID == 301)
        #expect(hits[0].title == "葬送的芙莉莲")
        #expect(hits[0].originalTitle == "葬送のフリーレン")
        #expect(hits[0].overview == "旅程")
        #expect(hits[0].year == 2023)
        #expect(hits[0].airDate == "2023-09-29")
        #expect(hits[0].posterURL?.absoluteString == "https://image.tmdb.org/t/p/w780/frieren.jpg")
        #expect(hits[0].backdropURL?.absoluteString == "https://image.tmdb.org/t/p/w1280/frierenb.jpg")
        #expect(hits[0].rating == 9.2)
        #expect(hits[0].popularity == 800)
        #expect(hits[1].mediaID == 302)
        #expect(hits[1].backdropURL == nil)
    }
}
