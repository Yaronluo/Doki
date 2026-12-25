import Foundation
import CryptoKit

public enum DirectDanmakuCandidateSource: String, Codable, Hashable, Sendable {
    /// The anime page was returned by dandanplay's Bangumi-id mapping.
    case bangumiMapping
    /// The anime page came from the title-search fallback.
    case search
}

/// Upstream comment pools returned together by dandanplay's `withRelated`.
public enum DirectDanmakuService: String, Codable, Hashable, Sendable {
    case dandanplay
    case bilibili
    case acfun
    case baha
    case tucao
    case other

    /// dandanplay prefixes the user id of related comments with the site name.
    public init(sender: String) {
        let value = sender.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if value.hasPrefix("[bilibili]") {
            self = .bilibili
        } else if value.hasPrefix("[acfun]") {
            self = .acfun
        } else if value.hasPrefix("[gamer]") || value.hasPrefix("[gamers]") || value.hasPrefix("[baha]") {
            self = .baha
        } else if value.hasPrefix("[tucao]") {
            self = .tucao
        } else if value.hasPrefix("[") {
            self = .other
        } else {
            self = .dandanplay
        }
    }

    public var title: String {
        switch self {
        case .dandanplay: "弹弹play"
        case .bilibili: "哔哩哔哩"
        case .acfun: "AcFun"
        case .baha: "巴哈姆特"
        case .tucao: "吐槽"
        case .other: "其他"
        }
    }
}

public struct DirectDanmakuCandidate: Identifiable, Hashable, Sendable {
    public let id: String
    public let animeTitle: String
    public let episodeTitle: String
    public let episodeNumber: String?
    public let source: DirectDanmakuCandidateSource
    /// The candidate's episode title matched one of the current Bangumi
    /// episode names after normalization. It is a tie-breaker, not a substitute
    /// for the anime-title identity check.
    public let titleMatched: Bool
    /// DanDanPlay anime ID when available (directly from API or inferred from `episodeId / 10000`).
    public let animeID: Int?
    /// Inferred coordinate system of the dandanplay anime library that produced this candidate.
    public let coordinateSystem: EpisodeChannelCoordinateSystem?

    public init(id: String, animeTitle: String, episodeTitle: String,
                episodeNumber: String?, source: DirectDanmakuCandidateSource,
                titleMatched: Bool = false, animeID: Int? = nil,
                coordinateSystem: EpisodeChannelCoordinateSystem? = nil) {
        self.id = id
        self.animeTitle = animeTitle
        self.episodeTitle = episodeTitle
        self.episodeNumber = episodeNumber
        self.source = source
        self.titleMatched = titleMatched
        self.animeID = animeID
        self.coordinateSystem = coordinateSystem
    }
}

public struct DirectDanmakuComment: Codable, Hashable, Sendable {
    public let id: String
    public let seconds: Double
    public let mode: Int
    public let color: UInt32
    public let text: String
    public let service: DirectDanmakuService

    public init(id: String, seconds: Double, mode: Int, color: UInt32, text: String,
                service: DirectDanmakuService = .dandanplay) {
        self.id = id
        self.seconds = seconds
        self.mode = mode
        self.color = color
        self.text = text
        self.service = service
    }

    private enum CodingKeys: String, CodingKey {
        case id, seconds, mode, color, text, service
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        seconds = try container.decode(Double.self, forKey: .seconds)
        mode = try container.decode(Int.self, forKey: .mode)
        color = try container.decode(UInt32.self, forKey: .color)
        text = try container.decode(String.self, forKey: .text)
        if let rawService = try container.decodeIfPresent(String.self, forKey: .service) {
            service = DirectDanmakuService(rawValue: rawService) ?? .other
        } else {
            service = .dandanplay
        }
    }
}

/// Everything the matching layer may use. The request is built from Bangumi
/// identity, not from the chosen playback source, so changing sources does not
/// re-query danmaku.
public struct DirectDanmakuLookup: Sendable {
    public let subjectID: Int
    public let title: String
    public let aliases: [String]
    public let episodeNumbers: [Double]
    public let episodeTitles: [String]
    public let splitSeason: Bool
    /// Series-wide number for the current episode when `splitSeason` is true.
    public let seasonNumber: Double?
    /// Number of episodes in this Bangumi part.
    public let partEpisodeCount: Int?
    /// Optional premiere `(year, month)` for seasonal dandanplay lookup (#17).
    public let seasonStart: (year: Int, month: Int)?
    /// Full-season numbering span for whole-library coordinate inference.
    public let seasonSpan: SeasonNumberingSpan?
    /// Remembered per-subject dandanplay anime binding + episode offset.
    public let preferredBinding: SubjectDanmakuBinding?

    public init(
        subjectID: Int,
        title: String,
        aliases: [String] = [],
        episodeNumbers: [Double],
        episodeTitles: [String] = [],
        splitSeason: Bool = false,
        seasonNumber: Double? = nil,
        partEpisodeCount: Int? = nil,
        seasonStart: (year: Int, month: Int)? = nil,
        seasonSpan: SeasonNumberingSpan? = nil,
        preferredBinding: SubjectDanmakuBinding? = nil
    ) {
        self.subjectID = subjectID
        self.title = title
        self.aliases = aliases
        self.episodeNumbers = episodeNumbers
        self.episodeTitles = episodeTitles
        self.splitSeason = splitSeason
        self.seasonNumber = seasonNumber
        self.partEpisodeCount = partEpisodeCount
        self.seasonStart = seasonStart
        self.seasonSpan = seasonSpan
        self.preferredBinding = preferredBinding
    }

    public var searchNames: [String] {
        var seen = Set<String>()
        return ([title] + aliases).compactMap { raw in
            let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !value.isEmpty, seen.insert(value.lowercased()).inserted else { return nil }
            return String(value.prefix(120))
        }
    }
}

/// Minimal seam for the TV model and tests. The live implementation is the
/// signed actor below; tests provide deterministic candidates without network
/// or credentials.
public protocol DirectDanmakuProviding: Sendable {
    func candidates(subjectID: Int, title: String, episodeNumbers: [Double]) async throws -> [DirectDanmakuCandidate]
    func searchCandidates(title: String, episodeNumbers: [Double]) async throws -> [DirectDanmakuCandidate]
    func comments(episodeID: String) async throws -> [DirectDanmakuComment]
}

/// Optional capability used by the player to pass aliases, episode titles and
/// split-season numbering. Stubs that only implement `DirectDanmakuProviding`
/// keep the older, narrower lookup path.
public protocol DirectDanmakuLookupProviding: Sendable {
    func candidates(for lookup: DirectDanmakuLookup) async throws -> [DirectDanmakuCandidate]
}

/// Optional capability for server-side text conversion (`chConvert`).
public protocol DirectDanmakuTextConversionProviding: Sendable {
    func comments(episodeID: String, chConvert: Int) async throws -> [DirectDanmakuComment]
}

public protocol DirectDanmakuCacheProviding: Sendable {
    func cacheSize() async -> Int
    func clearCache() async
}

public extension DirectDanmakuProviding {
    func candidates(subjectID: Int, title: String, episode: Double) async throws -> [DirectDanmakuCandidate] {
        try await candidates(subjectID: subjectID, title: title, episodeNumbers: [episode])
    }
    func searchCandidates(title: String, episode: Double) async throws -> [DirectDanmakuCandidate] {
        try await searchCandidates(title: title, episodeNumbers: [episode])
    }
}

public actor DirectDanmakuClient: DirectDanmakuProviding, DirectDanmakuLookupProviding,
    DirectDanmakuTextConversionProviding, DirectDanmakuCacheProviding {
    private let appID: String
    private let secret: String
    private let resolvedRelayHost: String?
    private let relayKey: String?
    private let http: DirectHTTP
    private let cache: DanmakuCache?

    private var memoryCache: [String: (Date, [DirectDanmakuComment])] = [:]
    private var pageCache: [String: (Date, Data)] = [:]
    private var pageCacheBytes = 0
    private var timestampOffsetSeconds: Int64 = 0
    private var quotaUntil: Date?

    private static let memoryLifetime: TimeInterval = 3600
    private static let diskLifetime: TimeInterval = 6 * 3600
    private static let staleLifetime: TimeInterval = 30 * 24 * 3600
    private static let pageLifetime: TimeInterval = 12 * 3600
    private static let searchLifetime: TimeInterval = 3600
    private static let pageCacheBudget = 8 * 1024 * 1024
    private static let quotaCooldown: TimeInterval = 5 * 60

    public init(
        appID: String = "",
        secret: String = "",
        relayHost: String? = nil,
        relayKey: String? = nil,
        http: DirectHTTP = DirectHTTP(),
        cache: DanmakuCache? = nil
    ) {
        self.appID = appID
        self.secret = secret
        self.resolvedRelayHost = relayHost.flatMap(DokiBuiltInConfig.normalizedDanmakuRelayHost)
        let trimmedKey = relayKey?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.relayKey = (trimmedKey?.isEmpty == false) ? trimmedKey : nil
        self.http = http
        self.cache = cache
    }

    nonisolated public var hasDirectCredentials: Bool {
        !appID.isEmpty && !secret.isEmpty
    }

    nonisolated public var usesServerSignedRelay: Bool {
        !hasDirectCredentials && resolvedRelayHost != nil
    }

    nonisolated public var isConfigured: Bool {
        hasDirectCredentials || resolvedRelayHost != nil
    }

    public static func signature(appID: String, timestamp: Int64, path: String, secret: String) -> String {
        Data(SHA256.hash(data: Data((appID + String(timestamp) + path + secret).utf8))).base64EncodedString()
    }

    // MARK: - Lookup

    public func candidates(for lookup: DirectDanmakuLookup) async throws -> [DirectDanmakuCandidate] {
        let targets = Self.normalizedEpisodeNumbers(lookup.episodeNumbers)
        guard !targets.isEmpty else { return [] }

        // If the user already confirmed a per-subject dandanplay library + offset,
        // query that exact anime entry first so subsequent episodes hit immediately.
        if let binding = lookup.preferredBinding, let animeID = binding.animeID, animeID > 0 {
            do {
                let detail = try await get(
                    DanmakuBangumiResponse.self,
                    path: "/api/v2/bangumi/\(animeID)",
                    cachePage: true,
                    cacheTTL: Self.pageLifetime
                )
                if let anime = detail.bangumi, !anime.episodes.isEmpty {
                    let mapped = Self.candidates(
                        anime,
                        episodeNumbers: targets,
                        source: .bangumiMapping,
                        lookup: lookup
                    )
                    if !mapped.isEmpty { return mapped }
                }
            } catch let error as DirectServiceError where
                error.status == 401 || error.status == 403 || error.status == 429 {
                throw error
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                // Fall back to standard Bangumi mapping / title search below.
            }
        }

        if lookup.subjectID > 0 {
            do {
                let response = try await get(
                    DanmakuBangumiResponse.self,
                    path: "/api/v2/bangumi/bgmtv/\(lookup.subjectID)",
                    cachePage: true,
                    cacheTTL: Self.pageLifetime
                )
                if let anime = response.bangumi, !anime.episodes.isEmpty {
                    let mapped = Self.candidates(
                        anime,
                        episodeNumbers: targets,
                        source: .bangumiMapping,
                        lookup: lookup
                    )
                    if !mapped.isEmpty { return mapped }
                }
            } catch let error as DirectServiceError where
                error.status == 401 || error.status == 403 || error.status == 429 {
                throw error
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                // Missing mapping is not fatal; the name search below is the
                // user-visible fallback.
            }
        }

        let searched = try await searchCandidates(names: lookup.searchNames, targets: targets, lookup: lookup)
        if !searched.isEmpty || lookup.seasonStart == nil { return searched }
        return try await seasonalFallbackCandidates(lookup: lookup, targets: targets)
    }

    /// Seasonal anime fallback (#17) using `/api/v2/bangumi/season/anime/{year}/{month}`
    /// when Bangumi mapping & direct title search both miss.
    private func seasonalFallbackCandidates(
        lookup: DirectDanmakuLookup,
        targets: [Double]
    ) async throws -> [DirectDanmakuCandidate] {
        guard let season = lookup.seasonStart else { return [] }
        do {
            let response = try await get(
                DanmakuSeasonResponse.self,
                path: "/api/v2/bangumi/season/anime/\(season.year)/\(season.month)",
                cachePage: true,
                cacheTTL: Self.pageLifetime
            )
            let ranked = response.bangumiList
                .map { ($0, DanmakuTitleSimilarity.bestSimilarity($0.animeTitle, targets: lookup.searchNames)) }
                .filter { $0.1 >= 0.65 }
                .sorted { $0.1 > $1.1 }
                .prefix(4)
            var result: [DirectDanmakuCandidate] = []
            for (item, _) in ranked where item.animeId > 0 {
                let detail = try? await get(
                    DanmakuBangumiResponse.self,
                    path: "/api/v2/bangumi/\(item.animeId)",
                    cachePage: true,
                    cacheTTL: Self.pageLifetime
                )
                if let anime = detail?.bangumi {
                    result += Self.candidates(anime, episodeNumbers: targets, source: .search, lookup: lookup)
                }
            }
            return result
        } catch {
            return []
        }
    }

    public func candidates(subjectID: Int, title: String, episodeNumbers: [Double]) async throws -> [DirectDanmakuCandidate] {
        try await candidates(for: DirectDanmakuLookup(
            subjectID: subjectID,
            title: title,
            episodeNumbers: episodeNumbers
        ))
    }

    public func searchCandidates(title: String, episodeNumbers: [Double]) async throws -> [DirectDanmakuCandidate] {
        try await searchCandidates(
            names: [title],
            targets: Self.normalizedEpisodeNumbers(episodeNumbers),
            lookup: DirectDanmakuLookup(
                subjectID: 0,
                title: title,
                episodeNumbers: episodeNumbers
            )
        )
    }

    private func searchCandidates(
        names: [String],
        targets: [Double],
        lookup: DirectDanmakuLookup
    ) async throws -> [DirectDanmakuCandidate] {
        guard !targets.isEmpty else { return [] }
        var result: [DirectDanmakuCandidate] = []
        var seen = Set<String>()

        for name in names.prefix(3) {
            try Task.checkCancellation()
            let response = try await get(
                DanmakuSearchResponse.self,
                path: "/api/v2/search/episodes",
                query: [.init(name: "anime", value: name)],
                cachePage: true,
                cacheTTL: Self.searchLifetime
            )
            for anime in response.animes.prefix(12) {
                for candidate in Self.candidates(
                    anime,
                    episodeNumbers: targets,
                    source: .search,
                    lookup: lookup
                ) where seen.insert(candidate.id).inserted {
                    result.append(candidate)
                    if result.count >= 100 { return result }
                }
            }
            // An episode-title match on a different anime is not enough to
            // stop alias fallback. Only an exact normalized anime-title match
            // proves that the primary search name already found this work.
            let normalizedName = DanmakuEpisodeTitle.normalize(name)
            if result.contains(where: { candidate in
                candidate.titleMatched
                    && DanmakuEpisodeTitle.normalize(candidate.animeTitle) == normalizedName
            }) {
                break
            }
        }
        return result
    }

    private static func candidates(
        _ anime: DanmakuAnime,
        episodeNumbers: [Double],
        source: DirectDanmakuCandidateSource,
        lookup: DirectDanmakuLookup
    ) -> [DirectDanmakuCandidate] {
        let pageNumbers = anime.episodes.prefix(500).compactMap {
            DanmakuEpisodeNumber.parse(number: $0.episodeNumber, title: $0.episodeTitle)
        }
        let uniquePageNumbers = Array(Set(pageNumbers)).sorted()
        let minPageNum = uniquePageNumbers.first
        let maxPageNum = uniquePageNumbers.last

        let resolvedAnimeID: Int? = anime.animeId ?? anime.episodes.first.flatMap { entry in
            entry.episodeId >= 10_000 ? Int(entry.episodeId / 10_000) : nil
        }

        // Whole-library coordinate inference: prevents a dedicated 1..13 season-restarted
        // dandanplay entry from returning BOTH episode 1 and episode 13 (finale) when
        // looking up a 13-episode continuation season's first episode (sort = 13, ep = 1).
        var inferredSystem: EpisodeChannelCoordinateSystem?
        var accepted: [Double] = episodeNumbers

        if let binding = lookup.preferredBinding,
           let seasonSort = lookup.seasonNumber ?? episodeNumbers.last,
           let shifted = binding.targetEpisodeNumber(for: seasonSort) {
            let matchesAnimeID = binding.animeID != nil && resolvedAnimeID == binding.animeID
            let matchesTitle = !binding.animeTitle.isEmpty
                && DanmakuEpisodeTitle.normalize(anime.animeTitle) == DanmakuEpisodeTitle.normalize(binding.animeTitle)
            if matchesAnimeID || matchesTitle {
                accepted = [shifted]
                inferredSystem = abs(binding.episodeOffset) < 0.001
                    ? (lookup.splitSeason ? .seriesContinuation : .standard)
                    : .seasonRestarted
            }
        }

        if inferredSystem == nil, lookup.splitSeason,
           let seriesSort = lookup.seasonNumber,
           let minPageNum, let maxPageNum {
            let ordinal = episodeNumbers.first(where: { abs($0 - seriesSort) > 0.001 })
            let expectedCount = lookup.seasonSpan?.expectedSeasonCount ?? lookup.partEpisodeCount
            let minSort = lookup.seasonSpan?.minSort ?? ordinal.map { max(2, seriesSort - $0 + 1) } ?? seriesSort

            if minPageNum > 1.001 && minPageNum >= minSort - 2.001 {
                // Library preserves series-wide continuation numbers (e.g. 13..25).
                inferredSystem = .seriesContinuation
                accepted = [seriesSort]
            } else if minPageNum <= 1.001, let expectedCount, maxPageNum > Double(expectedCount) + 0.001,
                      maxPageNum >= minSort - 0.001 {
                // Combined multi-season library (e.g. 1..25 for a 13-ep S2).
                inferredSystem = .multiSeasonCombined
                accepted = [seriesSort]
            } else if minPageNum <= 1.001, let expectedCount, maxPageNum <= Double(expectedCount) + 0.001,
                      let ordinal {
                // Dedicated season-restarted library (e.g. 1..13 for a 13-ep S2):
                // match ONLY `ordinal` (1), never the finale (13)!
                inferredSystem = .seasonRestarted
                accepted = [ordinal]
            } else if minPageNum <= 1.001, maxPageNum < minSort - 0.001, let ordinal {
                // Ongoing season-restarted library (e.g. 1..6 while minSort = 13).
                inferredSystem = .seasonRestarted
                accepted = [ordinal]
            } else if let partCount = expectedCount,
                      maxPageNum > Double(partCount) + 2,
                      !accepted.contains(where: { abs($0 - seriesSort) < 0.001 }) {
                inferredSystem = .multiSeasonCombined
                accepted.append(seriesSort)
            }
        } else if inferredSystem == nil {
            inferredSystem = .standard
        }

        let expectedTitles = Set(
            lookup.episodeTitles
                .map(DanmakuEpisodeTitle.normalize)
                .filter { !$0.isEmpty }
        )

        var result: [DirectDanmakuCandidate] = []
        var seen = Set<String>()
        for entry in anime.episodes.prefix(500) {
            let parsed = DanmakuEpisodeNumber.parse(number: entry.episodeNumber, title: entry.episodeTitle)
            let matches = parsed.map { number in
                accepted.contains { abs($0 - number) < 0.001 }
            } ?? false
            // Movies and one-off entries often have no episode number at all.
            let movieFallback = parsed == nil && anime.episodes.count == 1
                && accepted.contains { abs($0 - 1) < 0.001 }
                && !DanmakuEpisodeNumber.isSpecial(entry.episodeTitle)
            guard matches || movieFallback else { continue }
            guard !DanmakuEpisodeNumber.isSpecial(entry.episodeNumber),
                  !DanmakuEpisodeNumber.isSpecial(entry.episodeTitle) else { continue }
            let id = String(entry.episodeId)
            guard seen.insert(id).inserted else { continue }
            let normalizedEntryTitle = DanmakuEpisodeTitle.normalize(entry.episodeTitle)
            let titleMatched = !expectedTitles.isEmpty && !normalizedEntryTitle.isEmpty && (
                expectedTitles.contains(normalizedEntryTitle)
                || expectedTitles.contains { expected in
                    min(expected.count, normalizedEntryTitle.count) >= 3
                        && (expected.contains(normalizedEntryTitle) || normalizedEntryTitle.contains(expected))
                }
            )
            result.append(.init(
                id: id,
                animeTitle: anime.animeTitle,
                episodeTitle: entry.episodeTitle,
                episodeNumber: entry.episodeNumber,
                source: source,
                titleMatched: titleMatched,
                animeID: resolvedAnimeID,
                coordinateSystem: inferredSystem
            ))
        }
        return result
    }

    private static func normalizedEpisodeNumbers(_ values: [Double]) -> [Double] {
        var result: [Double] = []
        for value in values where value.isFinite && value > 0 {
            let rounded = (value * 1_000).rounded() / 1_000
            if !result.contains(where: { abs($0 - rounded) < 0.001 }) { result.append(rounded) }
        }
        return result.sorted()
    }

    // MARK: - Comments

    public func comments(episodeID: String) async throws -> [DirectDanmakuComment] {
        try await comments(episodeID: episodeID, chConvert: 1)
    }

    public func comments(episodeID: String, chConvert: Int) async throws -> [DirectDanmakuComment] {
        guard let id = Int64(episodeID), id > 0, String(id) == episodeID else {
            throw DirectServiceError("弹幕库编号无效。")
        }
        let key = commentKey(episodeID: episodeID, chConvert: chConvert)
        if let cached = memoryCache[key], Date.now.timeIntervalSince(cached.0) < Self.memoryLifetime {
            return cached.1
        }
        if let cache, let cached = await cache.load(key: key, maxAge: Self.diskLifetime) {
            memoryCache[key] = (.now, cached)
            return cached
        }

        do {
            let response = try await get(
                DanmakuCommentsResponse.self,
                path: "/api/v2/comment/\(id)",
                query: [
                    .init(name: "withRelated", value: "true"),
                    .init(name: "chConvert", value: String(chConvert)),
                ],
                cachePage: false
            )
            let result = Self.normalize(response.comments)
            if !result.isEmpty {
                if memoryCache.count >= 6, let oldest = memoryCache.min(by: { $0.value.0 < $1.value.0 })?.key {
                    memoryCache[oldest] = nil
                }
                memoryCache[key] = (.now, result)
                if let cache {
                    await cache.save(key: key, comments: result)
                }
            }
            return result
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            // A stale cache is better than an empty screen when the network or
            // the app quota is unavailable. The caller still sees the original
            // error only if there is nothing cached.
            if let cache, let stale = await cache.load(key: key, maxAge: Self.staleLifetime) {
                memoryCache[key] = (.now, stale)
                return stale
            }
            throw error
        }
    }

    public func cacheSize() async -> Int {
        await cache?.size() ?? 0
    }

    public func clearCache() async {
        memoryCache.removeAll()
        pageCache.removeAll()
        pageCacheBytes = 0
        await cache?.clear()
    }

    /// Bounded, uncached read-only check used by the settings page: one search
    /// for a fixed public title. It returns how many anime entries came back so
    /// the caller can keep "connected but empty" apart from a transport or
    /// signature failure. It never touches comment caches or the user's match.
    public func verifyConnection() async throws -> Int {
        guard isConfigured else {
            throw DirectServiceError("弹幕服务尚未配置。")
        }
        let response = try await get(
            DanmakuSearchResponse.self,
            path: "/api/v2/search/episodes",
            query: [.init(name: "anime", value: "葬送的芙莉莲")],
            cachePage: false,
            bypassEdgeCache: true
        )
        return response.animes.count
    }

    private func commentKey(episodeID: String, chConvert: Int) -> String {
        "comment:\(episodeID):ch\(chConvert)"
    }

    // MARK: - Network

    private func get<T: Decodable & Sendable>(
        _ type: T.Type,
        path: String,
        query: [URLQueryItem] = [],
        cachePage: Bool = true,
        cacheTTL: TimeInterval = 3600,
        bypassEdgeCache: Bool = false
    ) async throws -> T {
        guard isConfigured else {
            throw DirectServiceError("弹幕服务尚未配置。")
        }
        let cacheKey = pageKey(path: path, query: query)
        if cachePage, let cached = pageCache[cacheKey],
           Date.now.timeIntervalSince(cached.0) < cacheTTL {
            if let decoded = try? JSONDecoder().decode(T.self, from: cached.1) {
                return decoded
            }
            if let removed = pageCache.removeValue(forKey: cacheKey) {
                pageCacheBytes -= removed.1.count
            }
        }

        // Cached mapping/search pages remain usable during a quota cooldown;
        // only a fresh network request is blocked.
        if let quotaUntil, quotaUntil > .now {
            throw DirectServiceError(
                "弹弹play 请求额度已用完，约 5 分钟后重试；已缓存的弹幕仍可显示。",
                status: 429
            )
        }

        var attempts = 0
        var correctedTimestamp = false
        while attempts < 2 {
            attempts += 1
            let timestamp = Int64(Date.now.timeIntervalSince1970) + timestampOffsetSeconds
            var request = try makeRequest(
                path: path,
                query: query,
                timestamp: timestamp,
                bypassEdgeCache: bypassEdgeCache
            )
            var response = try await sendFollowingRedirects(request)

            if response.status == 403,
               !correctedTimestamp,
               !usesServerSignedRelay,
               response.headers["x-error-message"]?.lowercased().contains("invalid timestamp") == true,
               let serverDate = Self.serverDate(from: response.headers["date"]) {
                let correct = Int64(serverDate.timeIntervalSince1970) - Int64(Date.now.timeIntervalSince1970)
                if abs(correct - timestampOffsetSeconds) >= 60 {
                    timestampOffsetSeconds = correct
                    correctedTimestamp = true
                    let corrected = Int64(Date.now.timeIntervalSince1970) + timestampOffsetSeconds
                    request = try makeRequest(
                        path: path,
                        query: query,
                        timestamp: corrected,
                        bypassEdgeCache: bypassEdgeCache
                    )
                    response = try await sendFollowingRedirects(request)
                }
            }

            if response.status == 429 {
                quotaUntil = Date.now.addingTimeInterval(Self.quotaCooldown)
                throw DirectServiceError(
                    "弹弹play 请求额度已用完，约 5 分钟后重试；已缓存的弹幕仍可显示。",
                    status: 429
                )
            }
            if response.status == 403,
               let detail = response.headers["x-error-message"]?
                .trimmingCharacters(in: .whitespacesAndNewlines),
               !detail.isEmpty {
                throw DirectServiceError("弹弹play 拒绝了请求（\(detail)）。", status: 403)
            }
            let data = try response.checked()
            if let state = try? JSONDecoder().decode(DanmakuResponseStatus.self, from: data),
               state.success == false {
                if state.errorCode == 429 {
                    quotaUntil = Date.now.addingTimeInterval(Self.quotaCooldown)
                    throw DirectServiceError(
                        "弹弹play 请求额度已用完，约 5 分钟后重试；已缓存的弹幕仍可显示。",
                        status: 429
                    )
                }
                throw DirectServiceError(
                    state.errorMessage?.isEmpty == false
                        ? state.errorMessage!
                        : "弹幕服务未能完成请求（错误码 \(state.errorCode ?? 0)）。",
                    status: state.errorCode
                )
            }
            do {
                let decoded = try JSONDecoder().decode(T.self, from: data)
                if cachePage {
                    if let previous = pageCache.updateValue((.now, data), forKey: cacheKey) {
                        pageCacheBytes -= previous.1.count
                    }
                    pageCacheBytes += data.count
                    while (pageCache.count > 64 || pageCacheBytes > Self.pageCacheBudget),
                          let oldest = pageCache.min(by: { $0.value.0 < $1.value.0 })?.key,
                          let removed = pageCache.removeValue(forKey: oldest) {
                        pageCacheBytes -= removed.1.count
                    }
                }
                return decoded
            } catch {
                throw DirectServiceError("弹幕服务返回了无法识别的数据。")
            }
        }
        throw DirectServiceError("弹幕服务暂时不可用，请稍后再试。")
    }

    private func makeRequest(
        path: String,
        query: [URLQueryItem],
        timestamp: Int64,
        bypassEdgeCache: Bool = false
    ) throws -> URLRequest {
        if usesServerSignedRelay, let relayHost = resolvedRelayHost {
            var parts = URLComponents(string: "https://\(relayHost)" + path)
            parts?.queryItems = query.isEmpty ? nil : query
            guard let url = parts?.url else {
                throw DirectServiceError("弹幕加速服务地址无效。")
            }
            var request = URLRequest(url: url)
            if let relayKey {
                request.setValue(relayKey, forHTTPHeaderField: "X-Doki-Relay-Key")
            }
            if bypassEdgeCache {
                request.setValue("1", forHTTPHeaderField: "X-Doki-No-Cache")
            }
            return request
        }

        var parts = URLComponents(string: "https://api.dandanplay.net" + path)
        parts?.queryItems = query.isEmpty ? nil : query
        guard let url = parts?.url else {
            throw DirectServiceError("弹幕服务地址无效。")
        }
        var request = URLRequest(url: url)
        request.setValue(appID, forHTTPHeaderField: "X-AppId")
        request.setValue(String(timestamp), forHTTPHeaderField: "X-Timestamp")
        request.setValue(
            Self.signature(appID: appID, timestamp: timestamp, path: path, secret: secret),
            forHTTPHeaderField: "X-Signature"
        )
        return request
    }

    private func sendWithRetry(_ request: URLRequest) async throws -> DirectResponse {
        do {
            return try await http.send(request, maxBytes: 12 * 1024 * 1024)
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as DirectServiceError where error.status == nil {
            try? await Task.sleep(for: .milliseconds(250))
            return try await http.send(request, maxBytes: 12 * 1024 * 1024)
        }
    }

    /// dandanplay serves comments through a short-lived redirect to its
    /// aggregation hosts (currently `cas2.dandanplay.net`). `DirectHTTP`
    /// deliberately refuses automatic redirects so service credentials are
    /// never forwarded to a third-party origin. Follow only explicit HTTPS
    /// redirects inside dandanplay's own domain, and build a clean request for
    /// the target: the redirect carries its own signed query, so AppId and
    /// signature headers must not travel with it.
    private func sendFollowingRedirects(_ request: URLRequest) async throws -> DirectResponse {
        var current = request
        var visited = Set<String>()
        var redirectsRemaining = 3
        while true {
            let response = try await sendWithRetry(current)
            guard [301, 302, 303, 307, 308].contains(response.status) else {
                return response
            }
            guard let location = response.headers["location"],
                  let target = URL(string: location, relativeTo: response.url)?.absoluteURL,
                  Self.isTrustedRedirectURL(target) else {
                throw DirectServiceError("弹幕服务返回了不受信任的跳转地址。", status: response.status)
            }
            guard visited.insert(target.absoluteString).inserted else {
                throw DirectServiceError("弹幕服务出现了循环跳转。", status: response.status)
            }
            guard redirectsRemaining > 0 else {
                throw DirectServiceError("弹幕服务跳转次数过多。", status: response.status)
            }
            redirectsRemaining -= 1
            var next = URLRequest(url: target)
            next.httpMethod = "GET"
            next.timeoutInterval = current.timeoutInterval
            next.setValue(DokiClientIdentity.clientUserAgent, forHTTPHeaderField: "User-Agent")
            current = next
        }
    }

    private static func isTrustedRedirectURL(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https",
              url.user == nil,
              url.password == nil,
              let host = url.host?.lowercased(),
              host == "dandanplay.net" || host.hasSuffix(".dandanplay.net") else {
            return false
        }
        return url.port == nil || url.port == 443
    }

    private func pageKey(path: String, query: [URLQueryItem]) -> String {
        let suffix = query
            .sorted { $0.name < $1.name }
            .map { "\($0.name)=\($0.value ?? "")" }
            .joined(separator: "&")
        return "page:\(path)?\(suffix)"
    }

    private static func serverDate(from value: String?) -> Date? {
        guard let value else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        return formatter.date(from: value)
    }

    // MARK: - Parsing

    static func normalize(_ comments: [DanmakuRawComment]) -> [DirectDanmakuComment] {
        var seen = Set<Int64>()
        return comments.prefix(50000).compactMap { raw in
            let fields = raw.p.split(separator: ",", omittingEmptySubsequences: false)
            guard raw.cid > 0, seen.insert(raw.cid).inserted, fields.count >= 3,
                  let time = Double(fields[0]), time.isFinite, (0...604800).contains(time),
                  let mode = Int(fields[1]), [1, 4, 5].contains(mode),
                  let color = UInt32(fields[2]), color <= 0xFFFFFF,
                  !raw.m.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            let sender = fields.count >= 4 ? String(fields[3]) : ""
            return DirectDanmakuComment(
                id: String(raw.cid),
                seconds: time,
                mode: mode,
                color: color,
                text: String(raw.m.prefix(200)),
                service: DirectDanmakuService(sender: sender)
            )
        }.sorted { $0.seconds == $1.seconds ? $0.id < $1.id : $0.seconds < $1.seconds }
    }
}

/// Normalizes episode titles for exact comparison. dandanplay titles often
/// carry a "第18话" prefix that Bangumi names do not; full-width punctuation
/// and spacing also vary between sources.
public enum DanmakuEpisodeTitle {
    public static func normalize(_ title: String) -> String {
        var value = title.trimmingCharacters(in: .whitespacesAndNewlines)
        value = value.replacingOccurrences(
            of: #"^第\s*[0-9]+(?:\.[0-9]+)?\s*[话話集回]\s*"#,
            with: "",
            options: .regularExpression
        )
        // Convert only full-width ASCII, matching the reference implementation.
        // Foundation's `.fullwidthToHalfwidth` also converts katakana, which
        // would make Japanese episode titles fail to compare.
        let halfwidth = String.UnicodeScalarView(value.unicodeScalars.map { scalar -> Unicode.Scalar in
            if scalar.value >= 0xFF01, scalar.value <= 0xFF5E,
               let converted = Unicode.Scalar(scalar.value - 0xFEE0) {
                return converted
            }
            return scalar
        })
        return String(halfwidth)
            .lowercased()
            .filter { !$0.isWhitespace }
    }
}

private struct DanmakuResponseStatus: Decodable {
    let success: Bool?
    let errorCode: Int?
    let errorMessage: String?
}

private struct DanmakuEpisodeEntry: Decodable, Sendable {
    let episodeId: Int64
    let episodeTitle: String
    let episodeNumber: String?
}

private struct DanmakuAnime: Decodable, Sendable {
    let animeId: Int?
    let animeTitle: String
    let episodes: [DanmakuEpisodeEntry]
}

private struct DanmakuBangumiResponse: Decodable, Sendable {
    let bangumi: DanmakuAnime?
}

private struct DanmakuSeasonItem: Decodable, Sendable {
    let animeId: Int
    let animeTitle: String
}

private struct DanmakuSeasonResponse: Decodable, Sendable {
    let bangumiList: [DanmakuSeasonItem]
}

private struct DanmakuSearchResponse: Decodable, Sendable {
    let animes: [DanmakuAnime]
}

struct DanmakuRawComment: Decodable, Sendable {
    let cid: Int64
    let p: String
    let m: String
}

private struct DanmakuCommentsResponse: Decodable {
    let comments: [DanmakuRawComment]
}
