import Foundation
import Testing
@testable import DokiCore

@Suite("Artwork map download and recovery")
struct ArtworkMapCacheTests {
    private let table = "# bangumi-tmdb-map v1\n42\ttv/90\t/Hero.jpg\t\tauto\n"
    private let source = URL(string: "https://map.example/table.tsv")!

    private func makeTempDir() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("doki-artwork-map-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    @Test("Concurrent cold lookups share one download and persist a validated map")
    func coalescedColdStart() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("map.tsv")
        let counter = FetchCounter(), data = Data(table.utf8)
        let started = AsyncSignal(), gate = AsyncSignal()
        let map = PublicArtworkMap(cacheURL: url, sources: [source], fetch: { _ in
            await counter.increment()
            await started.signal()
            await gate.wait()
            return data
        })
        async let first = map.lookup(42)
        await started.wait()
        async let second = map.lookup(42)
        await Task.yield()
        await gate.signal()
        let values = await [first, second]
        #expect(values.allSatisfy { $0?.backdropPath == "/Hero.jpg" })
        #expect(await counter.value == 1)
        #expect(try Data(contentsOf: url) == data)
    }

    @Test("An HTML CDN error cannot win over a valid alternate table")
    func invalidSourceFallsBack() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("map.tsv")
        let data = Data(table.utf8)
        let alternate = URL(string: "https://alternate.example/table.tsv")!
        let map = PublicArtworkMap(cacheURL: url, sources: [source, alternate], fetch: { url in
            url.host == "map.example" ? Data("<html>blocked</html>".utf8) : data
        })
        #expect(await map.lookup(42)?.backdropPath == "/Hero.jpg")
        #expect(try Data(contentsOf: url) == data)
    }

    @Test("A slow first CDN does not hold a valid alternate until timeout")
    func stalledSource() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("map.tsv")
        let data = Data(table.utf8)
        let alternate = URL(string: "https://alternate.example/table.tsv")!
        let counter = FetchCounter()
        let map = PublicArtworkMap(cacheURL: url, sources: [source, alternate], fetch: { url in
            if url.host == "map.example" {
                do { try await Task.sleep(for: .seconds(30)) }
                catch { await counter.increment(); throw error }
            }
            return data
        })
        #expect(await map.lookup(42)?.mediaID == 90)
        #expect(await counter.value == 1) // losing download was cancelled
    }

    @Test("Stale disk matches return before refresh, and failures retain them with backoff")
    func staleWhileOffline() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("map.tsv")
        let data = Data(table.utf8), counter = FetchCounter()
        try data.write(to: url)
        let fixedNow = Date()
        try FileManager.default.setAttributes([.modificationDate: fixedNow.addingTimeInterval(-7 * 3600)], ofItemAtPath: url.path)
        let fetchGate = AsyncSignal()
        let fetchFinished = AsyncSignal()
        let map = PublicArtworkMap(cacheURL: url, sources: [source], fetch: { _ in
            await counter.increment()
            await fetchGate.wait()
            await fetchFinished.signal()
            throw URLError(.notConnectedToInternet)
        }, now: { fixedNow })
        // Lookup must return stale disk entry without waiting for fetchGate to be released.
        #expect(await map.lookup(42)?.mediaID == 90)
        #expect(await fetchFinished.isSignaled == false)
        await fetchGate.signal()
        await fetchFinished.wait()
        // Allow actor to record the failure backoff before the second lookup.
        for _ in 0..<20 {
            await Task.yield()
        }
        #expect(await map.lookup(42)?.mediaID == 90)
        #expect(await counter.value == 1)
        #expect(try Data(contentsOf: url) == data)
    }

    @Test("Fresh disk matches need no network")
    func freshCache() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("map.tsv")
        let data = Data(table.utf8), counter = FetchCounter()
        try data.write(to: url)
        let map = PublicArtworkMap(cacheURL: url, sources: [source], fetch: { _ in
            await counter.increment()
            throw URLError(.notConnectedToInternet)
        })
        #expect(await map.lookup(42)?.mediaID == 90)
        #expect(await counter.value == 0)
    }

    @Test("A cold failure backs off instead of downloading on every lookup")
    func coldFailureBackoff() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("map.tsv")
        let counter = FetchCounter()
        let fixedNow = Date()
        let map = PublicArtworkMap(cacheURL: url, sources: [source], fetch: { _ in
            await counter.increment()
            throw URLError(.notConnectedToInternet)
        }, now: { fixedNow })
        #expect(await map.lookup(42) == nil)
        #expect(await map.lookup(42) == nil)
        #expect(await counter.value == 1)
    }

    @Test("Warm-up starts cold map download in background without awaiting completion")
    func warmUpStartsInBackground() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("map.tsv")
        let counter = FetchCounter(), data = Data(table.utf8)
        let fetchGate = AsyncSignal()
        let fetchCompleted = AsyncSignal()
        let map = PublicArtworkMap(cacheURL: url, sources: [source], fetch: { _ in
            await counter.increment()
            await fetchGate.wait()
            await fetchCompleted.signal()
            return data
        })
        // warmUp() must return while the background fetch is still blocked on fetchGate.
        await map.warmUp()
        #expect(await fetchCompleted.isSignaled == false)
        await fetchGate.signal()
        let entry = await map.lookup(42)
        #expect(entry?.backdropPath == "/Hero.jpg")
        #expect(await counter.value == 1)
    }

    @Test("Cold lookup caps initial wait while background download keeps running to disk")
    func coldLookupDoesNotBlockOnSlowDownload() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("map.tsv")
        let data = Data(table.utf8)
        let fetchGate = AsyncSignal()
        let map = PublicArtworkMap(cacheURL: url, sources: [source], fetch: { _ in
            await fetchGate.wait()
            return data
        }, initialWaitSeconds: 0.05)
        // Must return nil once initialWaitSeconds elapses, while fetch is still blocked on fetchGate.
        #expect(await map.lookup(42) == nil)
        await fetchGate.signal()
        // Poll briefly for background task to flush the downloaded table to disk.
        var backdropPath: String?
        for _ in 0..<50 {
            backdropPath = await map.lookup(42)?.backdropPath
            if backdropPath != nil && FileManager.default.fileExists(atPath: url.path) { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(backdropPath == "/Hero.jpg")
        #expect(try Data(contentsOf: url) == data)
    }

    @Test("Production CDN transport can cold-load a real public map", .enabled(if: ProcessInfo.processInfo.environment["DOKI_LIVE_METADATA"] == "1"))
    func liveColdDownload() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let map = PublicArtworkMap(cacheURL: dir.appendingPathComponent("map.tsv"))
        let start = ContinuousClock.now
        let entry = try #require(await map.lookup(554779))
        #expect(entry.backdropURL != nil)
        print("LIVE_COLD_MAP subject=\(entry.subjectID) elapsed=\(start.duration(to: .now)) keyRequired=false")
    }
}

private actor FetchCounter {
    private(set) var value = 0
    func increment() { value += 1 }
}

private actor AsyncSignal {
    private(set) var isSignaled = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func signal() {
        isSignaled = true
        let pending = waiters
        waiters.removeAll()
        pending.forEach { $0.resume() }
    }

    func wait() async {
        if isSignaled { return }
        await withCheckedContinuation { continuation in
            waiters.append(continuation)
        }
    }
}
