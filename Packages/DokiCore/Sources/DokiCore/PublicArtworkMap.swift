import Foundation

/// Public data only. No application credential is read or sent to this map or CDN.
public struct MappedArtwork: Sendable, Hashable {
    public let subjectID: Int
    public let mediaType: String
    public let mediaID: Int
    public let backdropPath: String?
    public let logoPath: String?
    public let logoAspect: Double?
    public let manual: Bool
    public var stillReferences: [String] = []
    public var episodeMapping: String? = nil
    public var backdropURL: URL? { backdropPath.flatMap { URL(string: "https://image.tmdb.org/t/p/w1280\($0)") } }
    public var logoURL: URL? { logoPath.flatMap { URL(string: "https://image.tmdb.org/t/p/w500\($0)") } }
}

public enum ArtworkMapParser {
    private static let headerPrefix = Data("# bangumi-tmdb-map v1".utf8)

    public static func imagePath(_ value: String) -> String? {
        guard value.range(of: #"^/[A-Za-z0-9_-]+\.(jpg|png|webp)$"#, options: .regularExpression) != nil else { return nil }
        return value
    }

    static func parseLine(_ line: Substring) -> (Int, MappedArtwork)? {
        guard !line.hasPrefix("#") else { return nil }
        let trimmed = line.last == "\r" ? line.dropLast() : line
        let columns = trimmed.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
        guard columns.count >= 5, let subjectID = Int(columns[0]), subjectID > 0 else { return nil }
        let ref = columns[1].split(separator: "/")
        // Confirmed absence is retained; it is not a cue to guess another season.
        if ref.isEmpty, columns[4] == "manual" {
            return (subjectID, MappedArtwork(subjectID: subjectID, mediaType: "tv", mediaID: 0, backdropPath: nil, logoPath: nil, logoAspect: nil, manual: true))
        }
        guard ref.count == 2, ["tv", "movie", "collection"].contains(String(ref[0])), let mediaID = Int(ref[1]), mediaID > 0 else { return nil }
        var logos: [String: (String, Double)] = [:]; var original = "ja"
        if columns.count > 6 {
            for token in columns[6].split(separator: " ") {
                let pair = token.split(separator: "=", maxSplits: 1)
                guard pair.count == 2 else { continue }
                if pair[0] == "o" { original = String(pair[1]); continue }
                let value = pair[1].split(separator: ":")
                if value.count == 2, let path = imagePath(String(value[0])), let ratio = Double(value[1]), ratio.isFinite, (0.2...15).contains(ratio) {
                    logos[String(pair[0])] = (path, ratio)
                }
            }
        }
        let logo = logos["zh"] ?? logos[original] ?? logos["en"]
        var mapped = MappedArtwork(
            subjectID: subjectID,
            mediaType: String(ref[0]),
            mediaID: mediaID,
            backdropPath: imagePath(columns[2]),
            logoPath: logo?.0,
            logoAspect: logo?.1,
            manual: columns[4] == "manual"
        )
        mapped.stillReferences = columns[3].split(separator: " ").map(String.init)
        mapped.episodeMapping = columns.count > 5 ? columns[5] : nil
        return (subjectID, mapped)
    }

    public static func parse(_ text: String) throws -> [Int: MappedArtwork] {
        guard text.hasPrefix("# bangumi-tmdb-map v1"), text.utf8.count <= 16 * 1024 * 1024 else { throw CatalogError.unavailable }
        var result: [Int: MappedArtwork] = [:]
        for line in text.split(separator: "\n") {
            if let (id, mapped) = parseLine(line) {
                result[id] = mapped
            }
        }
        guard !result.isEmpty else { throw CatalogError.unavailable }
        return result
    }

    static func hasValidHeader(_ data: Data) -> Bool {
        data.count <= 16 * 1024 * 1024 && data.count >= headerPrefix.count && data.prefix(headerPrefix.count) == headerPrefix
    }
}

/// Compact byte-offset index matching izuko's TmdbSubjectMapIndex:
/// scans only the leading subject ID bytes on load (~5 ms for 20k+ rows) and
/// regex-parses only the single matched line on lookup.
struct ArtworkMapIndex: Sendable {
    static let empty = ArtworkMapIndex(data: Data(), ids: [], starts: [], ends: [], bgmIDsByTMDB: [:])

    private let data: Data
    private let ids: [Int]
    private let starts: [Int]
    private let ends: [Int]
    private let bgmIDsByTMDB: [String: [Int]]

    var count: Int { ids.count }
    var isEmpty: Bool { ids.isEmpty }

    private init(data: Data, ids: [Int], starts: [Int], ends: [Int], bgmIDsByTMDB: [String: [Int]]) {
        self.data = data
        self.ids = ids
        self.starts = starts
        self.ends = ends
        self.bgmIDsByTMDB = bgmIDsByTMDB
    }

    func entry(for id: Int) -> MappedArtwork? {
        guard !ids.isEmpty else { return nil }
        var low = 0
        var high = ids.count - 1
        while low <= high {
            let mid = low + (high - low) / 2
            let current = ids[mid]
            if current == id {
                let start = starts[mid]
                let end = ends[mid]
                guard start < end,
                      let line = String(data: data[start..<end], encoding: .utf8) else { return nil }
                return ArtworkMapParser.parseLine(line[...])?.1
            } else if current < id {
                low = mid + 1
            } else {
                high = mid - 1
            }
        }
        return nil
    }

    /// Ascending, deduplicated Bangumi subject IDs mapped to a TMDB `tv` or `movie` work.
    func lookupBangumiIDs(mediaType: String, mediaID: Int) -> [Int] {
        guard mediaID > 0 else { return [] }
        return bgmIDsByTMDB["\(mediaType.lowercased()):\(mediaID)"] ?? []
    }

    static func build(from data: Data) throws -> ArtworkMapIndex {
        guard ArtworkMapParser.hasValidHeader(data) else { throw CatalogError.unavailable }
        let newline: UInt8 = 0x0A
        let carriageReturn: UInt8 = 0x0D
        let tab: UInt8 = 0x09

        struct RawRow {
            let id: Int
            let order: Int
            let start: Int
            let end: Int
            let tmdbKey: String?
        }

        var rows: [RawRow] = []
        rows.reserveCapacity(24_000)

        data.withUnsafeBytes { rawBuffer in
            guard let base = rawBuffer.bindMemory(to: UInt8.self).baseAddress else { return }
            let count = rawBuffer.count
            var pos = 0
            var order = 0
            while pos < count {
                let lineStart = pos
                var lineEnd = pos
                while lineEnd < count && base[lineEnd] != newline {
                    lineEnd += 1
                }
                pos = lineEnd + 1
                var trimmedEnd = lineEnd
                if trimmedEnd > lineStart && base[trimmedEnd - 1] == carriageReturn {
                    trimmedEnd -= 1
                }
                // Parse leading positive integer subject ID up to tab.
                var idx = lineStart
                var idValue = 0
                var hasDigit = false
                var valid = true
                while idx < trimmedEnd && base[idx] != tab {
                    let byte = base[idx]
                    if byte < 0x30 || byte > 0x39 {
                        valid = false
                        break
                    }
                    let digit = Int(byte - 0x30)
                    if idValue > (Int.max - digit) / 10 {
                        valid = false
                        break
                    }
                    idValue = idValue * 10 + digit
                    hasDigit = true
                    idx += 1
                }
                if valid && hasDigit && idValue > 0 && idx < trimmedEnd && base[idx] == tab {
                    var tmdbKey: String?
                    let refStart = idx + 1
                    var refEnd = refStart
                    while refEnd < trimmedEnd && base[refEnd] != tab {
                        refEnd += 1
                    }
                    if refEnd > refStart {
                        let tvPrefix: (UInt8, UInt8, UInt8) = (0x74, 0x76, 0x2F)   // tv/
                        let moviePrefix: (UInt8, UInt8, UInt8, UInt8, UInt8, UInt8) = (0x6D, 0x6F, 0x76, 0x69, 0x65, 0x2F) // movie/
                        var mediaTypeLength = 0
                        if refEnd - refStart > 3,
                           base[refStart] == tvPrefix.0, base[refStart + 1] == tvPrefix.1, base[refStart + 2] == tvPrefix.2 {
                            mediaTypeLength = 3
                        } else if refEnd - refStart > 6,
                                  base[refStart] == moviePrefix.0, base[refStart + 1] == moviePrefix.1,
                                  base[refStart + 2] == moviePrefix.2, base[refStart + 3] == moviePrefix.3,
                                  base[refStart + 4] == moviePrefix.4, base[refStart + 5] == moviePrefix.5 {
                            mediaTypeLength = 6
                        }
                        if mediaTypeLength > 0 {
                            var mediaID = 0
                            var refValid = true
                            var refIndex = refStart + mediaTypeLength
                            let digitStart = refIndex
                            while refIndex < refEnd {
                                let byte = base[refIndex]
                                guard byte >= 0x30, byte <= 0x39 else { refValid = false; break }
                                let digit = Int(byte - 0x30)
                                if mediaID > (Int.max - digit) / 10 { refValid = false; break }
                                mediaID = mediaID * 10 + digit
                                refIndex += 1
                            }
                            // parseLine requires at least five columns (four tabs).
                            var tabs = 0
                            var tabIndex = refEnd
                            while tabIndex < trimmedEnd {
                                if base[tabIndex] == tab { tabs += 1 }
                                tabIndex += 1
                            }
                            if refValid, refIndex > digitStart, mediaID > 0, tabs >= 3 {
                                let mediaType = mediaTypeLength == 3 ? "tv" : "movie"
                                tmdbKey = "\(mediaType):\(mediaID)"
                            }
                        }
                    }
                    rows.append(RawRow(id: idValue, order: order, start: lineStart, end: trimmedEnd, tmdbKey: tmdbKey))
                    order += 1
                }
            }
        }

        guard !rows.isEmpty else { throw CatalogError.unavailable }
        rows.sort { lhs, rhs in
            if lhs.id != rhs.id { return lhs.id < rhs.id }
            return lhs.order < rhs.order
        }

        var ids: [Int] = []
        var starts: [Int] = []
        var ends: [Int] = []
        var tmdbKeys: [String?] = []
        ids.reserveCapacity(rows.count)
        starts.reserveCapacity(rows.count)
        ends.reserveCapacity(rows.count)
        tmdbKeys.reserveCapacity(rows.count)

        for row in rows {
            if let lastID = ids.last, lastID == row.id {
                starts[starts.count - 1] = row.start
                ends[ends.count - 1] = row.end
                tmdbKeys[tmdbKeys.count - 1] = row.tmdbKey
            } else {
                ids.append(row.id)
                starts.append(row.start)
                ends.append(row.end)
                tmdbKeys.append(row.tmdbKey)
            }
        }
        var bgmIDsByTMDB: [String: [Int]] = [:]
        bgmIDsByTMDB.reserveCapacity(ids.count)
        for index in ids.indices {
            guard let key = tmdbKeys[index] else { continue }
            bgmIDsByTMDB[key, default: []].append(ids[index])
        }
        for key in bgmIDsByTMDB.keys {
            bgmIDsByTMDB[key]?.sort()
        }
        return ArtworkMapIndex(data: data, ids: ids, starts: starts, ends: ends, bgmIDsByTMDB: bgmIDsByTMDB)
    }
}

public actor PublicArtworkMap {
    public static let shared = PublicArtworkMap()
    /// Fixed public-data endpoints (izuko GitHubFileSources order + cdn.jsdelivr.net),
    /// never user cookies or application tokens.
    public static let sources: [URL] = [
        "https://cdn.jsdelivr.net/gh/GrahamZen/bangumi-tmdb-map@main/map/bgm-tmdb.tsv",
        "https://testingcf.jsdelivr.net/gh/GrahamZen/bangumi-tmdb-map@main/map/bgm-tmdb.tsv",
        "https://gcore.jsdelivr.net/gh/GrahamZen/bangumi-tmdb-map@main/map/bgm-tmdb.tsv",
        "https://raw.githubusercontent.com/GrahamZen/bangumi-tmdb-map/main/map/bgm-tmdb.tsv"
    ].compactMap(URL.init(string:))

    /// Cold install wait cap (matches izuko `FIRST_DOWNLOAD_WAIT = 3.seconds`) so
    /// slow map CDNs never stall title logo / hero resolution for 12+ seconds.
    static let initialWaitSeconds: TimeInterval = 3.0

    private var index = ArtworkMapIndex.empty
    private var parsedCache: [Int: MappedArtwork] = [:]
    private var checkedAt: Date = .distantPast
    private var retryAfter: Date = .distantPast
    private var failureCount = 0
    private var loadedDisk = false
    private var pending: Task<Void, Never>?
    private let cacheURL: URL
    private let sources: [URL]
    private let fetch: @Sendable (URL) async throws -> Data
    private let now: @Sendable () -> Date
    private let waitLimitSeconds: TimeInterval

    public init() {
        let cacheURL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("doki-public-artwork-v1.tsv")
        self.init(cacheURL: cacheURL)
    }

    init(cacheURL: URL) {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 10
        config.timeoutIntervalForResource = 45
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        let session = URLSession(configuration: config, delegate: MapRedirectPolicy(), delegateQueue: nil)
        self.init(cacheURL: cacheURL, sources: Self.sources, fetch: { url in
            let (data, response) = try await session.data(from: url)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200,
                  data.count <= 16 * 1024 * 1024 else { throw CatalogError.unavailable }
            return data
        })
    }

    init(cacheURL: URL, sources: [URL], fetch: @escaping @Sendable (URL) async throws -> Data,
         now: @escaping @Sendable () -> Date = { Date() },
         initialWaitSeconds: TimeInterval = PublicArtworkMap.initialWaitSeconds) {
        self.cacheURL = cacheURL
        self.sources = sources
        self.fetch = fetch
        self.now = now
        self.waitLimitSeconds = max(0.01, initialWaitSeconds)
    }

    private func loadDiskIfNeeded() {
        guard !loadedDisk else { return }
        loadedDisk = true
        if let data = try? Data(contentsOf: cacheURL),
           let disk = try? ArtworkMapIndex.build(from: data) {
            index = disk
            parsedCache.removeAll(keepingCapacity: true)
            checkedAt = (try? cacheURL.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
        }
    }

    private func resolvedEntry(_ id: Int) -> MappedArtwork? {
        if let hit = parsedCache[id] { return hit }
        guard let parsed = index.entry(for: id) else { return nil }
        if parsedCache.count >= 1024 { parsedCache.removeAll(keepingCapacity: true) }
        parsedCache[id] = parsed
        return parsed
    }

    /// Starts loading/refreshing the public map in the background without awaiting completion.
    public func warmUp() {
        loadDiskIfNeeded()
        guard now().timeIntervalSince(checkedAt) >= 6 * 3600,
              now() >= retryAfter,
              pending == nil else { return }
        pending = Task { await self.refresh() }
    }

    public func lookup(_ id: Int) async -> MappedArtwork? {
        loadDiskIfNeeded()
        if now().timeIntervalSince(checkedAt) < 6 * 3600 { return resolvedEntry(id) }
        // A cold install should not re-download a 16 MB table on every lookup
        // while the CDNs are down.
        if now() < retryAfter { return resolvedEntry(id) }
        if pending == nil {
            pending = Task { await self.refresh() }
        }
        // A stale but valid local table is immediately usable.
        if !index.isEmpty { return resolvedEntry(id) }
        // Cold install without a local table waits at most `initialWaitSeconds` (3s);
        // the download keeps running in the background to populate disk cache.
        if let task = pending {
            await Self.awaitTask(task, timeoutSeconds: waitLimitSeconds)
        }
        return resolvedEntry(id)
    }

    /// Reverse lookup used by TMDB anime search / trending fallbacks to map a
    /// TMDB `tv`/`movie` work back to its Bangumi subject IDs.
    public func lookupBangumiIDs(mediaType: String, mediaID: Int) async -> [Int] {
        loadDiskIfNeeded()
        if now().timeIntervalSince(checkedAt) < 6 * 3600 {
            return index.lookupBangumiIDs(mediaType: mediaType, mediaID: mediaID)
        }
        if now() < retryAfter {
            return index.lookupBangumiIDs(mediaType: mediaType, mediaID: mediaID)
        }
        if pending == nil {
            pending = Task { await self.refresh() }
        }
        if !index.isEmpty {
            return index.lookupBangumiIDs(mediaType: mediaType, mediaID: mediaID)
        }
        if let task = pending {
            await Self.awaitTask(task, timeoutSeconds: waitLimitSeconds)
        }
        return index.lookupBangumiIDs(mediaType: mediaType, mediaID: mediaID)
    }

    private nonisolated static func awaitTask(_ task: Task<Void, Never>, timeoutSeconds: TimeInterval) async {
        let gate = WaitGate()
        await withCheckedContinuation { continuation in
            let waiter = Task {
                _ = await task.value
                gate.resolve(continuation)
            }
            Task {
                try? await Task.sleep(for: .milliseconds(max(10, Int(timeoutSeconds * 1000))))
                waiter.cancel()
                gate.resolve(continuation)
            }
        }
    }

    private func refresh() async {
        defer { pending = nil }
        let sources = sources, fetch = fetch, minimumCount = index.count / 2
        // Indexing and disk IO stay off the actor used by concurrent lookups.
        let download = Task.detached(priority: .utility) {
            try await withThrowingTaskGroup(of: (Data, ArtworkMapIndex).self) { group in
                for (index, url) in sources.enumerated() {
                    group.addTask {
                        if index > 0 { try await Task.sleep(for: .milliseconds(1500 * index)) }
                        let data = try await fetch(url)
                        try Task.checkCancellation()
                        let built = try ArtworkMapIndex.build(from: data)
                        // Reject truncated/ancient CDN tables without erasing local matches.
                        guard built.count >= minimumCount else { throw CatalogError.unavailable }
                        return (data, built)
                    }
                }
                defer { group.cancelAll() }
                while !group.isEmpty {
                    do {
                        if let result = try await group.next() { return result }
                    } catch {
                        if Task.isCancelled { throw CancellationError() }
                    }
                }
                throw CatalogError.unavailable
            }
        }
        do {
            let (data, built) = try await download.value
            index = built
            parsedCache.removeAll(keepingCapacity: true)
            checkedAt = now()
            failureCount = 0
            retryAfter = .distantPast
            let cacheURL = cacheURL
            await Task.detached(priority: .utility) {
                try? FileManager.default.createDirectory(at: cacheURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? data.write(to: cacheURL, options: .atomic)
            }.value
        } catch {
            failureCount += 1
            let delay = min(3600, 60 * pow(2, Double(min(failureCount - 1, 6))))
            retryAfter = now().addingTimeInterval(delay)
            checkedAt = now().addingTimeInterval(-6 * 3600)
        }
    }
}

private final class WaitGate: @unchecked Sendable {
    private let lock = NSLock()
    private var resolved = false
    func resolve(_ continuation: CheckedContinuation<Void, Never>) {
        let shouldResume = lock.withLock {
            guard !resolved else { return false }
            resolved = true
            return true
        }
        if shouldResume { continuation.resume() }
    }
}

private final class MapRedirectPolicy: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) { completionHandler(nil) }
}
