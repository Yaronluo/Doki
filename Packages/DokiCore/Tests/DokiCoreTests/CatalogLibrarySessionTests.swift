import Foundation
import Testing
@testable import DokiCore

struct CatalogLibrarySessionTests {
    private func store() -> ContentSnapshotStore {
        ContentSnapshotStore(namespace: "catalog-library-session-tests-\(UUID().uuidString)")
    }

    private func subject(_ id: Int, title: String = "番剧") -> Subject {
        Subject(
            id: "bgm-\(id)", bgmSubjectId: id, title: "\(title) \(id)", originalTitle: "Anime \(id)",
            tagline: "2024 · TV", synopsis: "简介", year: 2024, season: "TV", genres: ["日常"],
            posterAsset: nil, backdropAsset: nil, accentHex: "8BB8C8", rating: 7.5,
            totalEpisodes: 12, weekday: 1, broadcastTime: "00:00", followState: .planned,
            updateState: .available, isSeasonPick: false
        )
    }

    @Test func upsertKeepsMRUAndCapsEntries() {
        let store = store()
        defer { store.clear() }
        let identity = "direct|official|"
        for year in 2020...2026 {
            CatalogLibrarySession.upsert(
                CatalogLibrarySnapshotEntry(
                    query: CatalogLibraryQuery(year: year),
                    subjects: [subject(year)],
                    savedAt: .now
                ),
                identity: identity,
                into: store
            )
        }
        let file = CatalogLibrarySession.load(from: store)
        #expect(file?.identity == identity)
        #expect(file?.entries.count == CatalogLibrarySession.maxEntries)
        #expect(file?.entries.first?.query.year == 2026)
        #expect(file?.entries.last?.query.year == 2022)
    }

    @Test func identityMismatchDropsOldEntries() {
        let store = store()
        defer { store.clear() }
        CatalogLibrarySession.upsert(
            CatalogLibrarySnapshotEntry(query: .initial, subjects: [subject(1)]),
            identity: "a",
            into: store
        )
        CatalogLibrarySession.upsert(
            CatalogLibrarySnapshotEntry(query: .initial, subjects: [subject(2)]),
            identity: "b",
            into: store
        )
        #expect(CatalogLibrarySession.entry(from: store, identity: "a", query: .initial) == nil)
        #expect(CatalogLibrarySession.entry(from: store, identity: "b", query: .initial)?.subjects.first?.bgmSubjectId == 2)
    }

    @Test func staleBeyondMaxAgeIsIgnored() {
        let store = store()
        defer { store.clear() }
        let old = Date().addingTimeInterval(-(CatalogLibrarySession.maxStaleLifetime + 60))
        CatalogLibrarySession.upsert(
            CatalogLibrarySnapshotEntry(query: .initial, subjects: [subject(3)], savedAt: old),
            identity: "direct",
            into: store
        )
        #expect(CatalogLibrarySession.entry(from: store, identity: "direct", query: .initial) == nil)
    }

    @Test func truncatesSubjectsToFirstPageCap() {
        let store = store()
        defer { store.clear() }
        let many = (1...60).map { subject($0) }
        CatalogLibrarySession.upsert(
            CatalogLibrarySnapshotEntry(query: .initial, subjects: many),
            identity: "direct",
            into: store
        )
        let entry = CatalogLibrarySession.entry(from: store, identity: "direct", query: .initial)
        #expect(entry?.subjects.count == CatalogLibrarySession.maxSubjects)
    }
}
