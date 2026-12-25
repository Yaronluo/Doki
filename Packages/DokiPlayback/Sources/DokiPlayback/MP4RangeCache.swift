import Foundation
import DokiCore

/// Bounded LRU chunk cache, HEAD metadata cache, and read-ahead prefetcher
/// for progressive MP4 streams served through `MediaProxyServer`.
///
/// Aligned 512 KiB chunks let arbitrary `AVPlayer` closed-range windows reuse
/// previously fetched bytes and ahead-of-play read-ahead buffers without
/// repeating `HEAD` or upstream `GET` requests.
public final class MP4RangeCache: @unchecked Sendable {
    public struct HeadInfo: Sendable {
        public let totalLength: Int64
        public let acceptRanges: Bool
        public let contentType: String
        public let etag: String?
        public let lastModified: String?
        public let fetchedAt: Date

        public init(
            totalLength: Int64,
            acceptRanges: Bool,
            contentType: String,
            etag: String?,
            lastModified: String?,
            fetchedAt: Date = .now
        ) {
            self.totalLength = totalLength
            self.acceptRanges = acceptRanges
            self.contentType = contentType
            self.etag = etag
            self.lastModified = lastModified
            self.fetchedAt = fetchedAt
        }
    }

    private struct ChunkKey: Hashable, Sendable {
        let url: URL
        let index: Int64
    }

    public let chunkSize: Int64
    public let maxCacheBytes: Int
    public let headTTL: TimeInterval

    private let lock = NSLock()
    private var stopped = false
    private var heads: [URL: HeadInfo] = [:]
    private var chunkCache: [ChunkKey: Data] = [:]
    private var lruOrder: [ChunkKey] = []
    private var cachedBytes = 0
    private var inFlight: [ChunkKey: Task<Data, any Error>] = [:]
    private var inFlightWaiters: [ChunkKey: Int] = [:]
    private var prefetchTasks: [ChunkKey: (id: UUID, task: Task<Void, Never>)] = [:]

    public init(
        chunkSize: Int64 = ParallelRangeTransfer.defaultChunkSize,
        maxCacheBytes: Int = 16 * 1024 * 1024,
        headTTL: TimeInterval = 600
    ) {
        self.chunkSize = max(64 * 1024, chunkSize)
        self.maxCacheBytes = max(1024 * 1024, maxCacheBytes)
        self.headTTL = max(10, headTTL)
    }

    deinit {
        cancelAll()
    }

    public func cachedHeadInfo(for url: URL, now: Date = .now) -> HeadInfo? {
        lock.withLock {
            guard !stopped, let info = heads[url] else { return nil }
            if now.timeIntervalSince(info.fetchedAt) > headTTL {
                heads.removeValue(forKey: url)
                return nil
            }
            return info
        }
    }

    public func storeHeadInfo(_ info: HeadInfo, for url: URL) {
        lock.withLock {
            guard !stopped else { return }
            heads[url] = info
        }
    }

    /// Synchronously slices `[startByte, endByte]` (inclusive) from cached
    /// aligned chunks if every overlapping chunk is present in memory.
    public func readCachedRange(url: URL, startByte: Int64, endByte: Int64) -> Data? {
        guard startByte >= 0, endByte >= startByte else { return nil }
        let startIndex = startByte / chunkSize
        let endIndex = endByte / chunkSize
        return lock.withLock {
            guard !stopped else { return nil }
            var output = Data()
            output.reserveCapacity(Int(min(Int64(maxCacheBytes), endByte - startByte + 1)))
            for idx in startIndex...endIndex {
                let key = ChunkKey(url: url, index: idx)
                guard let chunk = chunkCache[key] else { return nil }
                touchLRULocked(key)
                let chunkBase = idx * chunkSize
                let sliceStart = Int(max(0, startByte - chunkBase))
                let sliceEnd = Int(min(Int64(chunk.count) - 1, endByte - chunkBase))
                guard sliceStart <= sliceEnd, sliceEnd < chunk.count else { return nil }
                output.append(chunk[sliceStart...sliceEnd])
            }
            return output
        }
    }

    /// Fetches aligned chunk `index` (reusing LRU cache or deduplicating with an
    /// active in-flight chunk fetch) and returns the exact slice for `[s, e]`.
    public func fetchSubrange(
        url: URL,
        startByte: Int64,
        endByte: Int64,
        totalLength: Int64,
        fetcher: @escaping @Sendable (Int64, Int64) async throws -> Data
    ) async throws -> Data {
        guard startByte >= 0, endByte >= startByte, totalLength > 0 else { return Data() }
        let startIndex = startByte / chunkSize
        let endIndex = endByte / chunkSize
        var output = Data()
        output.reserveCapacity(Int(endByte - startByte + 1))

        for idx in startIndex...endIndex {
            try Task.checkCancellation()
            let chunk = try await fetchAlignedChunk(url: url, index: idx, totalLength: totalLength, fetcher: fetcher)
            let chunkBase = idx * chunkSize
            let sliceStart = Int(max(0, startByte - chunkBase))
            let sliceEnd = Int(min(Int64(chunk.count) - 1, endByte - chunkBase))
            if sliceStart <= sliceEnd, sliceEnd < chunk.count {
                output.append(chunk[sliceStart...sliceEnd])
            }
        }
        return output
    }

    public func fetchAlignedChunk(
        url: URL,
        index: Int64,
        totalLength: Int64,
        fetcher: @escaping @Sendable (Int64, Int64) async throws -> Data
    ) async throws -> Data {
        let key = ChunkKey(url: url, index: index)
        if let cached = cachedChunk(for: key) {
            return cached
        }
        let chunkStart = index * chunkSize
        let chunkEnd = min(totalLength - 1, chunkStart + chunkSize - 1)
        guard chunkStart <= chunkEnd else { return Data() }

        let task: Task<Data, any Error> = try lock.withLock {
            if stopped { throw CancellationError() }
            inFlightWaiters[key, default: 0] += 1
            if let existing = inFlight[key] { return existing }
            let created = Task<Data, any Error> {
                try await fetcher(chunkStart, chunkEnd)
            }
            inFlight[key] = created
            return created
        }

        final class WaiterGate: @unchecked Sendable {
            private let gateLock = NSLock()
            private var released = false
            private let onRelease: @Sendable (Bool) -> Void

            init(_ onRelease: @escaping @Sendable (Bool) -> Void) {
                self.onRelease = onRelease
            }

            func release(cancelIfLast: Bool) {
                gateLock.lock()
                guard !released else {
                    gateLock.unlock()
                    return
                }
                released = true
                gateLock.unlock()
                onRelease(cancelIfLast)
            }
        }
        let waiterGate = WaiterGate { [weak self] cancelIfLast in
            guard let self else { return }
            var toCancel: Task<Data, any Error>?
            self.lock.lock()
            let remaining = max(0, (self.inFlightWaiters[key] ?? 1) - 1)
            if remaining == 0 {
                self.inFlightWaiters.removeValue(forKey: key)
                if cancelIfLast, self.inFlight[key] == task {
                    self.inFlight.removeValue(forKey: key)
                    toCancel = task
                }
            } else {
                self.inFlightWaiters[key] = remaining
            }
            self.lock.unlock()
            toCancel?.cancel()
        }

        do {
            let data = try await withTaskCancellationHandler {
                try await task.value
            } onCancel: {
                waiterGate.release(cancelIfLast: true)
            }
            waiterGate.release(cancelIfLast: false)
            let expectedLength = Int(chunkEnd - chunkStart + 1)
            guard data.count == expectedLength else {
                removeInFlight(key: key, task: task)
                throw DirectServiceError("分块数据不完整")
            }
            completeChunk(key: key, data: data)
            return data
        } catch {
            waiterGate.release(cancelIfLast: true)
            removeInFlight(key: key, task: task)
            throw error
        }
    }

    /// Fires up to `count` aligned read-ahead chunk fetches past `afterByte`
    /// while cancelling stale prefetches from distant seek positions.
    public func prefetchAhead(
        url: URL,
        afterByte: Int64,
        totalLength: Int64,
        count: Int = 3,
        fetcher: @escaping @Sendable (Int64, Int64) async throws -> Data
    ) {
        let nextByte = afterByte + 1
        guard nextByte >= 0, nextByte < totalLength, count > 0 else { return }
        let startIndex = nextByte / chunkSize
        let maxIndex = (totalLength - 1) / chunkSize
        let endIndex = min(maxIndex, startIndex + Int64(min(count, 3)) - 1)
        guard startIndex <= endIndex else { return }

        var toCancel: [Task<Void, Never>] = []

        lock.lock()
        guard !stopped else {
            lock.unlock()
            return
        }
        for (key, entry) in prefetchTasks where key.url == url {
            if key.index < startIndex - 1 || key.index > endIndex + 4 {
                prefetchTasks.removeValue(forKey: key)
                toCancel.append(entry.task)
            }
        }
        for idx in startIndex...endIndex {
            let key = ChunkKey(url: url, index: idx)
            if chunkCache[key] != nil || inFlight[key] != nil || prefetchTasks[key] != nil {
                continue
            }
            let token = UUID()
            let task = Task<Void, Never> { [weak self] in
                guard let self else { return }
                _ = try? await self.fetchAlignedChunk(
                    url: url,
                    index: idx,
                    totalLength: totalLength,
                    fetcher: fetcher
                )
                self.removePrefetchTask(for: key, id: token)
            }
            prefetchTasks[key] = (id: token, task: task)
        }
        lock.unlock()

        toCancel.forEach { $0.cancel() }
    }

    public func cancelAll() {
        let tasksToCancel: [Task<Data, any Error>]
        let prefetchesToCancel: [Task<Void, Never>]
        lock.lock()
        stopped = true
        tasksToCancel = Array(inFlight.values)
        prefetchesToCancel = Array(prefetchTasks.values.map(\.task))
        inFlight.removeAll()
        inFlightWaiters.removeAll()
        prefetchTasks.removeAll()
        heads.removeAll()
        chunkCache.removeAll()
        lruOrder.removeAll()
        cachedBytes = 0
        lock.unlock()

        prefetchesToCancel.forEach { $0.cancel() }
        tasksToCancel.forEach { $0.cancel() }
    }

    // MARK: - Private helpers

    private func cachedChunk(for key: ChunkKey) -> Data? {
        lock.withLock {
            guard !stopped, let data = chunkCache[key] else { return nil }
            touchLRULocked(key)
            return data
        }
    }

    private func completeChunk(key: ChunkKey, data: Data) {
        lock.lock()
        inFlight.removeValue(forKey: key)
        if !stopped, !data.isEmpty, data.count <= maxCacheBytes {
            if let old = chunkCache.removeValue(forKey: key) {
                cachedBytes = max(0, cachedBytes - old.count)
                lruOrder.removeAll { $0 == key }
            }
            chunkCache[key] = data
            lruOrder.append(key)
            cachedBytes += data.count
            while cachedBytes > maxCacheBytes, !lruOrder.isEmpty {
                let oldest = lruOrder.removeFirst()
                if let evicted = chunkCache.removeValue(forKey: oldest) {
                    cachedBytes = max(0, cachedBytes - evicted.count)
                }
            }
        }
        lock.unlock()
    }

    private func removeInFlight(key: ChunkKey, task: Task<Data, any Error>) {
        lock.lock()
        if inFlight[key] == task {
            inFlight.removeValue(forKey: key)
        }
        lock.unlock()
    }

    private func removePrefetchTask(for key: ChunkKey, id: UUID) {
        lock.lock()
        if prefetchTasks[key]?.id == id {
            prefetchTasks.removeValue(forKey: key)
        }
        lock.unlock()
    }

    private func touchLRULocked(_ key: ChunkKey) {
        if let idx = lruOrder.firstIndex(of: key), idx != lruOrder.count - 1 {
            lruOrder.remove(at: idx)
            lruOrder.append(key)
        }
    }
}
