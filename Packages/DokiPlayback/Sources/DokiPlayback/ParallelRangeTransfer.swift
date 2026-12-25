import Foundation
import DokiCore

/// Bounded parallel HTTP Range downloader for large progressive MP4 streams.
/// Fetches contiguous 512 KiB chunks in parallel and emits them strictly in
/// byte order so `MediaProxyClientSink` backpressure can still throttle reads.
public final class ParallelRangeTransfer: @unchecked Sendable {
    public static let defaultChunkSize: Int64 = 512 * 1024
    public static let minimumEligibleLength: Int64 = 1 * 1024 * 1024

    private let maxConcurrency: Int
    private let chunkSize: Int64
    private let lock = NSLock()
    private var cancelled = false
    private var paused = false
    private var activeTasks: [Task<Void, any Error>] = []
    private var pauseWaiters: [UUID: CheckedContinuation<Void, Never>] = [:]

    public init(maxConcurrency: Int = 4, chunkSize: Int64 = ParallelRangeTransfer.defaultChunkSize) {
        self.maxConcurrency = max(1, min(maxConcurrency, 6))
        self.chunkSize = max(64 * 1024, chunkSize)
    }

    public func suspendReading() {
        lock.lock()
        paused = true
        lock.unlock()
    }

    public func resumeReading() {
        lock.lock()
        paused = false
        let waiters = Array(pauseWaiters.values)
        pauseWaiters.removeAll()
        lock.unlock()
        waiters.forEach { $0.resume() }
    }

    public func cancel() {
        lock.lock()
        cancelled = true
        paused = false
        let tasks = activeTasks
        activeTasks.removeAll()
        let waiters = Array(pauseWaiters.values)
        pauseWaiters.removeAll()
        lock.unlock()
        waiters.forEach { $0.resume() }
        tasks.forEach { $0.cancel() }
    }

    private func waitIfPaused() async throws {
        while true {
            try Task.checkCancellation()
            let (isCancelled, shouldWait): (Bool, Bool) = lock.withLock {
                (cancelled, !cancelled && paused)
            }
            if isCancelled { throw CancellationError() }
            if !shouldWait { return }
            let waiterID = UUID()
            await withTaskCancellationHandler {
                await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                    lock.lock()
                    if cancelled || !paused || Task.isCancelled {
                        lock.unlock()
                        continuation.resume()
                    } else {
                        pauseWaiters[waiterID] = continuation
                        lock.unlock()
                    }
                }
            } onCancel: {
                let pending: CheckedContinuation<Void, Never>? = self.lock.withLock {
                    self.pauseWaiters.removeValue(forKey: waiterID)
                }
                pending?.resume()
            }
        }
    }

    /// Streams `[startByte, endByte]` inclusive in ordered chunks using
    /// `fetchChunk(start, end)` and delivers ordered bytes to `onData`.
    public func stream(
        startByte: Int64,
        endByte: Int64,
        fetchChunk: @escaping @Sendable (Int64, Int64) async throws -> Data,
        onData: @escaping @Sendable (Data) throws -> Void
    ) async throws {
        guard startByte >= 0, endByte >= startByte else { return }
        var ranges: [(Int64, Int64)] = []
        var cursor = startByte
        while cursor <= endByte {
            let chunkEnd = min(endByte, cursor + chunkSize - 1)
            ranges.append((cursor, chunkEnd))
            cursor = chunkEnd + 1
        }
        guard !ranges.isEmpty else { return }

        let streamTask = Task<Void, any Error> {
            var nextToSchedule = 0
            var nextToEmit = 0
            var completed: [Int: Data] = [:]

            try await withThrowingTaskGroup(of: (Int, Data).self) { group in
                defer { group.cancelAll() }
                func scheduleOne() {
                    guard !self.lock.withLock({ self.cancelled }), nextToSchedule < ranges.count else { return }
                    let idx = nextToSchedule
                    nextToSchedule += 1
                    let (s, e) = ranges[idx]
                    group.addTask {
                        try await self.waitIfPaused()
                        let data = try await fetchChunk(s, e)
                        return (idx, data)
                    }
                }

                let initial = min(maxConcurrency, ranges.count)
                for _ in 0..<initial { scheduleOne() }

                while let (idx, data) = try await group.next() {
                    try Task.checkCancellation()
                    if self.lock.withLock({ self.cancelled }) { throw CancellationError() }
                    completed[idx] = data
                    while let ready = completed.removeValue(forKey: nextToEmit) {
                        try onData(ready)
                        nextToEmit += 1
                    }
                    // Cap out-of-order memory to `maxConcurrency` chunks ahead of `nextToEmit`.
                    while nextToSchedule < ranges.count,
                          nextToSchedule - nextToEmit < maxConcurrency * 2 {
                        scheduleOne()
                    }
                }
            }
        }
        let cancelledEarly: Bool = lock.withLock {
            if cancelled { return true }
            activeTasks.append(streamTask)
            return false
        }
        if cancelledEarly {
            streamTask.cancel()
            throw CancellationError()
        }
        defer {
            lock.withLock {
                activeTasks.removeAll { $0 == streamTask }
            }
        }
        try await withTaskCancellationHandler {
            try await streamTask.value
        } onCancel: {
            self.cancel()
        }
    }
}
