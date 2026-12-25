import Foundation

/// Bounded concurrent lookahead prefetcher and LRU memory cache for HLS media
/// segments. Mitigates choppy VPN links and high-latency origin CDNs by
/// warming upcoming segments ahead of AVPlayer and serving backward seeks from
/// memory.
public final class HLSSegmentPrefetcher: @unchecked Sendable {
    public struct CachedSegment: Sendable, Equatable {
        public let statusCode: Int
        public let contentType: String
        public let body: Data
        public let etag: String?
        public let lastModified: String?

        public init(
            statusCode: Int,
            contentType: String,
            body: Data,
            etag: String? = nil,
            lastModified: String? = nil
        ) {
            self.statusCode = statusCode
            self.contentType = contentType
            self.body = body
            self.etag = etag
            self.lastModified = lastModified
        }
    }

    public let lookaheadCount: Int
    public let maxConcurrentPrefetches: Int
    public let maxCacheBytes: Int
    public let maxSingleSegmentBytes: Int

    private let fetcher: @Sendable (URL) async -> CachedSegment?
    private let lock = NSLock()
    private var stopped = false
    private var segmentList: [URL] = []
    private var indexByURL: [URL: Int] = [:]
    private var lastRequestedIndex: Int?
    private var cache: [URL: CachedSegment] = [:]
    private var lruOrder: [URL] = []
    private var cachedBytes = 0
    private var inFlight: [URL: Task<CachedSegment?, Never>] = [:]
    private var inFlightTokens: [URL: UUID] = [:]
    private var failedAttempts: [URL: Int] = [:]
    private let maxPrefetchAttempts = 2

    public init(
        lookaheadCount: Int = 4,
        maxConcurrentPrefetches: Int = 3,
        maxCacheBytes: Int = 36 * 1024 * 1024,
        maxSingleSegmentBytes: Int = 12 * 1024 * 1024,
        fetcher: @escaping @Sendable (URL) async -> CachedSegment?
    ) {
        self.lookaheadCount = max(1, min(lookaheadCount, 8))
        self.maxConcurrentPrefetches = max(1, min(maxConcurrentPrefetches, 6))
        self.maxCacheBytes = max(1024 * 1024, maxCacheBytes)
        self.maxSingleSegmentBytes = max(256 * 1024, min(maxSingleSegmentBytes, self.maxCacheBytes))
        self.fetcher = fetcher
    }

    deinit {
        cancelAll()
    }

    public func tracks(_ url: URL) -> Bool {
        lock.withLock {
            !stopped && (indexByURL[url] != nil || cache[url] != nil || inFlight[url] != nil)
        }
    }

    /// Registers the ordered upstream segment URLs of a rewritten media
    /// playlist and immediately warms the leading segments.
    public func registerPlaylistSegments(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        var toCancel: [Task<CachedSegment?, Never>] = []
        var toStart: [(URL, Task<CachedSegment?, Never>)] = []

        lock.lock()
        if stopped {
            lock.unlock()
            return
        }
        if segmentList != urls {
            segmentList = urls
            var newIndexMap: [URL: Int] = [:]
            newIndexMap.reserveCapacity(urls.count)
            for (idx, u) in urls.enumerated() where newIndexMap[u] == nil {
                newIndexMap[u] = idx
            }
            indexByURL = newIndexMap
            lastRequestedIndex = nil
            failedAttempts = failedAttempts.filter { newIndexMap[$0.key] != nil }

            for (url, task) in inFlight where newIndexMap[url] == nil {
                inFlight.removeValue(forKey: url)
                inFlightTokens.removeValue(forKey: url)
                toCancel.append(task)
            }
        }
        let initialWindowEnd = min(urls.count - 1, min(lookaheadCount, maxConcurrentPrefetches) - 1)
        if initialWindowEnd >= 0 {
            toStart = scheduleRangeLocked(0...initialWindowEnd)
        }
        lock.unlock()

        toCancel.forEach { $0.cancel() }
        _ = toStart
    }

    public func cachedSegment(for url: URL) -> CachedSegment? {
        lock.withLock {
            guard !stopped, let entry = cache[url] else { return nil }
            touchLRULocked(url)
            return entry
        }
    }

    public func awaitInFlight(for url: URL) async -> CachedSegment? {
        let task: Task<CachedSegment?, Never>? = lock.withLock {
            guard !stopped else { return nil }
            return inFlight[url]
        }
        guard let task else { return nil }
        return await task.value
    }

    public func storeCompleted(_ segment: CachedSegment, for url: URL) {
        guard segment.statusCode == 200, segment.body.count <= maxSingleSegmentBytes else { return }
        lock.withLock {
            guard !stopped else { return }
            insertCacheLocked(segment, for: url)
        }
    }

    /// Records a player request for `url`, cancels obsolete prefetches on
    /// seek jumps, and starts prefetching the next `lookaheadCount` segments.
    public func notifyRequested(url: URL) {
        var toCancel: [Task<CachedSegment?, Never>] = []

        lock.lock()
        guard !stopped, let index = indexByURL[url], !segmentList.isEmpty else {
            lock.unlock()
            return
        }
        let jumped: Bool
        if let prev = lastRequestedIndex {
            jumped = index < prev - 1 || index > prev + lookaheadCount
        } else {
            jumped = false
        }
        lastRequestedIndex = index

        let windowEnd = min(segmentList.count - 1, index + lookaheadCount)
        if jumped {
            for (inFlightURL, task) in inFlight {
                let inFlightIdx = indexByURL[inFlightURL] ?? -1
                if inFlightIdx < index || inFlightIdx > windowEnd {
                    inFlight.removeValue(forKey: inFlightURL)
                    inFlightTokens.removeValue(forKey: inFlightURL)
                    toCancel.append(task)
                }
            }
        }
        let start = index + 1
        if start <= windowEnd {
            _ = scheduleRangeLocked(start...windowEnd)
        }
        lock.unlock()

        toCancel.forEach { $0.cancel() }
    }

    public func cancelAll() {
        let tasksToCancel: [Task<CachedSegment?, Never>]
        lock.lock()
        stopped = true
        tasksToCancel = Array(inFlight.values)
        inFlight.removeAll()
        inFlightTokens.removeAll()
        failedAttempts.removeAll()
        segmentList.removeAll()
        indexByURL.removeAll()
        lastRequestedIndex = nil
        cache.removeAll()
        lruOrder.removeAll()
        cachedBytes = 0
        lock.unlock()

        tasksToCancel.forEach { $0.cancel() }
    }

    // MARK: - Private helpers (must be called under `lock` unless noted)

    private func scheduleRangeLocked(_ range: ClosedRange<Int>) -> [(URL, Task<CachedSegment?, Never>)] {
        var started: [(URL, Task<CachedSegment?, Never>)] = []
        for idx in range {
            guard inFlight.count < maxConcurrentPrefetches else { break }
            guard segmentList.indices.contains(idx) else { break }
            let targetURL = segmentList[idx]
            if cache[targetURL] != nil || inFlight[targetURL] != nil || failedAttempts[targetURL, default: 0] >= maxPrefetchAttempts {
                continue
            }
            let token = UUID()
            let task = makePrefetchTask(for: targetURL, token: token)
            inFlight[targetURL] = task
            inFlightTokens[targetURL] = token
            started.append((targetURL, task))
        }
        return started
    }

    private func makePrefetchTask(for url: URL, token: UUID) -> Task<CachedSegment?, Never> {
        let fetch = self.fetcher
        return Task { [weak self] in
            let result = await fetch(url)
            guard let self else { return nil }
            self.completePrefetch(url: url, token: token, result: result)
            return result
        }
    }

    private func completePrefetch(url: URL, token: UUID, result: CachedSegment?) {
        lock.lock()
        guard inFlightTokens[url] == token else {
            lock.unlock()
            return
        }
        inFlight.removeValue(forKey: url)
        inFlightTokens.removeValue(forKey: url)
        guard !stopped else {
            lock.unlock()
            return
        }
        let succeeded: Bool
        if let result, result.statusCode == 200, result.body.count <= maxSingleSegmentBytes {
            insertCacheLocked(result, for: url)
            failedAttempts.removeValue(forKey: url)
            succeeded = true
        } else {
            if let result, result.statusCode != 200 || result.body.count > maxSingleSegmentBytes {
                failedAttempts[url] = maxPrefetchAttempts
            } else {
                failedAttempts[url, default: 0] += 1
            }
            succeeded = false
        }
        if succeeded || failedAttempts[url, default: 0] < maxPrefetchAttempts {
            if let anchor = lastRequestedIndex, !segmentList.isEmpty {
                let start = anchor + 1
                let end = min(segmentList.count - 1, anchor + lookaheadCount)
                if start <= end {
                    _ = scheduleRangeLocked(start...end)
                }
            } else if !segmentList.isEmpty {
                let end = min(segmentList.count - 1, min(lookaheadCount, maxConcurrentPrefetches) - 1)
                if end >= 0 {
                    _ = scheduleRangeLocked(0...end)
                }
            }
        }
        lock.unlock()
    }

    private func insertCacheLocked(_ segment: CachedSegment, for url: URL) {
        if let existing = cache.removeValue(forKey: url) {
            cachedBytes = max(0, cachedBytes - existing.body.count)
            lruOrder.removeAll { $0 == url }
        }
        cache[url] = segment
        lruOrder.append(url)
        cachedBytes += segment.body.count

        while cachedBytes > maxCacheBytes, !lruOrder.isEmpty {
            let evictedURL = lruOrder.removeFirst()
            if let removed = cache.removeValue(forKey: evictedURL) {
                cachedBytes = max(0, cachedBytes - removed.body.count)
            }
        }
    }

    private func touchLRULocked(_ url: URL) {
        if let idx = lruOrder.firstIndex(of: url), idx != lruOrder.count - 1 {
            lruOrder.remove(at: idx)
            lruOrder.append(url)
        }
    }
}
