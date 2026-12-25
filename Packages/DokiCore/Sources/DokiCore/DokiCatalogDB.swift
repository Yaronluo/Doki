import Foundation
import SQLite3

/// Local SQLite (WAL) source of truth for rebuildable catalog metadata:
/// subjects, per-subject episode lists, and episode still records.
///
/// Design invariants:
/// - Reads are synchronous and sub-millisecond so SwiftUI detail views can paint
///   cached episodes on frame 0 without async loading flicker.
/// - Writes execute asynchronously on a serial utility queue; readers drain any
///   in-flight write for the same key before querying so read-after-write is linearizable.
/// - Pinned subjects (followed collections + recent playback history) are never
///   evicted by LRU pruning; unpinned subjects/episodes/stills are pruned by true LRU.
public final class DokiCatalogDB: @unchecked Sendable {
    public struct EpisodeListRecord: Sendable, Equatable {
        public let episodes: [Episode]
        public let fetchedAt: Date
        public let isEmptyConfirmed: Bool

        public init(episodes: [Episode], fetchedAt: Date, isEmptyConfirmed: Bool) {
            self.episodes = episodes
            self.fetchedAt = fetchedAt
            self.isEmptyConfirmed = isEmptyConfirmed
        }
    }

    private static let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    private let fileURL: URL
    private let writeLock = NSLock()
    private let readLock = NSLock()
    private let touchLock = NSLock()
    private let writeQueue = DispatchQueue(label: "Doki.catalog-db.write", qos: .utility)
    private var writeDB: OpaquePointer?
    private var readDB: OpaquePointer?
    private var writeCountSincePrune = 0
    private var pendingSubjectTouches: Set<String> = []
    private var pendingEpisodeTouches: Set<String> = []
    private var pendingStillTouches: Set<String> = []
    private var pendingEnrichmentTouches: Set<String> = []
    private var lastTouchFlushAt: TimeInterval = 0
    private var touchFlushScheduled = false

    public convenience init(namespace: String) {
        let dir = ResourceCache.directory("catalog-db/" + ResourceCache.digest(namespace))
        self.init(fileURL: dir.appendingPathComponent("catalog.sqlite"))
    }

    public init(fileURL: URL) {
        self.fileURL = fileURL
        writeLock.withLock {
            openWriteLocked()
        }
    }

    deinit {
        readLock.withLock {
            if let readDB {
                sqlite3_close_v2(readDB)
                self.readDB = nil
            }
        }
        writeLock.withLock {
            if let writeDB {
                sqlite3_close_v2(writeDB)
                self.writeDB = nil
            }
        }
    }

    // MARK: - Open & Schema

    private func openWriteLocked() {
        guard writeDB == nil else { return }
        let dir = fileURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        guard sqlite3_open_v2(fileURL.path, &handle, flags, nil) == SQLITE_OK, let handle else {
            if let handle { sqlite3_close_v2(handle) }
            return
        }
        writeDB = handle
        execWriteLocked("""
            PRAGMA journal_mode = WAL;
            PRAGMA synchronous = NORMAL;
            PRAGMA busy_timeout = 3000;
            PRAGMA temp_store = MEMORY;
            CREATE TABLE IF NOT EXISTS subjects (
                id TEXT PRIMARY KEY,
                bgm_id INTEGER NOT NULL,
                payload BLOB NOT NULL,
                updated_at REAL NOT NULL,
                last_accessed_at REAL NOT NULL,
                is_pinned INTEGER NOT NULL DEFAULT 0
            );
            CREATE INDEX IF NOT EXISTS idx_subjects_lru ON subjects (is_pinned, last_accessed_at);
            CREATE TABLE IF NOT EXISTS episode_lists (
                subject_id TEXT PRIMARY KEY,
                payload BLOB NOT NULL,
                fetched_at REAL NOT NULL,
                last_accessed_at REAL NOT NULL,
                is_empty_confirmed INTEGER NOT NULL DEFAULT 0,
                is_pinned INTEGER NOT NULL DEFAULT 0
            );
            CREATE INDEX IF NOT EXISTS idx_episode_lists_lru ON episode_lists (is_pinned, last_accessed_at);
            CREATE TABLE IF NOT EXISTS episode_stills (
                subject_id TEXT PRIMARY KEY,
                payload BLOB NOT NULL,
                updated_at REAL NOT NULL,
                last_accessed_at REAL NOT NULL,
                is_pinned INTEGER NOT NULL DEFAULT 0
            );
            CREATE INDEX IF NOT EXISTS idx_episode_stills_lru ON episode_stills (is_pinned, last_accessed_at);
            CREATE TABLE IF NOT EXISTS subject_enrichments (
                subject_id TEXT PRIMARY KEY,
                payload BLOB NOT NULL,
                updated_at REAL NOT NULL,
                last_accessed_at REAL NOT NULL,
                is_pinned INTEGER NOT NULL DEFAULT 0
            );
            CREATE INDEX IF NOT EXISTS idx_subject_enrichments_lru ON subject_enrichments (is_pinned, last_accessed_at);
        """)
    }

    private func openReadLocked() -> OpaquePointer? {
        if let readDB { return readDB }
        // Ensure schema/file exists on disk before opening read-only handle.
        if !FileManager.default.fileExists(atPath: fileURL.path) {
            writeLock.withLock { openWriteLocked() }
        }
        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX
        guard sqlite3_open_v2(fileURL.path, &handle, flags, nil) == SQLITE_OK, let handle else {
            if let handle { sqlite3_close_v2(handle) }
            return nil
        }
        _ = sqlite3_exec(handle, "PRAGMA busy_timeout = 1500; PRAGMA query_only = ON;", nil, nil, nil)
        readDB = handle
        return handle
    }

    private func execWriteLocked(_ sql: String) {
        guard let writeDB else { return }
        _ = sqlite3_exec(writeDB, sql, nil, nil, nil)
    }

    private func enqueueWrite(_ work: @escaping @Sendable () -> Void) {
        writeQueue.async(execute: work)
    }

    /// Waits for all queued background writes to complete (tests & clean shutdown).
    public func flush() {
        flushPendingTouchesIfNeeded(force: true)
        writeQueue.sync {}
    }

    // MARK: - Subjects

    public func subject(id: String) -> Subject? {
        let data: Data? = readLock.withLock {
            guard let db = openReadLocked() else { return nil }
            let sql = "SELECT payload FROM subjects WHERE id = ?1 LIMIT 1;"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return nil }
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_text(stmt, 1, id, -1, Self.sqliteTransient)
            guard sqlite3_step(stmt) == SQLITE_ROW,
                  let bytes = sqlite3_column_blob(stmt, 0) else { return nil }
            let count = Int(sqlite3_column_bytes(stmt, 0))
            guard count > 0 else { return nil }
            return Data(bytes: bytes, count: count)
        }
        guard let data else { return nil }
        recordDeferredTouch(subjectID: id)
        return try? JSONDecoder().decode(Subject.self, from: data)
    }

    public func allSubjects(limit: Int = 800) -> [Subject] {
        let blobs: [Data] = readLock.withLock {
            guard let db = openReadLocked() else { return [] }
            let sql = """
                SELECT payload FROM subjects
                ORDER BY is_pinned DESC, last_accessed_at DESC
                LIMIT ?1;
            """
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return [] }
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_int64(stmt, 1, Int64(max(1, limit)))
            var raw: [Data] = []
            raw.reserveCapacity(min(limit, 256))
            while sqlite3_step(stmt) == SQLITE_ROW {
                guard let bytes = sqlite3_column_blob(stmt, 0) else { continue }
                let count = Int(sqlite3_column_bytes(stmt, 0))
                guard count > 0 else { continue }
                raw.append(Data(bytes: bytes, count: count))
            }
            return raw
        }
        guard !blobs.isEmpty else { return [] }
        if blobs.count < 40 {
            let decoder = JSONDecoder()
            return blobs.compactMap { try? decoder.decode(Subject.self, from: $0) }
        }
        // Decode subject JSON payloads concurrently across CPU cores during cold hydration.
        let chunkCount = min(6, max(2, blobs.count / 40))
        let chunkSize = (blobs.count + chunkCount - 1) / chunkCount
        let bucketBox = ConcurrentBucketBox<[Subject]>(count: chunkCount, initial: [])
        DispatchQueue.concurrentPerform(iterations: chunkCount) { chunkIdx in
            let start = chunkIdx * chunkSize
            let end = min(blobs.count, start + chunkSize)
            guard start < end else { return }
            let decoder = JSONDecoder()
            var local: [Subject] = []
            local.reserveCapacity(end - start)
            for i in start..<end {
                if let decoded = try? decoder.decode(Subject.self, from: blobs[i]) {
                    local.append(decoded)
                }
            }
            bucketBox.set(local, at: chunkIdx)
        }
        var result: [Subject] = []
        result.reserveCapacity(blobs.count)
        for bucket in bucketBox.snapshot() { result.append(contentsOf: bucket) }
        return result
    }

    public func upsertSubjects(_ subjects: [Subject], pinnedIDs: Set<String> = [], sync: Bool = false) {
        guard !subjects.isEmpty else { return }
        let work: @Sendable () -> Void = { [self] in
            let now = Date.now.timeIntervalSince1970
            let encoder = JSONEncoder()
            var encoded: [(id: String, bgmID: Int, data: Data, pinned: Bool)] = []
            encoded.reserveCapacity(subjects.count)
            for item in subjects {
                guard let data = try? encoder.encode(item), data.count < 512 * 1024 else { continue }
                encoded.append((item.id, item.bgmSubjectId, data, pinnedIDs.contains(item.id)))
            }
            guard !encoded.isEmpty else { return }
            writeLock.withLock {
                openWriteLocked()
                guard let db = writeDB else { return }
                execWriteLocked("BEGIN IMMEDIATE;")
                let sql = """
                    INSERT INTO subjects (id, bgm_id, payload, updated_at, last_accessed_at, is_pinned)
                    VALUES (?1, ?2, ?3, ?4, ?5, ?6)
                    ON CONFLICT(id) DO UPDATE SET
                        bgm_id = excluded.bgm_id,
                        payload = excluded.payload,
                        updated_at = excluded.updated_at,
                        last_accessed_at = MAX(subjects.last_accessed_at, excluded.last_accessed_at),
                        is_pinned = MAX(subjects.is_pinned, excluded.is_pinned);
                """
                var stmt: OpaquePointer?
                if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt {
                    defer { sqlite3_finalize(stmt) }
                    for row in encoded {
                        sqlite3_reset(stmt)
                        sqlite3_clear_bindings(stmt)
                        sqlite3_bind_text(stmt, 1, row.id, -1, Self.sqliteTransient)
                        sqlite3_bind_int64(stmt, 2, Int64(row.bgmID))
                        row.data.withUnsafeBytes { raw in
                            _ = sqlite3_bind_blob(stmt, 3, raw.baseAddress, Int32(raw.count), Self.sqliteTransient)
                        }
                        sqlite3_bind_double(stmt, 4, now)
                        sqlite3_bind_double(stmt, 5, now)
                        sqlite3_bind_int(stmt, 6, row.pinned ? 1 : 0)
                        _ = sqlite3_step(stmt)
                    }
                }
                execWriteLocked("COMMIT;")
                maybePruneLocked()
            }
        }
        if sync {
            writeQueue.sync(execute: work)
        } else {
            enqueueWrite(work)
        }
    }

    // MARK: - Episode Lists

    public func episodeRecord(for subjectID: String) -> EpisodeListRecord? {
        let row: (data: Data?, fetchedAt: Date, isEmptyConfirmed: Bool)? = readLock.withLock {
            guard let db = openReadLocked() else { return nil }
            let sql = "SELECT payload, fetched_at, is_empty_confirmed FROM episode_lists WHERE subject_id = ?1 LIMIT 1;"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return nil }
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_text(stmt, 1, subjectID, -1, Self.sqliteTransient)
            guard sqlite3_step(stmt) == SQLITE_ROW else { return nil }
            let fetchedAt = Date(timeIntervalSince1970: sqlite3_column_double(stmt, 1))
            let isEmptyConfirmed = sqlite3_column_int(stmt, 2) != 0
            let data: Data?
            if let bytes = sqlite3_column_blob(stmt, 0) {
                let count = Int(sqlite3_column_bytes(stmt, 0))
                data = count > 0 ? Data(bytes: bytes, count: count) : nil
            } else {
                data = nil
            }
            return (data, fetchedAt, isEmptyConfirmed)
        }
        guard let row else { return nil }
        recordDeferredTouch(episodeSubjectID: subjectID)
        let episodes = row.data.flatMap { try? JSONDecoder().decode([Episode].self, from: $0) } ?? []
        return EpisodeListRecord(episodes: episodes, fetchedAt: row.fetchedAt, isEmptyConfirmed: row.isEmptyConfirmed)
    }

    public func allEpisodeRecords(limit: Int = 800) -> [String: EpisodeListRecord] {
        let rawRows: [(id: String, data: Data?, fetchedAt: Date, isEmptyConfirmed: Bool)] = readLock.withLock {
            guard let db = openReadLocked() else { return [] }
            let sql = """
                SELECT subject_id, payload, fetched_at, is_empty_confirmed FROM episode_lists
                ORDER BY is_pinned DESC, last_accessed_at DESC
                LIMIT ?1;
            """
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return [] }
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_int64(stmt, 1, Int64(max(1, limit)))
            var rows: [(String, Data?, Date, Bool)] = []
            rows.reserveCapacity(min(limit, 256))
            while sqlite3_step(stmt) == SQLITE_ROW {
                guard let idPtr = sqlite3_column_text(stmt, 0) else { continue }
                let id = String(cString: idPtr)
                let fetchedAt = Date(timeIntervalSince1970: sqlite3_column_double(stmt, 2))
                let isEmptyConfirmed = sqlite3_column_int(stmt, 3) != 0
                let data: Data?
                if let bytes = sqlite3_column_blob(stmt, 1) {
                    let count = Int(sqlite3_column_bytes(stmt, 1))
                    data = count > 0 ? Data(bytes: bytes, count: count) : nil
                } else {
                    data = nil
                }
                rows.append((id, data, fetchedAt, isEmptyConfirmed))
            }
            return rows
        }
        guard !rawRows.isEmpty else { return [:] }
        if rawRows.count < 40 {
            let decoder = JSONDecoder()
            var result: [String: EpisodeListRecord] = [:]
            result.reserveCapacity(rawRows.count)
            for row in rawRows {
                let episodes = row.data.flatMap { try? decoder.decode([Episode].self, from: $0) } ?? []
                result[row.id] = EpisodeListRecord(episodes: episodes, fetchedAt: row.fetchedAt, isEmptyConfirmed: row.isEmptyConfirmed)
            }
            return result
        }
        let chunkCount = min(6, max(2, rawRows.count / 40))
        let chunkSize = (rawRows.count + chunkCount - 1) / chunkCount
        let bucketBox = ConcurrentBucketBox<[(String, EpisodeListRecord)]>(count: chunkCount, initial: [])
        DispatchQueue.concurrentPerform(iterations: chunkCount) { chunkIdx in
            let start = chunkIdx * chunkSize
            let end = min(rawRows.count, start + chunkSize)
            guard start < end else { return }
            let decoder = JSONDecoder()
            var local: [(String, EpisodeListRecord)] = []
            local.reserveCapacity(end - start)
            for i in start..<end {
                let row = rawRows[i]
                let episodes = row.data.flatMap { try? decoder.decode([Episode].self, from: $0) } ?? []
                local.append((row.id, EpisodeListRecord(episodes: episodes, fetchedAt: row.fetchedAt, isEmptyConfirmed: row.isEmptyConfirmed)))
            }
            bucketBox.set(local, at: chunkIdx)
        }
        var result: [String: EpisodeListRecord] = [:]
        result.reserveCapacity(rawRows.count)
        for bucket in bucketBox.snapshot() {
            for (id, rec) in bucket { result[id] = rec }
        }
        return result
    }

    public func saveEpisodes(
        _ episodes: [Episode],
        for subjectID: String,
        fetchedAt: Date = .now,
        isEmptyConfirmed: Bool = false,
        isPinned: Bool = false,
        sync: Bool = false
    ) {
        let nonProvisional = episodes.filter { !$0.isProvisional }
        let work: @Sendable () -> Void = { [self] in
            guard let data = try? JSONEncoder().encode(nonProvisional), data.count < 4 * 1024 * 1024 else { return }
            let now = Date.now.timeIntervalSince1970
            let fetched = fetchedAt.timeIntervalSince1970
            writeLock.withLock {
                openWriteLocked()
                guard let db = writeDB else { return }
                let sql = """
                    INSERT INTO episode_lists (subject_id, payload, fetched_at, last_accessed_at, is_empty_confirmed, is_pinned)
                    VALUES (?1, ?2, ?3, ?4, ?5, ?6)
                    ON CONFLICT(subject_id) DO UPDATE SET
                        payload = excluded.payload,
                        fetched_at = excluded.fetched_at,
                        last_accessed_at = MAX(episode_lists.last_accessed_at, excluded.last_accessed_at),
                        is_empty_confirmed = excluded.is_empty_confirmed,
                        is_pinned = MAX(episode_lists.is_pinned, excluded.is_pinned);
                """
                var stmt: OpaquePointer?
                if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt {
                    defer { sqlite3_finalize(stmt) }
                    sqlite3_bind_text(stmt, 1, subjectID, -1, Self.sqliteTransient)
                    data.withUnsafeBytes { raw in
                        _ = sqlite3_bind_blob(stmt, 2, raw.baseAddress, Int32(raw.count), Self.sqliteTransient)
                    }
                    sqlite3_bind_double(stmt, 3, fetched)
                    sqlite3_bind_double(stmt, 4, now)
                    sqlite3_bind_int(stmt, 5, isEmptyConfirmed ? 1 : 0)
                    sqlite3_bind_int(stmt, 6, isPinned ? 1 : 0)
                    _ = sqlite3_step(stmt)
                }
                maybePruneLocked()
            }
        }
        if sync {
            writeQueue.sync(execute: work)
        } else {
            enqueueWrite(work)
        }
    }

    // MARK: - Episode Stills

    public func episodeStillData(for subjectID: String) -> Data? {
        let data: Data? = readLock.withLock {
            guard let db = openReadLocked() else { return nil }
            let sql = "SELECT payload FROM episode_stills WHERE subject_id = ?1 LIMIT 1;"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return nil }
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_text(stmt, 1, subjectID, -1, Self.sqliteTransient)
            guard sqlite3_step(stmt) == SQLITE_ROW,
                  let bytes = sqlite3_column_blob(stmt, 0) else { return nil }
            let count = Int(sqlite3_column_bytes(stmt, 0))
            guard count > 0 else { return nil }
            return Data(bytes: bytes, count: count)
        }
        if data != nil {
            recordDeferredTouch(stillSubjectID: subjectID)
        }
        return data
    }

    public func saveEpisodeStillData(_ data: Data, for subjectID: String, isPinned: Bool = false, sync: Bool = false) {
        guard !data.isEmpty, data.count < 2 * 1024 * 1024 else { return }
        let work: @Sendable () -> Void = { [self] in
            let now = Date.now.timeIntervalSince1970
            writeLock.withLock {
                openWriteLocked()
                guard let db = writeDB else { return }
                let sql = """
                    INSERT INTO episode_stills (subject_id, payload, updated_at, last_accessed_at, is_pinned)
                    VALUES (?1, ?2, ?3, ?4, ?5)
                    ON CONFLICT(subject_id) DO UPDATE SET
                        payload = excluded.payload,
                        updated_at = excluded.updated_at,
                        last_accessed_at = MAX(episode_stills.last_accessed_at, excluded.last_accessed_at),
                        is_pinned = MAX(episode_stills.is_pinned, excluded.is_pinned);
                """
                var stmt: OpaquePointer?
                if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt {
                    defer { sqlite3_finalize(stmt) }
                    sqlite3_bind_text(stmt, 1, subjectID, -1, Self.sqliteTransient)
                    data.withUnsafeBytes { raw in
                        _ = sqlite3_bind_blob(stmt, 2, raw.baseAddress, Int32(raw.count), Self.sqliteTransient)
                    }
                    sqlite3_bind_double(stmt, 3, now)
                    sqlite3_bind_double(stmt, 4, now)
                    sqlite3_bind_int(stmt, 5, isPinned ? 1 : 0)
                    _ = sqlite3_step(stmt)
                }
                maybePruneLocked()
            }
        }
        if sync {
            writeQueue.sync(execute: work)
        } else {
            enqueueWrite(work)
        }
    }

    // MARK: - Subject TMDB Enrichment

    public func subjectEnrichment(for subjectID: String) -> SubjectTMDBEnrichment? {
        let data: Data? = readLock.withLock {
            guard let db = openReadLocked() else { return nil }
            let sql = "SELECT payload FROM subject_enrichments WHERE subject_id = ?1 LIMIT 1;"
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return nil }
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_text(stmt, 1, subjectID, -1, Self.sqliteTransient)
            guard sqlite3_step(stmt) == SQLITE_ROW,
                  let bytes = sqlite3_column_blob(stmt, 0) else { return nil }
            let count = Int(sqlite3_column_bytes(stmt, 0))
            guard count > 0 else { return nil }
            return Data(bytes: bytes, count: count)
        }
        guard let data else { return nil }
        recordDeferredTouch(enrichmentSubjectID: subjectID)
        return try? JSONDecoder().decode(SubjectTMDBEnrichment.self, from: data)
    }

    public func allSubjectEnrichments(limit: Int = 800) -> [String: SubjectTMDBEnrichment] {
        let rawRows: [(id: String, data: Data)] = readLock.withLock {
            guard let db = openReadLocked() else { return [] }
            let sql = """
                SELECT subject_id, payload FROM subject_enrichments
                ORDER BY is_pinned DESC, last_accessed_at DESC
                LIMIT ?1;
            """
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return [] }
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_int64(stmt, 1, Int64(max(1, limit)))
            var rows: [(String, Data)] = []
            rows.reserveCapacity(min(limit, 256))
            while sqlite3_step(stmt) == SQLITE_ROW {
                guard let idPtr = sqlite3_column_text(stmt, 0),
                      let bytes = sqlite3_column_blob(stmt, 1) else { continue }
                let count = Int(sqlite3_column_bytes(stmt, 1))
                guard count > 0 else { continue }
                rows.append((String(cString: idPtr), Data(bytes: bytes, count: count)))
            }
            return rows
        }
        guard !rawRows.isEmpty else { return [:] }
        let decoder = JSONDecoder()
        var result: [String: SubjectTMDBEnrichment] = [:]
        result.reserveCapacity(rawRows.count)
        for row in rawRows {
            if let decoded = try? decoder.decode(SubjectTMDBEnrichment.self, from: row.data) {
                result[row.id] = decoded
            }
        }
        return result
    }

    public func saveSubjectEnrichment(
        _ record: SubjectTMDBEnrichment,
        for subjectID: String,
        isPinned: Bool = false,
        sync: Bool = false
    ) {
        let work: @Sendable () -> Void = { [self] in
            guard let data = try? JSONEncoder().encode(record), data.count < 512 * 1024 else { return }
            let now = Date.now.timeIntervalSince1970
            writeLock.withLock {
                openWriteLocked()
                guard let db = writeDB else { return }
                let sql = """
                    INSERT INTO subject_enrichments (subject_id, payload, updated_at, last_accessed_at, is_pinned)
                    VALUES (?1, ?2, ?3, ?4, ?5)
                    ON CONFLICT(subject_id) DO UPDATE SET
                        payload = excluded.payload,
                        updated_at = excluded.updated_at,
                        last_accessed_at = MAX(subject_enrichments.last_accessed_at, excluded.last_accessed_at),
                        is_pinned = MAX(subject_enrichments.is_pinned, excluded.is_pinned);
                """
                var stmt: OpaquePointer?
                if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt {
                    defer { sqlite3_finalize(stmt) }
                    sqlite3_bind_text(stmt, 1, subjectID, -1, Self.sqliteTransient)
                    data.withUnsafeBytes { raw in
                        _ = sqlite3_bind_blob(stmt, 2, raw.baseAddress, Int32(raw.count), Self.sqliteTransient)
                    }
                    sqlite3_bind_double(stmt, 3, now)
                    sqlite3_bind_double(stmt, 4, now)
                    sqlite3_bind_int(stmt, 5, isPinned ? 1 : 0)
                    _ = sqlite3_step(stmt)
                }
                maybePruneLocked()
            }
        }
        if sync {
            writeQueue.sync(execute: work)
        } else {
            enqueueWrite(work)
        }
    }

    // MARK: - Pinning, Pruning & Maintenance

    public func updatePinnedIDs(_ pinnedIDs: Set<String>, sync: Bool = false) {
        let work: @Sendable () -> Void = { [self] in
            writeLock.withLock {
                openWriteLocked()
                guard let db = writeDB else { return }
                execWriteLocked("BEGIN IMMEDIATE;")
                execWriteLocked("UPDATE subjects SET is_pinned = 0 WHERE is_pinned = 1;")
                execWriteLocked("UPDATE episode_lists SET is_pinned = 0 WHERE is_pinned = 1;")
                execWriteLocked("UPDATE episode_stills SET is_pinned = 0 WHERE is_pinned = 1;")
                execWriteLocked("UPDATE subject_enrichments SET is_pinned = 0 WHERE is_pinned = 1;")
                if !pinnedIDs.isEmpty {
                    let tables = [
                        ("subjects", "id"),
                        ("episode_lists", "subject_id"),
                        ("episode_stills", "subject_id"),
                        ("subject_enrichments", "subject_id")
                    ]
                    for (table, column) in tables {
                        var stmt: OpaquePointer?
                        let sql = "UPDATE \(table) SET is_pinned = 1 WHERE \(column) = ?1;"
                        if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt {
                            defer { sqlite3_finalize(stmt) }
                            for id in pinnedIDs {
                                sqlite3_reset(stmt)
                                sqlite3_clear_bindings(stmt)
                                sqlite3_bind_text(stmt, 1, id, -1, Self.sqliteTransient)
                                _ = sqlite3_step(stmt)
                            }
                        }
                    }
                }
                execWriteLocked("COMMIT;")
            }
        }
        if sync {
            writeQueue.sync(execute: work)
        } else {
            enqueueWrite(work)
        }
    }

    public func prune(
        maxUnpinnedSubjects: Int = 800,
        maxUnpinnedEpisodeLists: Int = 800,
        maxUnpinnedStills: Int = 200,
        maxUnpinnedEnrichments: Int = 400,
        sync: Bool = false
    ) {
        let work: @Sendable () -> Void = { [self] in
            writeLock.withLock {
                openWriteLocked()
                pruneLocked(
                    maxUnpinnedSubjects: maxUnpinnedSubjects,
                    maxUnpinnedEpisodeLists: maxUnpinnedEpisodeLists,
                    maxUnpinnedStills: maxUnpinnedStills,
                    maxUnpinnedEnrichments: maxUnpinnedEnrichments
                )
            }
        }
        if sync {
            writeQueue.sync(execute: work)
        } else {
            enqueueWrite(work)
        }
    }

    private func maybePruneLocked() {
        writeCountSincePrune += 1
        guard writeCountSincePrune >= 64 else { return }
        writeCountSincePrune = 0
        pruneLocked(
            maxUnpinnedSubjects: 800,
            maxUnpinnedEpisodeLists: 800,
            maxUnpinnedStills: 200,
            maxUnpinnedEnrichments: 400
        )
    }

    private func pruneLocked(
        maxUnpinnedSubjects: Int,
        maxUnpinnedEpisodeLists: Int,
        maxUnpinnedStills: Int,
        maxUnpinnedEnrichments: Int = 400
    ) {
        guard let db = writeDB else { return }
        let specs: [(table: String, key: String, cap: Int)] = [
            ("subjects", "id", max(0, maxUnpinnedSubjects)),
            ("episode_lists", "subject_id", max(0, maxUnpinnedEpisodeLists)),
            ("episode_stills", "subject_id", max(0, maxUnpinnedStills)),
            ("subject_enrichments", "subject_id", max(0, maxUnpinnedEnrichments))
        ]
        for spec in specs {
            let sql = """
                DELETE FROM \(spec.table)
                WHERE is_pinned = 0 AND \(spec.key) NOT IN (
                    SELECT \(spec.key) FROM \(spec.table)
                    WHERE is_pinned = 0
                    ORDER BY last_accessed_at DESC
                    LIMIT ?1
                );
            """
            var stmt: OpaquePointer?
            if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt {
                defer { sqlite3_finalize(stmt) }
                sqlite3_bind_int64(stmt, 1, Int64(spec.cap))
                _ = sqlite3_step(stmt)
            }
        }
    }

    public func clear() {
        touchLock.withLock {
            pendingSubjectTouches.removeAll()
            pendingEpisodeTouches.removeAll()
            pendingStillTouches.removeAll()
            pendingEnrichmentTouches.removeAll()
            touchFlushScheduled = false
        }
        writeQueue.sync { [self] in
            readLock.withLock {
                if let readDB {
                    sqlite3_close_v2(readDB)
                    self.readDB = nil
                }
            }
            writeLock.withLock {
                if let writeDB {
                    sqlite3_close_v2(writeDB)
                    self.writeDB = nil
                }
                for suffix in ["", "-wal", "-shm"] {
                    let target = URL(fileURLWithPath: fileURL.path + suffix)
                    try? FileManager.default.removeItem(at: target)
                }
                writeCountSincePrune = 0
            }
        }
    }

    public func totalBytes() -> Int {
        var total = 0
        for suffix in ["", "-wal", "-shm"] {
            let target = URL(fileURLWithPath: fileURL.path + suffix)
            total += (try? target.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        }
        return total
    }

    // MARK: - Batched Async LRU Touch Helpers (Never Write During Reads)

    private func recordDeferredTouch(
        subjectID: String? = nil,
        episodeSubjectID: String? = nil,
        stillSubjectID: String? = nil,
        enrichmentSubjectID: String? = nil
    ) {
        let shouldFlushNow: Bool
        let shouldSchedule: Bool
        touchLock.lock()
        if let subjectID { pendingSubjectTouches.insert(subjectID) }
        if let episodeSubjectID { pendingEpisodeTouches.insert(episodeSubjectID) }
        if let stillSubjectID { pendingStillTouches.insert(stillSubjectID) }
        if let enrichmentSubjectID { pendingEnrichmentTouches.insert(enrichmentSubjectID) }
        let total = pendingSubjectTouches.count + pendingEpisodeTouches.count
            + pendingStillTouches.count + pendingEnrichmentTouches.count
        let now = Date.now.timeIntervalSince1970
        shouldFlushNow = total >= 32 || (now - lastTouchFlushAt >= 30 && total > 0)
        shouldSchedule = !shouldFlushNow && !touchFlushScheduled
        if shouldSchedule { touchFlushScheduled = true }
        touchLock.unlock()

        if shouldFlushNow {
            flushPendingTouchesIfNeeded(force: false)
        } else if shouldSchedule {
            writeQueue.asyncAfter(deadline: .now() + 30) { [weak self] in
                self?.flushPendingTouchesIfNeeded(force: true)
            }
        }
    }

    private func flushPendingTouchesIfNeeded(force: Bool) {
        let batch: (subjects: [String], episodes: [String], stills: [String], enrichments: [String])
        touchLock.lock()
        touchFlushScheduled = false
        let total = pendingSubjectTouches.count + pendingEpisodeTouches.count
            + pendingStillTouches.count + pendingEnrichmentTouches.count
        if total == 0 || (!force && total < 32 && Date.now.timeIntervalSince1970 - lastTouchFlushAt < 30) {
            touchLock.unlock()
            return
        }
        batch = (
            Array(pendingSubjectTouches),
            Array(pendingEpisodeTouches),
            Array(pendingStillTouches),
            Array(pendingEnrichmentTouches)
        )
        pendingSubjectTouches.removeAll(keepingCapacity: true)
        pendingEpisodeTouches.removeAll(keepingCapacity: true)
        pendingStillTouches.removeAll(keepingCapacity: true)
        pendingEnrichmentTouches.removeAll(keepingCapacity: true)
        lastTouchFlushAt = Date.now.timeIntervalSince1970
        touchLock.unlock()

        enqueueWrite { [self] in
            let now = Date.now.timeIntervalSince1970
            writeLock.withLock {
                openWriteLocked()
                guard let db = writeDB else { return }
                execWriteLocked("BEGIN IMMEDIATE;")
                func batchUpdate(table: String, column: String, ids: [String]) {
                    guard !ids.isEmpty else { return }
                    var stmt: OpaquePointer?
                    let sql = "UPDATE \(table) SET last_accessed_at = ?1 WHERE \(column) = ?2;"
                    guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return }
                    defer { sqlite3_finalize(stmt) }
                    for id in ids {
                        sqlite3_reset(stmt)
                        sqlite3_clear_bindings(stmt)
                        sqlite3_bind_double(stmt, 1, now)
                        sqlite3_bind_text(stmt, 2, id, -1, Self.sqliteTransient)
                        _ = sqlite3_step(stmt)
                    }
                }
                batchUpdate(table: "subjects", column: "id", ids: batch.subjects)
                batchUpdate(table: "episode_lists", column: "subject_id", ids: batch.episodes)
                batchUpdate(table: "episode_stills", column: "subject_id", ids: batch.stills)
                batchUpdate(table: "subject_enrichments", column: "subject_id", ids: batch.enrichments)
                execWriteLocked("COMMIT;")
            }
        }
    }
}

private final class ConcurrentBucketBox<Element: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var buckets: [Element]

    init(count: Int, initial: Element) {
        self.buckets = Array(repeating: initial, count: count)
    }

    func set(_ value: Element, at index: Int) {
        lock.withLock {
            buckets[index] = value
        }
    }

    func snapshot() -> [Element] {
        lock.withLock { buckets }
    }
}
