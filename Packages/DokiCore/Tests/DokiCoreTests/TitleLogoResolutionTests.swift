import Foundation
import Testing
@testable import DokiCore

@Suite("Title logo resolution cache")
struct TitleLogoResolutionTests {
    private func storeURL() throws -> URL {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { root.deleteLastPathComponent() }
        let directory = root.appendingPathComponent(".local/artifacts/ARTWORK-CACHE-001/title-logo/\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appendingPathComponent("resolution.json")
    }

    @Test("Hits persist and misses expire after the three-day TTL")
    func hitAndMissTTL() async throws {
        let url = try storeURL()
        let clock = MutableClock(Date(timeIntervalSince1970: 1_700_000_000))
        let store = TitleLogoResolutionStore(fileURL: url, now: { clock.now })
        await store.recordHit(subjectID: 42, logoPath: "/Logo.png", logoAspect: 2.4, mediaType: "tv", mediaID: 90)
        #expect(await store.lookup(42)?.logoURL?.absoluteString == "https://image.tmdb.org/t/p/w500/Logo.png")
        await store.recordMiss(subjectID: 7, mediaType: "tv", mediaID: 11)
        #expect(await store.lookup(7)?.logoPath == nil)
        clock.now = clock.now.addingTimeInterval(TitleLogoResolutionStore.missTTL + 1)
        #expect(await store.lookup(7) == nil)
        #expect(await store.lookup(42)?.logoPath == "/Logo.png")
    }

    @Test("Restart restores the on-disk resolution table")
    func restart() async throws {
        let url = try storeURL()
        let first = TitleLogoResolutionStore(fileURL: url)
        await first.recordHit(subjectID: 9, logoPath: "/A.png", logoAspect: 1.5, mediaType: "movie", mediaID: 3)
        let second = TitleLogoResolutionStore(fileURL: url)
        #expect(await second.lookup(9)?.mediaID == 3)
        #expect(await second.lookup(9)?.logoAspect == 1.5)
    }

    @Test("TMDB logo picker prefers zh then original language")
    func pickLanguageOrder() {
        let logos: [TMDBImages.Logo] = [
            .init(file_path: "/EN.png", aspect_ratio: 2, iso_639_1: "en", vote_average: 9),
            .init(file_path: "/JA.png", aspect_ratio: 2.1, iso_639_1: "ja", vote_average: 5),
            .init(file_path: "/ZH.png", aspect_ratio: 2.2, iso_639_1: "zh", vote_average: 1),
            .init(file_path: "/NONE.png", aspect_ratio: 3, iso_639_1: nil, vote_average: 10),
        ]
        let picked = DirectTMDBClient.pickTitleLogo(logos, originalLanguage: "ja")
        #expect(picked?.path == "/ZH.png")
        let withoutZH = DirectTMDBClient.pickTitleLogo(logos.filter { $0.iso_639_1 != "zh" }, originalLanguage: "ja")
        #expect(withoutZH?.path == "/JA.png")
    }
}

private final class MutableClock: @unchecked Sendable {
    var now: Date
    init(_ now: Date) { self.now = now }
}

@Suite("Artwork disk stale-while-revalidate")
struct ArtworkDiskSWRTests {
    private func root() -> URL {
        URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent(".local/artifacts/ARTWORK-CACHE-001/swr/\(UUID().uuidString)")
    }

    @Test("Expired artwork bytes return immediately while a refresh runs")
    func artworkBytesUseSWR() async throws {
        let dir = root(); defer { try? FileManager.default.removeItem(at: dir) }
        let cache = ResourceCache(directory: dir, budget: 100_000)
        _ = try await cache.value(key: "poster", maxAge: 0) { Data([1, 2, 3]) }
        actor Loads { var count = 0; func bump() async -> Data { count += 1; try? await Task.sleep(for: .milliseconds(80)); return Data([9, 9, 9]) } }
        let loads = Loads()
        let first = try await cache.value(key: "poster", maxAge: 0, staleWhileRevalidate: true) { await loads.bump() }
        #expect(first == Data([1, 2, 3]))
        try await Task.sleep(for: .milliseconds(150))
        #expect(await loads.count == 1)
        #expect(try await cache.value(key: "poster", maxAge: 100) { Data([0]) } == Data([9, 9, 9]))
    }
}
