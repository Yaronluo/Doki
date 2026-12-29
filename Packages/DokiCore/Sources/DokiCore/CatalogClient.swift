import Foundation
import OSLog

/// Public Bangumi reads work without credentials. When a Hub is configured it
/// owns metadata egress and optional TMDB; secrets never enter this client.
public actor CatalogClient {
    private static let logger = Logger(subsystem: "com.doki.tv", category: "Catalog")
    var discoveryRelationCache: [Int: (Date, [CatalogRelation])] = [:]
    private let session: URLSession
    private let cacheIdentity: String
    private let hub: URL?
    private let routePolicy: BangumiRoutePolicy?

    public init(hubURL: URL? = nil, routePolicy: BangumiRoutePolicy? = nil, cacheIdentity: String = "official") {
        self.cacheIdentity = cacheIdentity
        hub = hubURL
        // Hub mode owns egress. Direct mode keeps an official-only fallback policy
        // so tests and callers that do not pass one still behave like before.
        self.routePolicy = hubURL == nil
            ? (routePolicy ?? BangumiRoutePolicy(configuration: .init(mode: .official)))
            : nil
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 8
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        session = URLSession(configuration: config, delegate: CatalogRedirectPolicy(), delegateQueue: nil)
    }

    deinit {
        session.invalidateAndCancel()
    }
    public private(set) var usedStaleReads = false
    private var staleReadCounts: [ContentResource: Int] = [:]
    public func staleReadCount(for resource: ContentResource) -> Int { staleReadCounts[resource] ?? 0 }
    private var forcedReadScopes = 0
    var forceReads: Bool { forcedReadScopes > 0 }
    public func setForceReads(_ force: Bool) {
        forcedReadScopes = force ? forcedReadScopes + 1 : max(0, forcedReadScopes - 1)
        if force { usedStaleReads = false }
    }
    public var isBangumiCircuitOpen: Bool {
        routePolicy?.circuitSnapshot.isDegraded == true
    }

    public func resetBangumiCircuit() {
        routePolicy?.resetCircuit()
    }

    /// Search, directory browse, studio/person/character profiles, credits/relations,
    /// calendar, and trending/comments endpoints are safe to paint immediately from
    /// local disk cache while refreshing silently in the background. Single-subject
    /// detail reads stay strict because DokiCatalogDB serves cached subjects/episodes
    /// immediately at the model layer.
    nonisolated private static func allowsStaleWhileRevalidate(path: String) -> Bool {
        path.contains("search")
            || path.contains("catalog/browse")
            || path.hasPrefix("/v0/subjects?")
            || path.hasPrefix("/v0/persons/")
            || path.hasPrefix("/v0/characters/")
            || path.hasPrefix("/calendar")
            || path.hasPrefix("/p1/trending")
            || path.hasPrefix("/p1/subjects/")
            || (path.hasPrefix("/v0/subjects/") && (
                path.hasSuffix("/characters")
                    || path.hasSuffix("/persons")
                    || path.hasSuffix("/relations")
            ))
    }
    func request<T: Decodable & Sendable>(
        _ type: T.Type,
        direct: String,
        proxy: String,
        body: Data? = nil,
        origin: String = "https://api.bgm.tv",
        force: Bool = false,
        maxAge: TimeInterval? = nil,
        backoffOnError: Bool = true,
        shouldCache: (@Sendable (Data) -> Bool)? = nil
    ) async throws -> T {
        let path = hub == nil ? direct : proxy
        let ttl = maxAge ?? ContentResource.responseLifetime(path: path)
        let key = "catalog-v1|\(hub?.absoluteString ?? origin)|\(cacheIdentity)|\(path)|\(body?.base64EncodedString() ?? "")"
        let revalidate = force || forceReads
        // Directory browse/search can paint from the last good JSON while a
        // background refresh runs; forced reads still bypass the soft path.
        let soft = !revalidate && Self.allowsStaleWhileRevalidate(path: path)
        let data = try await ResourceCache.catalog.value(
            key: key,
            maxAge: ttl,
            force: revalidate,
            staleWhileRevalidate: soft,
            backoffOnError: backoffOnError,
            shouldCache: shouldCache
        ) { [self] in
            let data = try await self.fetchData(direct: direct, proxy: proxy, body: body, origin: origin, force: revalidate)
            _ = try JSONDecoder().decode(type, from: data)
            return data
        }
        if await ResourceCache.catalog.wasStale(key) {
            usedStaleReads = true
            if let resource = CatalogReadScope.resource { staleReadCounts[resource, default: 0] += 1 }
        }
        return try JSONDecoder().decode(type, from: data)
    }
    private func fetchData(direct: String, proxy: String, body: Data?, origin: String, force: Bool) async throws -> Data {
        // Query strings must remain queries when constructing a Hub URL.
        let target: URL
        if let hub {
            target = URL(string: hub.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + "/" + proxy)!
        } else {
            target = URL(string: "\(origin)\(direct)")!
        }
        var req = URLRequest(url: target)
        req.setValue(DokiClientIdentity.catalogUserAgent, forHTTPHeaderField: "User-Agent")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body { req.httpMethod = "POST"; req.httpBody = body; req.setValue("application/json", forHTTPHeaderField: "Content-Type") }

        if hub != nil, force { req.setValue("1", forHTTPHeaderField: "X-Doki-Refresh") }
        // These are public reads (including search POST), never account writes.
        // A dropped reused connection or a transient gateway error gets one
        // bounded retry before the cache/page enters its normal backoff.
        for attempt in 0...1 {
            let attemptStarted = ContinuousClock.now
            let data: Data
            let status: Int
            do {
                if hub != nil {
                    let response: URLResponse
                    (data, response) = try await session.data(for: req)
                    guard let http = response as? HTTPURLResponse else { throw CatalogError.unavailable }
                    status = http.statusCode
                } else {
                    guard let routePolicy else { throw CatalogError.unavailable }
                    let routed = try await routePolicy.send(req, retryable: true, bypassCircuit: force)
                    data = routed.data; status = routed.statusCode
                }
            } catch let routeError as BangumiRouteError {
                throw routeError
            } catch {
                try Task.checkCancellation()
                let elapsed = ContinuousClock.now - attemptStarted
                let resource = CatalogReadScope.resource?.rawValue ?? "public-catalog"
                let code = (error as? URLError)?.code.rawValue ?? 0
                Self.logger.warning("catalog_read resource=\(resource, privacy: .public) attempt=\(attempt + 1) network_code=\(code)")
                // Do not double-wait a full multi-second upstream hang after route failover already timed out.
                guard attempt == 0, elapsed < .seconds(4), let error = error as? URLError,
                      [.timedOut, .networkConnectionLost, .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed].contains(error.code) else { throw error }
                try await Task.sleep(for: .milliseconds(600))
                continue
            }
            try Task.checkCancellation()
            let elapsed = ContinuousClock.now - attemptStarted
            if !(200..<300).contains(status) {
                let resource = CatalogReadScope.resource?.rawValue ?? "public-catalog"
                Self.logger.warning("catalog_read resource=\(resource, privacy: .public) attempt=\(attempt + 1) http_status=\(status)")
            }
            if attempt == 0, elapsed < .seconds(4), [502, 503, 504].contains(status) {
                try await Task.sleep(for: .milliseconds(600))
                continue
            }
            guard (200..<300).contains(status), data.count < 8 * 1024 * 1024 else { throw CatalogError.unavailable }
            return data
        }
        throw CatalogError.unavailable
    }
    public func calendar(force: Bool = false) async throws -> [CatalogDay] {
        try await request([CatalogDay].self, direct: "/calendar", proxy: "v1/calendar", force: force)
    }
    public func home() async throws -> CatalogHome {
        if hub != nil { return try await request(CatalogHome.self, direct: "", proxy: "v1/home") }
        async let days = request([CatalogDay].self, direct: "/calendar", proxy: "")
        async let picks = discoverySearch(DiscoveryPolicy.query(.season, at: .now))
        return try await CatalogHome(calendar: days, picks: picks)
    }
    public func episodeArtwork(_ id: Int) async throws -> CatalogEpisodeArtwork {
        guard hub != nil else { return CatalogEpisodeArtwork(state: "notConfigured", data: []) }
        return try await request(CatalogEpisodeArtwork.self, direct: "", proxy: "v1/subjects/\(id)/episode-artwork")
    }
    public static let popularHeroLimit = 6
    public static let popularShelfLimit = 10
    public static let popularLimit = popularHeroLimit + popularShelfLimit

    /// Use Bangumi's homepage trending order, never a local date/heat approximation.
    public func popular(force: Bool = false, onLead: (@Sendable (CatalogSubject) async -> Void)? = nil) async throws -> CatalogPage {
        if hub != nil { return try await request(CatalogPage.self, direct: "", proxy: "v1/popular", force: force) }
        let page = try await request(TrendingPage.self, direct: "/p1/trending/subjects?type=2&limit=20&offset=0", proxy: "", origin: "https://next.bgm.tv", force: force)
        let ids = Self.trendingIDs(page)
        guard !ids.isEmpty else { throw CatalogError.unavailable }
        if let onLead, let lead = page.data.first(where: { $0.subject.id == ids[0] && $0.subject.type == 2 && $0.subject.nsfw == false })?.subject.preview {
            await onLead(lead)
        }
        let maxConcurrency = 6
        let entries = try await withThrowingTaskGroup(of: (Int, CatalogSubject).self) { group in
            var nextIndex = 0
            var result: [(Int, CatalogSubject)] = []
            result.reserveCapacity(ids.count)
            while nextIndex < min(maxConcurrency, ids.count) {
                let index = nextIndex
                let id = ids[index]
                nextIndex += 1
                group.addTask { (index, try await self.subject(id, force: force)) }
            }
            for try await entry in group {
                result.append(entry)
                if nextIndex < ids.count {
                    let index = nextIndex
                    let id = ids[index]
                    nextIndex += 1
                    group.addTask { (index, try await self.subject(id, force: force)) }
                }
            }
            return result.sorted { $0.0 < $1.0 }.map(\.1)
        }
        return CatalogPage(total: entries.count, data: entries.filter { $0.type == 2 && $0.nsfw != true })
    }
    struct TrendingPage: Decodable, Sendable {
        struct Entry: Decodable, Sendable {
            struct Subject: Decodable, Sendable {
                let id: Int
                let type: Int
                let nsfw: Bool?
                let name: String?
                let nameCN: String?
                let images: CatalogSubject.Images?

                var preview: CatalogSubject? {
                    guard let name, !name.isEmpty else { return nil }
                    return CatalogSubject(id: id, type: type, name: name, name_cn: nameCN,
                                          summary: nil, date: nil, air_date: nil, platform: nil,
                                          eps: nil, total_episodes: nil, images: images,
                                          rating: nil, collection: nil, tags: nil, nsfw: nsfw)
                }
            }
            let subject: Subject
        }
        let data: [Entry]
    }
    static func trendingIDs(_ page: TrendingPage) -> [Int] {
        var seen = Set<Int>()
        return Array(page.data.filter { $0.subject.id > 0 && $0.subject.type == 2 && $0.subject.nsfw != true }
            .map { $0.subject.id }.filter { seen.insert($0).inserted }.prefix(popularLimit))
    }
    public func subject(_ id: Int, force: Bool = false) async throws -> CatalogSubject {
        try await request(CatalogSubject.self, direct: "/v0/subjects/\(id)", proxy: "v1/subjects/\(id)", force: force)
    }
    public func episodes(_ id: Int, force: Bool = false) async throws -> [CatalogEpisode] {
        var result: [CatalogEpisode] = []; var offset = 0
        // Respect actual page size/total; never silently present 100 as the full list.
        while offset < 10000 {
            let page = try await request(CatalogEpisodePage.self, direct: "/v0/episodes?subject_id=\(id)&type=0&limit=100&offset=\(offset)", proxy: "v1/subjects/\(id)/episodes?offset=\(offset)", force: force)
            result += page.data
            offset += page.data.count
            if page.data.isEmpty || offset >= page.total { break }
        }
        var seen = Set<Int>()
        return result.filter { seen.insert($0.id).inserted }.sorted { $0.sort < $1.sort }
    }
    public func search(_ query: String, offset: Int = 0, force: Bool = false) async throws -> CatalogPage {
        let payload: [String: Any] = hub == nil
            ? ["keyword": query, "sort": "match", "filter": ["type": [2], "nsfw": false]]
            : ["keyword": query, "offset": offset]
        let data = try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
        return try await request(
            CatalogPage.self,
            direct: "/v0/search/subjects?limit=24&offset=\(offset)",
            proxy: "v1/search",
            body: data,
            force: force,
            backoffOnError: false,
            shouldCache: { raw in
                guard let decoded = try? JSONDecoder().decode(CatalogPage.self, from: raw) else { return false }
                return !decoded.data.isEmpty
            }
        )
    }
    public func searchPersons(
        _ query: String,
        careers: [String]? = nil,
        limit: Int = 24,
        offset: Int = 0,
        force: Bool = false
    ) async throws -> CatalogPersonSearchPage {
        let boundedLimit = min(max(limit, 1), 50)
        var payload: [String: Any] = ["keyword": query]
        if let careers, !careers.isEmpty {
            payload["filter"] = ["career": careers]
        }
        let data = try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
        return try await request(
            CatalogPersonSearchPage.self,
            direct: "/v0/search/persons?limit=\(boundedLimit)&offset=\(offset)",
            proxy: "v1/search/persons",
            body: data,
            force: force,
            backoffOnError: false,
            shouldCache: { raw in
                guard let decoded = try? JSONDecoder().decode(CatalogPersonSearchPage.self, from: raw) else { return false }
                return !decoded.data.isEmpty
            }
        )
    }
    public func searchCharacters(
        _ query: String,
        limit: Int = 24,
        offset: Int = 0,
        force: Bool = false
    ) async throws -> CatalogCharacterSearchPage {
        let boundedLimit = min(max(limit, 1), 50)
        let payload: [String: Any] = ["keyword": query, "filter": ["nsfw": false]]
        let data = try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
        return try await request(
            CatalogCharacterSearchPage.self,
            direct: "/v0/search/characters?limit=\(boundedLimit)&offset=\(offset)",
            proxy: "v1/search/characters",
            body: data,
            force: force,
            backoffOnError: false,
            shouldCache: { raw in
                guard let decoded = try? JSONDecoder().decode(CatalogCharacterSearchPage.self, from: raw) else { return false }
                return !decoded.data.isEmpty
            }
        )
    }
    public func credits(_ id: Int, characters: Bool) async throws -> [CatalogCredit] {
        let kind = characters ? "characters" : "persons"
        return try await request([CatalogCredit].self, direct: "/v0/subjects/\(id)/\(kind)", proxy: "v1/subjects/\(id)/\(kind)")
    }
    public func comments(_ id: Int, offset: Int = 0) async throws -> CatalogCommentPage {
        guard id > 0, (0...10000).contains(offset) else { throw CatalogError.unavailable }
        return try await request(CatalogCommentPage.self,
            direct: "/p1/subjects/\(id)/comments?limit=20&offset=\(offset)",
            proxy: "v1/subjects/\(id)/comments?offset=\(offset)", origin: "https://next.bgm.tv")
    }
    public func artwork(_ id: Int) async throws -> CatalogArtwork {
        guard hub != nil else { return CatalogArtwork(state: "notConfigured", candidates: [], selected: nil) }
        return try await request(CatalogArtwork.self, direct: "", proxy: "v1/subjects/\(id)/artwork")
    }
}

public enum CatalogError: LocalizedError { case unavailable
    public var errorDescription: String? { "暂时无法读取番剧资料，请检查网络后重试。" }
}
private final class CatalogRedirectPolicy: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
public struct CatalogHome: Decodable, Sendable {
    public let calendar: [CatalogDay]
    public let picks: CatalogPage
    public init(calendar: [CatalogDay], picks: CatalogPage) { self.calendar = calendar; self.picks = picks }
}
public struct CatalogDay: Decodable, Sendable {
    public struct Weekday: Decodable, Sendable { public let id: Int }
    public let weekday: Weekday
    public let items: [CatalogSubject]
    public var appleWeekday: Int { weekday.id % 7 + 1 }
}
public struct CatalogPage: Decodable, Sendable {
    public let total: Int
    public let data: [CatalogSubject]
    public var sourceIDs: [Int]? = nil
    public var sourceYear: Int? = nil
    public init(total: Int, data: [CatalogSubject], sourceIDs: [Int]? = nil, sourceYear: Int? = nil) {
        self.total = total; self.data = data; self.sourceIDs = sourceIDs; self.sourceYear = sourceYear
    }
}
public struct CatalogSubject: Codable, Sendable {
    public struct Images: Codable, Sendable { public let large: String?; public let common: String?; public let medium: String? }
    public struct InfoBox: Codable, Sendable {
        public enum Value: Codable, Sendable {
            case string(String)
            case list([String])
            public init(from decoder: any Decoder) throws {
                let container = try decoder.singleValueContainer()
                if let value = try? container.decode(String.self) { self = .string(value); return }
                // Bangumi's actual infobox wire format is [{"k":...,"v":...}].
                // Decode each entry separately so one unknown value does not
                // discard its valid siblings; old string-array caches remain readable.
                if var array = try? decoder.unkeyedContainer() {
                    var values: [String] = []
                    while !array.isAtEnd {
                        let entry = try array.superDecoder()
                        if let value = try? entry.singleValueContainer().decode(String.self) { values.append(value) }
                        else if let object = try? entry.container(keyedBy: AliasKey.self),
                                let value = try? object.decode(String.self, forKey: .v) { values.append(value) }
                    }
                    self = .list(values)
                } else { self = .list([]) }
            }
            private enum AliasKey: String, CodingKey { case v }
            public func encode(to encoder: any Encoder) throws {
                var container = encoder.singleValueContainer()
                switch self {
                case let .string(value): try container.encode(value)
                case let .list(value): try container.encode(value)
                }
            }
            public var strings: [String] {
                switch self {
                case let .string(value): [value]
                case let .list(value): value
                }
            }
        }
        public let key: String
        public let value: Value
    }
    public struct Rating: Codable, Sendable { public let score: Double?; public let rank: Int?; public let total: Int?; public let count: [String: Int]? }
    public struct Collection: Codable, Sendable {
        public let doing: Int?
        public let wish: Int?
        public let collect: Int?
        public let dropped: Int?
        public let on_hold: Int?
        public init(doing: Int? = nil, wish: Int? = nil, collect: Int? = nil, dropped: Int? = nil, on_hold: Int? = nil) {
            self.doing = doing; self.wish = wish; self.collect = collect
            self.dropped = dropped; self.on_hold = on_hold
        }
    }
    public struct Tag: Codable, Hashable, Sendable {
        public let name: String
        public let count: Int?
        public init(name: String, count: Int? = nil) {
            self.name = name; self.count = count
        }
    }
    public let id: Int
    public let type: Int?
    public let name: String
    public let name_cn: String?
    public let summary: String?
    public let date: String?
    public let air_date: String?
    public let platform: String?
    public let eps: Int?
    public let total_episodes: Int?
    public let images: Images?
    public let rating: Rating?
    public let collection: Collection?
    public let tags: [Tag]?
    public let nsfw: Bool?
    public var infobox: [InfoBox]? = nil
    public var score: Double? = nil
    public var rank: Int? = nil
    public var collection_total: Int? = nil
    public var meta_tags: [String]? = nil

    public var effectiveScore: Double? { rating?.score ?? score }
    public var effectiveRank: Int? { rating?.rank ?? rank }
    public var effectiveAudience: Int {
        max(rating?.total ?? 0, collection?.collect ?? 0, collection_total ?? 0)
    }

    public var isFilm: Bool { Subject.isFilmPlatform(platform ?? "") }

    public var aliases: [String] {
        let keys: Set<String> = ["别名", "別名", "alias", "Alias", "英文名"]
        return (infobox ?? [])
            .filter { keys.contains($0.key) }
            .flatMap { $0.value.strings }
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    public var studioNames: [String] {
        let keys: Set<String> = ["动画制作", "動畫製作", "制作", "製作"]
        var seen = Set<String>()
        var ordered: [String] = []
        for preferredKey in ["动画制作", "動畫製作", "制作", "製作"] {
            for entry in (infobox ?? []) where entry.key == preferredKey && keys.contains(entry.key) {
                for raw in entry.value.strings {
                    let parts = raw
                        .replacingOccurrences(of: "、", with: "/")
                        .replacingOccurrences(of: "，", with: "/")
                        .split(separator: "/")
                        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                        .filter { !$0.isEmpty }
                    for name in parts where seen.insert(name.lowercased()).inserted {
                        ordered.append(name)
                    }
                }
            }
        }
        return ordered
    }

    public func subject(
        weekday: Int = 0,
        fallback: Subject? = nil,
        imageURL: ((String?) -> URL?)? = nil
    ) -> Subject {
        let resolveImage = imageURL ?? { Self.approvedImage($0) }
        let airDate = [date, air_date, fallback?.airDate].compactMap { $0 }.first { !$0.isEmpty } ?? ""
        let resolvedPlatform = platform ?? fallback?.season ?? "动画"
        let genreSource = tags?.map(\.name) ?? meta_tags
        let resolvedDeclaredTotal: Int? = eps.map { max(0, $0) } ?? fallback?.declaredTotalEpisodes
        var result = Subject(id: "bgm-\(id)", bgmSubjectId: id, title: name_cn?.isEmpty == false ? name_cn! : (fallback?.title ?? name),
            originalTitle: name, tagline: [airDate, platform ?? fallback?.season].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "),
            synopsis: summary?.isEmpty == false ? summary! : fallback?.synopsis ?? "暂无简介", year: Int(airDate.prefix(4)) ?? 0,
            season: resolvedPlatform, genres: genreSource.map { names in
                let meaningful: Set<String> = ["搞笑", "日常", "治愈", "悬疑", "推理", "科幻", "奇幻", "冒险", "战斗", "恋爱", "青春", "校园", "运动", "音乐", "历史", "机战", "百合", "原创", "漫画改", "小说改", "游戏改", "热血", "致郁", "美食", "偶像", "恐怖", "魔法", "异世界"]
                return Array(names.filter { meaningful.contains($0) }.prefix(8))
            } ?? fallback?.genres ?? [], posterAsset: nil, backdropAsset: nil,
            accentHex: "8BB8C8", rating: (effectiveScore ?? fallback?.rating).flatMap { $0 > 0 ? $0 : nil }, totalEpisodes: max(0, eps.flatMap { $0 > 0 ? $0 : nil } ?? total_episodes.flatMap { $0 > 0 ? $0 : nil } ?? fallback?.totalEpisodes ?? 0),
            weekday: weekday, broadcastTime: "时间未公布", followState: .planned, updateState: .scheduled, isSeasonPick: true,
            posterURL: resolveImage(images?.large ?? images?.common ?? images?.medium) ?? fallback?.posterURL,
            cardPosterURL: Self.cardCoverURL(from: images, resolve: resolveImage)
                ?? Self.upgradedCardCoverURL(fallback?.cardPosterURL)
                ?? Self.upgradedCardCoverURL(fallback?.posterURL),
            airDate: airDate,
            aliases: infobox == nil ? fallback?.aliases : aliases,
            declaredTotalEpisodes: resolvedDeclaredTotal)
        result.statistics = SubjectStatistics(rank: effectiveRank ?? fallback?.statistics?.rank, ratingCount: rating?.total ?? fallback?.statistics?.ratingCount ?? collection_total,
            distribution: rating?.count ?? fallback?.statistics?.distribution ?? [:], watching: collection?.doing ?? fallback?.statistics?.watching,
            wish: collection?.wish ?? fallback?.statistics?.wish, collected: collection?.collect ?? fallback?.statistics?.collected)
        return result
    }
    /// Rejects Bangumi's built-in "TEXT ONLY / no icon" placeholder images so callers
    /// can cleanly fall back to local monograms or omit artwork-less showcase cards.
    public static func isBangumiPlaceholderImagePath(_ path: String) -> Bool {
        let lower = path.lowercased()
        return lower.contains("/img/no_icon") || lower.contains("/img/info_only")
    }

    public static func approvedImage(_ raw: String?) -> URL? {
        guard let raw, var parts = URLComponents(string: raw), let host = parts.host?.lowercased(),
              ["lain.bgm.tv", "lain.bangumi.tv"].contains(host), parts.user == nil, parts.password == nil,
              parts.port == nil, ["http", "https"].contains(parts.scheme),
              !isBangumiPlaceholderImagePath(parts.path) else { return nil }
        parts.scheme = "https"
        return parts.url
    }

    /// Selects a display-appropriate Bangumi cover URL (`/r/600/pic/cover/l/...`) for shelf/grid cards.
    /// `/calendar` returns 150px `pic/cover/c/` for `common` and 100px `m/` for `medium`,
    /// `/p1` returns 400px `common` and 200px `medium`, while `/v0` returns `/r/800/` for `medium`.
    /// `/r/600/` (~118 KB, 600x847) keeps 4K cards sharp while cutting payload ~40% vs `/r/800/`,
    /// and 1080p cards further step down to `/r/400/` (~58 KB) in `ArtworkLoader`.
    private static func cardCoverURL(from images: Images?, resolve: (String?) -> URL?) -> URL? {
        guard let images else { return nil }
        if let large = resolve(images.large) {
            return upgradedCardCoverURL(large, width: 600)
        }
        if let medium = resolve(images.medium), medium.path.hasPrefix("/r/800/pic/cover/l/") || medium.path.hasPrefix("/r/600/pic/cover/l/") {
            return upgradedCardCoverURL(medium, width: 600)
        }
        if let common = resolve(images.common) {
            return upgradedCardCoverURL(common, width: 600)
        }
        if let medium = resolve(images.medium) {
            return upgradedCardCoverURL(medium, width: 600)
        }
        return nil
    }

    public static func upgradedCardCoverURL(_ url: URL?, width: Int = 600) -> URL? {
        guard let url else { return nil }
        let targetPrefix = "/r/\(width)/pic/cover/l/"
        let path = url.path
        if url.scheme == "https", path.hasPrefix(targetPrefix) {
            return url
        }
        guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let host = parts.host?.lowercased(),
              ["lain.bgm.tv", "lain.bangumi.tv", "lain.agm.lat", "lain.bangumi.lat"].contains(host)
                || (host.hasPrefix("lain.") && (path.hasPrefix("/r/") || path.hasPrefix("/pic/cover/"))) else {
            return url
        }
        parts.scheme = "https"
        for prefix in ["/r/100/pic/cover/l/", "/r/200/pic/cover/l/", "/r/400/pic/cover/l/",
                       "/r/600/pic/cover/l/", "/r/800/pic/cover/l/",
                       "/pic/cover/l/", "/pic/cover/c/", "/pic/cover/m/", "/pic/cover/s/", "/pic/cover/g/"] {
            if path.hasPrefix(prefix) {
                let suffix = path.dropFirst(prefix.count)
                guard !suffix.isEmpty else { break }
                parts.path = targetPrefix + suffix
                return parts.url ?? url
            }
        }
        return parts.url ?? url
    }

    /// Rewrites a `/r/<width>/pic/cover/l/...` Bangumi thumbnail back to `/pic/cover/l/...`
    /// for fallback if a thumbnail rendition ever fails (matches izuko `bangumiCoverOriginalUrl`).
    public static func originalCoverURL(_ url: URL?) -> URL? {
        guard let url, var parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let host = parts.host?.lowercased(),
              ["lain.bgm.tv", "lain.bangumi.tv", "lain.agm.lat", "lain.bangumi.lat"].contains(host)
                || (host.hasPrefix("lain.") && parts.path.hasPrefix("/r/")) else {
            return nil
        }
        let pattern = #"^/r/\d+(/pic/cover/l/.+)$"#
        guard let match = try? NSRegularExpression(pattern: pattern)
            .firstMatch(in: parts.path, range: NSRange(parts.path.startIndex..., in: parts.path)),
              let pathRange = Range(match.range(at: 1), in: parts.path) else {
            return nil
        }
        parts.scheme = "https"
        parts.path = String(parts.path[pathRange])
        return parts.url
    }
}
public struct CatalogEpisodePage: Decodable, Sendable { public let total: Int; public let data: [CatalogEpisode] }
public struct CatalogEpisode: Decodable, Sendable {
    public let id: Int
    public let sort: Double
    public let ep: Double?
    public let name: String
    public let name_cn: String?
    public let desc: String?
    public let airdate: String?
    public let duration: String?
    public init(
        id: Int,
        sort: Double,
        ep: Double? = nil,
        name: String = "",
        name_cn: String? = nil,
        desc: String? = nil,
        airdate: String? = nil,
        duration: String? = nil
    ) {
        self.id = id
        self.sort = sort
        self.ep = ep
        self.name = name
        self.name_cn = name_cn
        self.desc = desc
        self.airdate = airdate
        self.duration = duration
    }
    private static func parseNoonUTCDate(_ value: String) -> Date? {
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
        let daysSinceEpoch = era * 146097 + doe - 719468
        return Date(timeIntervalSince1970: TimeInterval(daysSinceEpoch) * 86_400 + 43_200)
    }

    public func episode(subjectID: String) -> Episode {
        let parts = (duration ?? "").split(separator: ":").compactMap { Double($0) }
        let seconds = parts.count == 3 ? parts[0] * 3600 + parts[1] * 60 + parts[2] : (parts.count == 2 ? parts[0] * 60 + parts[1] : 0)
        // Bangumi's airdate is a date-only value. Parse it at noon UTC so the
        // same calendar date survives display in UTC-12...UTC+12 time zones.
        let airDate = airdate.flatMap(Self.parseNoonUTCDate)
        let ordinal = ep ?? sort
        let number = ordinal.isFinite && ordinal >= 0 && ordinal < 1_000_000 ? Int(ordinal) : 0
        return Episode(id: "bgm-ep-\(id)", bgmEpisodeId: id, subjectID: subjectID, number: number, sort: sort,
            title: name_cn?.isEmpty == false ? name_cn! : (name.isEmpty ? "第 \(sort.formatted()) 话" : name), synopsis: desc ?? "",
            durationSeconds: seconds, airDate: airDate, availability: .unavailable)
    }
}
public struct CatalogArtwork: Decodable, Sendable {
    public let state: String
    public let candidates: [ArtworkCandidate]
    public let selected: ArtworkCandidate?
    public init(state: String, candidates: [ArtworkCandidate], selected: ArtworkCandidate?) { self.state = state; self.candidates = candidates; self.selected = selected }
}
public struct ArtworkCandidate: Codable, Identifiable, Hashable, Sendable {
    public let id: Int
    public let mediaType: String
    public let title: String
    public let originalTitle: String
    public let year: String
    public let backdropURL: String?
    public let exactMatch: Bool
    public var identity: String { "\(mediaType)-\(id)" }
}

public struct CatalogCredit: Decodable, Identifiable, Sendable {
    public struct Images: Codable, Sendable {
        public let large: String?
        public let medium: String?
        public let small: String?
        public init(large: String? = nil, medium: String? = nil, small: String? = nil) {
            self.large = large
            self.medium = medium
            self.small = small
        }
    }
    public struct Actor: Decodable, Sendable {
        public let id: Int
        public let name: String
        public init(id: Int, name: String) {
            self.id = id
            self.name = name
        }
    }
    public let id: Int
    public let name: String
    /// Bangumi person type: 1 = individual, 2 = company/organization, 3 = group.
    public let type: Int?
    public let relation: String?
    public let images: Images?
    public let actors: [Actor]?
    public init(
        id: Int,
        name: String,
        type: Int? = nil,
        relation: String? = nil,
        images: Images? = nil,
        actors: [Actor]? = nil
    ) {
        self.id = id
        self.name = name
        self.type = type
        self.relation = relation
        self.images = images
        self.actors = actors
    }
    public func merging(_ other: CatalogCredit) -> CatalogCredit {
        var relations = [String]()
        for value in [relation, other.relation].compactMap({ $0 }) where !relations.contains(value) { relations.append(value) }
        var seen = Set<Int>()
        let combinedActors = ((actors ?? []) + (other.actors ?? [])).filter { seen.insert($0.id).inserted }
        let mergedImages = Images(large: validImage(images?.large) ?? validImage(other.images?.large),
            medium: validImage(images?.medium) ?? validImage(other.images?.medium), small: validImage(images?.small) ?? validImage(other.images?.small))
        return CatalogCredit(id: id, name: name, type: type ?? other.type, relation: relations.joined(separator: " / "), images: mergedImages, actors: combinedActors)
    }
    public static func approvedCreditImage(_ raw: String?) -> URL? {
        if let bgm = CatalogSubject.approvedImage(raw) { return bgm }
        guard let raw, let parts = URLComponents(string: raw),
              parts.scheme?.lowercased() == "https",
              parts.host?.lowercased() == "image.tmdb.org",
              parts.user == nil, parts.password == nil, parts.port == nil,
              parts.path.hasPrefix("/t/p/") else { return nil }
        return parts.url
    }
    private func validImage(_ raw: String?) -> String? { Self.approvedCreditImage(raw)?.absoluteString }
    public var imageURL: URL? { [images?.large, images?.medium, images?.small].compactMap(Self.approvedCreditImage).first }
    public var subtitle: String { [relation, actors?.map(\.name).joined(separator: " / ")].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ") }
}
