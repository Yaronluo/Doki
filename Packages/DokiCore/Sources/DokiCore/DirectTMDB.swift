import Foundation

public actor DirectTMDBClient {
    private static let officialAPIHost = "api.themoviedb.org"
    private let token: String
    private let resolvedAPIHost: String
    private let relayKey: String?
    private let http: DirectHTTP
    private let artworkMap: @Sendable (Int) async -> MappedArtwork?
    private var harvestedCompanyLogos: [String: TMDBCompany] = [:]
    public init(
        token: String,
        apiHost: String? = nil,
        relayKey: String? = nil,
        http: DirectHTTP = DirectHTTP(),
        artworkMap: @escaping @Sendable (Int) async -> MappedArtwork? = { await PublicArtworkMap.shared.lookup($0) }
    ) {
        self.token = token
        self.resolvedAPIHost = apiHost.flatMap(TMDBImageRoute.normalizedRelayHost) ?? Self.officialAPIHost
        self.relayKey = TMDBImageRoute.effectiveAccessKey(host: self.resolvedAPIHost, accessKey: relayKey)
        self.http = http
        self.artworkMap = artworkMap
    }
    nonisolated public var isConfigured: Bool {
        !token.isEmpty || resolvedAPIHost != Self.officialAPIHost
    }

    nonisolated public var usesServerSignedRelay: Bool {
        token.isEmpty && resolvedAPIHost != Self.officialAPIHost
    }

    /// The configured mapping source (the public map by default, a synthetic
    /// map in tests or a future cached store). Kept behind the client so
    /// callers never reach around the injected lookup.
    public func mappedArtwork(for subjectID: Int) async -> MappedArtwork? {
        await artworkMap(subjectID)
    }

    private func get<T: Decodable & Sendable>(
        _ type: T.Type,
        path: String,
        query: [URLQueryItem] = [],
        language: String? = TMDBLanguage.default
    ) async throws -> T {
        guard isConfigured else { throw DirectServiceError("TMDB 补图尚未配置。") }
        let lang = language.map { TMDBLanguage.normalized($0) }
        let queryItems = query + (lang.map { [URLQueryItem(name: "language", value: $0)] } ?? [])
        var canonicalParts = URLComponents(string: "https://\(Self.officialAPIHost)/3" + path)!
        canonicalParts.queryItems = queryItems
        var requestParts = URLComponents(string: "https://\(resolvedAPIHost)/3" + path)!
        requestParts.queryItems = queryItems
        var request = URLRequest(url: requestParts.url!)
        if !token.isEmpty {
            request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        }
        if resolvedAPIHost != Self.officialAPIHost, let relayKey {
            request.setValue(relayKey, forHTTPHeaderField: "X-Doki-Relay-Key")
        }
        let http = self.http, outgoing = request
        let key = "direct-tmdb-v2|\(lang ?? "none")|" + (canonicalParts.url?.absoluteString ?? path)
        let isCacheableDetail = path.contains("/season/") || path.hasPrefix("/tv/") || path.hasPrefix("/movie/")
        let maxAge: TimeInterval = isCacheableDetail ? 24 * 3600 : 3600
        let data = try await ResourceCache.catalog.value(key: key, maxAge: maxAge,
                                                          staleWhileRevalidate: isCacheableDetail) {
            let data = try await http.send(outgoing).checked()
            _ = try JSONDecoder().decode(type, from: data)
            return data
        }
        let decoded = try JSONDecoder().decode(type, from: data)
        if let tv = decoded as? TMDBTV {
            recordHarvestedCompanies(tv.production_companies)
            recordHarvestedCompanies(tv.networks)
        } else if let movie = decoded as? TMDBMovie {
            recordHarvestedCompanies(movie.production_companies)
        }
        return decoded
    }

    private func recordHarvestedCompanies(_ companies: [TMDBCompany]?) {
        guard let companies else { return }
        for company in companies where company.logoURL() != nil {
            let key = Self.normalizedCompanyKey(company.name)
            guard !key.isEmpty else { continue }
            harvestedCompanyLogos[key] = company
        }
    }

    /// Looks up a company or broadcast network logo already harvested from
    /// `/tv/{id}` (`production_companies` + `networks`) and `/movie/{id}`
    /// responses — giving zero-extra-request coverage for TV networks like
    /// MBS, TBS, AT-X, Tokyo MX, and BS11 that `/search/company` often misses.
    public func harvestedCompany(matching normalizedQueries: Set<String>) -> TMDBCompany? {
        guard !normalizedQueries.isEmpty, !harvestedCompanyLogos.isEmpty else { return nil }
        for query in normalizedQueries {
            if let exact = harvestedCompanyLogos[query] {
                return exact
            }
        }
        for (candidate, company) in harvestedCompanyLogos {
            if normalizedQueries.contains(where: { query in
                let minLen = min(candidate.count, query.count)
                return minLen >= 3 && (candidate.contains(query) || query.contains(candidate))
            }) {
                return company
            }
        }
        return nil
    }

    private static func normalizedCompanyKey(_ raw: String) -> String {
        let folded = raw
            .folding(options: [.caseInsensitive, .widthInsensitive, .diacriticInsensitive], locale: .current)
            .lowercased()
        return String(folded.unicodeScalars.filter {
            CharacterSet.alphanumerics.contains($0) || ($0.value >= 0x3000 && $0.value <= 0x9FFF)
        }.map(Character.init))
    }
    /// Bounded, uncached authentication check for the settings page. It reads
    /// only the public API configuration document: no list, no write, and no
    /// shared cache entry that could report an old success as a live one.
    public func verify() async throws {
        guard isConfigured else { throw DirectServiceError("TMDB 凭据尚未配置。") }
        var request = URLRequest(url: URL(string: "https://\(resolvedAPIHost)/3/configuration")!)
        if !token.isEmpty {
            request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        }
        request.setValue(DokiClientIdentity.clientUserAgent, forHTTPHeaderField: "User-Agent")
        if resolvedAPIHost != Self.officialAPIHost, let relayKey {
            request.setValue(relayKey, forHTTPHeaderField: "X-Doki-Relay-Key")
        }
        if usesServerSignedRelay {
            request.setValue("1", forHTTPHeaderField: "X-Doki-No-Cache")
        }
        _ = try await http.send(request, timeout: 10).checked()
    }

    /// Company / network search for studio logos. The production company
    /// result carries TMDB's transparent `logo_path`; callers fall back to
    /// Bangumi when it is absent.
    public func searchCompanies(query: String) async throws -> [TMDBCompany] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let page = try await get(
            TMDBCompanySearchPage.self,
            path: "/search/company",
            query: [.init(name: "query", value: trimmed)]
        )
        return page.results
    }

    public func search(title: String, originalTitle: String, year: Int) async throws -> CatalogArtwork {
        var candidates: [ArtworkCandidate] = [], seen = Set<String>()
        let normalizedTargets = Set([originalTitle, title].flatMap { Self.normalizedSearchCandidates($0) })
        for name in Set([originalTitle, title]).filter({ !$0.isEmpty }).sorted() {
            for kind in ["tv", "movie"] {
                let page = try await get(TMDBSearchPage.self, path: "/search/\(kind)", query: [.init(name: "query", value: name), .init(name: "include_adult", value: "false")])
                for entry in page.results.prefix(8) {
                    guard entry.adult != true, let path = entry.backdrop_path.flatMap(ArtworkMapParser.imagePath), seen.insert("\(kind):\(entry.id)").inserted else { continue }
                    let original = entry.original_name ?? entry.original_title ?? "", display = entry.name ?? entry.title ?? original
                    let date = entry.first_air_date ?? entry.release_date ?? ""
                    let entryYear = Int(date.prefix(4)) ?? 0
                    let yearMatches = year == 0 || (entryYear > 0 && abs(entryYear - year) <= 1)
                    let titleMatches = Self.normalizedSearchCandidates(original).contains(where: { normalizedTargets.contains($0) })
                        || Self.normalizedSearchCandidates(display).contains(where: { normalizedTargets.contains($0) })
                    let exact = titleMatches && yearMatches
                    candidates.append(.init(id: entry.id, mediaType: kind, title: display, originalTitle: original, year: String(date.prefix(4)), backdropURL: "https://image.tmdb.org/t/p/w1280" + path, exactMatch: exact))
                }
            }
        }
        let exact = candidates.filter(\.exactMatch)
        return CatalogArtwork(state: candidates.isEmpty ? "empty" : "ready", candidates: candidates, selected: exact.count == 1 ? exact[0] : nil)
    }

    private static func normalizedSearchCandidates(_ raw: String) -> [String] {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let simplified = trimmed.applyingTransform(.init("Traditional-Simplified"), reverse: false) ?? trimmed
        let folded = simplified.folding(options: [.caseInsensitive, .widthInsensitive, .diacriticInsensitive],
                                        locale: Locale(identifier: "en_US_POSIX"))
        let strippedPrefix = folded.replacingOccurrences(
            of: #"^(?:剧场版|电影)\s*"#,
            with: "",
            options: .regularExpression
        )
        let compact: (String) -> String = { text in
            text.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(String.init).joined()
        }
        return Array(Set([compact(folded), compact(strippedPrefix)].filter { !$0.isEmpty }))
    }

    /// Pick a title logo for an already identified TMDB work. Language preference
    /// mirrors the public map: zh → original/ja → en → untagged. Empty logos
    /// are a confirmed miss for the caller to cache; transport errors propagate.
    public func titleLogo(mediaType: String, mediaID: Int, originalLanguage: String? = nil) async throws -> (path: String, aspect: Double)? {
        guard ["tv", "movie"].contains(mediaType), mediaID > 0 else { return nil }
        let page = try await get(
            TMDBImages.self,
            path: "/\(mediaType)/\(mediaID)/images",
            query: [.init(name: "include_image_language", value: "zh,ja,en,null")]
        )
        return Self.pickTitleLogo(page.logos, originalLanguage: originalLanguage)
    }

    /// Show-level TMDB still gallery. Only the `backdrops` array is returned;
    /// episode `still_path` images and posters stay in their own pipelines.
    /// No `language` filter is sent so textless stills are not dropped; the
    /// picker prefers textless entries and caps/sorts them deterministically.
    public func subjectStills(mediaType: String, mediaID: Int) async throws -> [TMDBBackdrop] {
        guard ["tv", "movie"].contains(mediaType), mediaID > 0 else { return [] }
        let page = try await get(
            TMDBBackdropResponse.self,
            path: "/\(mediaType)/\(mediaID)/images",
            language: nil
        )
        return TMDBBackdropPicker.pick(page.backdrops.compactMap(TMDBBackdrop.init))
    }

    public func discoveryPortrait(for mapping: MappedArtwork) async throws -> URL? {
        guard let resource = Self.discoveryPortraitResource(for: mapping) else { return nil }
        let images = try await get(DiscoveryPortraitImages.self, path: resource + "/images",
                                   query: [.init(name: "include_image_language", value: "null")])
        return images.preferredPath.flatMap { URL(string: "https://image.tmdb.org/t/p/w780" + $0) }
    }

    /// A text-free portrait for the iPhone detail hero. Unlike the stricter
    /// discovery portrait, this accepts a season-specific poster when the
    /// current subject maps to a TMDB season, and otherwise falls back to the
    /// show/movie poster set. It never returns a text-bearing poster.
    public func detailPortrait(mediaType: String, mediaID: Int, season: Int?) async throws -> URL? {
        guard ["tv", "movie"].contains(mediaType), mediaID > 0 else { return nil }
        if mediaType == "tv", let season, season > 0,
           let page = try? await get(
               DiscoveryPortraitImages.self,
               path: "/tv/\(mediaID)/season/\(season)/images",
               language: nil
           ),
           let path = page.preferredPath {
            return URL(string: "https://image.tmdb.org/t/p/w1280" + path)
        }
        let page = try await get(
            DiscoveryPortraitImages.self,
            path: "/\(mediaType)/\(mediaID)/images",
            query: [.init(name: "include_image_language", value: "null")],
            language: nil
        )
        return page.preferredPath.flatMap { URL(string: "https://image.tmdb.org/t/p/w1280" + $0) }
    }

    /// Detail-page hero candidates. Wide artwork comes only from TMDB's
    /// show/movie `backdrops`; portrait artwork comes from the season's poster
    /// set first, then the show/movie poster set. Episode stills are
    /// intentionally excluded: they are editorial screenshots, not key art,
    /// and the user has rejected text-bearing/random stills as the hero.
    public func detailHeroArtwork(
        mediaType: String,
        mediaID: Int,
        season: Int?
    ) async throws -> DetailHeroCandidates {
        guard ["tv", "movie", "collection"].contains(mediaType), mediaID > 0 else {
            return .empty
        }
        let imageQuery = [URLQueryItem(name: "include_image_language", value: "null")]
        if mediaType == "tv" {
            async let showPage: TMDBHeroImageResponse? = {
                try? await self.get(
                    TMDBHeroImageResponse.self,
                    path: "/tv/\(mediaID)/images",
                    query: imageQuery,
                    language: nil
                )
            }()
            async let seasonPage: TMDBHeroImageResponse? = {
                guard let season, season > 0 else { return nil }
                return try? await self.get(
                    TMDBHeroImageResponse.self,
                    path: "/tv/\(mediaID)/season/\(season)/images",
                    query: imageQuery,
                    language: nil
                )
            }()
            let (show, seasonImages) = await (showPage, seasonPage)
            guard show != nil || seasonImages != nil else {
                throw DirectServiceError("TMDB 图片暂时不可用。")
            }
            return DetailHeroCandidates(
                seasonPosters: TMDBHeroImageResponse.heroImages(seasonImages?.posters, kind: .seasonPoster),
                showPosters: TMDBHeroImageResponse.heroImages(show?.posters, kind: .showPoster),
                moviePosters: [],
                backdrops: TMDBHeroImageResponse.heroImages(show?.backdrops, kind: .backdrop)
            )
        }
        let path = mediaType == "movie"
            ? "/movie/\(mediaID)/images"
            : "/collection/\(mediaID)/images"
        let page = try await get(
            TMDBHeroImageResponse.self,
            path: path,
            query: imageQuery,
            language: nil
        )
        let kind: DetailHeroImageKind = mediaType == "movie" ? .moviePoster : .showPoster
        return DetailHeroCandidates(
            seasonPosters: [],
            showPosters: mediaType == "movie" ? [] : TMDBHeroImageResponse.heroImages(page.posters, kind: kind),
            moviePosters: mediaType == "movie" ? TMDBHeroImageResponse.heroImages(page.posters, kind: kind) : [],
            backdrops: TMDBHeroImageResponse.heroImages(page.backdrops, kind: .backdrop)
        )
    }

    static func discoveryPortraitResource(for mapping: MappedArtwork) -> String? {
        guard mapping.mediaID > 0 else { return nil }
        let work = "\(mapping.mediaType)/\(mapping.mediaID)"
        if mapping.mediaType == "movie" {
            if mapping.stillReferences.isEmpty || mapping.stillReferences == [work] {
                return "/" + work
            }
            return nil
        }
        guard mapping.stillReferences.count == 1,
              let reference = mapping.stillReferences.first else { return nil }
        guard mapping.mediaType == "tv", let episodes = mapping.episodeMapping,
              let start = mappedEpisode(episodes, sort: 1), start.season > 0, start.episode == 1 else { return nil }
        let seasonExpression = #"^(?:\d+(?:-\d+)?:)?S"# + String(start.season) + #"E\d+$"#
        guard episodes.split(separator: " ").allSatisfy({ token in
            token.range(of: seasonExpression, options: .regularExpression) != nil
                || token.range(of: #"^(SP|OP|ED|PV|MAD|O)[0-9]"#, options: .regularExpression) != nil
        }) else { return nil }
        let season = "\(work)/season/\(start.season)"
        return reference == work || reference == season ? "/" + season : nil
    }

    static func pickTitleLogo(_ logos: [TMDBImages.Logo], originalLanguage: String?) -> (path: String, aspect: Double)? {
        // zh → original → ja → en → untagged. Untagged last: often English wordmarks.
        var order: [String?] = ["zh"]
        if let originalLanguage, !originalLanguage.isEmpty, originalLanguage != "zh" {
            order.append(originalLanguage)
        }
        for code in ["ja", "en"] where !order.contains(where: { $0 == code }) { order.append(code) }
        order.append(nil)
        for language in order {
            let matches = logos.filter { logo in
                guard ArtworkMapParser.imagePath(logo.file_path) != nil else { return false }
                if language == nil { return logo.iso_639_1 == nil || logo.iso_639_1?.isEmpty == true }
                return logo.iso_639_1 == language
            }
            if let best = matches.max(by: { ($0.vote_average ?? 0) < ($1.vote_average ?? 0) }),
               let path = ArtworkMapParser.imagePath(best.file_path) {
                let aspect = best.aspect_ratio ?? 0
                return (path, (0.2...15).contains(aspect) ? aspect : 2.5)
            }
        }
        return nil
    }
    /// Detail cards are 384×216 (tvOS) / 260×146 (iOS). Use one shared w500 CDN
    /// URL (~48 KB vs ~98 KB for w780) so disk/memory keys match everywhere.
    public static let episodeStillWidth = "w500"
    /// Decode ceiling shared by every episode-still consumer.
    public static let episodeStillPixelLimit = 500
    public static func episodeStillURL(path: String) -> URL? {
        guard let clean = ArtworkMapParser.imagePath(path) else { return nil }
        return URL(string: "https://image.tmdb.org/t/p/\(episodeStillWidth)" + clean)
    }
    private static func stillURL(_ path: String) -> URL? {
        URL(string: "https://image.tmdb.org/t/p/\(episodeStillWidth)" + path)
    }
    private static let stillPathRegex = try! NSRegularExpression(
        pattern: #"^/t/p/(original|w[0-9]+|h[0-9]+)/([A-Za-z0-9_-]+\.(jpg|png|webp))$"#
    )

    /// Rewrite legacy w780/original/relay still URLs onto the shared canonical card size.
    public static func normalizedEpisodeStillURL(_ url: URL) -> URL? {
        guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme == "https", parts.user == nil, parts.password == nil,
              parts.port == nil, parts.query == nil, parts.fragment == nil,
              let host = parts.host?.lowercased(),
              host == TMDBImageRoute.preferredHost
                || host == TMDBImageRoute.canonicalHost
                || host == TMDBImageRoute.relayHost else { return nil }
        guard let match = stillPathRegex
            .firstMatch(in: parts.path, range: NSRange(parts.path.startIndex..., in: parts.path)),
              let fileRange = Range(match.range(at: 2), in: parts.path) else { return nil }
        parts.host = TMDBImageRoute.canonicalHost
        parts.path = "/t/p/\(episodeStillWidth)/" + parts.path[fileRange]
        return parts.url
    }

    private struct StillReference: Sendable {
        let tvID: Int
        let restrictedSeason: Int?
        let mapRef: String?
        let encodedMapping: String
    }

    private static func parseStillReference(from mapping: MappedArtwork?) -> StillReference? {
        guard let mapping, let encoded = mapping.episodeMapping,
              mapping.stillReferences.count == 1 else { return nil }
        let parts = mapping.stillReferences[0].split(separator: "/")
        guard (parts.count == 2 || parts.count == 4), parts[0] == "tv",
              let tv = Int(parts[1]), tv > 0 else { return nil }
        let restrictedSeason: Int?
        if parts.count == 4 {
            guard parts[2] == "season", let season = Int(parts[3]), season >= 0 else { return nil }
            restrictedSeason = season
        } else {
            restrictedSeason = nil
        }
        return StillReference(tvID: tv, restrictedSeason: restrictedSeason,
                              mapRef: mapping.stillsBuildKey, encodedMapping: encoded)
    }

    private struct MovieStillReference: Sendable {
        let movieID: Int
        let backdropPath: String?
        let mapRef: String?
    }

    private static func parseMovieReference(from mapping: MappedArtwork?) -> MovieStillReference? {
        guard let mapping, parseStillReference(from: mapping) == nil else { return nil }
        if mapping.stillReferences.count == 1 {
            let parts = mapping.stillReferences[0].split(separator: "/")
            if parts.count == 2, parts[0] == "movie", let movieID = Int(parts[1]), movieID > 0 {
                return MovieStillReference(
                    movieID: movieID,
                    backdropPath: mapping.backdropPath,
                    mapRef: mapping.stillsBuildKey
                )
            }
            return nil
        }
        guard mapping.stillReferences.isEmpty, mapping.mediaType == "movie", mapping.mediaID > 0 else {
            return nil
        }
        return MovieStillReference(
            movieID: mapping.mediaID,
            backdropPath: mapping.backdropPath,
            mapRef: mapping.stillsBuildKey
        )
    }

    static func mappedSeasons(in mapping: String, restrictedSeason: Int? = nil) -> [Int] {
        let regex = try? NSRegularExpression(pattern: #"^(?:(\d+)(?:-(\d+))?:)?S(\d+)E(\d+)$"#)
        var seasons = Set<Int>()
        for token in mapping.split(separator: " ") {
            let text = String(token)
            guard let match = regex?.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
                  let range = Range(match.range(at: 3), in: text),
                  let season = Int(text[range]) else { continue }
            if restrictedSeason == nil || season == restrictedSeason {
                seasons.insert(season)
            }
        }
        return seasons.sorted()
    }

    private static let detailAppendQuery: [URLQueryItem] = [
        URLQueryItem(name: "append_to_response", value: "translations")
    ]

    /// Prewarm TV and season responses into `ResourceCache.catalog` in parallel with Bangumi detail.
    public func prewarmEpisodeMetadata(
        subjectID: Int,
        language: String = TMDBLanguage.default
    ) async {
        guard isConfigured else { return }
        let lang = TMDBLanguage.normalized(language)
        let mapping = await artworkMap(subjectID)
        if let ref = Self.parseStillReference(from: mapping) {
            let seasons = Self.mappedSeasons(in: ref.encodedMapping, restrictedSeason: ref.restrictedSeason)
            await withTaskGroup(of: Void.self) { group in
                group.addTask {
                    _ = try? await self.get(TMDBTV.self, path: "/tv/\(ref.tvID)", query: Self.detailAppendQuery, language: lang)
                }
                for season in seasons.prefix(6) {
                    group.addTask {
                        _ = try? await self.get(
                            TMDBSeason.self,
                            path: "/tv/\(ref.tvID)/season/\(season)",
                            query: Self.detailAppendQuery,
                            language: lang
                        )
                    }
                }
            }
            return
        }
        if let movie = Self.parseMovieReference(from: mapping) {
            _ = try? await self.get(TMDBMovie.self, path: "/movie/\(movie.movieID)", query: Self.detailAppendQuery, language: lang)
            return
        }
        if let mapping, mapping.mediaType == "tv", mapping.mediaID > 0 {
            _ = try? await self.get(TMDBTV.self, path: "/tv/\(mapping.mediaID)", query: Self.detailAppendQuery, language: lang)
        }
    }

    /// TMDB anime search across TV and movie endpoints, filtered to the
    /// Animation genre (id 16) and merged by `mediaType:id`.
    public func searchAnime(
        query: String,
        language: String = TMDBLanguage.default,
        limit: Int = 16
    ) async throws -> [TMDBAnimeSearchHit] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, limit > 0 else { return [] }
        let queryItems = [
            URLQueryItem(name: "query", value: trimmed),
            URLQueryItem(name: "include_adult", value: "false")
        ]
        let pages = try await withThrowingTaskGroup(of: (String, TMDBSearchPage).self) { group in
            for kind in ["tv", "movie"] {
                group.addTask {
                    let page = try await self.get(
                        TMDBSearchPage.self,
                        path: "/search/\(kind)",
                        query: queryItems,
                        language: language
                    )
                    return (kind, page)
                }
            }
            var collected: [String: TMDBSearchPage] = [:]
            for try await (kind, page) in group {
                collected[kind] = page
            }
            return collected
        }
        var seen = Set<String>()
        var candidates: [(hit: TMDBAnimeSearchHit, rank: Int, order: Int)] = []
        let queryCandidates = Set(Self.normalizedSearchCandidates(trimmed))
        var order = 0
        for kind in ["tv", "movie"] {
            guard let page = pages[kind] else { continue }
            for entry in page.results {
                guard entry.genre_ids?.contains(16) == true else { continue }
                let key = "\(kind):\(entry.id)"
                guard seen.insert(key).inserted else { continue }
                let hit = Self.animeHit(from: entry, mediaType: kind)
                var rank = 2
                if !queryCandidates.isEmpty {
                    let titleCandidates = Set([hit.title, hit.originalTitle].flatMap {
                        Self.normalizedSearchCandidates($0)
                    })
                    if !titleCandidates.isDisjoint(with: queryCandidates) {
                        rank = 0
                    } else if titleCandidates.contains(where: { title in
                        queryCandidates.contains(where: { title.hasPrefix($0) })
                    }) {
                        rank = 1
                    }
                }
                candidates.append((hit, rank, order))
                order += 1
            }
        }
        candidates.sort { lhs, rhs in
            if lhs.rank != rhs.rank { return lhs.rank < rhs.rank }
            if lhs.hit.popularity != rhs.hit.popularity { return lhs.hit.popularity > rhs.hit.popularity }
            let leftRating = lhs.hit.rating ?? -1
            let rightRating = rhs.hit.rating ?? -1
            if leftRating != rightRating { return leftRating > rightRating }
            return lhs.order < rhs.order
        }
        return Array(candidates.prefix(limit).map(\.hit))
    }

    /// Japanese-animation TV trending/discover fallback ordered by TMDB popularity.
    public func discoverTrendingAnime(
        language: String = TMDBLanguage.default,
        limit: Int = 16
    ) async throws -> [TMDBAnimeSearchHit] {
        guard limit > 0 else { return [] }
        let queryItems = [
            URLQueryItem(name: "with_genres", value: "16"),
            URLQueryItem(name: "with_origin_country", value: "JP"),
            URLQueryItem(name: "sort_by", value: "popularity.desc"),
            URLQueryItem(name: "include_adult", value: "false")
        ]
        let page = try await get(
            TMDBSearchPage.self,
            path: "/discover/tv",
            query: queryItems,
            language: language
        )
        var seen = Set<String>()
        var hits: [TMDBAnimeSearchHit] = []
        for entry in page.results {
            let hit = Self.animeHit(from: entry, mediaType: "tv")
            guard seen.insert("tv:\(hit.mediaID)").inserted else { continue }
            hits.append(hit)
        }
        return Array(hits.prefix(limit))
    }

    /// Catalog-library fallback backed by TMDB `/discover/tv` or `/discover/movie`
    /// when Bangumi is unreachable or circuit-broken.
    public func discoverAnime(
        query: CatalogLibraryQuery,
        page: Int = 1,
        language: String = TMDBLanguage.default
    ) async throws -> TMDBDiscoverPage {
        guard isConfigured, page >= 1 else {
            return TMDBDiscoverPage(page: max(1, page), totalPages: 0, totalResults: 0, hits: [])
        }
        let mediaType = query.form == .movie ? "movie" : "tv"
        let dateKey = mediaType == "movie" ? "primary_release_date" : "first_air_date"
        let sortValue: String = switch query.sort {
        case .heat: "popularity.desc"
        case .score: "vote_average.desc"
        case .latest: "\(dateKey).desc"
        }

        var genreIDs = ["16"]
        if let mappedGenre = Self.tmdbGenreID(forBangumiTag: query.tag, isMovie: mediaType == "movie") {
            genreIDs.append(String(mappedGenre))
        }

        var items: [URLQueryItem] = [
            URLQueryItem(name: "with_genres", value: genreIDs.joined(separator: ",")),
            URLQueryItem(name: "with_origin_country", value: "JP"),
            URLQueryItem(name: "sort_by", value: sortValue),
            URLQueryItem(name: "include_adult", value: "false"),
            URLQueryItem(name: "page", value: String(page)),
        ]
        if let year = query.year {
            if let season = query.season {
                let window = season.window(year: year)
                items.append(URLQueryItem(name: "\(dateKey).gte", value: window.lower))
                if let inclusiveUpper = Self.dayBefore(window.upper) {
                    items.append(URLQueryItem(name: "\(dateKey).lte", value: inclusiveUpper))
                }
            } else {
                items.append(URLQueryItem(name: "\(dateKey).gte", value: String(format: "%04d-01-01", year)))
                items.append(URLQueryItem(name: "\(dateKey).lte", value: String(format: "%04d-12-31", year)))
            }
        }
        if let minRating = query.minimumRating, minRating > 0 {
            items.append(URLQueryItem(name: "vote_average.gte", value: String(format: "%.1f", minRating)))
        }
        if let minVotes = query.minimumVotes, minVotes > 0 {
            // TMDB anime vote counts are smaller than Bangumi collection counts; scale conservatively.
            let tmdbMinVotes = max(10, min(500, minVotes / 20))
            items.append(URLQueryItem(name: "vote_count.gte", value: String(tmdbMinVotes)))
        } else if query.sort == .score {
            items.append(URLQueryItem(name: "vote_count.gte", value: "30"))
        }

        let response = try await get(
            TMDBSearchPage.self,
            path: "/discover/\(mediaType)",
            query: items,
            language: language
        )
        var seen = Set<String>()
        var hits: [TMDBAnimeSearchHit] = []
        for entry in response.results {
            let hit = Self.animeHit(from: entry, mediaType: mediaType)
            guard seen.insert("\(mediaType):\(hit.mediaID)").inserted else { continue }
            hits.append(hit)
        }
        return TMDBDiscoverPage(
            page: page,
            totalPages: max(page, response.total_pages ?? page),
            totalResults: response.total_results ?? hits.count,
            hits: hits
        )
    }

    private static func tmdbGenreID(forBangumiTag tag: String?, isMovie: Bool) -> Int? {
        guard let raw = tag?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
        switch raw {
        case "搞笑": return 35
        case "悬疑", "推理": return 9648
        case "科幻", "奇幻", "魔法", "异世界", "机战": return isMovie ? 878 : 10765
        case "冒险", "战斗", "热血": return isMovie ? 28 : 10759
        case "恋爱": return 10749
        case "历史": return 36
        case "音乐", "偶像": return 10402
        case "恐怖": return 27
        case "日常", "治愈", "校园", "青春": return 18
        default: return nil
        }
    }

    private static func dayBefore(_ isoDay: String) -> String? {
        guard let days = Self.civilDays(from: isoDay) else { return nil }
        return Self.formatCivilDays(days - 1)
    }

    private static func animeHit(from entry: TMDBSearchPage.Entry, mediaType: String) -> TMDBAnimeSearchHit {
        let displayTitle = (entry.name ?? entry.title ?? entry.original_name ?? entry.original_title ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let originalTitle = (entry.original_name ?? entry.original_title ?? displayTitle)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let overview = entry.overview?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let rawDate = (entry.first_air_date ?? entry.release_date)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let airDate = rawDate?.isEmpty == false ? rawDate : nil
        let year = airDate.flatMap { Int($0.prefix(4)) } ?? 0
        let posterURL = entry.poster_path
            .flatMap(ArtworkMapParser.imagePath)
            .flatMap { URL(string: "https://image.tmdb.org/t/p/w780" + $0) }
        let backdropURL = entry.backdrop_path
            .flatMap(ArtworkMapParser.imagePath)
            .flatMap { URL(string: "https://image.tmdb.org/t/p/w1280" + $0) }
        return TMDBAnimeSearchHit(
            mediaType: mediaType,
            mediaID: entry.id,
            title: displayTitle,
            originalTitle: originalTitle,
            overview: overview,
            year: year,
            airDate: airDate,
            posterURL: posterURL,
            backdropURL: backdropURL,
            rating: entry.vote_average,
            popularity: entry.popularity ?? 0
        )
    }

    /// Independent overview / tagline enrichment for one Bangumi subject.
    /// Uses only the public artwork mapping plus TMDB movie / TV / season detail
    /// endpoints (with translations) — no Bangumi episode lists and no episode
    /// still downloads. Transient transport failures propagate so callers can
    /// retry; a missing or unsupported mapping returns nil.
    public func subjectEnrichment(
        subjectID: Int,
        language: String = TMDBLanguage.default
    ) async throws -> SubjectTMDBEnrichment? {
        guard isConfigured else { return nil }
        let lang = TMDBLanguage.normalized(language)
        guard let mapping = await artworkMap(subjectID) else { return nil }

        let movieID: Int? = {
            if let movie = Self.parseMovieReference(from: mapping) { return movie.movieID }
            if mapping.mediaType == "movie", mapping.mediaID > 0 { return mapping.mediaID }
            return nil
        }()
        if let movieID {
            let detail = try await get(
                TMDBMovie.self,
                path: "/movie/\(movieID)",
                query: Self.detailAppendQuery,
                language: lang
            )
            let overview = Self.resolvedOverview(
                primary: detail.overview,
                translations: detail.translations,
                language: lang
            )
            let tagline = Self.resolvedTagline(
                primary: detail.tagline,
                translations: detail.translations,
                language: lang
            )
            return SubjectTMDBEnrichment(
                language: lang,
                mapRef: mapping.stillsBuildKey,
                tmdbMediaType: "movie",
                tmdbID: movieID,
                tmdbSeason: nil,
                subjectOverview: overview,
                showOverview: overview,
                tagline: tagline,
                updatedAt: .now
            )
        }

        guard mapping.mediaType == "tv", mapping.mediaID > 0 else { return nil }
        let season = DetailHeroArtworkResolver.seasonIdentity(for: mapping).season
        if let season, season > 0 {
            async let showTask: TMDBTV = self.get(
                TMDBTV.self,
                path: "/tv/\(mapping.mediaID)",
                query: Self.detailAppendQuery,
                language: lang
            )
            async let seasonTask: TMDBSeason? = {
                try? await self.get(
                    TMDBSeason.self,
                    path: "/tv/\(mapping.mediaID)/season/\(season)",
                    query: Self.detailAppendQuery,
                    language: lang
                )
            }()
            let (detail, seasonPage) = try await (showTask, seasonTask)
            let showOverview = Self.resolvedOverview(
                primary: detail.overview,
                translations: detail.translations,
                language: lang
            )
            let subjectOverview = seasonPage.flatMap {
                Self.resolvedOverview(
                    primary: $0.overview,
                    translations: $0.translations,
                    language: lang
                )
            }
            let tagline = Self.resolvedTagline(
                primary: detail.tagline,
                translations: detail.translations,
                language: lang
            )
            return SubjectTMDBEnrichment(
                language: lang,
                mapRef: mapping.stillsBuildKey,
                tmdbMediaType: "tv",
                tmdbID: mapping.mediaID,
                tmdbSeason: season,
                subjectOverview: subjectOverview,
                showOverview: showOverview,
                tagline: tagline,
                updatedAt: .now
            )
        }

        let detail = try await get(
            TMDBTV.self,
            path: "/tv/\(mapping.mediaID)",
            query: Self.detailAppendQuery,
            language: lang
        )
        let showOverview = Self.resolvedOverview(
            primary: detail.overview,
            translations: detail.translations,
            language: lang
        )
        let tagline = Self.resolvedTagline(
            primary: detail.tagline,
            translations: detail.translations,
            language: lang
        )
        return SubjectTMDBEnrichment(
            language: lang,
            mapRef: mapping.stillsBuildKey,
            tmdbMediaType: "tv",
            tmdbID: mapping.mediaID,
            tmdbSeason: nil,
            subjectOverview: nil,
            showOverview: showOverview,
            tagline: tagline,
            updatedAt: .now
        )
    }

    /// The public map's `tv/id` reference includes every explicitly mapped season.
    /// Unmapped episodes prefer air-date matching (±1 day, same-day ordinal), then
    /// a unique anchored number/date offset. Bare sort==episode-number guessing is
    /// rejected when a partial mapping already defined the season.
    ///
    /// Seasons load in parallel with the TV detail so title / overview / airing
    /// arrive in the same pass (izuko thick stills). `onSeason` fires per finished
    /// season so the leading row can paint before later seasons arrive.
    public func episodeImages(
        subjectID: Int,
        episodes: [CatalogEpisode],
        language: String = TMDBLanguage.default,
        subjectAirDate: String? = nil,
        onSeason: (@Sendable ([Int: URL]) async -> Void)? = nil
    ) async throws -> EpisodeStillResolution {
        let lang = TMDBLanguage.normalized(language)
        let mapping = await artworkMap(subjectID)
        if let movie = Self.parseMovieReference(from: mapping) {
            return await movieEpisodeImages(
                movie: movie,
                episodes: episodes,
                language: lang,
                onSeason: onSeason
            )
        }
        guard let ref = Self.parseStillReference(from: mapping) else {
            if let mapping, mapping.mediaType == "tv", mapping.mediaID > 0 {
                let detail = try? await self.get(
                    TMDBTV.self,
                    path: "/tv/\(mapping.mediaID)",
                    query: Self.detailAppendQuery,
                    language: lang
                )
                let tagline = Self.resolvedTagline(
                    primary: detail?.tagline,
                    translations: detail?.translations,
                    language: lang
                )
                let showOverview = Self.resolvedOverview(
                    primary: detail?.overview,
                    translations: detail?.translations,
                    language: lang
                )
                return EpisodeStillResolution(
                    images: [:],
                    mapRef: mapping.stillsBuildKey,
                    language: lang,
                    showOverview: showOverview,
                    tagline: tagline
                )
            }
            return EpisodeStillResolution(images: [:], mapRef: mapping?.stillsBuildKey, language: lang)
        }
        let mapRef = ref.mapRef
        let tv = ref.tvID
        let restrictedSeason = ref.restrictedSeason
        let encoded = ref.encodedMapping
        let assignments = Self.episodeAssignments(encoded, episodes: episodes)
        let seasons = Set(assignments.values.map { $0.season })
            .filter { restrictedSeason == nil || $0 == restrictedSeason }.sorted()
        let ownSeason = seasons.filter { $0 > 0 }.min()
        struct SeasonOutcome: Sendable {
            var season: Int
            var batch: [Int: URL]
            var overviews: [Int: String]
            var titles: [Int: String]
            var dated: [Int: [MatchedEpisodePayload]]
            var byAirDate: [String: [MatchedEpisodePayload]]
            var overview: String?
            var name: String?
            var episodeAirDates: [(number: Int, airDate: String?)]
        }
        async let detailTask: TMDBTV? = {
            try? await self.get(TMDBTV.self, path: "/tv/\(tv)", query: Self.detailAppendQuery, language: lang)
        }()
        let outcomes: [SeasonOutcome] = try await withThrowingTaskGroup(of: SeasonOutcome?.self) { group in
            for season in seasons.prefix(6) {
                group.addTask {
                    try Task.checkCancellation()
                    let page = try await self.get(
                        TMDBSeason.self,
                        path: "/tv/\(tv)/season/\(season)",
                        query: Self.detailAppendQuery,
                        language: lang
                    )
                    guard page.season_number == nil || page.season_number == season else { return nil }
                    var anchors = Set<EpisodeDateAnchor>()
                    var seasonBatch: [Int: URL] = [:]
                    var seasonOverviews: [Int: String] = [:]
                    var seasonTitles: [Int: String] = [:]
                    var byAirDate: [String: [MatchedEpisodePayload]] = [:]
                    var episodeAirDates: [(number: Int, airDate: String?)] = []
                    for match in page.episodes {
                        episodeAirDates.append((match.episode_number, match.air_date))
                        let stillURL = match.still_path.flatMap(ArtworkMapParser.imagePath).flatMap(Self.stillURL)
                        let epOverview = match.overview?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
                        let epTitle = match.name?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
                        if let air = match.air_date, air.count == 10,
                           stillURL != nil || epOverview != nil || epTitle != nil {
                            byAirDate[air, default: []].append(
                                MatchedEpisodePayload(stillURL: stillURL, overview: epOverview, title: epTitle)
                            )
                        }
                    }
                    for ep in episodes {
                        guard let mapped = assignments[ep.id], mapped.season == season else { continue }
                        let matches = page.episodes.filter { $0.episode_number == mapped.episode }
                        guard matches.count == 1, let match = matches.first else { continue }
                        if let path = match.still_path.flatMap(ArtworkMapParser.imagePath),
                           let url = Self.stillURL(path) {
                            seasonBatch[ep.id] = url
                        }
                        if let epOverview = match.overview?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty {
                            seasonOverviews[ep.id] = epOverview
                        }
                        if let epTitle = match.name?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty {
                            seasonTitles[ep.id] = epTitle
                        }
                        if let delta = Self.dateDelta(ep.airdate, match.air_date), abs(delta) <= 1 {
                            anchors.insert(.init(numberOffset: mapped.episode - Int(ep.sort), dayOffset: delta))
                        }
                    }
                    var dated: [Int: [MatchedEpisodePayload]] = [:]
                    if anchors.count == 1 {
                        for ep in episodes where assignments[ep.id] == nil {
                            guard ep.sort.isFinite, ep.sort.rounded() == ep.sort, (1...10000).contains(ep.sort) else { continue }
                            for match in page.episodes {
                                guard let delta = Self.dateDelta(ep.airdate, match.air_date),
                                      anchors.contains(.init(numberOffset: match.episode_number - Int(ep.sort), dayOffset: delta)) else { continue }
                                let stillURL = match.still_path.flatMap(ArtworkMapParser.imagePath).flatMap(Self.stillURL)
                                let epOverview = match.overview?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
                                let epTitle = match.name?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
                                guard stillURL != nil || epOverview != nil || epTitle != nil else { continue }
                                dated[ep.id, default: []].append(
                                    MatchedEpisodePayload(stillURL: stillURL, overview: epOverview, title: epTitle)
                                )
                            }
                        }
                    }
                    return SeasonOutcome(
                        season: season, batch: seasonBatch, overviews: seasonOverviews, titles: seasonTitles,
                        dated: dated, byAirDate: byAirDate,
                        overview: Self.resolvedOverview(
                            primary: page.overview,
                            translations: page.translations,
                            language: lang
                        ),
                        name: page.name?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty,
                        episodeAirDates: episodeAirDates)
                }
            }
            var collected: [SeasonOutcome] = []
            for try await outcome in group {
                guard let outcome else { continue }
                if !outcome.batch.isEmpty { await onSeason?(outcome.batch) }
                collected.append(outcome)
            }
            return collected
        }
        let detail = await detailTask
        var result: [Int: URL] = [:], episodeOverviews: [Int: String] = [:], episodeTitles: [Int: String] = [:]
        var datedCandidates: [Int: [MatchedEpisodePayload]] = [:]
        var byAirDate: [String: [MatchedEpisodePayload]] = [:]
        var seasonOverviews: [Int: String] = [:]
        var seasonNames: [Int: String] = [:]
        var seasonAirDates: [Int: [(number: Int, airDate: String?)]] = [:]
        for outcome in outcomes {
            result.merge(outcome.batch) { _, new in new }
            episodeOverviews.merge(outcome.overviews) { _, new in new }
            episodeTitles.merge(outcome.titles) { _, new in new }
            for (id, payloads) in outcome.dated {
                datedCandidates[id, default: []].append(contentsOf: payloads)
            }
            for (day, payloads) in outcome.byAirDate {
                byAirDate[day, default: []].append(contentsOf: payloads)
            }
            if let overview = outcome.overview, outcome.season > 0 {
                seasonOverviews[outcome.season] = overview
            }
            if let name = outcome.name { seasonNames[outcome.season] = name }
            if outcome.season > 0 {
                seasonAirDates[outcome.season] = outcome.episodeAirDates
            }
        }
        var datedBatch: [Int: URL] = [:]
        var matchedIDs = Set(assignments.keys)
        for (id, payloads) in datedCandidates where payloads.count == 1 {
            let payload = payloads[0]
            matchedIDs.insert(id)
            if let url = payload.stillURL, result[id] == nil {
                result[id] = url
                datedBatch[id] = url
            }
            if let overview = payload.overview, episodeOverviews[id] == nil {
                episodeOverviews[id] = overview
            }
            if let title = payload.title, episodeTitles[id] == nil {
                episodeTitles[id] = title
            }
        }
        let airBatch = Self.matchByAirDate(
            episodes: episodes, mappedIDs: matchedIDs, result: result, byAirDate: byAirDate,
            subjectAirDate: subjectAirDate)
        for (id, payload) in airBatch {
            if let url = payload.stillURL, result[id] == nil {
                result[id] = url
                datedBatch[id] = url
            }
            if let overview = payload.overview, episodeOverviews[id] == nil {
                episodeOverviews[id] = overview
            }
            if let title = payload.title, episodeTitles[id] == nil {
                episodeTitles[id] = title
            }
        }
        if !datedBatch.isEmpty { await onSeason?(datedBatch) }
        let newest = episodes.compactMap(\.airdate).filter { $0.count == 10 }.max()
        let showOverview = Self.resolvedOverview(
            primary: detail?.overview,
            translations: detail?.translations,
            language: lang
        )
        let ownSeasonOverview = ownSeason.flatMap { seasonOverviews[$0] }
        let subjectOverview = ownSeasonOverview ?? showOverview.flatMap { ownSeason == 1 ? $0 : nil }
        let keepLocalized = TMDBLanguage.prefersLocalizedText(lang)
        let subjectTitle: String? = {
            guard keepLocalized else { return nil }
            return Self.subjectTitle(
                showName: detail?.name,
                ownSeason: ownSeason,
                seasonName: ownSeason.flatMap { seasonNames[$0] })
        }()
        let mappedStart = assignments.values
            .min(by: { ($0.season, $0.episode) < ($1.season, $1.episode) })
        let airing = Self.buildAiring(
            status: detail?.status,
            seasons: detail?.seasons ?? [],
            seasonAirDates: seasonAirDates,
            start: mappedStart.map { ($0.season, $0.episode) } ?? ownSeason.map { ($0, 1) }
        )
        let tagline = Self.resolvedTagline(
            primary: detail?.tagline,
            translations: detail?.translations,
            language: lang
        )
        return EpisodeStillResolution(
            images: result, episodeOverviews: episodeOverviews, episodeTitles: episodeTitles,
            mapRef: mapRef, language: lang, newestCoveredAirDate: newest,
            showOverview: showOverview, subjectOverview: subjectOverview,
            subjectTitle: subjectTitle, tagline: tagline, airing: airing)
    }

    private func movieEpisodeImages(
        movie: MovieStillReference,
        episodes: [CatalogEpisode],
        language: String,
        onSeason: (@Sendable ([Int: URL]) async -> Void)?
    ) async -> EpisodeStillResolution {
        let ordered = episodes.sorted { ($0.sort, $0.id) < ($1.sort, $1.id) }
        let newest = episodes.compactMap(\.airdate).filter { $0.count == 10 }.max()
        let mappedURL = movie.backdropPath.flatMap(Self.episodeStillURL(path:))
        var result: [Int: URL] = [:]
        if ordered.count == 1, let mappedURL {
            let batch = [ordered[0].id: mappedURL]
            result = batch
            await onSeason?(batch)
        }

        async let detailTask: TMDBMovie? = {
            guard self.isConfigured else { return nil }
            return try? await self.get(TMDBMovie.self, path: "/movie/\(movie.movieID)", query: Self.detailAppendQuery, language: language)
        }()
        async let imagesTask: TMDBMovieImages? = {
            guard self.isConfigured, ordered.count > 1 else { return nil }
            return try? await self.get(
                TMDBMovieImages.self,
                path: "/movie/\(movie.movieID)/images",
                query: [.init(name: "include_image_language", value: "null")],
                language: language
            )
        }()

        let detail = await detailTask
        let movieImages = await imagesTask
        let primaryURL = mappedURL
            ?? detail?.backdrop_path.flatMap(Self.episodeStillURL(path:))

        if ordered.count == 1 {
            if result.isEmpty, let primaryURL {
                let batch = [ordered[0].id: primaryURL]
                result = batch
                await onSeason?(batch)
            }
        } else if ordered.count > 1 {
            var pool = movieImages?.preferredBackdropURLs ?? []
            if let primaryURL, !pool.contains(primaryURL) {
                pool.insert(primaryURL, at: 0)
            }
            for (index, episode) in ordered.enumerated() {
                if let url = index < pool.count ? pool[index] : (primaryURL ?? pool.first) {
                    result[episode.id] = url
                }
            }
            if !result.isEmpty {
                await onSeason?(result)
            }
        }

        let overview = Self.resolvedOverview(
            primary: detail?.overview,
            translations: detail?.translations,
            language: language
        )
        let movieTitle = detail?.title?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        let keepLocalized = TMDBLanguage.prefersLocalizedText(language)
        let subjectTitle = keepLocalized ? Self.localizedLatinName(detail?.title) : nil
        let episodeOverviews: [Int: String] = (ordered.count == 1 && overview != nil) ? [ordered[0].id: overview!] : [:]
        let episodeTitles: [Int: String] = (ordered.count == 1 && movieTitle != nil) ? [ordered[0].id: movieTitle!] : [:]
        let tagline = Self.resolvedTagline(
            primary: detail?.tagline,
            translations: detail?.translations,
            language: language
        )
        return EpisodeStillResolution(
            images: result,
            episodeOverviews: episodeOverviews,
            episodeTitles: episodeTitles,
            mapRef: movie.mapRef,
            language: language,
            newestCoveredAirDate: newest,
            showOverview: overview,
            subjectOverview: overview,
            subjectTitle: subjectTitle,
            tagline: tagline,
            airing: nil
        )
    }

    /// Read-only metadata & episode fallback when Bangumi detail/episodes are unreachable
    /// and no local SQLite chapter cache exists. Uses the confirmed `PublicArtworkMap`
    /// season/episode mapping so split cours or separate seasons are never conflated.
    public func fallbackDetail(
        subjectID: Int,
        knownTotalEpisodes: Int = 0,
        language: String = TMDBLanguage.default
    ) async throws -> TMDBFallbackDetail? {
        guard isConfigured else { return nil }
        let lang = TMDBLanguage.normalized(language)
        guard let mapping = await artworkMap(subjectID) else { return nil }

        if let movie = Self.parseMovieReference(from: mapping) {
            return await fallbackMovieDetail(movie: movie, language: lang)
        }
        if let ref = Self.parseStillReference(from: mapping) {
            return try await fallbackTVDetail(
                ref: ref,
                mapping: mapping,
                knownTotalEpisodes: knownTotalEpisodes,
                language: lang
            )
        }
        if let seasonRef = Self.parseSeasonOnlyReference(from: mapping) {
            let syntheticRef = StillReference(
                tvID: seasonRef.tvID,
                restrictedSeason: seasonRef.season,
                mapRef: mapping.stillsBuildKey,
                encodedMapping: "S\(seasonRef.season)E1"
            )
            return try await fallbackTVDetail(
                ref: syntheticRef,
                mapping: mapping,
                knownTotalEpisodes: knownTotalEpisodes,
                language: lang
            )
        }
        if mapping.mediaType == "tv", mapping.mediaID > 0 {
            return await fallbackTVOverviewOnly(mapping: mapping, language: lang)
        }
        return nil
    }

    /// Lightweight single-request TMDB card metadata (`posterURL`, `backdropURL`,
    /// localized overview, rating) used to hydrate missing posters on Bangumi-outage
    /// fallback items (e.g., `bgmlist` calendar rows) without pulling season episode trees.
    public func cardMetadata(
        mediaType: String,
        mediaID: Int,
        language: String = TMDBLanguage.default
    ) async -> TMDBAnimeSearchHit? {
        guard isConfigured, mediaID > 0 else { return nil }
        let lang = TMDBLanguage.normalized(language)
        let kind = mediaType.lowercased()
        if kind == "movie" {
            guard let detail = try? await get(
                TMDBMovie.self,
                path: "/movie/\(mediaID)",
                query: Self.detailAppendQuery,
                language: lang
            ) else { return nil }
            let overview = Self.resolvedOverview(
                primary: detail.overview,
                translations: detail.translations,
                language: lang
            ) ?? ""
            let posterURL = detail.poster_path.flatMap(ArtworkMapParser.imagePath)
                .flatMap { URL(string: "https://image.tmdb.org/t/p/w780" + $0) }
            let backdropURL = detail.backdrop_path.flatMap(ArtworkMapParser.imagePath)
                .flatMap { URL(string: "https://image.tmdb.org/t/p/w1280" + $0) }
            let year = detail.release_date.flatMap { Int($0.prefix(4)) } ?? 0
            let score = detail.vote_average.flatMap { $0 > 0 ? ($0 * 10).rounded() / 10 : nil }
            return TMDBAnimeSearchHit(
                mediaType: "movie",
                mediaID: mediaID,
                title: detail.title ?? "",
                originalTitle: detail.original_title ?? detail.title ?? "",
                overview: overview,
                year: year,
                airDate: detail.release_date,
                posterURL: posterURL,
                backdropURL: backdropURL,
                rating: score,
                popularity: detail.popularity ?? 0
            )
        }
        guard kind == "tv" else { return nil }
        guard let detail = try? await get(
            TMDBTV.self,
            path: "/tv/\(mediaID)",
            query: Self.detailAppendQuery,
            language: lang
        ) else { return nil }
        let overview = Self.resolvedOverview(
            primary: detail.overview,
            translations: detail.translations,
            language: lang
        ) ?? ""
        let posterURL = detail.poster_path.flatMap(ArtworkMapParser.imagePath)
            .flatMap { URL(string: "https://image.tmdb.org/t/p/w780" + $0) }
        let backdropURL = detail.backdrop_path.flatMap(ArtworkMapParser.imagePath)
            .flatMap { URL(string: "https://image.tmdb.org/t/p/w1280" + $0) }
        let year = detail.first_air_date.flatMap { Int($0.prefix(4)) } ?? 0
        let score = detail.vote_average.flatMap { $0 > 0 ? ($0 * 10).rounded() / 10 : nil }
        return TMDBAnimeSearchHit(
            mediaType: "tv",
            mediaID: mediaID,
            title: detail.name ?? "",
            originalTitle: detail.original_name ?? detail.name ?? "",
            overview: overview,
            year: year,
            airDate: detail.first_air_date,
            posterURL: posterURL,
            backdropURL: backdropURL,
            rating: score,
            popularity: detail.popularity ?? 0
        )
    }

    /// Direct TMDB metadata & episode detail for unmapped `tmdb-tv-*` / `tmdb-movie-*`
    /// subjects (no `PublicArtworkMap` lookup required).
    public func fallbackDetail(
        mediaType: String,
        mediaID: Int,
        season: Int? = nil,
        knownTotalEpisodes: Int = 0,
        language: String = TMDBLanguage.default
    ) async throws -> TMDBFallbackDetail? {
        guard isConfigured, mediaID > 0 else { return nil }
        let lang = TMDBLanguage.normalized(language)
        let kind = mediaType.lowercased()
        if kind == "movie" {
            let ref = MovieStillReference(
                movieID: mediaID,
                backdropPath: nil,
                mapRef: "tmdb:movie:\(mediaID)"
            )
            return await fallbackMovieDetail(movie: ref, language: lang)
        }
        guard kind == "tv" else { return nil }
        let detail = try await get(
            TMDBTV.self,
            path: "/tv/\(mediaID)",
            query: Self.detailAppendQuery,
            language: lang
        )
        let regularSeasons = (detail.seasons ?? [])
            .compactMap(\.season_number)
            .filter { $0 > 0 }
            .sorted()
        let targetSeasons: [Int]
        if let season, season > 0 {
            targetSeasons = [season]
        } else if !regularSeasons.isEmpty {
            targetSeasons = Array(regularSeasons.prefix(4))
        } else {
            targetSeasons = [1]
        }

        let seasonPages: [Int: TMDBSeason] = await withTaskGroup(of: (Int, TMDBSeason)?.self) { group in
            for number in targetSeasons {
                group.addTask {
                    guard let page = try? await self.get(
                        TMDBSeason.self,
                        path: "/tv/\(mediaID)/season/\(number)",
                        query: Self.detailAppendQuery,
                        language: lang
                    ) else { return nil }
                    return (number, page)
                }
            }
            var collected: [Int: TMDBSeason] = [:]
            for await item in group {
                if let (number, page) = item {
                    collected[number] = page
                }
            }
            return collected
        }

        let defaultRuntimeSeconds = detail.episode_run_time?.first(where: { $0 > 0 }).map { Double($0 * 60) } ?? 1440
        var episodes: [TMDBFallbackEpisode] = []
        var ordinal = 1
        for number in targetSeasons {
            guard let page = seasonPages[number] else { continue }
            for entry in page.episodes.sorted(by: { $0.episode_number < $1.episode_number }) {
                guard episodes.count < 160 else { break }
                let duration = entry.runtime.flatMap { $0 > 0 ? Double($0 * 60) : nil } ?? defaultRuntimeSeconds
                let still = entry.still_path.flatMap(ArtworkMapParser.imagePath).flatMap(Self.stillURL)
                let epTitle = entry.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let displayTitle = (targetSeasons.count > 1 && number > 1 && !epTitle.isEmpty)
                    ? "S\(number)E\(entry.episode_number) · \(epTitle)"
                    : epTitle
                episodes.append(TMDBFallbackEpisode(
                    number: ordinal,
                    sort: Double(ordinal),
                    title: displayTitle,
                    synopsis: entry.overview?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "",
                    durationSeconds: duration,
                    airDate: entry.air_date,
                    stillURL: still
                ))
                ordinal += 1
            }
        }
        let overview = Self.resolvedOverview(
            primary: detail.overview,
            translations: detail.translations,
            language: lang
        )
        let tagline = Self.resolvedTagline(
            primary: detail.tagline,
            translations: detail.translations,
            language: lang
        )
        let backdropURL = detail.backdrop_path
            .flatMap(ArtworkMapParser.imagePath)
            .flatMap { URL(string: "https://image.tmdb.org/t/p/w1280" + $0) }
        return TMDBFallbackDetail(
            subjectTitle: detail.name?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty,
            subjectOverview: overview,
            showOverview: overview,
            tagline: tagline,
            backdropURL: backdropURL,
            airDate: detail.first_air_date,
            airing: nil,
            episodes: episodes,
            mapRef: "tmdb:tv:\(mediaID)",
            language: lang
        )
    }

    /// Secondary detail fallback (studios, cast/staff credits, and anime recommendations)
    /// via TMDB when Bangumi credits/recommendations are unavailable.
    public func detailSecondaryFallback(
        mediaType: String,
        mediaID: Int,
        language: String = TMDBLanguage.default
    ) async throws -> TMDBSecondaryDetail {
        guard isConfigured, mediaID > 0 else {
            return TMDBSecondaryDetail(studios: [], characters: [], staff: [], recommendations: [])
        }
        let lang = TMDBLanguage.normalized(language)
        let isMovie = mediaType.lowercased() == "movie"

        async let companiesTask: [TMDBCompany] = {
            if isMovie {
                let movie = try? await self.get(TMDBMovie.self, path: "/movie/\(mediaID)", language: lang)
                return movie?.production_companies ?? []
            } else {
                let tv = try? await self.get(TMDBTV.self, path: "/tv/\(mediaID)", language: lang)
                return (tv?.production_companies ?? []) + (tv?.networks ?? [])
            }
        }()
        async let creditsTask: TMDBCreditsResponse? = {
            let path = isMovie ? "/movie/\(mediaID)/credits" : "/tv/\(mediaID)/aggregate_credits"
            return try? await self.get(TMDBCreditsResponse.self, path: path, language: lang)
        }()
        async let recsTask: TMDBSearchPage? = {
            let path = isMovie ? "/movie/\(mediaID)/recommendations" : "/tv/\(mediaID)/recommendations"
            return try? await self.get(TMDBSearchPage.self, path: path, language: lang)
        }()

        let (companies, credits, recsPage) = await (companiesTask, creditsTask, recsTask)

        var seenStudio = Set<Int>()
        let studios: [CatalogCredit] = companies.compactMap { company in
            guard company.id > 0, seenStudio.insert(company.id).inserted else { return nil }
            let logo = company.logoURL(width: 500)?.absoluteString
            return CatalogCredit(
                id: -company.id,
                name: company.name,
                type: 2,
                relation: "动画制作",
                images: logo.map { .init(large: $0, medium: $0, small: $0) }
            )
        }

        var seenCast = Set<Int>()
        let characters: [CatalogCredit] = (credits?.cast ?? []).prefix(24).compactMap { member in
            guard member.id > 0, seenCast.insert(member.id).inserted else { return nil }
            let roleName = member.roles?.first?.character?.trimmingCharacters(in: .whitespacesAndNewlines)
                ?? member.character?.trimmingCharacters(in: .whitespacesAndNewlines)
                ?? ""
            let displayName = roleName.isEmpty ? member.name : roleName
            let profile = member.profile_path
                .flatMap(ArtworkMapParser.imagePath)
                .map { "https://image.tmdb.org/t/p/w500" + $0 }
            return CatalogCredit(
                id: -member.id,
                name: displayName,
                type: 1,
                relation: "配音",
                images: profile.map { .init(large: $0, medium: $0, small: $0) },
                actors: roleName.isEmpty ? nil : [CatalogCredit.Actor(id: -member.id, name: member.name)]
            )
        }

        var seenCrew = Set<Int>()
        let staff: [CatalogCredit] = (credits?.crew ?? []).prefix(20).compactMap { member in
            guard member.id > 0, seenCrew.insert(member.id).inserted else { return nil }
            let job = member.jobs?.first?.job?.trimmingCharacters(in: .whitespacesAndNewlines)
                ?? member.job?.trimmingCharacters(in: .whitespacesAndNewlines)
                ?? member.department
                ?? "制作"
            let profile = member.profile_path
                .flatMap(ArtworkMapParser.imagePath)
                .map { "https://image.tmdb.org/t/p/w500" + $0 }
            return CatalogCredit(
                id: -member.id,
                name: member.name,
                type: 1,
                relation: job,
                images: profile.map { .init(large: $0, medium: $0, small: $0) }
            )
        }

        var seenRec = Set<String>()
        let recKind = isMovie ? "movie" : "tv"
        let recommendations: [TMDBAnimeSearchHit] = (recsPage?.results ?? []).compactMap { entry in
            guard entry.genre_ids?.contains(16) == true else { return nil }
            let hit = Self.animeHit(from: entry, mediaType: recKind)
            guard seenRec.insert("\(recKind):\(hit.mediaID)").inserted else { return nil }
            return hit
        }

        return TMDBSecondaryDetail(
            studios: studios,
            characters: characters,
            staff: staff,
            recommendations: recommendations
        )
    }

    private static func parseSeasonOnlyReference(from mapping: MappedArtwork) -> (tvID: Int, season: Int)? {
        guard mapping.stillReferences.count == 1 else { return nil }
        let parts = mapping.stillReferences[0].split(separator: "/")
        guard parts.count == 4, parts[0] == "tv", parts[2] == "season",
              let tvID = Int(parts[1]), tvID > 0,
              let season = Int(parts[3]), season >= 0 else { return nil }
        return (tvID, season)
    }

    private func fallbackMovieDetail(
        movie: MovieStillReference,
        language: String
    ) async -> TMDBFallbackDetail? {
        async let detailTask: TMDBMovie? = {
            try? await self.get(TMDBMovie.self, path: "/movie/\(movie.movieID)", query: Self.detailAppendQuery, language: language)
        }()
        async let imagesTask: TMDBMovieImages? = {
            try? await self.get(
                TMDBMovieImages.self,
                path: "/movie/\(movie.movieID)/images",
                query: [.init(name: "include_image_language", value: "null,ja,en,zh")],
                language: language
            )
        }()
        let (detail, images) = await (detailTask, imagesTask)
        let backdropPath = movie.backdropPath ?? detail?.backdrop_path.flatMap(ArtworkMapParser.imagePath)
        guard detail != nil || backdropPath != nil else { return nil }

        let backdropURL = backdropPath.flatMap { URL(string: "https://image.tmdb.org/t/p/w1280" + $0) }
        let stillURL = images?.preferredBackdropURLs.first
            ?? backdropPath.flatMap(Self.episodeStillURL(path:))
        let overview = Self.resolvedOverview(
            primary: detail?.overview,
            translations: detail?.translations,
            language: language
        )
        let title = detail?.title?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? ""
        let keepLocalized = TMDBLanguage.prefersLocalizedText(language)
        let subjectTitle = keepLocalized ? Self.localizedLatinName(detail?.title) : nil
        let durationSeconds = detail?.runtime.flatMap { $0 > 0 ? Double($0 * 60) : nil } ?? 5400
        let episode = TMDBFallbackEpisode(
            number: 1,
            sort: 1,
            title: title,
            synopsis: overview ?? "",
            durationSeconds: durationSeconds,
            airDate: detail?.release_date,
            stillURL: stillURL
        )
        let tagline = Self.resolvedTagline(
            primary: detail?.tagline,
            translations: detail?.translations,
            language: language
        )
        return TMDBFallbackDetail(
            subjectTitle: subjectTitle,
            subjectOverview: overview,
            showOverview: overview,
            tagline: tagline,
            backdropURL: backdropURL,
            airDate: detail?.release_date,
            airing: nil,
            episodes: [episode],
            mapRef: movie.mapRef,
            language: language
        )
    }

    private func fallbackTVDetail(
        ref: StillReference,
        mapping: MappedArtwork,
        knownTotalEpisodes: Int,
        language: String
    ) async throws -> TMDBFallbackDetail? {
        guard let parsed = Self.parsedEpisodeMapping(ref.encodedMapping) else {
            return await fallbackTVOverviewOnly(mapping: mapping, language: language)
        }
        let seasons = Self.mappedSeasons(in: ref.encodedMapping, restrictedSeason: ref.restrictedSeason)
        guard !seasons.isEmpty else {
            return await fallbackTVOverviewOnly(mapping: mapping, language: language)
        }
        let ownSeason = seasons.filter { $0 > 0 }.min()

        async let detailTask: TMDBTV? = {
            try? await self.get(TMDBTV.self, path: "/tv/\(ref.tvID)", query: Self.detailAppendQuery, language: language)
        }()
        let seasonPages: [Int: TMDBSeason] = try await withThrowingTaskGroup(of: (Int, TMDBSeason)?.self) { group in
            for season in seasons.prefix(6) {
                group.addTask {
                    try Task.checkCancellation()
                    let page = try await self.get(
                        TMDBSeason.self,
                        path: "/tv/\(ref.tvID)/season/\(season)",
                        query: Self.detailAppendQuery,
                        language: language
                    )
                    guard page.season_number == nil || page.season_number == season else { return nil }
                    return (season, page)
                }
            }
            var collected: [Int: TMDBSeason] = [:]
            for try await item in group {
                if let (season, page) = item {
                    collected[season] = page
                }
            }
            return collected
        }
        let detail = await detailTask
        let defaultRuntimeSeconds = detail?.episode_run_time?.first(where: { $0 > 0 }).map { Double($0 * 60) } ?? 1440

        func makeEpisode(number: Int, sort: Double, entry: TMDBSeason.Entry) -> TMDBFallbackEpisode {
            let duration = entry.runtime.flatMap { $0 > 0 ? Double($0 * 60) : nil } ?? defaultRuntimeSeconds
            let still = entry.still_path.flatMap(ArtworkMapParser.imagePath).flatMap(Self.stillURL)
            return TMDBFallbackEpisode(
                number: max(1, number),
                sort: sort,
                title: entry.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "",
                synopsis: entry.overview?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "",
                durationSeconds: duration,
                airDate: entry.air_date,
                stillURL: still
            )
        }

        var bySort: [Double: TMDBFallbackEpisode] = [:]
        if let start = parsed.continuation,
           ref.restrictedSeason == nil || start.season == ref.restrictedSeason,
           let page = seasonPages[start.season] {
            let candidates = page.episodes
                .filter { $0.episode_number >= start.episode }
                .sorted { $0.episode_number < $1.episode_number }
            let cap = knownTotalEpisodes > 0 ? min(knownTotalEpisodes, 200) : 200
            for (index, entry) in candidates.prefix(cap).enumerated() {
                let sort = Double(index + 1)
                bySort[sort] = makeEpisode(number: index + 1, sort: sort, entry: entry)
            }
        }
        if !parsed.explicit.isEmpty {
            let explicitEntries: [(Double, (season: Int, episode: Int))] = parsed.explicit.compactMap { key, target in
                guard let sortValue = Double(key), sortValue.isFinite, sortValue > 0 else { return nil }
                guard ref.restrictedSeason == nil || target.season == ref.restrictedSeason else { return nil }
                return (sortValue, target)
            }.sorted { $0.0 < $1.0 }
            for (sortValue, target) in explicitEntries {
                guard let page = seasonPages[target.season],
                      let entry = page.episodes.first(where: { $0.episode_number == target.episode }) else {
                    continue
                }
                let number = max(1, Int(sortValue.rounded(.down)))
                bySort[sortValue] = makeEpisode(number: number, sort: sortValue, entry: entry)
            }
        }

        let episodes = bySort.values.sorted { $0.sort < $1.sort }
        let showOverview = Self.resolvedOverview(
            primary: detail?.overview,
            translations: detail?.translations,
            language: language
        )
        let ownSeasonPage = ownSeason.flatMap { seasonPages[$0] }
        let ownSeasonOverview = ownSeasonPage.flatMap {
            Self.resolvedOverview(
                primary: $0.overview,
                translations: $0.translations,
                language: language
            )
        }
        let subjectOverview = ownSeasonOverview ?? showOverview.flatMap { ownSeason == 1 ? $0 : nil }
        let keepLocalized = TMDBLanguage.prefersLocalizedText(language)
        let subjectTitle: String? = {
            guard keepLocalized else { return nil }
            return Self.subjectTitle(
                showName: detail?.name,
                ownSeason: ownSeason,
                seasonName: ownSeasonPage?.name?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
            )
        }()
        let backdropPath = mapping.backdropPath ?? detail?.backdrop_path.flatMap(ArtworkMapParser.imagePath)
        let backdropURL = backdropPath.flatMap { URL(string: "https://image.tmdb.org/t/p/w1280" + $0) }
        let airDate = ownSeasonPage?.air_date ?? episodes.first?.airDate ?? detail?.first_air_date
        let seasonAirDates: [Int: [(number: Int, airDate: String?)]] = Dictionary(
            uniqueKeysWithValues: seasonPages.filter { $0.key > 0 }.map { season, page in
                (season, page.episodes.map { ($0.episode_number, $0.air_date) })
            }
        )
        let mappedStart: (season: Int, episode: Int)? = parsed.continuation
            ?? parsed.explicit.values.min(by: { ($0.season, $0.episode) < ($1.season, $1.episode) })
        let airing = Self.buildAiring(
            status: detail?.status,
            seasons: detail?.seasons ?? [],
            seasonAirDates: seasonAirDates,
            start: mappedStart
        )

        let tagline = Self.resolvedTagline(
            primary: detail?.tagline,
            translations: detail?.translations,
            language: language
        )
        guard !episodes.isEmpty || subjectOverview != nil || showOverview != nil || tagline != nil else { return nil }
        return TMDBFallbackDetail(
            subjectTitle: subjectTitle,
            subjectOverview: subjectOverview,
            showOverview: showOverview,
            tagline: tagline,
            backdropURL: backdropURL,
            airDate: airDate,
            airing: airing,
            episodes: episodes,
            mapRef: ref.mapRef,
            language: language
        )
    }

    private func fallbackTVOverviewOnly(
        mapping: MappedArtwork,
        language: String
    ) async -> TMDBFallbackDetail? {
        guard let detail = try? await self.get(TMDBTV.self, path: "/tv/\(mapping.mediaID)", query: Self.detailAppendQuery, language: language) else {
            return nil
        }
        let showOverview = Self.resolvedOverview(
            primary: detail.overview,
            translations: detail.translations,
            language: language
        )
        let tagline = Self.resolvedTagline(
            primary: detail.tagline,
            translations: detail.translations,
            language: language
        )
        let backdropPath = mapping.backdropPath ?? detail.backdrop_path.flatMap(ArtworkMapParser.imagePath)
        let backdropURL = backdropPath.flatMap { URL(string: "https://image.tmdb.org/t/p/w1280" + $0) }
        guard showOverview != nil || backdropURL != nil || tagline != nil else { return nil }
        return TMDBFallbackDetail(
            subjectTitle: nil,
            subjectOverview: nil,
            showOverview: showOverview,
            tagline: tagline,
            backdropURL: backdropURL,
            airDate: detail.first_air_date,
            airing: nil,
            episodes: [],
            mapRef: mapping.stillsBuildKey,
            language: language
        )
    }

    /// Resolves a promotional tagline for the current TMDB language.
    /// When `zh-CN` has no tagline, falls back to `zh-TW`/`zh-HK`/`zh-MO` (converted
    /// to Simplified Chinese); when `zh-TW` is selected, falls back to `zh-CN`
    /// (converted to Traditional Chinese). Non-Chinese languages stay strict.
    static func resolvedTagline(
        primary: String?,
        translations: TMDBTranslations?,
        language: String
    ) -> String? {
        resolvedLocalizedText(
            primary: primary,
            translations: translations,
            language: language,
            requireChineseWhenZh: false,
            extract: \.tagline
        )
    }

    /// Resolves a TMDB overview for the current TMDB language, with Traditional↔Simplified
    /// Chinese fallback via `translations` when the primary Chinese field is missing or non-Chinese.
    static func resolvedOverview(
        primary: String?,
        translations: TMDBTranslations?,
        language: String
    ) -> String? {
        resolvedLocalizedText(
            primary: primary,
            translations: translations,
            language: language,
            requireChineseWhenZh: true,
            extract: \.overview
        )
    }

    private static func resolvedLocalizedText(
        primary: String?,
        translations: TMDBTranslations?,
        language: String,
        requireChineseWhenZh: Bool,
        extract: (TMDBTranslations.Entry.Payload) -> String?
    ) -> String? {
        let direct = primary?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        let lower = TMDBLanguage.normalized(language).lowercased()
        let isChineseLanguage = lower.hasPrefix("zh")
        if let direct {
            if !isChineseLanguage || !requireChineseWhenZh || SynopsisText.isPredominantlyChinese(direct) {
                return direct
            }
        }
        guard isChineseLanguage,
              let entries = translations?.translations,
              !entries.isEmpty else {
            return direct
        }
        let wantTraditional = lower.contains("tw")
            || lower.contains("hk")
            || lower.contains("mo")
            || lower.contains("hant")
        let zhEntries = entries.compactMap { entry -> (region: String, text: String)? in
            guard entry.iso_639_1?.lowercased() == "zh",
                  let payload = entry.data,
                  let text = extract(payload)?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty else {
                return nil
            }
            if requireChineseWhenZh, !SynopsisText.isPredominantlyChinese(text) {
                return nil
            }
            return ((entry.iso_3166_1 ?? "").uppercased(), text)
        }
        guard !zhEntries.isEmpty else { return direct }
        let regionPriority: [String] = wantTraditional
            ? ["TW", "HK", "MO", "CN"]
            : ["CN", "TW", "HK", "MO"]
        let picked = zhEntries.min { lhs, rhs in
            let leftRank = regionPriority.firstIndex(of: lhs.region) ?? regionPriority.count
            let rightRank = regionPriority.firstIndex(of: rhs.region) ?? regionPriority.count
            return leftRank < rightRank
        }
        guard let picked else { return direct }
        if !wantTraditional {
            if picked.region == "CN" { return picked.text }
            return (picked.text.applyingTransform(.init("Traditional-Simplified"), reverse: false) ?? picked.text)
                .trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        } else {
            if ["TW", "HK", "MO"].contains(picked.region) { return picked.text }
            return (picked.text.applyingTransform(.init("Simplified-Traditional"), reverse: false) ?? picked.text)
                .trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        }
    }

    private static func subjectTitle(showName: String?, ownSeason: Int?, seasonName: String?) -> String? {
        guard let show = localizedLatinName(showName), let season = ownSeason, season > 0 else { return nil }
        if season == 1 { return show }
        guard let name = localizedLatinName(seasonName) else { return nil }
        if name.range(of: show, options: .caseInsensitive) != nil { return name }
        if name.range(of: #"^(season|series|part|cour)\s*\d+$"#, options: [.regularExpression, .caseInsensitive]) != nil {
            return "\(show) \(name)"
        }
        return "\(show): \(name)"
    }

    /// Non-CJK display names only (izuko `tmdbLocalizedName`).
    private static func localizedLatinName(_ name: String?) -> String? {
        guard let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        let cjk = #"[\u3400-\u4DBF\u4E00-\u9FFF\uF900-\uFAFF\u3005\u3007\u3040-\u30FF\u31F0-\u31FF\uAC00-\uD7AF\uFF66-\uFF9F]"#
        if trimmed.range(of: cjk, options: .regularExpression) != nil { return nil }
        return trimmed
    }

    private static func buildAiring(
        status: String?,
        seasons: [TMDBTV.Season],
        seasonAirDates: [Int: [(number: Int, airDate: String?)]],
        start: (season: Int, episode: Int)?
    ) -> TMDBAiring {
        let today = TMDBAiring.todayString()
        let showEnded = status == "Ended" || status == "Canceled"
        guard let start else {
            return TMDBAiring(fetchedOn: today, showEnded: showEnded)
        }
        let dates = seasonAirDates[start.season]?
            .filter { $0.number >= start.episode }
            .sorted { $0.number < $1.number }
            .map(\.airDate)
        let next = seasons
            .compactMap { meta -> (Int, String)? in
                guard let number = meta.season_number, number > start.season,
                      let air = meta.air_date?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !air.isEmpty else { return nil }
                return (number, air)
            }
            .min(by: { $0.0 < $1.0 })?
            .1
        return TMDBAiring(
            fetchedOn: today,
            showEnded: showEnded,
            seasonAirDates: dates?.isEmpty == false ? dates : nil,
            nextSeasonAirDate: next
        )
    }
    private struct MatchedEpisodePayload: Sendable {
        let stillURL: URL?
        let overview: String?
        let title: String?
    }
    private struct EpisodeDateAnchor: Hashable { let numberOffset: Int; let dayOffset: Int }
    private static func dateDelta(_ bangumi: String?, _ tmdb: String?) -> Int? {
        guard let bangumi, let tmdb,
              let left = civilDays(from: bangumi), let right = civilDays(from: tmdb) else { return nil }
        return right - left
    }
    /// Air-date preference with ±1 day tolerance and same-day ordinal pairing.
    /// Only episodes without an explicit or continuation assignment participate.
    private static func matchByAirDate(
        episodes: [CatalogEpisode],
        mappedIDs: Set<Int>,
        result: [Int: URL],
        byAirDate: [String: [MatchedEpisodePayload]],
        subjectAirDate: String?
    ) -> [Int: MatchedEpisodePayload] {
        var out: [Int: MatchedEpisodePayload] = [:]
        // Single undated episode may inherit the subject premiere day exactly.
        if episodes.count == 1, let only = episodes.first, result[only.id] == nil,
           (only.airdate == nil || only.airdate?.isEmpty == true),
           let subjectAirDate, subjectAirDate.count == 10,
           let payloads = byAirDate[subjectAirDate], payloads.count == 1 {
            out[only.id] = payloads[0]
            return out
        }
        var ordinals: [Int: Int] = [:]
        var counts: [String: Int] = [:]
        for ep in episodes {
            guard let day = ep.airdate, day.count == 10 else { continue }
            ordinals[ep.id] = counts[day, default: 0]
            counts[day, default: 0] += 1
        }
        for ep in episodes where result[ep.id] == nil && !mappedIDs.contains(ep.id) {
            guard let day = ep.airdate, day.count == 10,
                  let key = nearestAirDateKey(day, in: byAirDate.keys),
                  let list = byAirDate[key], !list.isEmpty else { continue }
            let ordinal = ordinals[ep.id] ?? 0
            out[ep.id] = list[min(ordinal, list.count - 1)]
        }
        return out
    }
    private static func nearestAirDateKey(_ day: String, in keys: Dictionary<String, [MatchedEpisodePayload]>.Keys) -> String? {
        if keys.contains(day) { return day }
        guard let serial = civilDays(from: day) else { return nil }
        for offset in [1, -1] {
            let key = formatCivilDays(serial + offset)
            if keys.contains(key) { return key }
        }
        return nil
    }
    /// Exact Gregorian `YYYY-MM-DD` -> days since 1970-01-01 (Howard Hinnant algorithm).
    private static func civilDays(from value: String) -> Int? {
        let bytes = Array(value.utf8)
        guard bytes.count == 10, bytes[4] == 45, bytes[7] == 45 else { return nil }
        func digit(_ b: UInt8) -> Int? { (b >= 48 && b <= 57) ? Int(b - 48) : nil }
        guard let y0 = digit(bytes[0]), let y1 = digit(bytes[1]), let y2 = digit(bytes[2]), let y3 = digit(bytes[3]),
              let m0 = digit(bytes[5]), let m1 = digit(bytes[6]),
              let d0 = digit(bytes[8]), let d1 = digit(bytes[9]) else { return nil }
        let year = y0 * 1000 + y1 * 100 + y2 * 10 + y3
        let month = m0 * 10 + m1
        let day = d0 * 10 + d1
        guard year >= 1, (1...12).contains(month), day >= 1 else { return nil }
        let isLeap = (year % 4 == 0 && year % 100 != 0) || (year % 400 == 0)
        let maxDay: Int
        switch month {
        case 2: maxDay = isLeap ? 29 : 28
        case 4, 6, 9, 11: maxDay = 30
        default: maxDay = 31
        }
        guard day <= maxDay else { return nil }
        let y = year - (month <= 2 ? 1 : 0)
        let era = (y >= 0 ? y : y - 399) / 400
        let yoe = y - era * 400
        let doy = (153 * (month + (month > 2 ? -3 : 9)) + 2) / 5 + day - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        return era * 146097 + doe - 719468
    }
    private static func formatCivilDays(_ z: Int) -> String {
        let shifted = z + 719468
        let era = (shifted >= 0 ? shifted : shifted - 146096) / 146097
        let doe = shifted - era * 146097
        let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365
        let y = yoe + era * 400
        let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
        let mp = (5 * doy + 2) / 153
        let day = doy - (153 * mp + 2) / 5 + 1
        let month = mp + (mp < 10 ? 3 : -9)
        let year = y + (month <= 2 ? 1 : 0)
        return String(format: "%04d-%02d-%02d", year, month, day)
    }
    private static func regexGroups(_ regex: NSRegularExpression?, _ text: String) -> [String]? {
        guard let regex,
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        return (0..<match.numberOfRanges).map { index in
            guard let range = Range(match.range(at: index), in: text) else { return "" }
            return String(text[range])
        }
    }

    private static func numberText(_ value: Double) -> String? {
        guard value.isFinite, value >= 0, value < 1_000_000 else { return nil }
        if value == value.rounded() { return String(Int(value)) }
        return String(value)
    }

    private struct ParsedEpisodeMapping {
        var continuation: (season: Int, episode: Int)?
        var explicit: [String: (season: Int, episode: Int)] = [:]
    }

    private static func parsedEpisodeMapping(_ mapping: String) -> ParsedEpisodeMapping? {
        let continuationPattern = try? NSRegularExpression(pattern: #"^S(\d+)E(\d+)$"#)
        let segmentPattern = try? NSRegularExpression(pattern: #"^([A-Z]*)(\d+(?:\.\d+)?)(?:-(\d+))?:S(\d+)E(\d+)$"#)
        var result = ParsedEpisodeMapping()
        var recognized = false
        for token in mapping.split(whereSeparator: { $0 == " " || $0 == "\t" }) {
            let text = String(token)
            if let groups = regexGroups(continuationPattern, text), groups.count == 3,
               let season = Int(groups[1]), let episode = Int(groups[2]), season > 0, episode > 0 {
                // One continuation is the official encoding; duplicates are ambiguous.
                guard result.continuation == nil else { return nil }
                result.continuation = (season, episode)
                recognized = true
                continue
            }
            guard let groups = regexGroups(segmentPattern, text), groups.count == 6,
                  ["", "SP", "OP", "ED", "PV", "MAD", "O"].contains(groups[1]),
                  let from = Double(groups[2]), let season = Int(groups[4]),
                  let episode = Int(groups[5]), season >= 0, episode > 0 else { return nil }
            recognized = true
            guard groups[1].isEmpty else { continue }
            if groups[3].isEmpty {
                guard let key = numberText(from) else { return nil }
                result.explicit[key] = (season, episode)
            } else {
                guard from.rounded() == from, let to = Int(groups[3]), to >= Int(from) else { return nil }
                for offset in 0...(to - Int(from)) {
                    guard let key = numberText(from + Double(offset)) else { return nil }
                    result.explicit[key] = (season, episode + offset)
                }
            }
        }
        return recognized ? result : nil
    }

    /// Resolve every chapter to a TMDB (season, episode).
    ///
    /// The public map's bare `S2E1` token counts this subject's main episodes in
    /// order: the first one maps to S2E1, the next to S2E2, and so on. Bangumi's
    /// `sort` can continue across seasons (a split second season may start at
    /// 13), so the raw sort value must not be used as the offset. Explicit
    /// tokens (`1-12:S2E1`, `12.1:S0E7`) keep matching by their written number.
    static func episodeAssignments(
        _ mapping: String,
        episodes: [CatalogEpisode]
    ) -> [Int: (season: Int, episode: Int)] {
        guard let parsed = parsedEpisodeMapping(mapping) else { return [:] }
        var result: [Int: (season: Int, episode: Int)] = [:]
        if let start = parsed.continuation {
            let ordered = episodes
                .filter { $0.sort.isFinite }
                .sorted { ($0.sort, $0.id) < ($1.sort, $1.id) }
            for (offset, episode) in ordered.enumerated() {
                result[episode.id] = (start.season, start.episode + offset)
            }
        }
        if !parsed.explicit.isEmpty {
            for episode in episodes {
                guard let key = numberText(episode.sort), let target = parsed.explicit[key] else { continue }
                result[episode.id] = target
            }
        }
        return result
    }

    static func mappedEpisode(_ mapping: String, sort: Double) -> (season: Int, episode: Int)? {
        guard sort.isFinite, sort.rounded() == sort, (1...10000).contains(sort),
              let parsed = parsedEpisodeMapping(mapping) else { return nil }
        if let key = numberText(sort), let explicit = parsed.explicit[key] { return explicit }
        guard let start = parsed.continuation else { return nil }
        return (start.season, start.episode + Int(sort) - 1)
    }
}
/// Resolved TMDB identity for a single anime episode, reused by artwork and skip-segment lookups.
public struct TMDBEpisodeIdentity: Sendable, Hashable {
    public let tmdbID: Int
    public let season: Int
    public let episode: Int
    public let isMovie: Bool

    public init(tmdbID: Int, season: Int, episode: Int, isMovie: Bool = false) {
        self.tmdbID = tmdbID
        self.season = season
        self.episode = episode
        self.isMovie = isMovie
    }
}

public extension DirectTMDBClient {
    /// Resolves a Bangumi episode to its TMDB `(tvID, season, episode)` identity using the
    /// confirmed `PublicArtworkMap` entry. Never guesses across seasons when mapping is absent.
    static func resolveEpisodeIdentity(
        mapping: MappedArtwork?,
        episodeSort: Double,
        orderedMainIndex: Int? = nil
    ) -> TMDBEpisodeIdentity? {
        guard let mapping else { return nil }
        if mapping.mediaType == "movie", mapping.mediaID > 0 {
            return TMDBEpisodeIdentity(tmdbID: mapping.mediaID, season: 0, episode: 1, isMovie: true)
        }
        guard mapping.mediaType == "tv", mapping.mediaID > 0 else { return nil }

        // Prefer the confirmed stillReference + episodeMapping when available.
        if let encoded = mapping.episodeMapping,
           let parsed = parsedEpisodeMapping(encoded) {
            if let key = numberText(episodeSort), let explicit = parsed.explicit[key] {
                return TMDBEpisodeIdentity(tmdbID: mapping.mediaID, season: explicit.season, episode: explicit.episode)
            }
            if let start = parsed.continuation {
                if let orderedMainIndex, orderedMainIndex >= 0 {
                    return TMDBEpisodeIdentity(
                        tmdbID: mapping.mediaID,
                        season: start.season,
                        episode: start.episode + orderedMainIndex
                    )
                }
                if episodeSort.isFinite, episodeSort >= 1 {
                    return TMDBEpisodeIdentity(
                        tmdbID: mapping.mediaID,
                        season: start.season,
                        episode: start.episode + Int(episodeSort.rounded()) - 1
                    )
                }
            }
        }

        // Fall back to explicit `tv/<id>/season/<n>` restriction if present without episodeMapping.
        if mapping.stillReferences.count == 1 {
            let parts = mapping.stillReferences[0].split(separator: "/")
            if parts.count == 4, parts[0] == "tv", parts[2] == "season",
               let tv = Int(parts[1]), tv > 0, let season = Int(parts[3]), season >= 0,
               episodeSort.isFinite, episodeSort >= 1 {
                let epNum = (orderedMainIndex.map { $0 + 1 }) ?? Int(episodeSort.rounded())
                return TMDBEpisodeIdentity(tmdbID: tv, season: season, episode: max(1, epNum))
            }
        }
        return nil
    }
}

public struct TMDBCompany: Decodable, Sendable, Hashable {
    public let id: Int
    public let name: String
    public let logoPath: String?
    public let originCountry: String?

    public init(id: Int, name: String, logoPath: String? = nil, originCountry: String? = nil) {
        self.id = id
        self.name = name
        self.logoPath = logoPath
        self.originCountry = originCountry
    }

    enum CodingKeys: String, CodingKey {
        case id, name
        case logoPath = "logo_path"
        case originCountry = "origin_country"
    }

    /// TMDB company logos are transparent PNGs. w780 is enough for the
    /// 200pt studio hero on a 3× phone and still downscales for cards.
    public func logoURL(width: Int = 780) -> URL? {
        guard let logoPath, logoPath.hasPrefix("/"), logoPath.count > 1 else { return nil }
        return URL(string: "https://image.tmdb.org/t/p/w\(width)" + logoPath)
    }
}

private struct TMDBCompanySearchPage: Decodable, Sendable {
    let results: [TMDBCompany]
}

private struct TMDBSearchPage: Decodable, Sendable {
    struct Entry: Decodable, Sendable {
        let id: Int
        let name: String?
        let title: String?
        let original_name: String?
        let original_title: String?
        let first_air_date: String?
        let release_date: String?
        let backdrop_path: String?
        let poster_path: String?
        let overview: String?
        let genre_ids: [Int]?
        let vote_average: Double?
        let popularity: Double?
        let adult: Bool?
    }
    let page: Int?
    let total_pages: Int?
    let total_results: Int?
    let results: [Entry]
}

public struct TMDBDiscoverPage: Sendable, Equatable {
    public let page: Int
    public let totalPages: Int
    public let totalResults: Int
    public let hits: [TMDBAnimeSearchHit]

    public var hasMore: Bool { page < totalPages && !hits.isEmpty }

    public init(page: Int, totalPages: Int, totalResults: Int, hits: [TMDBAnimeSearchHit]) {
        self.page = page
        self.totalPages = totalPages
        self.totalResults = totalResults
        self.hits = hits
    }
}

public struct TMDBSecondaryDetail: Sendable {
    public let studios: [CatalogCredit]
    public let characters: [CatalogCredit]
    public let staff: [CatalogCredit]
    public let recommendations: [TMDBAnimeSearchHit]

    public init(
        studios: [CatalogCredit],
        characters: [CatalogCredit],
        staff: [CatalogCredit],
        recommendations: [TMDBAnimeSearchHit]
    ) {
        self.studios = studios
        self.characters = characters
        self.staff = staff
        self.recommendations = recommendations
    }
}

private struct TMDBCreditsResponse: Decodable, Sendable {
    struct Role: Decodable, Sendable {
        let character: String?
    }
    struct Job: Decodable, Sendable {
        let job: String?
    }
    struct CastMember: Decodable, Sendable {
        let id: Int
        let name: String
        let character: String?
        let roles: [Role]?
        let profile_path: String?
    }
    struct CrewMember: Decodable, Sendable {
        let id: Int
        let name: String
        let job: String?
        let jobs: [Job]?
        let department: String?
        let profile_path: String?
    }
    let cast: [CastMember]?
    let crew: [CrewMember]?
}

public struct TMDBAnimeSearchHit: Sendable, Equatable {
    public let mediaType: String
    public let mediaID: Int
    public let title: String
    public let originalTitle: String
    public let overview: String
    public let year: Int
    public let airDate: String?
    public let posterURL: URL?
    public let backdropURL: URL?
    public let rating: Double?
    public let popularity: Double

    public init(
        mediaType: String,
        mediaID: Int,
        title: String,
        originalTitle: String,
        overview: String,
        year: Int,
        airDate: String?,
        posterURL: URL?,
        backdropURL: URL?,
        rating: Double?,
        popularity: Double
    ) {
        self.mediaType = mediaType
        self.mediaID = mediaID
        self.title = title
        self.originalTitle = originalTitle
        self.overview = overview
        self.year = year
        self.airDate = airDate
        self.posterURL = posterURL
        self.backdropURL = backdropURL
        self.rating = rating
        self.popularity = popularity
    }
}
struct TMDBImages: Decodable, Sendable {
    struct Logo: Decodable, Sendable {
        let file_path: String
        let aspect_ratio: Double?
        let iso_639_1: String?
        let vote_average: Double?
    }
    let logos: [Logo]
}
struct TMDBHeroImageResponse: Decodable, Sendable {
    struct Entry: Decodable, Sendable {
        let file_path: String
        let width: Int?
        let height: Int?
        let aspect_ratio: Double?
        let vote_count: Int?
        let vote_average: Double?
        let iso_639_1: String?
    }

    let posters: [Entry]?
    let backdrops: [Entry]?

    static func heroImages(_ entries: [Entry]?, kind: DetailHeroImageKind) -> [DetailHeroImage] {
        entries?.compactMap { entry in
            let width = entry.width ?? 0
            let height = entry.height ?? 0
            let aspect = entry.aspect_ratio ?? (height > 0 ? Double(width) / Double(height) : 0)
            let resolvedHeight = height > 0
                ? height
                : (aspect > 0 && width > 0 ? Int((Double(width) / aspect).rounded()) : 0)
            guard width > 0, resolvedHeight > 0, aspect.isFinite, aspect > 0 else { return nil }
            return DetailHeroImage.tmdb(
                path: entry.file_path,
                kind: kind,
                width: width,
                height: resolvedHeight,
                voteCount: entry.vote_count ?? 0,
                voteAverage: entry.vote_average ?? 0,
                language: entry.iso_639_1
            )
        } ?? []
    }
}
struct DiscoveryPortraitImages: Decodable, Sendable {
    struct Poster: Decodable, Sendable {
        let file_path: String
        let iso_639_1: String?
        let aspect_ratio: Double
        let width: Int
        let vote_count: Int?
    }
    let posters: [Poster]

    var preferredPath: String? {
        posters.filter {
            $0.iso_639_1 == nil && (0.5...0.85).contains($0.aspect_ratio) && $0.width >= 500
                && ArtworkMapParser.imagePath($0.file_path) != nil
        }.max { ($0.vote_count ?? 0, $0.width) < ($1.vote_count ?? 0, $1.width) }?.file_path
    }
}
struct TMDBTranslations: Decodable, Sendable {
    struct Entry: Decodable, Sendable {
        struct Payload: Decodable, Sendable {
            let tagline: String?
            let overview: String?
        }
        let iso_3166_1: String?
        let iso_639_1: String?
        let data: Payload?
    }
    let translations: [Entry]?
}
private struct TMDBTV: Decodable, Sendable {
    struct Season: Decodable, Sendable {
        let season_number: Int?
        let name: String?
        let air_date: String?
        let overview: String?
        let episode_count: Int?
    }
    let name: String?
    let original_name: String?
    let overview: String?
    let tagline: String?
    let translations: TMDBTranslations?
    let status: String?
    let first_air_date: String?
    let poster_path: String?
    let backdrop_path: String?
    let vote_average: Double?
    let popularity: Double?
    let episode_run_time: [Int]?
    let seasons: [Season]?
    let production_companies: [TMDBCompany]?
    let networks: [TMDBCompany]?
}
private struct TMDBMovie: Decodable, Sendable {
    let title: String?
    let original_title: String?
    let overview: String?
    let tagline: String?
    let translations: TMDBTranslations?
    let poster_path: String?
    let backdrop_path: String?
    let vote_average: Double?
    let popularity: Double?
    let release_date: String?
    let runtime: Int?
    let production_companies: [TMDBCompany]?
}
private struct TMDBMovieImages: Decodable, Sendable {
    struct Backdrop: Decodable, Sendable {
        let file_path: String
        let aspect_ratio: Double?
        let width: Int?
        let vote_count: Int?
    }
    let backdrops: [Backdrop]

    var preferredBackdropURLs: [URL] {
        var seen = Set<URL>()
        return backdrops
            .filter { ($0.aspect_ratio ?? 1.77) >= 1.2 && ArtworkMapParser.imagePath($0.file_path) != nil }
            .sorted { ($0.vote_count ?? 0, $0.width ?? 0) > ($1.vote_count ?? 0, $1.width ?? 0) }
            .compactMap { DirectTMDBClient.episodeStillURL(path: $0.file_path) }
            .filter { seen.insert($0).inserted }
    }
}
private struct TMDBSeason: Decodable, Sendable {
    struct Entry: Decodable, Sendable {
        let episode_number: Int
        let still_path: String?
        let air_date: String?
        let name: String?
        let overview: String?
        let runtime: Int?
    }
    let season_number: Int?
    let name: String?
    let overview: String?
    let air_date: String?
    let translations: TMDBTranslations?
    let episodes: [Entry]
}

public struct TMDBFallbackEpisode: Hashable, Sendable {
    public let number: Int
    public let sort: Double
    public let title: String
    public let synopsis: String
    public let durationSeconds: Double
    public let airDate: String?
    public let stillURL: URL?

    public init(
        number: Int,
        sort: Double,
        title: String,
        synopsis: String,
        durationSeconds: Double,
        airDate: String?,
        stillURL: URL?
    ) {
        self.number = number
        self.sort = sort
        self.title = title
        self.synopsis = synopsis
        self.durationSeconds = durationSeconds
        self.airDate = airDate
        self.stillURL = stillURL
    }
}

public struct TMDBFallbackDetail: Equatable, Sendable {
    public let subjectTitle: String?
    public let subjectOverview: String?
    public let showOverview: String?
    public let tagline: String?
    public let backdropURL: URL?
    public let airDate: String?
    public let airing: TMDBAiring?
    public let episodes: [TMDBFallbackEpisode]
    public let mapRef: String?
    public let language: String

    public init(
        subjectTitle: String?,
        subjectOverview: String?,
        showOverview: String?,
        tagline: String? = nil,
        backdropURL: URL?,
        airDate: String?,
        airing: TMDBAiring?,
        episodes: [TMDBFallbackEpisode],
        mapRef: String?,
        language: String
    ) {
        self.subjectTitle = subjectTitle
        self.subjectOverview = subjectOverview
        self.showOverview = showOverview
        self.tagline = tagline?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        self.backdropURL = backdropURL
        self.airDate = airDate
        self.airing = airing
        self.episodes = episodes
        self.mapRef = mapRef
        self.language = language
    }
}
private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
