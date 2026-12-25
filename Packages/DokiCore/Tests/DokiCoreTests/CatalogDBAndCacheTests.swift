import Foundation
import Testing
@testable import DokiCore

@Suite("DokiCatalogDB and Cache v2")
struct CatalogDBAndCacheTests {
    private func makeSubject(id: String, bgmID: Int, title: String = "Test") -> Subject {
        Subject(
            id: id,
            bgmSubjectId: bgmID,
            title: title,
            originalTitle: title,
            tagline: "",
            synopsis: "Synopsis",
            year: 2025,
            season: "TV",
            genres: ["奇幻"],
            posterAsset: nil,
            backdropAsset: nil,
            accentHex: "#FF2D55",
            rating: 8.1,
            totalEpisodes: 12,
            weekday: 1,
            broadcastTime: "",
            followState: .watching,
            updateState: .available,
            isSeasonPick: false,
            posterURL: URL(string: "https://lain.bgm.tv/pic/cover/l/ab/cd/\(bgmID).jpg")
        )
    }

    private func makeEpisode(subjectID: String, bgmID: Int, number: Int) -> Episode {
        Episode(
            id: "bgm-ep-\(bgmID)",
            bgmEpisodeId: bgmID,
            subjectID: subjectID,
            number: number,
            sort: Double(number),
            title: "第 \(number) 话",
            synopsis: "",
            durationSeconds: 1440,
            airDate: nil,
            availability: .available
        )
    }

    @Test("DokiCatalogDB persists subjects, episodes, and stills with pinned protection under LRU prune")
    func dbPinAndLRUPrune() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("doki-db-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let db = DokiCatalogDB(fileURL: dir.appendingPathComponent("catalog.sqlite"))

        let pinned = makeSubject(id: "bgm-1", bgmID: 1, title: "Pinned")
        let oldUnpinned = makeSubject(id: "bgm-2", bgmID: 2, title: "Old")
        let recentUnpinned = makeSubject(id: "bgm-3", bgmID: 3, title: "Recent")

        db.upsertSubjects([pinned, oldUnpinned], pinnedIDs: ["bgm-1"], sync: true)
        db.saveEpisodes([makeEpisode(subjectID: "bgm-1", bgmID: 101, number: 1)], for: "bgm-1", isPinned: true, sync: true)
        db.saveEpisodes([makeEpisode(subjectID: "bgm-2", bgmID: 201, number: 1)], for: "bgm-2", isPinned: false, sync: true)
        db.saveEpisodeStillData(Data("still-pinned".utf8), for: "bgm-1", isPinned: true, sync: true)
        db.saveEpisodeStillData(Data("still-old".utf8), for: "bgm-2", isPinned: false, sync: true)

        Thread.sleep(forTimeInterval: 0.02)
        db.upsertSubjects([recentUnpinned], pinnedIDs: ["bgm-1"], sync: true)
        db.saveEpisodes([makeEpisode(subjectID: "bgm-3", bgmID: 301, number: 1)], for: "bgm-3", isPinned: false, sync: true)
        db.saveEpisodeStillData(Data("still-recent".utf8), for: "bgm-3", isPinned: false, sync: true)

        db.prune(maxUnpinnedSubjects: 1, maxUnpinnedEpisodeLists: 1, maxUnpinnedStills: 1, sync: true)

        #expect(db.subject(id: "bgm-1")?.title == "Pinned")
        #expect(db.subject(id: "bgm-3")?.title == "Recent")
        #expect(db.subject(id: "bgm-2") == nil)

        #expect(db.episodeRecord(for: "bgm-1")?.episodes.count == 1)
        #expect(db.episodeRecord(for: "bgm-3")?.episodes.count == 1)
        #expect(db.episodeRecord(for: "bgm-2") == nil)

        #expect(db.episodeStillData(for: "bgm-1") == Data("still-pinned".utf8))
        #expect(db.episodeStillData(for: "bgm-3") == Data("still-recent".utf8))
        #expect(db.episodeStillData(for: "bgm-2") == nil)
    }

    @Test("DokiCatalogDB strips provisional episodes and persists emptyConfirmed flag")
    func dbIgnoresProvisionalEpisodes() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("doki-db-prov-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let db = DokiCatalogDB(fileURL: dir.appendingPathComponent("catalog.sqlite"))

        let prov = Episode.provisional(subjectID: "bgm-9", number: 1)
        #expect(prov.isProvisional)
        #expect(prov.bgmEpisodeId == 0)

        db.saveEpisodes([prov], for: "bgm-9", isEmptyConfirmed: false, sync: true)
        #expect(db.episodeRecord(for: "bgm-9")?.episodes.isEmpty == true)

        db.saveEpisodes([], for: "bgm-10", isEmptyConfirmed: true, sync: true)
        #expect(db.episodeRecord(for: "bgm-10")?.isEmptyConfirmed == true)
    }

    @Test("BangumiRoute canonicalImageURL unifies official, mirror, and custom lain hosts and computes larger disk keys")
    func canonicalImageURLAndLargerKeys() {
        let mirror400 = URL(string: "https://lain.bangumi.lat/r/400/pic/cover/l/ab/cd/12345.jpg")!
        let official400 = URL(string: "https://lain.bgm.tv/r/400/pic/cover/l/ab/cd/12345.jpg")!
        let custom400 = URL(string: "https://lain.myproxy.example/r/400/pic/cover/l/ab/cd/12345.jpg")!
        let tmdb = URL(string: "https://image.tmdb.org/t/p/w500/abc.jpg")!

        #expect(BangumiRoute.canonicalImageURL(mirror400) == official400)
        #expect(BangumiRoute.canonicalImageURL(custom400) == official400)
        #expect(BangumiRoute.canonicalImageURL(tmdb) == nil)

        let larger = BangumiRoute.largerDiskImageKeys(for: mirror400)
        #expect(larger == [
            URL(string: "https://lain.bgm.tv/r/600/pic/cover/l/ab/cd/12345.jpg")!,
            URL(string: "https://lain.bgm.tv/pic/cover/l/ab/cd/12345.jpg")!
        ])
    }

    @Test("ResourceCache true LRU preserves recently read 1-hour entry over older untouched entry")
    func resourceCacheTrueLRUWithinOneHour() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("doki-lru-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        // Minimum budget in setBudget is 16 MB, so construct directly with a tight budget for deterministic eviction.
        let payload = Data(repeating: 0x41, count: 1024)
        let cache = ResourceCache(directory: dir, budget: 2300)

        _ = try await cache.value(key: "first", maxAge: 3600) { payload }
        try await Task.sleep(for: .milliseconds(25))
        _ = try await cache.value(key: "second", maxAge: 3600) { payload }
        try await Task.sleep(for: .milliseconds(25))
        // Touch "first" within maxAge (previously ignored because age < 3600 could never satisfy age > 3600).
        _ = try await cache.value(key: "first", maxAge: 3600) { Data(repeating: 0x42, count: 1024) }
        try await Task.sleep(for: .milliseconds(25))
        // Inserting "third" pushes total above 2300 bytes and must evict "second", NOT "first".
        _ = try await cache.value(key: "third", maxAge: 3600) { payload }

        #expect(await cache.existingData(key: "first") != nil)
        #expect(await cache.existingData(key: "third") != nil)
        #expect(await cache.existingData(key: "second") == nil)
    }
}
