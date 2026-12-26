import Foundation
import CryptoKit

/// Rebuildable data only. User intentions, progress and credentials never enter this store.
public actor ResourceCache {
    public static let catalog = ResourceCache(directory: directory("catalog"), budget: 64 * 1024 * 1024)
    public static let artwork = ResourceCache(directory: directory("artwork"), budget: 256 * 1024 * 1024)
    private static let binaryMagic: [UInt8] = [0x44, 0x4F, 0x4B, 0x31]
    private struct Entry: Codable { let version: Int; let saved: Date; let data: Data }
    private let directory: URL
    private var budget: Int
    private var trackedBytes: Int?
    private var scanningBytes = false
    private var pending: [String: (UUID, Task<Data, any Error>)] = [:]
    private var failures: [String: Date] = [:]
    private var generation = UUID()
    private var staleKeys: Set<String> = []
    /// In-memory true-LRU access clock keyed by file digest; complements disk mtime
    /// so entries whose `maxAge <= 3600` still receive genuine LRU prioritization.
    private var accessTimes: [String: Date] = [:]
    private var lastMtimeTouch: [String: Date] = [:]
    public func wasStale(_ key: String) -> Bool { staleKeys.contains(key) }
    public init(directory: URL, budget: Int) { self.directory = directory; self.budget = budget }
    public nonisolated static func directory(_ name: String) -> URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("DokiResources-v1/" + name, isDirectory: true)
    }
    public nonisolated static func digest(_ value: String) -> String {
        SHA256.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined()
    }
    private func file(_ key: String) -> URL { directory.appendingPathComponent(Self.digest(key)) }
    private static func decodeEntry(from raw: Data) -> (saved: Date, data: Data)? {
        if raw.count >= 12, raw.prefix(4).elementsEqual(binaryMagic) {
            var bigEndianBits: UInt64 = 0
            _ = withUnsafeMutableBytes(of: &bigEndianBits) { dest in
                raw.copyBytes(to: dest, from: raw.startIndex + 4 ..< raw.startIndex + 12)
            }
            let interval = Double(bitPattern: UInt64(bigEndian: bigEndianBits))
            guard interval.isFinite else { return nil }
            return (Date(timeIntervalSince1970: interval), Data(raw.dropFirst(12)))
        }
        guard let entry = try? JSONDecoder().decode(Entry.self, from: raw), entry.version == 1 else { return nil }
        return (entry.saved, entry.data)
    }
    private static func encodeEntry(_ data: Data, saved: Date) -> Data {
        var encoded = Data(capacity: 12 + data.count)
        encoded.append(contentsOf: binaryMagic)
        var bigEndianBits = saved.timeIntervalSince1970.bitPattern.bigEndian
        withUnsafeBytes(of: &bigEndianBits) { encoded.append(contentsOf: $0) }
        encoded.append(data)
        return encoded
    }
    public func value(key: String, maxAge: TimeInterval, force: Bool = false,
                      staleWhileRevalidate: Bool = false,
                      backoffOnError: Bool = true,
                      shouldCache: (@Sendable (Data) -> Bool)? = nil,
                      load: @escaping @Sendable () async throws -> Data) async throws -> Data {
        try Task.checkCancellation()
        let url = file(key)
        let readEpoch = generation
        let old = await Task.detached(priority: .userInitiated) {
            (try? Data(contentsOf: url, options: .mappedIfSafe)).flatMap(Self.decodeEntry(from:))
        }.value
        try Task.checkCancellation()
        let now = Date()
        let effectiveOld = (readEpoch == generation) ? old : nil
        let usable = effectiveOld.flatMap { entry -> (saved: Date, data: Data)? in
            guard now.timeIntervalSince(entry.saved) < 30 * 86400 else { return nil }
            if let shouldCache, !shouldCache(entry.data) { return nil }
            return entry
        }
        let fileName = url.lastPathComponent
        if !force, !staleKeys.contains(key), let usable, now.timeIntervalSince(usable.saved) < maxAge {
            recordAccess(fileName: fileName, url: url, now: now)
            staleKeys.remove(key)
            return usable.data
        }
        // Optional data such as episode stills can paint from the last good
        // response immediately; the same request refreshes in the background.
        if !force, staleWhileRevalidate, let usable {
            recordAccess(fileName: fileName, url: url, now: now)
            let backingOff = failures[key].map { $0 > now } ?? false
            if pending[key] == nil, !backingOff {
                beginRefresh(key: key, epoch: generation, backoffOnError: backoffOnError, shouldCache: shouldCache, load: load)
            }
            staleKeys.insert(key)
            return usable.data
        }
        if let active = pending[key] { return try await readShared(key: key, token: active.0, task: active.1) }
        if !force, backoffOnError, let until = failures[key], until > Date() {
            if let usable { staleKeys.insert(key); return usable.data }
            throw URLError(.resourceUnavailable)
        }
        let token = UUID(), epoch = generation
        let task = Task<Data, any Error> {
            do {
                let data = try await load()
                try Task.checkCancellation()
                guard data.count <= 12 * 1024 * 1024 else { throw URLError(.dataLengthExceedsMaximum) }
                if shouldCache?(data) ?? true {
                    await self.save(data, key: key, epoch: epoch)
                }
                return data
            } catch {
                if !(error is CancellationError), self.generation == epoch {
                    if backoffOnError {
                        if self.failures.count >= 512 { self.failures.removeAll(keepingCapacity: true) }
                        self.failures[key] = Date().addingTimeInterval(30)
                    }
                    if let usable { self.staleKeys.insert(key); return usable.data }
                }
                throw error
            }
        }
        pending[key] = (token, task)
        // The load, not its first reader, owns coalescing. Cancelling a reader
        // returns promptly without cancelling another screen's shared request.
        Task { [weak self] in
            _ = await task.result
            await self?.finishRefresh(key: key, token: token)
        }
        return try await readShared(key: key, token: token, task: task)
    }

    private func readShared(key: String, token: UUID, task: Task<Data, any Error>) async throws -> Data {
        do {
            let data = try await Self.waitForSharedLoad(task)
            finishRefresh(key: key, token: token)
            return data
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            finishRefresh(key: key, token: token)
            throw error
        }
    }

    private nonisolated static func waitForSharedLoad(_ task: Task<Data, any Error>) async throws -> Data {
        let waiter = CacheReadWaiter()
        let data = try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { continuation in
                if waiter.install(continuation) {
                    Task { waiter.resolve(await task.result) }
                }
            }
        } onCancel: { waiter.resolve(.failure(CancellationError())) }
        try Task.checkCancellation()
        return data
    }
    private func beginRefresh(key: String, epoch: UUID, backoffOnError: Bool = true, shouldCache: (@Sendable (Data) -> Bool)? = nil, load: @escaping @Sendable () async throws -> Data) {
        let token = UUID()
        let task = Task<Data, any Error> {
            do {
                let data = try await load()
                try Task.checkCancellation()
                guard data.count <= 12 * 1024 * 1024 else { throw URLError(.dataLengthExceedsMaximum) }
                if shouldCache?(data) ?? true {
                    await self.save(data, key: key, epoch: epoch)
                }
                return data
            } catch {
                if backoffOnError, !(error is CancellationError), self.generation == epoch {
                    if self.failures.count >= 512 { self.failures.removeAll(keepingCapacity: true) }
                    self.failures[key] = Date().addingTimeInterval(30)
                }
                throw error
            }
        }
        pending[key] = (token, task)
        Task { [weak self] in
            _ = try? await task.value
            await self?.finishRefresh(key: key, token: token)
        }
    }
    private func finishRefresh(key: String, token: UUID) {
        if pending[key]?.0 == token { pending[key] = nil }
    }
    private func save(_ data: Data, key: String, epoch: UUID) async {
        guard epoch == generation else { return }
        let directory = self.directory
        let target = file(key)
        let (previousSize, encodedCount) = await Task.detached(priority: .utility) {
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let previous = (try? target.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            let encoded = Self.encodeEntry(data, saved: .now)
            try? encoded.write(to: target, options: .atomic)
            return (previous, encoded.count)
        }.value
        guard epoch == generation else { return }
        failures[key] = nil; staleKeys.remove(key)
        let savedNow = Date()
        let savedName = target.lastPathComponent
        accessTimes[savedName] = savedNow
        lastMtimeTouch[savedName] = savedNow
        if let current = trackedBytes {
            let next = max(0, current - previousSize) + encodedCount
            trackedBytes = next
            if next > budget { trim() }
        } else if !scanningBytes {
            scanningBytes = true
            let scanDirectory = directory
            let scanEpoch = generation
            Task.detached(priority: .utility) { [weak self] in
                let total = Self.totalDirectoryBytes(in: scanDirectory)
                await self?.finishInitialSizeScan(total: total, epoch: scanEpoch)
            }
        }
    }
    private func finishInitialSizeScan(total: Int, epoch: UUID) {
        scanningBytes = false
        guard epoch == generation else { return }
        trackedBytes = total
        if total > budget { trim() }
    }
    private nonisolated static func totalDirectoryBytes(in directory: URL) -> Int {
        ((try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.fileSizeKey])) ?? []).reduce(0) { sum, url in
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            return sum + size
        }
    }
    public func setBudget(_ bytes: Int) {
        budget = max(16 * 1024 * 1024, bytes)
        let current = trackedBytes ?? files().reduce(0) { $0 + $1.1 }
        trackedBytes = current
        if current > budget { trim() }
    }
    public func size() -> Int {
        let total = files().reduce(0) { $0 + $1.1 }
        trackedBytes = total
        return total
    }
    /// Reads cached bytes if present on disk and within `maxAge`, without
    /// triggering any network request. Updates LRU recency on hit.
    public func existingData(key: String, maxAge: TimeInterval = 30 * 86400) async -> Data? {
        let url = file(key)
        let readEpoch = generation
        let decoded = await Task.detached(priority: .userInitiated) {
            (try? Data(contentsOf: url, options: .mappedIfSafe)).flatMap(Self.decodeEntry(from:))
        }.value
        guard readEpoch == generation, let decoded else { return nil }
        let now = Date()
        guard now.timeIntervalSince(decoded.saved) < maxAge else { return nil }
        recordAccess(fileName: url.lastPathComponent, url: url, now: now)
        return decoded.data
    }

    private func recordAccess(fileName: String, url: URL, now: Date) {
        if accessTimes.count >= 4096 { accessTimes.removeAll(keepingCapacity: true) }
        accessTimes[fileName] = now
        // In-memory `accessTimes` already provides exact LRU for active sessions;
        // throttle disk mtime syscalls to once per hour to avoid I/O churn while scrolling.
        let shouldTouchDisk = lastMtimeTouch[fileName].map { now.timeIntervalSince($0) >= 3600 } ?? false
        if shouldTouchDisk {
            if lastMtimeTouch.count >= 4096 { lastMtimeTouch.removeAll(keepingCapacity: true) }
            lastMtimeTouch[fileName] = now
            Task.detached(priority: .utility) {
                try? FileManager.default.setAttributes([.modificationDate: now], ofItemAtPath: url.path)
            }
        } else if lastMtimeTouch[fileName] == nil {
            if lastMtimeTouch.count >= 4096 { lastMtimeTouch.removeAll(keepingCapacity: true) }
            lastMtimeTouch[fileName] = now
        }
    }

    public func clear() {
        generation = UUID()
        scanningBytes = false
        for (_, task) in pending.values { task.cancel() }
        pending.removeAll(); failures.removeAll(); staleKeys.removeAll()
        accessTimes.removeAll(); lastMtimeTouch.removeAll()
        trackedBytes = 0
        try? FileManager.default.removeItem(at: directory)
    }
    private func files() -> [(URL, Int, Date)] {
        ((try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey])) ?? []).compactMap { url in
            guard let info = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]) else { return nil }
            let diskDate = info.contentModificationDate ?? .distantPast
            let effectiveDate = max(diskDate, accessTimes[url.lastPathComponent] ?? .distantPast)
            return (url, info.fileSize ?? 0, effectiveDate)
        }
    }
    private func trim() {
        let entries = files().sorted { $0.2 < $1.2 }; var total = entries.reduce(0) { $0 + $1.1 }
        for entry in entries where total > budget {
            if (try? FileManager.default.removeItem(at: entry.0)) != nil {
                total -= entry.1
                let name = entry.0.lastPathComponent
                accessTimes.removeValue(forKey: name)
                lastMtimeTouch.removeValue(forKey: name)
            }
        }
        trackedBytes = total
    }
}

/// Completion and cancellation can race on different executors. Resume the
/// reader exactly once; neither path changes the shared cache task's lifetime.
private final class CacheReadWaiter: @unchecked Sendable {
    private let lock = NSLock()
    private var result: Result<Data, any Error>?
    private var continuation: CheckedContinuation<Data, any Error>?
    func install(_ continuation: CheckedContinuation<Data, any Error>) -> Bool {
        let ready: Result<Data, any Error>? = lock.withLock {
            if let result { return result }
            self.continuation = continuation
            return nil as Result<Data, any Error>?
        }
        if let ready { continuation.resume(with: ready); return false }
        return true
    }
    func resolve(_ result: Result<Data, any Error>) {
        let waiting = lock.withLock {
            guard self.result == nil else { return nil as CheckedContinuation<Data, any Error>? }
            self.result = result
            let waiting = continuation
            continuation = nil
            return waiting
        }
        waiting?.resume(with: result)
    }
}

/// Serial file writes avoid repeatedly encoding large catalog snapshots on the UI thread.
public final class ContentSnapshotStore: @unchecked Sendable {
    private let queue = DispatchQueue(label: "Doki.content-snapshots", qos: .utility)
    private let root: URL
    private let pendingLock = NSLock()
    private var pendingKeys: [String: Int] = [:]
    public init(namespace: String) { root = ResourceCache.directory("snapshots/" + ResourceCache.digest(namespace)) }
    public func read(_ key: String) -> Data? {
        let hasPending = pendingLock.withLock { (pendingKeys[key] ?? 0) > 0 }
        if hasPending {
            queue.sync {}
        }
        return try? Data(contentsOf: root.appendingPathComponent(ResourceCache.digest(key)))
    }
    public func write<T: Encodable & Sendable>(_ value: T, key: String) {
        pendingLock.withLock { pendingKeys[key, default: 0] += 1 }
        queue.async { [self] in
            Self.writeFile(value, key: key, root: root)
            pendingLock.withLock {
                let remaining = (pendingKeys[key] ?? 1) - 1
                if remaining <= 0 {
                    pendingKeys.removeValue(forKey: key)
                } else {
                    pendingKeys[key] = remaining
                }
            }
        }
    }
    /// Same payload as ``write``, but finishes before returning so a reader on
    /// the same store can load the entry in the same turn (catalog-library
    /// first-page snapshots, tests).
    public func writeSync<T: Encodable & Sendable>(_ value: T, key: String) {
        queue.sync { Self.writeFile(value, key: key, root: root) }
    }
    private static func writeFile<T: Encodable>(_ value: T, key: String, root: URL) {
        guard let data = try? JSONEncoder().encode(value), data.count < 8 * 1024 * 1024 else { return }
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try? data.write(to: root.appendingPathComponent(ResourceCache.digest(key)), options: .atomic)
    }
    public func remove(_ key: String) { queue.sync { try? FileManager.default.removeItem(at: root.appendingPathComponent(ResourceCache.digest(key))) } }
    public func clear() { queue.sync { try? FileManager.default.removeItem(at: root) } }
}

public actor RequestSlots {
    private var available: Int
    private var waiters: [CheckedContinuation<Void, Never>] = []
    public init(limit: Int) { available = max(1, limit) }
    public func acquire() async throws {
        if available > 0 { available -= 1 } else { await withCheckedContinuation { waiters.append($0) } }
        if Task.isCancelled { release(); throw CancellationError() }
    }
    public func release() {
        if waiters.isEmpty { available += 1 } else { waiters.removeFirst().resume() }
    }
}
