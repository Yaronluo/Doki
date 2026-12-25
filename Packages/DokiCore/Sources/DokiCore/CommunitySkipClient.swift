import Foundation

/// Normalized raw skip interval returned by community databases (TheIntroDB v4 / AniSkip v2).
public struct CommunitySkipEntry: Codable, Sendable, Hashable {
    public enum Kind: String, Codable, Sendable, Hashable {
        case recap
        case intro
        case outro
        case preview
    }

    public enum Provider: String, Codable, Sendable, Hashable {
        case theIntroDB
        case aniSkip
    }

    public let kind: Kind
    public let startTime: Double
    /// `nil` means "until the end of the episode" (e.g. TheIntroDB `preview` or open-ended credits).
    public let endTime: Double?
    public let provider: Provider
    public let referenceDuration: Double?
    public let confidence: Double

    public init(
        kind: Kind,
        startTime: Double,
        endTime: Double?,
        provider: Provider,
        referenceDuration: Double? = nil,
        confidence: Double = 0.9
    ) {
        self.kind = kind
        self.startTime = max(0, startTime.isFinite ? startTime : 0)
        self.endTime = endTime.flatMap { $0.isFinite ? max(0, $0) : nil }
        self.provider = provider
        self.referenceDuration = referenceDuration.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
        self.confidence = min(max(confidence, 0), 1)
    }
}

/// Fetches and caches community intro/outro/recap/preview timestamps from TheIntroDB v4
/// and AniSkip v2 (via ARM v2 TMDB→MAL season mapping).
///
/// Always bounded by short network timeouts (≤ 4.5 s) and never blocks video startup.
public actor CommunitySkipClient {
    public static let shared = CommunitySkipClient()

    private let session: URLSession
    private let cache: SimpleDiskCache
    private var memoryEntries: [String: CachedSkipBundle] = [:]
    private var memoryMALMap: [Int: CachedMALSeasons] = [:]

    private static let positiveTTL: TimeInterval = 24 * 60 * 60
    private static let negativeTTL: TimeInterval = 6 * 60 * 60
    private static let malMapTTL: TimeInterval = 14 * 24 * 60 * 60
    private static let requestTimeout: TimeInterval = 4.5

    private struct CachedSkipBundle: Codable, Sendable {
        let fetchedAt: Date
        let entries: [CommunitySkipEntry]
    }

    private struct CachedMALSeasons: Codable, Sendable {
        let fetchedAt: Date
        /// Keyed by TMDB season number -> MyAnimeList anime ID.
        let malIDBySeason: [Int: Int]
    }

    public init(session: URLSession? = nil, cacheSubdirectory: String = "skip-segments-v1") {
        if let session {
            self.session = session
        } else {
            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForRequest = Self.requestTimeout
            config.timeoutIntervalForResource = Self.requestTimeout + 1.5
            config.waitsForConnectivity = false
            self.session = URLSession(configuration: config)
        }
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        self.cache = SimpleDiskCache(root: base.appendingPathComponent("Doki/\(cacheSubdirectory)", isDirectory: true))
    }

    /// Queries TheIntroDB v4 first (zero extra ID mapping) and falls back to AniSkip v2
    /// (via ARM v2 TMDB→MAL season lookup) when either intro or outro is missing.
    public func fetchSegments(
        identity: TMDBEpisodeIdentity,
        episodeDuration: Double
    ) async -> [CommunitySkipEntry] {
        guard !identity.isMovie, identity.tmdbID > 0, identity.season >= 0, identity.episode > 0 else {
            return []
        }

        let cacheKey = "skip:tv:\(identity.tmdbID):s\(identity.season):e\(identity.episode)"
        if let cached = readCachedBundle(key: cacheKey) {
            return cached
        }

        // 1. Primary: TheIntroDB v4 (uses TMDB ID + season + episode directly).
        var entries = await fetchTheIntroDB(
            tmdbID: identity.tmdbID,
            season: identity.season,
            episode: identity.episode
        )

        let hasIntro = entries.contains { $0.kind == .intro }
        let hasOutro = entries.contains { $0.kind == .outro }

        // 2. Supplement: AniSkip v2 (anime-specific coverage, fills gaps & old/seasonal shows).
        if !hasIntro || !hasOutro {
            if let malID = await resolveMALID(tmdbID: identity.tmdbID, season: identity.season) {
                let aniSkipEntries = await fetchAniSkip(
                    malID: malID,
                    episode: identity.episode,
                    episodeDuration: episodeDuration
                )
                for entry in aniSkipEntries {
                    if !entries.contains(where: { $0.kind == entry.kind }) {
                        entries.append(entry)
                    }
                }
            }
        }

        writeCachedBundle(key: cacheKey, entries: entries)
        return entries
    }

    // MARK: - TheIntroDB v4

    private func fetchTheIntroDB(tmdbID: Int, season: Int, episode: Int) async -> [CommunitySkipEntry] {
        let query = "tmdb_id=\(tmdbID)&season=\(season)&episode=\(episode)"
        let directURL = URL(string: "https://api.theintrodb.org/v4/media?\(query)")!
        let relayURL = Self.relayURL(path: "/skip/theintrodb/v4/media", query: query)
        guard let data = await fetchJSONWithRelayFallback(relayURL: relayURL, directURL: directURL) else {
            return []
        }
        return Self.parseTheIntroDBResponse(data)
    }

    /// Pure parser for TheIntroDB v4 JSON payloads (exposed for host unit tests).
    public static func parseTheIntroDBResponse(_ data: Data) -> [CommunitySkipEntry] {
        struct RawSpan: Decodable {
            let start_ms: Double?
            let end_ms: Double?
        }
        struct RawMedia: Decodable {
            let intro: [RawSpan]?
            let recap: [RawSpan]?
            let credits: [RawSpan]?
            let preview: [RawSpan]?
        }

        guard let decoded = try? JSONDecoder().decode(RawMedia.self, from: data) else {
            return []
        }

        var entries: [CommunitySkipEntry] = []

        func appendFirst(_ spans: [RawSpan]?, kind: CommunitySkipEntry.Kind) {
            guard let spans else { return }
            for span in spans {
                let start = (span.start_ms ?? 0) / 1000.0
                let end = span.end_ms.map { $0 / 1000.0 }
                if let end, end <= start + 5 { continue }
                entries.append(CommunitySkipEntry(
                    kind: kind,
                    startTime: start,
                    endTime: end,
                    provider: .theIntroDB,
                    referenceDuration: nil,
                    confidence: 0.92
                ))
                break
            }
        }

        appendFirst(decoded.recap, kind: .recap)
        appendFirst(decoded.intro, kind: .intro)
        appendFirst(decoded.credits, kind: .outro)
        appendFirst(decoded.preview, kind: .preview)
        return entries
    }

    // MARK: - ARM v2 (TMDB -> MAL)

    private func resolveMALID(tmdbID: Int, season: Int) async -> Int? {
        if let mem = memoryMALMap[tmdbID], Date.now.timeIntervalSince(mem.fetchedAt) < Self.malMapTTL {
            return mem.malIDBySeason[season]
        }
        let diskKey = "arm:tmdb:\(tmdbID)"
        if let raw = cache.read(diskKey),
           let stored = try? JSONDecoder().decode(CachedMALSeasons.self, from: raw),
           Date.now.timeIntervalSince(stored.fetchedAt) < Self.malMapTTL {
            memoryMALMap[tmdbID] = stored
            return stored.malIDBySeason[season]
        }

        let query = "id=\(tmdbID)"
        let directURL = URL(string: "https://arm.haglund.dev/api/v2/themoviedb?\(query)")!
        let relayURL = Self.relayURL(path: "/skip/arm/v2/themoviedb", query: query)
        guard let data = await fetchJSONWithRelayFallback(relayURL: relayURL, directURL: directURL) else {
            return nil
        }

        let mapping = Self.parseARMSeasons(data)
        let record = CachedMALSeasons(fetchedAt: .now, malIDBySeason: mapping)
        memoryMALMap[tmdbID] = record
        cache.write(record, key: diskKey)
        return mapping[season]
    }

    /// Pure parser for ARM v2 `/api/v2/themoviedb` array responses (exposed for host unit tests).
    public static func parseARMSeasons(_ data: Data) -> [Int: Int] {
        struct Entry: Decodable {
            let myanimelist: Int?
            let media: String?
            let themoviedbSeason: Int?

            private enum CodingKeys: String, CodingKey {
                case myanimelist
                case media
                case themoviedbSeason = "themoviedb-season"
            }
        }

        guard let entries = try? JSONDecoder().decode([Entry].self, from: data) else {
            return [:]
        }

        var result: [Int: Int] = [:]
        for item in entries {
            guard let mal = item.myanimelist, mal > 0 else { continue }
            let season = item.themoviedbSeason ?? 1
            // Prefer TV entries over OVA/Special when multiple rows map to the same TMDB season.
            let isTV = item.media?.uppercased() == "TV"
            if result[season] == nil || isTV {
                result[season] = mal
            }
        }
        return result
    }

    // MARK: - AniSkip v2

    private func fetchAniSkip(
        malID: Int,
        episode: Int,
        episodeDuration: Double
    ) async -> [CommunitySkipEntry] {
        // Always pass episodeLength=0 so AniSkip returns all crowdsourced timestamps along with
        // their reference episodeLength; we pick the closest duration match locally.
        let query = "types[]=op&types[]=ed&types[]=mixed-op&types[]=mixed-ed&types[]=recap&episodeLength=0"
        let directURL = URL(string: "https://api.aniskip.com/v2/skip-times/\(malID)/\(episode)?\(query)")!
        let relayURL = Self.relayURL(path: "/skip/aniskip/v2/skip-times/\(malID)/\(episode)", query: query)
        guard let data = await fetchJSONWithRelayFallback(relayURL: relayURL, directURL: directURL) else {
            return []
        }
        return Self.parseAniSkipResponse(data, actualDuration: episodeDuration)
    }

    /// Pure parser for AniSkip v2 `/v2/skip-times` JSON responses (exposed for host unit tests).
    public static func parseAniSkipResponse(_ data: Data, actualDuration: Double) -> [CommunitySkipEntry] {
        struct Interval: Decodable {
            let startTime: Double
            let endTime: Double
        }
        struct Item: Decodable {
            let interval: Interval
            let skipType: String
            let episodeLength: Double?
        }
        struct Payload: Decodable {
            let found: Bool?
            let results: [Item]?
        }

        guard let decoded = try? JSONDecoder().decode(Payload.self, from: data),
              decoded.found != false,
              let results = decoded.results, !results.isEmpty else {
            return []
        }

        var grouped: [CommunitySkipEntry.Kind: [CommunitySkipEntry]] = [:]
        for item in results {
            let start = item.interval.startTime
            let end = item.interval.endTime
            guard start.isFinite, end.isFinite, end - start >= 10 else { continue }
            let kind: CommunitySkipEntry.Kind
            let isMixed: Bool
            switch item.skipType.lowercased() {
            case "op":
                kind = .intro; isMixed = false
            case "mixed-op":
                kind = .intro; isMixed = true
            case "ed":
                kind = .outro; isMixed = false
            case "mixed-ed":
                kind = .outro; isMixed = true
            case "recap":
                kind = .recap; isMixed = false
            default:
                continue
            }
            let entry = CommunitySkipEntry(
                kind: kind,
                startTime: start,
                endTime: end,
                provider: .aniSkip,
                referenceDuration: item.episodeLength,
                confidence: isMixed ? 0.78 : 0.88
            )
            grouped[kind, default: []].append(entry)
        }

        var winners: [CommunitySkipEntry] = []
        for (_, candidates) in grouped {
            let best = candidates.min { lhs, rhs in
                if actualDuration > 60 {
                    let lDiff = lhs.referenceDuration.map { abs($0 - actualDuration) } ?? 999
                    let rDiff = rhs.referenceDuration.map { abs($0 - actualDuration) } ?? 999
                    if abs(lDiff - rDiff) > 2 {
                        return lDiff < rDiff
                    }
                }
                return lhs.confidence > rhs.confidence
            }
            if let best { winners.append(best) }
        }
        return winners.sorted { $0.startTime < $1.startTime }
    }

    // MARK: - Transport & Cache Helpers

    private static func relayURL(path: String, query: String) -> URL? {
        guard let host = TMDBImageRoute.relayHost else { return nil }
        return URL(string: "https://\(host)\(path)?\(query)")
    }

    private func fetchJSONWithRelayFallback(relayURL: URL?, directURL: URL) async -> Data? {
        if let relayURL {
            var request = URLRequest(url: relayURL)
            request.timeoutInterval = Self.requestTimeout
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            if let key = TMDBImageRoute.relayAccessKey {
                request.setValue(key, forHTTPHeaderField: "x-doki-relay-key")
            }
            if let data = await performJSONRequest(request) {
                return data
            }
        }
        var direct = URLRequest(url: directURL)
        direct.timeoutInterval = Self.requestTimeout
        direct.setValue("application/json", forHTTPHeaderField: "Accept")
        return await performJSONRequest(direct)
    }

    private func performJSONRequest(_ request: URLRequest) async -> Data? {
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse,
                  (200..<300).contains(http.statusCode),
                  !data.isEmpty else {
                return nil
            }
            return data
        } catch {
            return nil
        }
    }

    private func readCachedBundle(key: String) -> [CommunitySkipEntry]? {
        if let mem = memoryEntries[key] {
            let ttl = mem.entries.isEmpty ? Self.negativeTTL : Self.positiveTTL
            if Date.now.timeIntervalSince(mem.fetchedAt) < ttl {
                return mem.entries
            }
        }
        if let raw = cache.read(key),
           let stored = try? JSONDecoder().decode(CachedSkipBundle.self, from: raw) {
            let ttl = stored.entries.isEmpty ? Self.negativeTTL : Self.positiveTTL
            if Date.now.timeIntervalSince(stored.fetchedAt) < ttl {
                memoryEntries[key] = stored
                return stored.entries
            }
        }
        return nil
    }

    private func writeCachedBundle(key: String, entries: [CommunitySkipEntry]) {
        let bundle = CachedSkipBundle(fetchedAt: .now, entries: entries)
        memoryEntries[key] = bundle
        cache.write(bundle, key: key)
    }
}

/// Minimal thread-safe disk cache scoped to `CommunitySkipClient`.
private final class SimpleDiskCache: @unchecked Sendable {
    private let root: URL
    private let queue = DispatchQueue(label: "com.doki.community-skip-cache")

    init(root: URL) {
        self.root = root
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    func read(_ key: String) -> Data? {
        queue.sync {
            try? Data(contentsOf: root.appendingPathComponent(ResourceCache.digest(key)))
        }
    }

    func write<T: Encodable>(_ value: T, key: String) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        queue.async { [root] in
            try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            try? data.write(to: root.appendingPathComponent(ResourceCache.digest(key)), options: .atomic)
        }
    }
}
