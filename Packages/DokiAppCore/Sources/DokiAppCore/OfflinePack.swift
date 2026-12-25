import Foundation
import DokiCore
import DokiDanmaku
import DokiPlayback

/// On-disk offline episode pack (MP4 or de-advertised local HLS + danmaku timeline snapshot).
public struct OfflinePackManifest: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var subjectID: String
    public var subjectTitle: String
    public var episodeID: String
    public var episodeNumber: Int
    public var episodeSort: Double?
    public var episodeTitle: String
    public var mediaRelativePath: String
    public var danmakuRelativePath: String
    public var mediaKind: String
    public var durationSeconds: Double?
    public var byteCount: Int64
    public var createdAt: Date

    /// Canonical episode sort number for display (falls back to `episodeNumber` for older packs).
    public var displaySort: Double {
        if let episodeSort, episodeSort.isFinite, episodeSort >= 0 { return episodeSort }
        return Double(max(0, episodeNumber))
    }

    private enum CodingKeys: String, CodingKey {
        case id, subjectID, subjectTitle, episodeID, episodeNumber, episodeSort, episodeTitle
        case mediaRelativePath, danmakuRelativePath, mediaKind, durationSeconds, byteCount, createdAt
    }

    public init(
        id: String,
        subjectID: String,
        subjectTitle: String,
        episodeID: String,
        episodeNumber: Int,
        episodeSort: Double? = nil,
        episodeTitle: String,
        mediaRelativePath: String = "video.mp4",
        danmakuRelativePath: String = "danmaku.json",
        mediaKind: String = "mp4",
        durationSeconds: Double? = nil,
        byteCount: Int64,
        createdAt: Date = .now
    ) {
        self.id = id
        self.subjectID = subjectID
        self.subjectTitle = subjectTitle
        self.episodeID = episodeID
        self.episodeNumber = episodeNumber
        self.episodeSort = episodeSort
        self.episodeTitle = episodeTitle
        self.mediaRelativePath = mediaRelativePath
        self.danmakuRelativePath = danmakuRelativePath
        self.mediaKind = mediaKind
        self.durationSeconds = durationSeconds
        self.byteCount = byteCount
        self.createdAt = createdAt
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        subjectID = try c.decode(String.self, forKey: .subjectID)
        subjectTitle = try c.decode(String.self, forKey: .subjectTitle)
        episodeID = try c.decode(String.self, forKey: .episodeID)
        episodeNumber = try c.decode(Int.self, forKey: .episodeNumber)
        episodeSort = try c.decodeIfPresent(Double.self, forKey: .episodeSort)
        episodeTitle = try c.decode(String.self, forKey: .episodeTitle)
        mediaRelativePath = try c.decode(String.self, forKey: .mediaRelativePath)
        danmakuRelativePath = try c.decode(String.self, forKey: .danmakuRelativePath)
        mediaKind = try c.decodeIfPresent(String.self, forKey: .mediaKind) ?? (
            mediaRelativePath.lowercased().hasSuffix(".m3u8") ? "hls" : "mp4"
        )
        durationSeconds = try c.decodeIfPresent(Double.self, forKey: .durationSeconds)
        byteCount = try c.decode(Int64.self, forKey: .byteCount)
        createdAt = try c.decode(Date.self, forKey: .createdAt)
    }
}

public struct OfflineDanmakuSnapshot: Codable, Sendable, Equatable {
    public var contentRevision: String
    public var items: [DanmakuItem]

    public init(contentRevision: String, items: [DanmakuItem]) {
        self.contentRevision = contentRevision
        self.items = items
    }

    public func makeTimeline() -> DanmakuTimeline {
        DanmakuTimeline(items: items, contentRevision: contentRevision, sourceConversion: .original)
    }

    public static func from(_ timeline: DanmakuTimeline) -> OfflineDanmakuSnapshot {
        OfflineDanmakuSnapshot(contentRevision: timeline.contentRevision, items: timeline.items)
    }
}

/// Application Support / OfflinePacks/<id>/ layout.
public final class OfflinePackStore: @unchecked Sendable {
    public static let demoPackID = "offline-demo-ep-01"
    public static let demoSubjectID = "offline-demo"
    public static let demoEpisodeID = "offline-demo-ep-01"

    public let rootURL: URL
    private let fileManager: FileManager
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    public init(rootURL: URL? = nil, fileManager: FileManager = .default) {
        self.fileManager = fileManager
        if let rootURL {
            self.rootURL = rootURL
        } else {
            let support = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? fileManager.temporaryDirectory
            self.rootURL = support.appendingPathComponent("Doki/OfflinePacks", isDirectory: true)
        }
        encoder.dateEncodingStrategy = .iso8601
        decoder.dateDecodingStrategy = .iso8601
        try? fileManager.createDirectory(at: self.rootURL, withIntermediateDirectories: true)
    }

    public static func sanitizedPackID(subjectID: String, episodeID: String) -> String {
        let raw = "offline-\(subjectID)-\(episodeID)"
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        return raw.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" }.map(String.init).joined()
    }

    public func list() -> [OfflinePackManifest] {
        guard let names = try? fileManager.contentsOfDirectory(atPath: rootURL.path) else { return [] }
        return names.compactMap { loadManifest(packID: $0) }
            .sorted { $0.createdAt > $1.createdAt }
    }

    public func loadManifest(packID: String) -> OfflinePackManifest? {
        guard !packID.hasSuffix(".tmp") else { return nil }
        let url = rootURL.appendingPathComponent(packID, isDirectory: true)
            .appendingPathComponent("manifest.json")
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? decoder.decode(OfflinePackManifest.self, from: data)
    }

    public func manifest(forEpisodeID episodeID: String) -> OfflinePackManifest? {
        list().first { $0.episodeID == episodeID }
    }

    public func mediaURL(for manifest: OfflinePackManifest) -> URL {
        rootURL.appendingPathComponent(manifest.id, isDirectory: true)
            .appendingPathComponent(manifest.mediaRelativePath)
    }

    public func loadDanmakuTimeline(for manifest: OfflinePackManifest) -> DanmakuTimeline? {
        let url = rootURL.appendingPathComponent(manifest.id, isDirectory: true)
            .appendingPathComponent(manifest.danmakuRelativePath)
        guard let data = try? Data(contentsOf: url),
              let snapshot = try? decoder.decode(OfflineDanmakuSnapshot.self, from: data) else {
            return nil
        }
        return snapshot.makeTimeline()
    }

    public func remove(packID: String) throws {
        let url = rootURL.appendingPathComponent(packID, isDirectory: true)
        if fileManager.fileExists(atPath: url.path) {
            try fileManager.removeItem(at: url)
        }
    }

    /// Copies DemoMedia MP4 + fixture danmaku into a deterministic demo pack.
    @discardableResult
    public func installDemoPack(demoMediaURL: URL) throws -> OfflinePackManifest {
        let packID = Self.demoPackID
        let packDir = rootURL.appendingPathComponent(packID, isDirectory: true)
        if fileManager.fileExists(atPath: packDir.path) {
            try fileManager.removeItem(at: packDir)
        }
        try fileManager.createDirectory(at: packDir, withIntermediateDirectories: true)

        let mediaDest = packDir.appendingPathComponent("video.mp4")
        try fileManager.copyItem(at: demoMediaURL, to: mediaDest)
        let attrs = try fileManager.attributesOfItem(atPath: mediaDest.path)
        let byteCount = (attrs[.size] as? NSNumber)?.int64Value ?? 0

        let snapshot = OfflineDanmakuSnapshot.from(DanmakuFixture.demoTimeline)
        let danmakuData = try encoder.encode(snapshot)
        try danmakuData.write(to: packDir.appendingPathComponent("danmaku.json"), options: .atomic)

        let manifest = OfflinePackManifest(
            id: packID,
            subjectID: Self.demoSubjectID,
            subjectTitle: "离线演示番",
            episodeID: Self.demoEpisodeID,
            episodeNumber: 1,
            episodeTitle: "DemoMedia 离线包",
            mediaRelativePath: "video.mp4",
            danmakuRelativePath: "danmaku.json",
            mediaKind: "mp4",
            durationSeconds: 18,
            byteCount: byteCount,
            createdAt: .now
        )
        let manifestData = try encoder.encode(manifest)
        try manifestData.write(to: packDir.appendingPathComponent("manifest.json"), options: .atomic)
        return manifest
    }

    /// Downloads an MP4 asset (or copies a local file URL) alongside a danmaku snapshot.
    @discardableResult
    public func installDownloadedMP4Pack(
        subjectID: String,
        episodeID: String,
        subjectTitle: String,
        episodeNumber: Int,
        episodeSort: Double? = nil,
        episodeTitle: String,
        sourceURL: URL,
        headers: [String: String] = [:],
        userAgent: String? = nil,
        durationSeconds: Double? = nil,
        danmakuTimeline: DanmakuTimeline,
        urlSession: URLSession = .shared,
        onProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> OfflinePackManifest {
        let packID = Self.sanitizedPackID(subjectID: subjectID, episodeID: episodeID)
        let stagingDir = rootURL.appendingPathComponent("\(packID).tmp", isDirectory: true)
        if fileManager.fileExists(atPath: stagingDir.path) {
            try fileManager.removeItem(at: stagingDir)
        }
        try fileManager.createDirectory(at: stagingDir, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: stagingDir) }

        onProgress?(0.05)
        try Task.checkCancellation()
        let videoDest = stagingDir.appendingPathComponent("video.mp4")
        if sourceURL.isFileURL {
            try fileManager.copyItem(at: sourceURL, to: videoDest)
            onProgress?(0.85)
        } else {
            let request = makeRequest(url: sourceURL, headers: headers, userAgent: userAgent)
            let (tempFile, response) = try await urlSession.download(for: request)
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                throw DirectServiceError("离线下载失败（HTTP \(http.statusCode)）")
            }
            if fileManager.fileExists(atPath: videoDest.path) {
                try fileManager.removeItem(at: videoDest)
            }
            try fileManager.moveItem(at: tempFile, to: videoDest)
            onProgress?(0.85)
        }

        let snapshot = OfflineDanmakuSnapshot.from(danmakuTimeline)
        let danmakuData = try encoder.encode(snapshot)
        try danmakuData.write(to: stagingDir.appendingPathComponent("danmaku.json"), options: .atomic)

        let totalBytes = directoryByteCount(at: stagingDir)
        guard totalBytes > 0 else {
            throw DirectServiceError("离线视频内容为空。")
        }
        let manifest = OfflinePackManifest(
            id: packID,
            subjectID: subjectID,
            subjectTitle: subjectTitle,
            episodeID: episodeID,
            episodeNumber: episodeNumber,
            episodeSort: episodeSort,
            episodeTitle: episodeTitle,
            mediaRelativePath: "video.mp4",
            danmakuRelativePath: "danmaku.json",
            mediaKind: "mp4",
            durationSeconds: durationSeconds,
            byteCount: totalBytes,
            createdAt: .now
        )
        let manifestData = try encoder.encode(manifest)
        try manifestData.write(to: stagingDir.appendingPathComponent("manifest.json"), options: .atomic)
        try Task.checkCancellation()
        try promoteStagingDirectory(stagingDir, packID: packID)
        onProgress?(1.0)
        return manifest
    }

    /// Downloads an HLS playlist, runs `HLSManifestFilter` to drop ad breaks, strips disguised
    /// image headers on MPEG-TS segments via `MPEGTSPrefixStripper`, and stores a local
    /// playable `playlist.m3u8` + `danmaku.json` snapshot.
    @discardableResult
    public func installDownloadedHLSPack(
        subjectID: String,
        episodeID: String,
        subjectTitle: String,
        episodeNumber: Int,
        episodeSort: Double? = nil,
        episodeTitle: String,
        playlistURL: URL,
        headers: [String: String] = [:],
        userAgent: String? = nil,
        durationSeconds: Double? = nil,
        danmakuTimeline: DanmakuTimeline,
        hlsAdFilteringMode: HLSAdFilteringMode = .smart,
        urlSession: URLSession = .shared,
        onProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> OfflinePackManifest {
        let packID = Self.sanitizedPackID(subjectID: subjectID, episodeID: episodeID)
        let stagingDir = rootURL.appendingPathComponent("\(packID).tmp", isDirectory: true)
        if fileManager.fileExists(atPath: stagingDir.path) {
            try fileManager.removeItem(at: stagingDir)
        }
        try fileManager.createDirectory(at: stagingDir, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: stagingDir) }

        onProgress?(0.04)
        let initialData = try await fetchData(url: playlistURL, headers: headers, userAgent: userAgent, session: urlSession)
        guard let initialText = String(data: initialData, encoding: .utf8) else {
            throw DirectServiceError("无法解析 m3u8 播放列表。")
        }

        let resolvedPlaylistURL: URL
        let mediaPlaylistText: String
        if initialText.contains("#EXT-X-STREAM-INF"),
           let variantURL = selectHighestBandwidthVariant(from: initialText, baseURL: playlistURL) {
            let variantData = try await fetchData(url: variantURL, headers: headers, userAgent: userAgent, session: urlSession)
            guard let text = String(data: variantData, encoding: .utf8) else {
                throw DirectServiceError("无法解析子清晰度播放列表。")
            }
            resolvedPlaylistURL = variantURL
            mediaPlaylistText = text
        } else {
            resolvedPlaylistURL = playlistURL
            mediaPlaylistText = initialText
        }

        let filtered = HLSManifestFilter.filter(mediaPlaylistText, baseURL: resolvedPlaylistURL, mode: hlsAdFilteringMode)
        let rewritten = try await downloadAndRewritePlaylist(
            filtered.playlist,
            baseURL: resolvedPlaylistURL,
            into: stagingDir,
            headers: headers,
            userAgent: userAgent,
            session: urlSession,
            onProgress: onProgress
        )

        guard let playlistData = rewritten.data(using: .utf8) else {
            throw DirectServiceError("离线列表编码失败。")
        }
        try playlistData.write(to: stagingDir.appendingPathComponent("playlist.m3u8"), options: .atomic)

        let snapshot = OfflineDanmakuSnapshot.from(danmakuTimeline)
        let danmakuData = try encoder.encode(snapshot)
        try danmakuData.write(to: stagingDir.appendingPathComponent("danmaku.json"), options: .atomic)

        let totalBytes = directoryByteCount(at: stagingDir)
        let manifest = OfflinePackManifest(
            id: packID,
            subjectID: subjectID,
            subjectTitle: subjectTitle,
            episodeID: episodeID,
            episodeNumber: episodeNumber,
            episodeSort: episodeSort,
            episodeTitle: episodeTitle,
            mediaRelativePath: "playlist.m3u8",
            danmakuRelativePath: "danmaku.json",
            mediaKind: "hls",
            durationSeconds: durationSeconds,
            byteCount: totalBytes,
            createdAt: .now
        )
        let manifestData = try encoder.encode(manifest)
        try manifestData.write(to: stagingDir.appendingPathComponent("manifest.json"), options: .atomic)
        try Task.checkCancellation()
        try promoteStagingDirectory(stagingDir, packID: packID)
        onProgress?(1.0)
        return manifest
    }

    public func playbackRoute(for manifest: OfflinePackManifest, startAtSeconds: Double = 0) -> PlaybackRoute {
        var route = PlaybackRoute(
            episodeID: manifest.episodeID,
            subjectID: manifest.subjectID,
            subjectTitle: manifest.subjectTitle,
            episodeNumber: manifest.episodeNumber,
            episodeSort: manifest.displaySort,
            episodeTitle: manifest.episodeTitle,
            sourceID: "offline-pack",
            sourceDisplayName: "离线包",
            startAtSeconds: startAtSeconds,
            durationSeconds: manifest.durationSeconds ?? 0,
            mediaURL: mediaURL(for: manifest)
        )
        route.mediaType = manifest.mediaKind == "hls" ? "m3u8" : "mp4"
        return route
    }

    // MARK: - Private HLS / File Helpers

    private func promoteStagingDirectory(_ stagingDir: URL, packID: String) throws {
        let finalDir = rootURL.appendingPathComponent(packID, isDirectory: true)
        if fileManager.fileExists(atPath: finalDir.path) {
            try fileManager.removeItem(at: finalDir)
        }
        try fileManager.moveItem(at: stagingDir, to: finalDir)
    }

    private func directoryByteCount(at directory: URL) -> Int64 {
        guard let items = try? fileManager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.fileSizeKey]
        ) else { return 0 }
        return items.reduce(into: Int64(0)) { total, url in
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            total += Int64(size)
        }
    }

    private func makeRequest(url: URL, headers: [String: String], userAgent: String?) -> URLRequest {
        var request = URLRequest(url: url, timeoutInterval: 30)
        for (key, value) in headers {
            request.setValue(value, forHTTPHeaderField: key)
        }
        if let userAgent, !userAgent.isEmpty {
            request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        }
        return request
    }

    private func fetchData(
        url: URL,
        headers: [String: String],
        userAgent: String?,
        session: URLSession
    ) async throws -> Data {
        if url.isFileURL {
            return try Data(contentsOf: url)
        }
        let request = makeRequest(url: url, headers: headers, userAgent: userAgent)
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw DirectServiceError("离线资源下载失败（HTTP \(http.statusCode)）")
        }
        return data
    }

    private func selectHighestBandwidthVariant(from playlist: String, baseURL: URL) -> URL? {
        let lines = playlist.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        var bestBandwidth = -1
        var bestURL: URL?
        for (index, line) in lines.enumerated() where line.hasPrefix("#EXT-X-STREAM-INF:") {
            let bandwidth: Int = {
                guard let range = line.range(of: #"BANDWIDTH=(\d+)"#, options: .regularExpression) else { return 0 }
                return Int(line[range].replacingOccurrences(of: "BANDWIDTH=", with: "")) ?? 0
            }()
            var nextIdx = index + 1
            while nextIdx < lines.count {
                let candidate = lines[nextIdx]
                if !candidate.isEmpty && !candidate.hasPrefix("#") {
                    if let url = URL(string: candidate, relativeTo: baseURL)?.absoluteURL, bandwidth >= bestBandwidth {
                        bestBandwidth = bandwidth
                        bestURL = url
                    }
                    break
                }
                nextIdx += 1
            }
        }
        return bestURL
    }

    private func downloadAndRewritePlaylist(
        _ playlist: String,
        baseURL: URL,
        into directory: URL,
        headers: [String: String],
        userAgent: String?,
        session: URLSession,
        onProgress: (@Sendable (Double) -> Void)?
    ) async throws -> String {
        let rawLines = playlist.components(separatedBy: "\n").map {
            $0.hasSuffix("\r") ? String($0.dropLast()) : $0
        }
        struct DownloadItem: Sendable {
            let remoteURL: URL
            let filename: String
            let stripImagePrefix: Bool
        }

        var outputLines: [String] = rawLines
        var itemsToDownload: [DownloadItem] = []
        var segmentCounter = 0
        var auxiliaryCounter = 0
        let uriRegex = try? NSRegularExpression(pattern: #"URI="([^"]+)""#)

        for idx in rawLines.indices {
            let line = rawLines[idx]
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { continue }

            if trimmed.hasPrefix("#") {
                if (trimmed.hasPrefix("#EXT-X-KEY:") || trimmed.hasPrefix("#EXT-X-MAP:")),
                   trimmed.contains("URI="),
                   let regex = uriRegex {
                    let range = NSRange(trimmed.startIndex..., in: trimmed)
                    var updated = trimmed
                    for match in regex.matches(in: trimmed, range: range).reversed() {
                        guard let valueRange = Range(match.range(at: 1), in: trimmed),
                              let wholeRange = Range(match.range, in: updated) else { continue }
                        let value = String(trimmed[valueRange])
                        guard let remote = URL(string: value, relativeTo: baseURL)?.absoluteURL else { continue }
                        let ext = trimmed.hasPrefix("#EXT-X-MAP:") ? "mp4" : "bin"
                        let filename = "aux_\(auxiliaryCounter).\(ext)"
                        auxiliaryCounter += 1
                        itemsToDownload.append(DownloadItem(remoteURL: remote, filename: filename, stripImagePrefix: false))
                        updated.replaceSubrange(wholeRange, with: "URI=\"\(filename)\"")
                    }
                    outputLines[idx] = updated
                }
                continue
            }

            if let remote = URL(string: trimmed, relativeTo: baseURL)?.absoluteURL {
                let pathExt = remote.pathExtension.lowercased()
                let ext = ["m4s", "mp4"].contains(pathExt) ? pathExt : "ts"
                let filename = String(format: "seg_%04d.%@", segmentCounter, ext)
                segmentCounter += 1
                itemsToDownload.append(DownloadItem(remoteURL: remote, filename: filename, stripImagePrefix: true))
                outputLines[idx] = filename
            }
        }

        let totalCount = max(1, itemsToDownload.count)
        let maxConcurrency = 4
        var completed = 0
        var nextIndex = 0

        try await withThrowingTaskGroup(of: Void.self) { group in
            func enqueueOne() -> Bool {
                guard nextIndex < itemsToDownload.count else { return false }
                let item = itemsToDownload[nextIndex]
                nextIndex += 1
                group.addTask {
                    try Task.checkCancellation()
                    let rawData = try await self.fetchData(url: item.remoteURL, headers: headers, userAgent: userAgent, session: session)
                    try Task.checkCancellation()
                    let finalData: Data
                    if item.stripImagePrefix, let offset = MPEGTSPrefixStripper.stripOffset(in: rawData), offset > 0 {
                        finalData = Data(rawData.dropFirst(offset))
                    } else {
                        finalData = rawData
                    }
                    try finalData.write(to: directory.appendingPathComponent(item.filename), options: .atomic)
                }
                return true
            }

            for _ in 0..<maxConcurrency {
                if !enqueueOne() { break }
            }
            while try await group.next() != nil {
                completed += 1
                onProgress?(0.08 + 0.87 * (Double(completed) / Double(totalCount)))
                _ = enqueueOne()
            }
        }

        return outputLines.joined(separator: "\n")
    }
}
