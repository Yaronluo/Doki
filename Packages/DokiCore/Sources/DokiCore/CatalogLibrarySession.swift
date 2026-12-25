import Foundation

/// First-page wall snapshot for 「番剧库」. Paging tails are not stored: only the
/// opening screen for a query so cold start and returning to a known filter can
/// paint immediately, then soft-revalidate.
public struct CatalogLibrarySnapshotEntry: Codable, Equatable, Sendable {
    public var query: CatalogLibraryQuery
    public var subjects: [Subject]
    public var reportedTotal: Int?
    public var savedAt: Date

    public init(query: CatalogLibraryQuery, subjects: [Subject], reportedTotal: Int? = nil, savedAt: Date = .now) {
        self.query = query.normalized
        self.subjects = Array(subjects.prefix(CatalogLibrarySession.maxSubjects))
        self.reportedTotal = reportedTotal
        self.savedAt = savedAt
    }
}

public struct CatalogLibrarySnapshotFile: Codable, Equatable, Sendable {
    public var version: Int
    public var identity: String
    public var entries: [CatalogLibrarySnapshotEntry]

    public init(version: Int = 1, identity: String, entries: [CatalogLibrarySnapshotEntry] = []) {
        self.version = version
        self.identity = identity
        self.entries = entries
    }
}

/// Disk LRU for catalog-library first pages. Independent from homepage
/// `ContentResource` refresh so filter walls do not share calendar/popular TTL.
public enum CatalogLibrarySession {
    public static let storageKey = "catalog-library-v1"
    public static let maxEntries = 5
    public static let maxSubjects = 48
    public static let freshLifetime: TimeInterval = 3600
    public static let maxStaleLifetime: TimeInterval = 48 * 3600

    public static func load(from store: ContentSnapshotStore) -> CatalogLibrarySnapshotFile? {
        guard let data = store.read(storageKey),
              let file = try? JSONDecoder().decode(CatalogLibrarySnapshotFile.self, from: data),
              file.version == 1 else { return nil }
        return file
    }

    public static func entry(
        from store: ContentSnapshotStore,
        identity: String,
        query: CatalogLibraryQuery,
        at now: Date = .now
    ) -> CatalogLibrarySnapshotEntry? {
        guard let file = load(from: store), file.identity == identity else { return nil }
        let normalized = query.normalized
        guard let entry = file.entries.first(where: { $0.query == normalized }) else { return nil }
        let age = now.timeIntervalSince(entry.savedAt)
        guard age >= 0, age < maxStaleLifetime, !entry.subjects.isEmpty else { return nil }
        return entry
    }

    public static func isFresh(_ entry: CatalogLibrarySnapshotEntry, at now: Date = .now) -> Bool {
        let age = now.timeIntervalSince(entry.savedAt)
        return age >= 0 && age < freshLifetime
    }

    /// Upserts the entry at the front (MRU) and truncates to ``maxEntries``.
    public static func upsert(
        _ entry: CatalogLibrarySnapshotEntry,
        identity: String,
        into store: ContentSnapshotStore,
        synchronous: Bool = true
    ) {
        var file = load(from: store) ?? CatalogLibrarySnapshotFile(identity: identity)
        if file.identity != identity {
            file = CatalogLibrarySnapshotFile(identity: identity)
        }
        let normalized = CatalogLibrarySnapshotEntry(
            query: entry.query,
            subjects: entry.subjects,
            reportedTotal: entry.reportedTotal,
            savedAt: entry.savedAt
        )
        file.entries.removeAll { $0.query == normalized.query }
        file.entries.insert(normalized, at: 0)
        if file.entries.count > maxEntries {
            file.entries = Array(file.entries.prefix(maxEntries))
        }
        if synchronous {
            store.writeSync(file, key: storageKey)
        } else {
            store.write(file, key: storageKey)
        }
    }
}
