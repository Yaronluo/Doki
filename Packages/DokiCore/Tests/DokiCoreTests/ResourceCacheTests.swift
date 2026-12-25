import Foundation
import Testing
@testable import DokiCore

private actor Loads {
    var count = 0
    func next() async -> Data { count += 1; try? await Task.sleep(for: .milliseconds(40)); return Data("value".utf8) }
}
struct ResourceCacheTests {
    private func root() -> URL {
        URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent(".local/artifacts/INFRA-001/cache-tests/" + UUID().uuidString)
    }
    @Test func concurrentAndRestart() async throws {
        let dir = root(); defer { try? FileManager.default.removeItem(at: dir) }
        let cache = ResourceCache(directory: dir, budget: 10000), loads = Loads()
        try await withThrowingTaskGroup(of: Data.self) { group in
            for _ in 0..<10 { group.addTask { try await cache.value(key: "a", maxAge: 100) { await loads.next() } } }
            for try await value in group { #expect(value == Data("value".utf8)) }
        }
        #expect(await loads.count == 1)
        let restarted = ResourceCache(directory: dir, budget: 10000)
        let value = try await restarted.value(key: "a", maxAge: 100) { throw URLError(.notConnectedToInternet) }
        #expect(value == Data("value".utf8))
    }
    @Test func staleFailureAndForce() async throws {
        let dir = root(); defer { try? FileManager.default.removeItem(at: dir) }
        let cache = ResourceCache(directory: dir, budget: 10000)
        _ = try await cache.value(key: "a", maxAge: 0) { Data([1]) }
        #expect(try await cache.value(key: "a", maxAge: 0) { throw URLError(.timedOut) } == Data([1]))
        #expect(try await cache.value(key: "a", maxAge: 0, force: true) { Data([2]) } == Data([2]))
    }
    @Test func staleWhileRevalidateReturnsImmediatelyAndRefreshes() async throws {
        let dir = root(); defer { try? FileManager.default.removeItem(at: dir) }
        let cache = ResourceCache(directory: dir, budget: 10000)
        _ = try await cache.value(key: "a", maxAge: 0) { Data([1]) }
        let loads = Loads()
        let value = try await cache.value(key: "a", maxAge: 0, staleWhileRevalidate: true) { await loads.next() }
        #expect(value == Data([1]))
        try await Task.sleep(for: .milliseconds(150))
        #expect(await loads.count == 1)
        let refreshed = try await cache.value(key: "a", maxAge: 100) { Data([9]) }
        #expect(refreshed == Data("value".utf8))
    }
    @Test func failedReentryCannotMakeOldDataLookFreshAgain() async throws {
        let dir = root(); defer { try? FileManager.default.removeItem(at: dir) }
        let cache = ResourceCache(directory: dir, budget: 10000)
        _ = try await cache.value(key: "a", maxAge: 3600) { Data([1]) }
        _ = try await cache.value(key: "a", maxAge: 3600, force: true) { throw URLError(.notConnectedToInternet) }
        _ = try await cache.value(key: "a", maxAge: 3600) { Data([2]) }
        #expect(await cache.wasStale("a"))
        // A later successful active fetch clears the recovery state.
        #expect(try await cache.value(key: "a", maxAge: 3600, force: true) { Data([2]) } == Data([2]))
        #expect(await cache.wasStale("a") == false)
    }
    @Test func clearDuringFetchCannotResurrectDisk() async throws {
        let dir = root(); defer { try? FileManager.default.removeItem(at: dir) }
        let cache = ResourceCache(directory: dir, budget: 10000)
        let task = Task { try await cache.value(key: "a", maxAge: 100) { try? await Task.sleep(for: .milliseconds(100)); return Data([1]) } }
        try await Task.sleep(for: .milliseconds(20)); await cache.clear()
        _ = await task.result
        #expect(await cache.size() == 0)
    }
    @Test func corruptEntryAndCapacityRecover() async throws {
        let dir = root(); defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data("broken".utf8).write(to: dir.appendingPathComponent(ResourceCache.digest("a")))
        let cache = ResourceCache(directory: dir, budget: 300)
        for key in ["a", "b", "c"] { _ = try await cache.value(key: key, maxAge: 100) { Data(repeating: 1, count: 100) } }
        #expect(await cache.size() <= 300)
    }
    @Test func queuePreservesOfflineOrderAndReceiptIdentity() throws {
        var queue = AccountIntentQueue()
        queue.enqueue(scope: "hub|42:1", entity: "episode:1", value: 1)
        queue.enqueue(scope: "hub|42:1", entity: "episode:1", value: 0)
        #expect(queue.items.map(\.expectedRevision) == ["0", "1"])
        let first = queue.items[0]
        queue = try JSONDecoder().decode(AccountIntentQueue.self, from: JSONEncoder().encode(queue))
        #expect(queue.items[0].id == first.id)
        queue.acknowledge(first, revision: "1")
        #expect(queue.items.count == 1 && queue.items[0].value == 0)
        #expect(queue.revisions["hub|42:1|episode:1"] == "1")
    }
}

private actor CancelledCacheLoad {
    var count = 0
    private var started = false
    func load() async throws -> Data {
        count += 1; started = true
        try await Task.sleep(for: .milliseconds(500))
        return Data([42])
    }
    func hasStarted() -> Bool { started }
}

extension ResourceCacheTests {
    @Test("Cancelling one cache reader returns promptly while another reader keeps the shared load")
    func cancelledReaderDoesNotWaitForTheWholeNetworkBudget() async throws {
        let dir = root(); defer { try? FileManager.default.removeItem(at: dir) }
        let cache = ResourceCache(directory: dir, budget: 10000)
        let loader = CancelledCacheLoad()
        let first = Task { try await cache.value(key: "cancel", maxAge: 100) { try await loader.load() } }
        while !(await loader.hasStarted()) { await Task.yield() }
        let start = ContinuousClock.now
        first.cancel()
        let second = Task { try await cache.value(key: "cancel", maxAge: 100) { try await loader.load() } }
        do { _ = try await first.value; Issue.record("A cancelled reader must throw CancellationError") }
        catch is CancellationError {} catch { Issue.record("Unexpected cancellation error") }
        #expect(start.duration(to: .now) < .milliseconds(250))
        #expect(try await second.value == Data([42]))
        #expect(await loader.count == 1, "Cancellation must not discard the still-running shared load")
    }
}

extension ResourceCacheTests {
    @Test("An immediate forced refresh cannot join a previous completed task")
    func forcedReadAfterCompletionStartsANewLoad() async throws {
        let dir = root(); defer { try? FileManager.default.removeItem(at: dir) }
        let cache = ResourceCache(directory: dir, budget: 10000)
        for value in UInt8(0)..<10 {
            let data = try await cache.value(key: "force", maxAge: 100, force: true) { Data([value]) }
            #expect(data == Data([value]))
        }
    }

    @Test("Binary cache envelope reads legacy JSON entries and avoids Base64 bloat")
    func binaryEnvelopeAndLegacyCompatibility() async throws {
        let dir = root(); defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        struct LegacyEntry: Codable { let version: Int; let saved: Date; let data: Data }
        let legacyPayload = Data(repeating: 0xAB, count: 256)
        let legacyBytes = try JSONEncoder().encode(LegacyEntry(version: 1, saved: .now, data: legacyPayload))
        try legacyBytes.write(to: dir.appendingPathComponent(ResourceCache.digest("legacy")))

        let cache = ResourceCache(directory: dir, budget: 100_000)
        let readLegacy = try await cache.value(key: "legacy", maxAge: 100) { Data() }
        #expect(readLegacy == legacyPayload)

        let binaryPayload = Data(repeating: 0xCD, count: 512)
        let saved = try await cache.value(key: "binary", maxAge: 100) { binaryPayload }
        #expect(saved == binaryPayload)
        let rawOnDisk = try Data(contentsOf: dir.appendingPathComponent(ResourceCache.digest("binary")))
        #expect(rawOnDisk.count == binaryPayload.count + 12)
        #expect(String(decoding: rawOnDisk.prefix(4), as: UTF8.self) == "DOK1")
        let reopened = ResourceCache(directory: dir, budget: 100_000)
        let reloaded = try await reopened.value(key: "binary", maxAge: 100) { throw URLError(.notConnectedToInternet) }
        #expect(reloaded == binaryPayload)
    }

    @Test("Disabling error backoff lets artwork retries hit the network immediately")
    func transientRetryWithoutBackoff() async throws {
        let dir = root(); defer { try? FileManager.default.removeItem(at: dir) }
        let cache = ResourceCache(directory: dir, budget: 10000)
        await #expect(throws: URLError.self) {
            _ = try await cache.value(key: "img", maxAge: 100, backoffOnError: false) {
                throw URLError(.timedOut)
            }
        }
        let recovered = try await cache.value(key: "img", maxAge: 100, backoffOnError: false) {
            Data([7, 8, 9])
        }
        #expect(recovered == Data([7, 8, 9]))
    }

    @Test("ContentSnapshotStore direct reads do not corrupt during concurrent atomic writes")
    func snapshotStoreConcurrentReadDuringWrite() async throws {
        let ns = "test.snapshot.concurrent.\(UUID().uuidString)"
        let store = ContentSnapshotStore(namespace: ns)
        defer { store.clear() }

        store.writeSync(["k": "init"], key: "snap")
        for i in 0..<25 {
            store.write(["k": "v\(i)", "pad": String(repeating: "x", count: 4096)], key: "snap")
            let data = try #require(store.read("snap"))
            let decoded = try JSONDecoder().decode([String: String].self, from: data)
            #expect(decoded["k"] == "v\(i)")
        }
    }
}
