import Foundation
import ImageIO
import DokiCore
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// Artwork-only cache. Playback/progress state is never invalidated by it.
@MainActor
final class ArtworkLoader {
    static let shared = ArtworkLoader()
    /// App 注入的图片主备地址：优先尝试主路线，慢或失败时再由备线接手。
    static var primaryProvider: (@MainActor @Sendable (URL) -> URL)?
    static var alternateProvider: (@MainActor @Sendable (URL) -> URL?)?
    static var additionalCandidatesProvider: (@MainActor @Sendable (URL) -> [URL])?
    static var strictPrimaryProvider: (@MainActor @Sendable (URL) -> Bool)?
    static var transportProvider: (@MainActor @Sendable (URL) -> (any BangumiTransport)?)?
    /// Title logos are served as TMDB w500; decode at that class, not hero 1600.
    static let logoPixelLimit = 500
    static var displayScaleProvider: @MainActor () -> CGFloat = {
        #if os(tvOS) || os(iOS)
        UIScreen.main.scale
        #elseif os(macOS)
        NSScreen.main?.backingScaleFactor ?? 2.0
        #else
        2.0
        #endif
    }
    /// Dense shelf/grid poster cards match screen scale (480px on 1080p @1x, 800px on 4K @2x).
    static func cardPosterPixelLimit(forDisplayScale scale: CGFloat) -> Int { scale >= 2 ? 800 : 480 }
    static var cardPosterPixelLimit: Int { cardPosterPixelLimit(forDisplayScale: displayScaleProvider()) }
    /// Episode stills share one decode ceiling with the TMDB w500 card URL.
    static let episodeStillPixelLimit = DirectTMDBClient.episodeStillPixelLimit
    private let cache = NSCache<NSString, PlatformImage>()
    private var pending: [String: (token: UUID, task: Task<PlatformImage, any Error>, waiters: Int)] = [:]
    private var diskPending: [String: (token: UUID, task: Task<Data, any Error>)] = [:]
    /// Decoded title logos kept for preview handoff (izuko TvTitleLogoBitmaps).
    private var titleLogos: [(key: String, image: PlatformImage)] = []
    private let titleLogoLimit = 12
    private var canonicalKeyCache: [URL: String] = [:]
    private var epoch = UUID()
    private let session: URLSession
    private init() {
        #if os(macOS)
        // Desktop 5–6 column poster walls hold ~2× more visible covers than mobile;
        // a 180 MB / 1200-entry decoded bitmap budget prevents re-decode churn on scroll back.
        cache.totalCostLimit = 180 * 1024 * 1024
        cache.countLimit = 1200
        #elseif os(tvOS)
        cache.totalCostLimit = 120 * 1024 * 1024
        cache.countLimit = 800
        #else
        cache.totalCostLimit = 96 * 1024 * 1024
        cache.countLimit = 600
        #endif
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 5
        config.timeoutIntervalForResource = 30
        config.httpMaximumConnectionsPerHost = 10
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCache = URLCache(memoryCapacity: 16 * 1024 * 1024, diskCapacity: 0)
        session = URLSession(configuration: config, delegate: ArtworkRedirectPolicy(), delegateQueue: nil)
        #if os(iOS)
        NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.cache.removeAllObjects()
            }
        }
        #endif
    }
    func cachedImage(at url: URL) -> PlatformImage? {
        let key = canonicalKey(url)
        let key600 = canonicalKey(adaptedBangumiURL(url, width: 600))
        let key400 = canonicalKey(adaptedBangumiURL(url, width: 400))
        let candidates: [String] = [
            key + "#1600",
            key + "#1200",
            key600 + "#800",
            key + "#800",
            key400 + "#480",
            key + "#480",
            key + "#500"
        ]
        for candidate in candidates {
            if let hit = cache.object(forKey: candidate as NSString) {
                return hit
            }
        }
        return nil
    }
    private func cacheKeySuffix(pixelLimit: Int, minimumShortEdge: Int?) -> String {
        if let minimumShortEdge, minimumShortEdge > 0 {
            return "#\(pixelLimit)s\(minimumShortEdge)"
        }
        return "#\(pixelLimit)"
    }
    func cachedImage(at url: URL, pixelLimit: Int, minimumShortEdge: Int? = nil) -> PlatformImage? {
        let bangumiWidth: Int? = (minimumShortEdge == nil && pixelLimit <= 480) ? 400 : (pixelLimit <= 800 ? 600 : nil)
        let key = canonicalKey(adaptedBangumiURL(url, width: bangumiWidth))
        return cache.object(forKey: (key + cacheKeySuffix(pixelLimit: pixelLimit, minimumShortEdge: minimumShortEdge)) as NSString)
    }
    /// Returns a memory-cached bitmap whose decode ceiling is at least `minimumPixelLimit`,
    /// so smaller curation thumbnails (240/320/400px) reuse already-decoded 480px/800px covers
    /// synchronously without spawning redundant decode tasks during scrolling.
    func cachedImage(at url: URL, minimumPixelLimit: Int, minimumShortEdge: Int? = nil) -> PlatformImage? {
        if let exact = cachedImage(at: url, pixelLimit: minimumPixelLimit, minimumShortEdge: minimumShortEdge) {
            return exact
        }
        if minimumShortEdge != nil {
            return nil
        }
        if minimumPixelLimit < 480, let hit480 = cachedImage(at: url, pixelLimit: 480) {
            return hit480
        }
        if minimumPixelLimit < 800, let hit800 = cachedImage(at: url, pixelLimit: 800) {
            return hit800
        }
        return nil
    }
    func cachedTitleLogo(at url: URL) -> PlatformImage? {
        let key = canonicalKey(url)
        if let hit = titleLogos.first(where: { $0.key == key })?.image { return hit }
        return cache.object(forKey: (key + "#500") as NSString)
            ?? cache.object(forKey: (key + "#1600") as NSString)
            ?? cache.object(forKey: (key + "#800") as NSString)
    }
    func rememberTitleLogo(_ url: URL, _ image: PlatformImage) {
        let key = canonicalKey(url)
        titleLogos.removeAll { $0.key == key }
        titleLogos.insert((key, image), at: 0)
        if titleLogos.count > titleLogoLimit { titleLogos.removeLast(titleLogos.count - titleLogoLimit) }
        cache.setObject(image, forKey: (key + "#\(Self.logoPixelLimit)") as NSString, cost: cost(of: image))
    }
    private func buildCandidates(for url: URL, alternate: URL?, bangumiWidth: Int? = nil) -> (key: URL, candidates: [(url: URL, transport: (any BangumiTransport)?)]) {
        let tmdb = TMDBImageRoute.candidates(for: url)
        let adapted = adaptedBangumiURL(url, width: bangumiWidth)
        let key = TMDBImageRoute.canonicalCacheURL(for: url)
            ?? BangumiRoute.canonicalImageURL(adapted)
            ?? adapted
        var urls: [URL] = tmdb ?? []
        if tmdb == nil {
            let routedURL = Self.primaryProvider?(url) ?? url
            let primary = adaptedBangumiURL(routedURL, width: bangumiWidth)
            urls.append(primary)
            let isStrictPrimary = Self.strictPrimaryProvider?(url) ?? false
            if !isStrictPrimary {
                let original = adaptedBangumiURL(url, width: bangumiWidth)
                if original != primary, !urls.contains(original) { urls.append(original) }
                if let extra = Self.additionalCandidatesProvider?(url) {
                    for item in extra {
                        let resolvedExtra = adaptedBangumiURL(item, width: bangumiWidth)
                        if !urls.contains(resolvedExtra) { urls.append(resolvedExtra) }
                    }
                }
                if let alternate {
                    let resolvedAlt = adaptedBangumiURL(alternate, width: bangumiWidth)
                    if !urls.contains(resolvedAlt) { urls.append(resolvedAlt) }
                }
            }
        }
        let candidates = urls.map { candidate in
            (url: candidate, transport: Self.transportProvider?(candidate))
        }
        return (key, candidates)
    }
    private func adaptedBangumiURL(_ url: URL, width: Int?) -> URL {
        guard let width,
              url.path.hasPrefix("/r/") && url.path.contains("/pic/cover/l/") else { return url }
        return CatalogSubject.upgradedCardCoverURL(url, width: width) ?? url
    }
    func image(at url: URL, alternate: URL? = nil, pixelLimit: Int = 1600, minimumShortEdge: Int? = nil) async throws -> PlatformImage {
        let bangumiWidth: Int? = (minimumShortEdge == nil && pixelLimit <= 480) ? 400 : (pixelLimit <= 800 ? 600 : nil)
        let resolved = buildCandidates(for: url, alternate: alternate, bangumiWidth: bangumiWidth)
        let key = resolved.key
        let memoryKey = key.absoluteString + cacheKeySuffix(pixelLimit: pixelLimit, minimumShortEdge: minimumShortEdge)
        let revision = epoch
        if let image = cache.object(forKey: memoryKey as NSString) { return image }
        if minimumShortEdge == nil, pixelLimit == Self.logoPixelLimit, let logo = cachedTitleLogo(at: key) { return logo }
        if let active = pending[memoryKey] {
            pending[memoryKey]?.waiters += 1
            do {
                let image = try await awaitSharedImage(active.task)
                releasePendingWaiter(memoryKey: memoryKey, token: active.token, revision: revision)
                return image
            } catch {
                releasePendingWaiter(memoryKey: memoryKey, token: active.token, revision: revision)
                throw error
            }
        }
        let session = session
        let requestCandidates = resolved.candidates
        let slots = pixelLimit >= 1200 ? Self.heroSlots : Self.foregroundSlots
        let largerDiskKeys = BangumiRoute.largerDiskImageKeys(for: key)
        let token = UUID()
        let task = Task.detached(priority: .userInitiated) {
            let data: Data
            if let exactDisk = await ResourceCache.artwork.existingData(key: key.absoluteString, maxAge: 7 * 86400) {
                data = exactDisk
            } else if !largerDiskKeys.isEmpty,
                      let largerDisk = await Self.firstCachedDiskData(keys: largerDiskKeys) {
                // Larger rendition already on disk: downsample locally via ImageIO with 0 network.
                data = largerDisk
            } else {
                data = try await ResourceCache.artwork.value(
                    key: key.absoluteString,
                    maxAge: 7 * 86400,
                    staleWhileRevalidate: true,
                    backoffOnError: false
                ) {
                    try await Self.race(requestCandidates, session: session, slots: slots)
                }
            }
            try Task.checkCancellation()
            return try Self.decode(data, pixelLimit: pixelLimit, minimumShortEdge: minimumShortEdge)
        }
        pending[memoryKey] = (token, task, 1)
        Task { [weak self] in
            _ = await task.result
            self?.finishImage(memoryKey: memoryKey, token: token, revision: revision)
        }
        do {
            let image = try await awaitSharedImage(task)
            releasePendingWaiter(memoryKey: memoryKey, token: token, revision: revision)
            if revision == epoch {
                cache.setObject(image, forKey: memoryKey as NSString, cost: cost(of: image))
                if pixelLimit == Self.logoPixelLimit { rememberTitleLogo(key, image) }
            }
            return image
        } catch {
            releasePendingWaiter(memoryKey: memoryKey, token: token, revision: revision)
            throw error
        }
    }
    /// Background orientation probe: warms disk and reads image header dimensions without full bitmap decode.
    func imageDimensions(at url: URL, alternate: URL? = nil) async throws -> CGSize {
        let resolved = buildCandidates(for: url, alternate: alternate)
        let key = resolved.key
        let requestCandidates = resolved.candidates
        let session = session
        let data = try await Task.detached(priority: .utility) {
            try await ResourceCache.artwork.value(
                key: key.absoluteString,
                maxAge: 7 * 86400,
                staleWhileRevalidate: true,
                backoffOnError: false
            ) {
                try await Self.race(requestCandidates, session: session, slots: Self.backgroundSlots)
            }
        }.value
        try Task.checkCancellation()
        guard let size = Self.imagePixelSize(in: data) else {
            throw URLError(.cannotDecodeContentData)
        }
        return size
    }
    /// Warm disk only — no decode. Used for neighbor prefetch on the poster wall.
    func downloadToDisk(at url: URL, alternate: URL? = nil) async {
        let resolved = buildCandidates(for: url, alternate: alternate)
        let key = resolved.key
        let diskKey = key.absoluteString
        if let active = diskPending[diskKey] {
            _ = try? await active.task.value
            return
        }
        let session = session
        let requestCandidates = resolved.candidates
        let revision = epoch
        let token = UUID()
        let task = Task.detached(priority: .utility) {
            try await ResourceCache.artwork.value(
                key: diskKey,
                maxAge: 7 * 86400,
                staleWhileRevalidate: true,
                backoffOnError: false
            ) {
                try await Self.race(requestCandidates, session: session, slots: Self.backgroundSlots)
            }
        }
        diskPending[diskKey] = (token, task)
        _ = try? await task.value
        if revision == epoch, diskPending[diskKey]?.token == token { diskPending[diskKey] = nil }
    }
    func completeDownloadInBackground(url: URL, alternate: URL? = nil) {
        let resolved = buildCandidates(for: url, alternate: alternate)
        completeDownloadInBackground(key: resolved.key, candidates: resolved.candidates, session: session)
    }
    /// Seeds a decoded raw bitmap without writing a processed studio-logo cache entry.
    /// Used by regression tests to exercise the async logo loading lifecycle deterministically.
    func rememberRawImage(_ image: PlatformImage, for url: URL, pixelLimit: Int) {
        let bangumiWidth: Int? = pixelLimit <= 480 ? 400 : (pixelLimit <= 800 ? 600 : nil)
        let adapted = adaptedBangumiURL(url, width: bangumiWidth)
        let key = canonicalKey(adapted)
        let memoryKey = key + cacheKeySuffix(pixelLimit: pixelLimit, minimumShortEdge: nil)
        cache.setObject(image, forKey: memoryKey as NSString, cost: cost(of: image))
    }

    func resetHostPreference() {
        Self.hostPreference.reset()
    }

    func clearMemory() {
        epoch = UUID()
        cache.removeAllObjects()
        titleLogos.removeAll()
        canonicalKeyCache.removeAll()
        Self.hostPreference.reset()
        for entry in pending.values { entry.task.cancel() }
        pending.removeAll()
        diskPending.removeAll()
    }
    private func releasePendingWaiter(memoryKey: String, token: UUID, revision: UUID) {
        guard revision == epoch, var entry = pending[memoryKey], entry.token == token else { return }
        entry.waiters = max(0, entry.waiters - 1)
        if entry.waiters == 0 {
            entry.task.cancel()
            pending[memoryKey] = nil
        } else {
            pending[memoryKey] = entry
        }
    }

    private func finishImage(memoryKey: String, token: UUID, revision: UUID) {
        guard revision == epoch, pending[memoryKey]?.token == token else { return }
        pending[memoryKey] = nil
    }
    private func completeDownloadInBackground(key: URL, candidates: [(url: URL, transport: (any BangumiTransport)?)], session: URLSession) {
        let diskKey = key.absoluteString
        if diskPending[diskKey] != nil { return }
        let revision = epoch
        let token = UUID()
        let task = Task.detached(priority: .utility) {
            try await ResourceCache.artwork.value(
                key: diskKey,
                maxAge: 7 * 86400,
                staleWhileRevalidate: true,
                backoffOnError: false
            ) {
                try await Self.race(candidates, session: session, slots: Self.backgroundSlots)
            }
        }
        diskPending[diskKey] = (token, task)
        Task { [weak self] in
            _ = await task.result
            await MainActor.run {
                guard let self, self.epoch == revision, self.diskPending[diskKey]?.token == token else { return }
                self.diskPending[diskKey] = nil
            }
        }
    }
    private func awaitSharedImage(_ task: Task<PlatformImage, any Error>) async throws -> PlatformImage {
        let waiter = ImageReadWaiter()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                guard waiter.install(continuation) else { return }
                Task {
                    let result = await task.result
                    waiter.resolve(result)
                }
            }
        } onCancel: {
            waiter.resolve(.failure(CancellationError()))
        }
    }
    nonisolated private static func firstCachedDiskData(keys: [URL]) async -> Data? {
        for candidate in keys {
            if let data = await ResourceCache.artwork.existingData(key: candidate.absoluteString, maxAge: 7 * 86400) {
                return data
            }
        }
        return nil
    }
    nonisolated static func logicalIdentity(for url: URL) -> String {
        if let tmdb = TMDBImageRoute.canonicalCacheURL(for: url) {
            return tmdb.absoluteString
        }
        if let bgm = BangumiRoute.canonicalImageURL(url) {
            return (CatalogSubject.originalCoverURL(bgm) ?? bgm).absoluteString
        }
        return url.absoluteString
    }
    private func canonicalKey(_ url: URL) -> String {
        if let cached = canonicalKeyCache[url] {
            return cached
        }
        let key = (TMDBImageRoute.canonicalCacheURL(for: url)
            ?? BangumiRoute.canonicalImageURL(url)
            ?? url).absoluteString
        if canonicalKeyCache.count >= 2048 {
            canonicalKeyCache.removeAll(keepingCapacity: true)
        }
        canonicalKeyCache[url] = key
        return key
    }
    private func cost(of image: PlatformImage) -> Int {
        image.dokiByteCost
    }
    /// 记住最快胜出主机后默认走单线复用 HTTP/2；仅当未定胜负（350ms 探测）、主线报错或慢于 1500ms 时才拉起备线。
    /// 槽位按单张逻辑图获取，避免慢主线占满全部槽位后把镜像备线饿死在队列外。
    nonisolated private static func race(
        _ candidates: [(url: URL, transport: (any BangumiTransport)?)],
        session: URLSession,
        slots: RequestSlots
    ) async throws -> Data {
        let selection = hostPreference.selection(for: candidates.map(\.url))
        let orderedURLs = selection.urls
        let transportByURL = Dictionary(candidates.map { ($0.url, $0.transport) }, uniquingKeysWith: { first, _ in first })
        let ordered = orderedURLs.map { (url: $0, transport: transportByURL[$0] ?? nil) }
        let fallbackDelayMs = selection.hasPreferred ? 1500 : 350
        let fallbackGate = FallbackGate()

        try await slots.acquire()
        do {
            let data = try await withThrowingTaskGroup(of: (URL, Data).self) { group in
                for (index, candidate) in ordered.enumerated() {
                    group.addTask {
                        if index > 0 {
                            await fallbackGate.wait(milliseconds: fallbackDelayMs * index)
                            try Task.checkCancellation()
                        }
                        do {
                            let payload = try await fetch(candidate.url, session: session, transport: candidate.transport)
                            return (candidate.url, payload)
                        } catch {
                            if index == 0 { fallbackGate.trigger() }
                            throw error
                        }
                    }
                }
                defer { group.cancelAll() }
                var lastError: (any Error)?
                while !group.isEmpty {
                    do {
                        if let (winner, payload) = try await group.next() {
                            hostPreference.recordWin(winningHost: winner.host, among: orderedURLs)
                            return payload
                        }
                    } catch is CancellationError {
                        throw CancellationError()
                    } catch {
                        if Task.isCancelled { throw CancellationError() }
                        lastError = error
                    }
                }
                throw lastError ?? URLError(.cannotDecodeContentData)
            }
            await slots.release()
            return data
        } catch {
            await slots.release()
            throw error
        }
    }
    nonisolated private static let heroSlots = RequestSlots(limit: 4)
    nonisolated private static let foregroundSlots = RequestSlots(limit: 12)
    nonisolated private static let backgroundSlots = RequestSlots(limit: 3)
    nonisolated private static let hostPreference = ArtworkHostPreference()
    // Downsampling stays off the main actor while focus moves.
    nonisolated private static func fetch(_ url: URL, session: URLSession, transport: (any BangumiTransport)?) async throws -> Data {
        do {
            return try await fetchWithRetries(url, session: session, transport: transport)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            // If a Bangumi /r/<w>/ thumbnail fails (400/404/corrupt), fall back to the original cover once.
            guard let original = CatalogSubject.originalCoverURL(url), original != url else { throw error }
            return try await fetchWithRetries(original, session: session, transport: transport)
        }
    }
    nonisolated private static func fetchWithRetries(_ url: URL, session: URLSession, transport: (any BangumiTransport)?) async throws -> Data {
        for attempt in 0..<3 {
            try Task.checkCancellation()
            do {
                return try await fetchOnce(url, session: session, transport: transport)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                guard attempt < 2, isRetryableFetchError(error) else { throw error }
                try await Task.sleep(for: .milliseconds(200))
            }
        }
        throw URLError(.badServerResponse)
    }
    nonisolated private static func isRetryableFetchError(_ error: any Error) -> Bool {
        if let urlError = error as? URLError {
            return [.timedOut, .networkConnectionLost, .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed].contains(urlError.code)
        }
        if let retryable = error as? RetryableHTTPStatus {
            return [421, 502, 503, 504].contains(retryable.statusCode)
        }
        return false
    }
    private struct RetryableHTTPStatus: Error { let statusCode: Int }
    nonisolated private static func fetchOnce(_ url: URL, session: URLSession, transport: (any BangumiTransport)?) async throws -> Data {
        var request = URLRequest(url: url)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("image/*,*/*;q=0.8", forHTTPHeaderField: "Accept")
        if let host = url.host?.lowercased() {
            if host == TMDBImageRoute.relayHost,
               let relayKey = TMDBImageRoute.relayAccessKey, !relayKey.isEmpty {
                request.setValue(relayKey, forHTTPHeaderField: "X-Doki-Relay-Key")
            } else if host.hasSuffix("wikimedia.org") {
                request.setValue(WikidataStudioLogoClient.userAgent, forHTTPHeaderField: "User-Agent")
            }
        }
        let data: Data, response: URLResponse
        if let transport {
            let result = try await transport.send(request)
            guard let http = HTTPURLResponse(url: url, statusCode: result.statusCode, httpVersion: "HTTP/1.1", headerFields: result.headers) else { throw URLError(.badServerResponse) }
            data = result.data; response = http
        } else { (data, response) = try await session.data(for: request) }
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        if [421, 502, 503, 504].contains(http.statusCode) {
            throw RetryableHTTPStatus(statusCode: http.statusCode)
        }
        guard http.statusCode == 200,
              http.mimeType?.hasPrefix("image/") == true, data.count < 10 * 1024 * 1024 else { throw URLError(.badServerResponse) }
        guard imagePixelSize(in: data) != nil else { throw URLError(.cannotDecodeContentData) }
        return data
    }
    nonisolated private static func imagePixelSize(in data: Data) -> CGSize? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetCount(source) > 0,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue,
              let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue,
              width > 0, height > 0 else { return nil }
        let orientation = (properties[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
        if (5...8).contains(orientation) { return CGSize(width: height, height: width) }
        return CGSize(width: width, height: height)
    }
    /// Computes the `kCGImageSourceThumbnailMaxPixelSize` (longest-edge cap) needed so a
    /// `.fill`-cropped square/circular portrait keeps at least `minimumShortEdge` pixels on its
    /// shorter axis (preventing tall 1:3 standing character art from blurring), while bounding
    /// extreme aspect ratios at a safe memory ceiling.
    nonisolated public static func effectiveMaxPixelSize(
        width: Double,
        height: Double,
        pixelLimit: Int,
        minimumShortEdge: Int?
    ) -> Int {
        guard let minimumShortEdge, minimumShortEdge > 0, width > 0, height > 0 else {
            return pixelLimit
        }
        let shortEdge = min(width, height)
        let longEdge = max(width, height)
        let targetShort = min(shortEdge, Double(minimumShortEdge))
        let requiredLong = Int((targetShort * (longEdge / shortEdge)).rounded(.up))
        let ceiling = max(pixelLimit, 1600)
        return min(ceiling, max(pixelLimit, requiredLong))
    }

    nonisolated private static func decode(_ data: Data, pixelLimit: Int, minimumShortEdge: Int? = nil) throws -> PlatformImage {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else {
            throw URLError(.cannotDecodeContentData)
        }
        var effectiveLimit = pixelLimit
        if let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
           let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue,
           let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue,
           width > 0, height > 0 {
            let orientation = (properties[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
            effectiveLimit = effectiveMaxPixelSize(
                width: width,
                height: height,
                pixelLimit: pixelLimit,
                minimumShortEdge: minimumShortEdge
            )
            if orientation == 1, Int(max(width, height).rounded(.up)) <= effectiveLimit,
               let cg = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary) {
                return PlatformImage.dokiFromCGImage(prepareBitmapForDisplay(cg))
            }
        }
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: effectiveLimit,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true
        ] as CFDictionary) else { throw URLError(.cannotDecodeContentData) }
        return PlatformImage.dokiFromCGImage(prepareBitmapForDisplay(cg))
    }

    /// Force-decompress images into a GPU-upload-ready 32-bit BGRA8 surface off the main actor.
    /// On macOS, `CGImageSourceCreateImageAtIndex` often defers JPEG/WebP decompression or
    /// YCbCr/color-profile conversion until CoreAnimation renders the layer on the main thread,
    /// causing noticeable scroll hitches on dense 5–6 column poster walls.
    nonisolated private static func prepareBitmapForDisplay(_ cgImage: CGImage) -> CGImage {
        #if os(macOS)
        let width = cgImage.width
        let height = cgImage.height
        guard width > 0, height > 0 else { return cgImage }
        let colorSpace: CGColorSpace
        if cgImage.colorSpace?.name == CGColorSpace.displayP3,
           let p3 = CGColorSpace(name: CGColorSpace.displayP3) {
            colorSpace = p3
        } else {
            colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        }
        let alpha = cgImage.alphaInfo
        let hasAlpha = alpha != .none && alpha != .noneSkipFirst && alpha != .noneSkipLast
        let bitmapInfo = (hasAlpha ? CGImageAlphaInfo.premultipliedFirst.rawValue : CGImageAlphaInfo.noneSkipFirst.rawValue)
            | CGBitmapInfo.byteOrder32Little.rawValue
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            return cgImage
        }
        ctx.interpolationQuality = .high
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
        return ctx.makeImage() ?? cgImage
        #else
        return cgImage
        #endif
    }
}

private final class ArtworkHostPreference: @unchecked Sendable {
    private let lock = NSLock()
    private var winners: [String: String] = [:]
    private func pairKey(_ hosts: [String]) -> String? {
        let unique = Set(hosts)
        guard unique.count >= 2 else { return nil }
        return unique.sorted().joined(separator: "|")
    }
    func selection(for urls: [URL]) -> (urls: [URL], hasPreferred: Bool) {
        let hosts = urls.compactMap { $0.host?.lowercased() }
        guard let key = pairKey(hosts),
              let preferred = lock.withLock({ winners[key] }),
              let index = urls.firstIndex(where: { $0.host?.lowercased() == preferred }) else {
            return (urls, false)
        }
        if index == 0 { return (urls, true) }
        var reordered = urls
        let winner = reordered.remove(at: index)
        reordered.insert(winner, at: 0)
        return (reordered, true)
    }
    func recordWin(winningHost: String?, among urls: [URL]) {
        guard let winningHost = winningHost?.lowercased() else { return }
        let hosts = urls.compactMap { $0.host?.lowercased() }
        guard let key = pairKey(hosts) else { return }
        lock.withLock { winners[key] = winningHost }
    }
    func reset() {
        lock.withLock { winners.removeAll() }
    }
}

private final class FallbackGate: @unchecked Sendable {
    private let lock = NSLock()
    private var triggered = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func trigger() {
        let pending = lock.withLock { () -> [CheckedContinuation<Void, Never>] in
            guard !triggered else { return [] }
            triggered = true
            let list = waiters
            waiters.removeAll()
            return list
        }
        pending.forEach { $0.resume() }
    }

    func wait(milliseconds: Int) async {
        if milliseconds <= 0 || lock.withLock({ triggered }) { return }
        await withTaskGroup(of: Void.self) { group in
            group.addTask {
                await withCheckedContinuation { continuation in
                    let resumeNow = self.lock.withLock { () -> Bool in
                        if self.triggered { return true }
                        self.waiters.append(continuation)
                        return false
                    }
                    if resumeNow { continuation.resume() }
                }
            }
            group.addTask {
                try? await Task.sleep(for: .milliseconds(milliseconds))
                self.trigger()
            }
            await group.next()
            group.cancelAll()
        }
    }
}

/// One cancelled reader must not cancel another screen's shared decode.
private final class ImageReadWaiter: @unchecked Sendable {
    private let lock = NSLock()
    private var result: Result<PlatformImage, any Error>?
    private var continuation: CheckedContinuation<PlatformImage, any Error>?
    func install(_ continuation: CheckedContinuation<PlatformImage, any Error>) -> Bool {
        let ready: Result<PlatformImage, any Error>? = lock.withLock {
            if let result { return result }
            self.continuation = continuation
            return nil as Result<PlatformImage, any Error>?
        }
        if let ready { continuation.resume(with: ready); return false }
        return true
    }
    func resolve(_ result: Result<PlatformImage, any Error>) {
        let waiting = lock.withLock {
            guard self.result == nil else { return nil as CheckedContinuation<PlatformImage, any Error>? }
            self.result = result
            let waiting = continuation
            continuation = nil
            return waiting
        }
        waiting?.resume(with: result)
    }
}

private final class ArtworkRedirectPolicy: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        // Only metadata's approved Bangumi image origin or the selected Hub.
        // Never follow an image redirect to a new origin or a downgraded scheme.
        let old = response.url
        let new = request.url
        let sameOrigin = old?.host == new?.host && old?.scheme == new?.scheme && old?.port == new?.port
        completionHandler(sameOrigin ? request : nil)
    }
}
