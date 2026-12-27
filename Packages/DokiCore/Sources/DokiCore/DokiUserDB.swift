import Foundation
import SQLite3

/// Local-First SQLite (WAL) durable user store for playback progress, Bangumi
/// account overlays, sync queues, preference snapshots, and per-server cursors.
///
/// Design invariants:
/// - Partitioned strictly by user account scope (`"device"` or `"direct:<id>"`),
///   NEVER by sync server URL. Switching servers or toggling sync never hides
///   or resets local data.
/// - Dual-connection WAL architecture: a dedicated read-only connection serves
///   concurrent reads without blocking behind background utility writes, while
///   `flush()` provides a linearizable barrier for shutdown and tests.
/// - All mutations execute inside SQLite transactions (WAL + NORMAL sync) on a
///   serial `.utility` queue, with JSON encoding offloaded off the caller thread.
public final class DokiUserDB: @unchecked Sendable {
    private static let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    private let fileURL: URL
    private let readLock = NSLock()
    private let writeLock = NSLock()
    private let stateLock = NSLock()
    private let writeQueue = DispatchQueue(label: "Doki.user-db.write", qos: .utility)
    private var readDB: OpaquePointer?
    private var writeDB: OpaquePointer?
    private var pendingWrites = 0

    public convenience init(namespace: String) {
        let dir = ResourceCache.directory("user-db/" + ResourceCache.digest(namespace))
        self.init(fileURL: dir.appendingPathComponent("user.sqlite"))
    }

    public init(fileURL: URL) {
        self.fileURL = fileURL
        writeLock.withLock { openWriteLocked() }
        readLock.withLock { openReadLocked() }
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
        _ = execWriteLocked("PRAGMA busy_timeout = 3000;")
        _ = execWriteLocked("PRAGMA journal_mode = WAL;")
        _ = execWriteLocked("PRAGMA synchronous = NORMAL;")
        _ = execWriteLocked("PRAGMA temp_store = MEMORY;")
        let schemaReady = execWriteLocked("""
            CREATE TABLE IF NOT EXISTS playback_progress (
                scope TEXT NOT NULL,
                episode_id TEXT NOT NULL,
                subject_id TEXT NOT NULL,
                payload BLOB NOT NULL,
                updated_at REAL NOT NULL,
                PRIMARY KEY (scope, episode_id)
            );
            CREATE INDEX IF NOT EXISTS idx_user_progress_scope_updated
                ON playback_progress (scope, updated_at DESC);
            CREATE TABLE IF NOT EXISTS kv_store (
                scope TEXT NOT NULL,
                bucket TEXT NOT NULL,
                record_key TEXT NOT NULL,
                payload BLOB NOT NULL,
                updated_at REAL NOT NULL,
                PRIMARY KEY (scope, bucket, record_key)
            );
            CREATE TABLE IF NOT EXISTS sync_cursors (
                scope TEXT NOT NULL,
                server_id TEXT NOT NULL,
                domain TEXT NOT NULL,
                seq INTEGER NOT NULL DEFAULT 0,
                clear_before_ms INTEGER,
                last_synced_at REAL,
                PRIMARY KEY (scope, server_id, domain)
            );
            CREATE TABLE IF NOT EXISTS ai_conversations (
                scope TEXT NOT NULL,
                conversation_id TEXT NOT NULL,
                payload BLOB NOT NULL,
                updated_at REAL NOT NULL,
                PRIMARY KEY (scope, conversation_id)
            );
            CREATE INDEX IF NOT EXISTS idx_ai_conversations_scope_updated
                ON ai_conversations (scope, updated_at DESC);
            CREATE TABLE IF NOT EXISTS ai_messages (
                scope TEXT NOT NULL,
                message_id TEXT NOT NULL,
                conversation_id TEXT NOT NULL,
                payload BLOB NOT NULL,
                created_at REAL NOT NULL,
                PRIMARY KEY (scope, message_id)
            );
            CREATE INDEX IF NOT EXISTS idx_ai_messages_scope_conv_created
                ON ai_messages (scope, conversation_id, created_at ASC);
            CREATE TABLE IF NOT EXISTS ai_personas (
                scope TEXT NOT NULL,
                persona_id TEXT NOT NULL,
                payload BLOB NOT NULL,
                updated_at REAL NOT NULL,
                PRIMARY KEY (scope, persona_id)
            );
            CREATE INDEX IF NOT EXISTS idx_ai_personas_scope_updated
                ON ai_personas (scope, updated_at DESC);
            CREATE TABLE IF NOT EXISTS ai_translations (
                entity_type TEXT NOT NULL,
                entity_id TEXT NOT NULL,
                source_hash TEXT NOT NULL,
                translated_text TEXT NOT NULL,
                updated_at REAL NOT NULL,
                PRIMARY KEY (entity_type, entity_id, source_hash)
            );
            CREATE INDEX IF NOT EXISTS idx_ai_translations_updated
                ON ai_translations (updated_at DESC);
            CREATE TABLE IF NOT EXISTS ai_memories (
                scope TEXT NOT NULL,
                memory_id TEXT NOT NULL,
                payload BLOB NOT NULL,
                updated_at REAL NOT NULL,
                PRIMARY KEY (scope, memory_id)
            );
            CREATE INDEX IF NOT EXISTS idx_ai_memories_scope_updated
                ON ai_memories (scope, updated_at DESC);
        """)
        if !schemaReady {
            sqlite3_close_v2(handle)
            writeDB = nil
        }
    }

    private func openReadLocked() {
        guard readDB == nil else { return }
        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX
        guard sqlite3_open_v2(fileURL.path, &handle, flags, nil) == SQLITE_OK, let handle else {
            if let handle { sqlite3_close_v2(handle) }
            return
        }
        readDB = handle
        _ = sqlite3_exec(handle, "PRAGMA busy_timeout = 3000; PRAGMA query_only = ON;", nil, nil, nil)
    }

    @discardableResult
    private func execWriteLocked(_ sql: String) -> Bool {
        guard let writeDB else { return false }
        return sqlite3_exec(writeDB, sql, nil, nil, nil) == SQLITE_OK
    }

    public func flush() {
        let needsDrain = stateLock.withLock { pendingWrites > 0 }
        if needsDrain {
            writeQueue.sync {}
        }
    }

    private func enqueueWrite(_ work: @escaping @Sendable () -> Void) {
        stateLock.withLock { pendingWrites += 1 }
        writeQueue.async { [self] in
            work()
            stateLock.withLock { pendingWrites = max(0, pendingWrites - 1) }
        }
    }

    // MARK: - Playback Progress

    public func loadProgressBook(scope: String) -> ProgressBook? {
        return readLock.withLock {
            guard let db = readDB else { return nil }
            var stmt: OpaquePointer?
            let sql = "SELECT payload FROM playback_progress WHERE scope = ? ORDER BY updated_at DESC"
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return nil }
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_text(stmt, 1, scope, -1, Self.sqliteTransient)
            let decoder = JSONDecoder()
            var entries: [PlaybackPosition] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                if let ptr = sqlite3_column_blob(stmt, 0) {
                    let len = Int(sqlite3_column_bytes(stmt, 0))
                    let data = Data(bytes: ptr, count: len)
                    if let pos = try? decoder.decode(PlaybackPosition.self, from: data) {
                        entries.append(pos)
                    }
                }
            }
            guard !entries.isEmpty else { return nil }
            return ProgressBook(entries)
        }
    }

    public func saveProgressBook(_ book: ProgressBook, scope: String) {
        let positions = Array(book.positions.values)
        enqueueWrite { [self] in
            let encoder = JSONEncoder()
            let encoded: [(episodeID: String, subjectID: String, data: Data, updatedAt: Double)] =
                positions.compactMap { entry in
                    guard let data = try? encoder.encode(entry) else { return nil }
                    return (entry.episodeID, entry.subjectID, data, entry.updatedAt.timeIntervalSince1970)
                }
            writeLock.withLock {
                guard let db = writeDB else { return }
                execWriteLocked("BEGIN IMMEDIATE;")
                var delStmt: OpaquePointer?
                if sqlite3_prepare_v2(db, "DELETE FROM playback_progress WHERE scope = ?;", -1, &delStmt, nil) == SQLITE_OK,
                   let delStmt {
                    sqlite3_bind_text(delStmt, 1, scope, -1, Self.sqliteTransient)
                    sqlite3_step(delStmt)
                    sqlite3_finalize(delStmt)
                }
                var insStmt: OpaquePointer?
                let insSQL = """
                    INSERT OR REPLACE INTO playback_progress (scope, episode_id, subject_id, payload, updated_at)
                    VALUES (?, ?, ?, ?, ?);
                """
                if sqlite3_prepare_v2(db, insSQL, -1, &insStmt, nil) == SQLITE_OK, let insStmt {
                    defer { sqlite3_finalize(insStmt) }
                    for row in encoded {
                        sqlite3_reset(insStmt)
                        sqlite3_clear_bindings(insStmt)
                        sqlite3_bind_text(insStmt, 1, scope, -1, Self.sqliteTransient)
                        sqlite3_bind_text(insStmt, 2, row.episodeID, -1, Self.sqliteTransient)
                        sqlite3_bind_text(insStmt, 3, row.subjectID, -1, Self.sqliteTransient)
                        row.data.withUnsafeBytes { raw in
                            _ = sqlite3_bind_blob(insStmt, 4, raw.baseAddress, Int32(row.data.count), Self.sqliteTransient)
                        }
                        sqlite3_bind_double(insStmt, 5, row.updatedAt)
                        sqlite3_step(insStmt)
                    }
                }
                execWriteLocked("COMMIT;")
            }
        }
    }

    public func upsertProgress(_ entry: PlaybackPosition, scope: String) {
        let updatedAt = entry.updatedAt.timeIntervalSince1970
        enqueueWrite { [self] in
            guard let data = try? JSONEncoder().encode(entry) else { return }
            writeLock.withLock {
                guard let db = writeDB else { return }
                var stmt: OpaquePointer?
                let sql = """
                    INSERT OR REPLACE INTO playback_progress (scope, episode_id, subject_id, payload, updated_at)
                    VALUES (?, ?, ?, ?, ?);
                """
                guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return }
                defer { sqlite3_finalize(stmt) }
                sqlite3_bind_text(stmt, 1, scope, -1, Self.sqliteTransient)
                sqlite3_bind_text(stmt, 2, entry.episodeID, -1, Self.sqliteTransient)
                sqlite3_bind_text(stmt, 3, entry.subjectID, -1, Self.sqliteTransient)
                data.withUnsafeBytes { raw in
                    _ = sqlite3_bind_blob(stmt, 4, raw.baseAddress, Int32(data.count), Self.sqliteTransient)
                }
                sqlite3_bind_double(stmt, 5, updatedAt)
                sqlite3_step(stmt)
            }
        }
    }

    public func deleteProgress(episodeID: String, scope: String) {
        enqueueWrite { [self] in
            writeLock.withLock {
                guard let db = writeDB else { return }
                var stmt: OpaquePointer?
                let sql = "DELETE FROM playback_progress WHERE scope = ? AND episode_id = ?;"
                guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return }
                defer { sqlite3_finalize(stmt) }
                sqlite3_bind_text(stmt, 1, scope, -1, Self.sqliteTransient)
                sqlite3_bind_text(stmt, 2, episodeID, -1, Self.sqliteTransient)
                sqlite3_step(stmt)
            }
        }
    }

    // MARK: - Generic Scoped KV Store

    public func saveBlob(_ data: Data, scope: String, bucket: String, key: String) {
        let now = Date.now.timeIntervalSince1970
        enqueueWrite { [self] in
            writeLock.withLock {
                guard let db = writeDB else { return }
                var stmt: OpaquePointer?
                let sql = """
                    INSERT OR REPLACE INTO kv_store (scope, bucket, record_key, payload, updated_at)
                    VALUES (?, ?, ?, ?, ?);
                """
                guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return }
                defer { sqlite3_finalize(stmt) }
                sqlite3_bind_text(stmt, 1, scope, -1, Self.sqliteTransient)
                sqlite3_bind_text(stmt, 2, bucket, -1, Self.sqliteTransient)
                sqlite3_bind_text(stmt, 3, key, -1, Self.sqliteTransient)
                data.withUnsafeBytes { raw in
                    _ = sqlite3_bind_blob(stmt, 4, raw.baseAddress, Int32(data.count), Self.sqliteTransient)
                }
                sqlite3_bind_double(stmt, 5, now)
                sqlite3_step(stmt)
            }
        }
    }

    public func loadBlob(scope: String, bucket: String, key: String) -> Data? {
        return readLock.withLock {
            guard let db = readDB else { return nil }
            var stmt: OpaquePointer?
            let sql = "SELECT payload FROM kv_store WHERE scope = ? AND bucket = ? AND record_key = ? LIMIT 1;"
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return nil }
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_text(stmt, 1, scope, -1, Self.sqliteTransient)
            sqlite3_bind_text(stmt, 2, bucket, -1, Self.sqliteTransient)
            sqlite3_bind_text(stmt, 3, key, -1, Self.sqliteTransient)
            guard sqlite3_step(stmt) == SQLITE_ROW, let ptr = sqlite3_column_blob(stmt, 0) else {
                return nil
            }
            let len = Int(sqlite3_column_bytes(stmt, 0))
            return Data(bytes: ptr, count: len)
        }
    }

    public func deleteBlob(scope: String, bucket: String, key: String) {
        enqueueWrite { [self] in
            writeLock.withLock {
                guard let db = writeDB else { return }
                var stmt: OpaquePointer?
                let sql = "DELETE FROM kv_store WHERE scope = ? AND bucket = ? AND record_key = ?;"
                guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return }
                defer { sqlite3_finalize(stmt) }
                sqlite3_bind_text(stmt, 1, scope, -1, Self.sqliteTransient)
                sqlite3_bind_text(stmt, 2, bucket, -1, Self.sqliteTransient)
                sqlite3_bind_text(stmt, 3, key, -1, Self.sqliteTransient)
                sqlite3_step(stmt)
            }
        }
    }

    public func saveCodable<T: Encodable>(_ value: T, scope: String, bucket: String, key: String) {
        if let data = try? JSONEncoder().encode(value) {
            saveBlob(data, scope: scope, bucket: bucket, key: key)
        }
    }

    public func loadCodable<T: Decodable>(_ type: T.Type, scope: String, bucket: String, key: String) -> T? {
        guard let data = loadBlob(scope: scope, bucket: bucket, key: key) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    // MARK: - Server Cursors (Decoupled from local data)

    public struct CursorRecord: Sendable, Equatable {
        public let seq: Int
        public let clearBeforeMs: Int64?
        public let lastSyncedAt: Date?

        public init(seq: Int, clearBeforeMs: Int64?, lastSyncedAt: Date?) {
            self.seq = seq
            self.clearBeforeMs = clearBeforeMs
            self.lastSyncedAt = lastSyncedAt
        }
    }

    public func saveCursor(
        scope: String,
        serverID: String,
        domain: String,
        seq: Int,
        clearBeforeMs: Int64? = nil,
        lastSyncedAt: Date? = .now
    ) {
        enqueueWrite { [self] in
            writeLock.withLock {
                guard let db = writeDB else { return }
                var stmt: OpaquePointer?
                let sql = """
                    INSERT OR REPLACE INTO sync_cursors (scope, server_id, domain, seq, clear_before_ms, last_synced_at)
                    VALUES (?, ?, ?, ?, ?, ?);
                """
                guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return }
                defer { sqlite3_finalize(stmt) }
                sqlite3_bind_text(stmt, 1, scope, -1, Self.sqliteTransient)
                sqlite3_bind_text(stmt, 2, serverID, -1, Self.sqliteTransient)
                sqlite3_bind_text(stmt, 3, domain, -1, Self.sqliteTransient)
                sqlite3_bind_int64(stmt, 4, Int64(seq))
                if let clearBeforeMs {
                    sqlite3_bind_int64(stmt, 5, clearBeforeMs)
                } else {
                    sqlite3_bind_null(stmt, 5)
                }
                if let lastSyncedAt {
                    sqlite3_bind_double(stmt, 6, lastSyncedAt.timeIntervalSince1970)
                } else {
                    sqlite3_bind_null(stmt, 6)
                }
                sqlite3_step(stmt)
            }
        }
    }

    public func loadCursor(scope: String, serverID: String, domain: String) -> CursorRecord? {
        return readLock.withLock {
            guard let db = readDB else { return nil }
            var stmt: OpaquePointer?
            let sql = "SELECT seq, clear_before_ms, last_synced_at FROM sync_cursors WHERE scope = ? AND server_id = ? AND domain = ? LIMIT 1;"
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return nil }
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_text(stmt, 1, scope, -1, Self.sqliteTransient)
            sqlite3_bind_text(stmt, 2, serverID, -1, Self.sqliteTransient)
            sqlite3_bind_text(stmt, 3, domain, -1, Self.sqliteTransient)
            guard sqlite3_step(stmt) == SQLITE_ROW else { return nil }
            let seq = Int(sqlite3_column_int64(stmt, 0))
            let clearMs: Int64? = sqlite3_column_type(stmt, 1) == SQLITE_NULL ? nil : sqlite3_column_int64(stmt, 1)
            let syncedAt: Date? = sqlite3_column_type(stmt, 2) == SQLITE_NULL ? nil : Date(timeIntervalSince1970: sqlite3_column_double(stmt, 2))
            return CursorRecord(seq: seq, clearBeforeMs: clearMs, lastSyncedAt: syncedAt)
        }
    }

    // MARK: - AI Companion Conversations & Messages

    public func loadAIConversationPayloads(scope: String) -> [Data] {
        readLock.withLock {
            guard let db = readDB else { return [] }
            var stmt: OpaquePointer?
            let sql = "SELECT payload FROM ai_conversations WHERE scope = ? ORDER BY updated_at DESC;"
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return [] }
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_text(stmt, 1, scope, -1, Self.sqliteTransient)
            var result: [Data] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                if let ptr = sqlite3_column_blob(stmt, 0) {
                    let len = Int(sqlite3_column_bytes(stmt, 0))
                    result.append(Data(bytes: ptr, count: len))
                }
            }
            return result
        }
    }

    public func upsertAIConversationPayload(_ data: Data, id: String, scope: String, updatedAt: Date) {
        let ts = updatedAt.timeIntervalSince1970
        enqueueWrite { [self] in
            writeLock.withLock {
                guard let db = writeDB else { return }
                var stmt: OpaquePointer?
                let sql = """
                    INSERT OR REPLACE INTO ai_conversations (scope, conversation_id, payload, updated_at)
                    VALUES (?, ?, ?, ?);
                """
                guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return }
                defer { sqlite3_finalize(stmt) }
                sqlite3_bind_text(stmt, 1, scope, -1, Self.sqliteTransient)
                sqlite3_bind_text(stmt, 2, id, -1, Self.sqliteTransient)
                data.withUnsafeBytes { raw in
                    _ = sqlite3_bind_blob(stmt, 3, raw.baseAddress, Int32(data.count), Self.sqliteTransient)
                }
                sqlite3_bind_double(stmt, 4, ts)
                sqlite3_step(stmt)
            }
        }
    }

    public func deleteAIConversation(id: String, scope: String) {
        enqueueWrite { [self] in
            writeLock.withLock {
                guard let db = writeDB else { return }
                guard execWriteLocked("BEGIN IMMEDIATE;") else { return }
                var ok = true
                var delMsgs: OpaquePointer?
                if sqlite3_prepare_v2(db, "DELETE FROM ai_messages WHERE scope = ? AND conversation_id = ?;", -1, &delMsgs, nil) == SQLITE_OK,
                   let delMsgs {
                    sqlite3_bind_text(delMsgs, 1, scope, -1, Self.sqliteTransient)
                    sqlite3_bind_text(delMsgs, 2, id, -1, Self.sqliteTransient)
                    if sqlite3_step(delMsgs) != SQLITE_DONE { ok = false }
                    sqlite3_finalize(delMsgs)
                } else {
                    ok = false
                }
                if ok {
                    var delConv: OpaquePointer?
                    if sqlite3_prepare_v2(db, "DELETE FROM ai_conversations WHERE scope = ? AND conversation_id = ?;", -1, &delConv, nil) == SQLITE_OK,
                       let delConv {
                        sqlite3_bind_text(delConv, 1, scope, -1, Self.sqliteTransient)
                        sqlite3_bind_text(delConv, 2, id, -1, Self.sqliteTransient)
                        if sqlite3_step(delConv) != SQLITE_DONE { ok = false }
                        sqlite3_finalize(delConv)
                    } else {
                        ok = false
                    }
                }
                if ok {
                    if !execWriteLocked("COMMIT;") {
                        _ = execWriteLocked("ROLLBACK;")
                    }
                } else {
                    _ = execWriteLocked("ROLLBACK;")
                }
            }
        }
    }

    public func loadAIMessagePayloads(conversationID: String, scope: String) -> [Data] {
        readLock.withLock {
            guard let db = readDB else { return [] }
            var stmt: OpaquePointer?
            let sql = "SELECT payload FROM ai_messages WHERE scope = ? AND conversation_id = ? ORDER BY created_at ASC, rowid ASC;"
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return [] }
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_text(stmt, 1, scope, -1, Self.sqliteTransient)
            sqlite3_bind_text(stmt, 2, conversationID, -1, Self.sqliteTransient)
            var result: [Data] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                if let ptr = sqlite3_column_blob(stmt, 0) {
                    let len = Int(sqlite3_column_bytes(stmt, 0))
                    result.append(Data(bytes: ptr, count: len))
                }
            }
            return result
        }
    }

    public func deleteAIMessage(id: String, scope: String) {
        enqueueWrite { [self] in
            writeLock.withLock {
                guard let db = writeDB else { return }
                var stmt: OpaquePointer?
                let sql = "DELETE FROM ai_messages WHERE scope = ? AND message_id = ?;"
                guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return }
                defer { sqlite3_finalize(stmt) }
                sqlite3_bind_text(stmt, 1, scope, -1, Self.sqliteTransient)
                sqlite3_bind_text(stmt, 2, id, -1, Self.sqliteTransient)
                sqlite3_step(stmt)
            }
        }
    }

    public func upsertAIMessagePayload(_ data: Data, id: String, conversationID: String, scope: String, createdAt: Date) {
        let ts = createdAt.timeIntervalSince1970
        enqueueWrite { [self] in
            writeLock.withLock {
                guard let db = writeDB else { return }
                var stmt: OpaquePointer?
                let sql = """
                    INSERT OR REPLACE INTO ai_messages (scope, message_id, conversation_id, payload, created_at)
                    VALUES (?, ?, ?, ?, ?);
                """
                guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return }
                defer { sqlite3_finalize(stmt) }
                sqlite3_bind_text(stmt, 1, scope, -1, Self.sqliteTransient)
                sqlite3_bind_text(stmt, 2, id, -1, Self.sqliteTransient)
                sqlite3_bind_text(stmt, 3, conversationID, -1, Self.sqliteTransient)
                data.withUnsafeBytes { raw in
                    _ = sqlite3_bind_blob(stmt, 4, raw.baseAddress, Int32(data.count), Self.sqliteTransient)
                }
                sqlite3_bind_double(stmt, 5, ts)
                sqlite3_step(stmt)
            }
        }
    }

    public func deleteAIMessages(scope: String, createdAtOrBefore cutoff: Date) {
        let ts = cutoff.timeIntervalSince1970
        enqueueWrite { [self] in
            writeLock.withLock {
                guard let db = writeDB else { return }
                var stmt: OpaquePointer?
                let sql = "DELETE FROM ai_messages WHERE scope = ? AND created_at <= ?;"
                guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return }
                defer { sqlite3_finalize(stmt) }
                sqlite3_bind_text(stmt, 1, scope, -1, Self.sqliteTransient)
                sqlite3_bind_double(stmt, 2, ts)
                sqlite3_step(stmt)
            }
        }
    }

    public func deleteAllAIData(scope: String) {
        enqueueWrite { [self] in
            writeLock.withLock {
                guard let db = writeDB else { return }
                guard execWriteLocked("BEGIN IMMEDIATE;") else { return }
                var ok = true
                var delMsgs: OpaquePointer?
                if sqlite3_prepare_v2(db, "DELETE FROM ai_messages WHERE scope = ?;", -1, &delMsgs, nil) == SQLITE_OK,
                   let delMsgs {
                    sqlite3_bind_text(delMsgs, 1, scope, -1, Self.sqliteTransient)
                    if sqlite3_step(delMsgs) != SQLITE_DONE { ok = false }
                    sqlite3_finalize(delMsgs)
                } else {
                    ok = false
                }
                if ok {
                    var delConvs: OpaquePointer?
                    if sqlite3_prepare_v2(db, "DELETE FROM ai_conversations WHERE scope = ?;", -1, &delConvs, nil) == SQLITE_OK,
                       let delConvs {
                        sqlite3_bind_text(delConvs, 1, scope, -1, Self.sqliteTransient)
                        if sqlite3_step(delConvs) != SQLITE_DONE { ok = false }
                        sqlite3_finalize(delConvs)
                    } else {
                        ok = false
                    }
                }
                if ok {
                    if !execWriteLocked("COMMIT;") {
                        _ = execWriteLocked("ROLLBACK;")
                    }
                } else {
                    _ = execWriteLocked("ROLLBACK;")
                }
            }
        }
    }

    // MARK: - AI Personas

    public func loadAIPersonaPayloads(scope: String) -> [Data] {
        readLock.withLock {
            guard let db = readDB else { return [] }
            var stmt: OpaquePointer?
            let sql = "SELECT payload FROM ai_personas WHERE scope = ? ORDER BY updated_at DESC;"
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return [] }
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_text(stmt, 1, scope, -1, Self.sqliteTransient)
            var result: [Data] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                if let ptr = sqlite3_column_blob(stmt, 0) {
                    let len = Int(sqlite3_column_bytes(stmt, 0))
                    result.append(Data(bytes: ptr, count: len))
                }
            }
            return result
        }
    }

    public func upsertAIPersonaPayload(_ data: Data, id: String, scope: String, updatedAt: Date) {
        let ts = updatedAt.timeIntervalSince1970
        enqueueWrite { [self] in
            writeLock.withLock {
                guard let db = writeDB else { return }
                var stmt: OpaquePointer?
                let sql = """
                    INSERT OR REPLACE INTO ai_personas (scope, persona_id, payload, updated_at)
                    VALUES (?, ?, ?, ?);
                """
                guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return }
                defer { sqlite3_finalize(stmt) }
                sqlite3_bind_text(stmt, 1, scope, -1, Self.sqliteTransient)
                sqlite3_bind_text(stmt, 2, id, -1, Self.sqliteTransient)
                data.withUnsafeBytes { raw in
                    _ = sqlite3_bind_blob(stmt, 3, raw.baseAddress, Int32(data.count), Self.sqliteTransient)
                }
                sqlite3_bind_double(stmt, 4, ts)
                sqlite3_step(stmt)
            }
        }
    }

    public func deleteAIPersona(id: String, scope: String) {
        enqueueWrite { [self] in
            writeLock.withLock {
                guard let db = writeDB else { return }
                var stmt: OpaquePointer?
                let sql = "DELETE FROM ai_personas WHERE scope = ? AND persona_id = ?;"
                guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return }
                defer { sqlite3_finalize(stmt) }
                sqlite3_bind_text(stmt, 1, scope, -1, Self.sqliteTransient)
                sqlite3_bind_text(stmt, 2, id, -1, Self.sqliteTransient)
                sqlite3_step(stmt)
            }
        }
    }

    // MARK: - AI Metadata Translations (Device-wide Permanent Cache)

    public struct AITranslationRecord: Codable, Sendable, Equatable, Hashable {
        public let entityType: String
        public let entityID: String
        public let sourceHash: String
        public let translatedText: String
        public let updatedAt: Date

        public init(
            entityType: String,
            entityID: String,
            sourceHash: String,
            translatedText: String,
            updatedAt: Date
        ) {
            self.entityType = entityType
            self.entityID = entityID
            self.sourceHash = sourceHash
            self.translatedText = translatedText
            self.updatedAt = updatedAt
        }

        public var syncRecordKey: String {
            "\(entityType)|\(entityID)|\(sourceHash)"
        }
    }

    public func loadRecentAITranslations(limit: Int = 500) -> [AITranslationRecord] {
        readLock.withLock {
            guard let db = readDB else { return [] }
            var stmt: OpaquePointer?
            let sql = """
                SELECT entity_type, entity_id, source_hash, translated_text, updated_at
                FROM ai_translations
                ORDER BY updated_at DESC
                LIMIT ?;
            """
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return [] }
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_int(stmt, 1, Int32(max(1, limit)))
            var result: [AITranslationRecord] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                guard let etPtr = sqlite3_column_text(stmt, 0),
                      let idPtr = sqlite3_column_text(stmt, 1),
                      let hashPtr = sqlite3_column_text(stmt, 2),
                      let textPtr = sqlite3_column_text(stmt, 3) else { continue }
                let updatedAt = Date(timeIntervalSince1970: sqlite3_column_double(stmt, 4))
                result.append(AITranslationRecord(
                    entityType: String(cString: etPtr),
                    entityID: String(cString: idPtr),
                    sourceHash: String(cString: hashPtr),
                    translatedText: String(cString: textPtr),
                    updatedAt: updatedAt
                ))
            }
            return result
        }
    }

    public func deleteAITranslation(entityType: String, entityID: String, sourceHash: String) {
        enqueueWrite { [self] in
            writeLock.withLock {
                guard let db = writeDB else { return }
                var stmt: OpaquePointer?
                let sql = """
                    DELETE FROM ai_translations
                    WHERE entity_type = ? AND entity_id = ? AND source_hash = ?;
                """
                guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return }
                defer { sqlite3_finalize(stmt) }
                sqlite3_bind_text(stmt, 1, entityType, -1, Self.sqliteTransient)
                sqlite3_bind_text(stmt, 2, entityID, -1, Self.sqliteTransient)
                sqlite3_bind_text(stmt, 3, sourceHash, -1, Self.sqliteTransient)
                sqlite3_step(stmt)
            }
        }
    }

    public func loadAITranslation(entityType: String, entityID: String, sourceHash: String) -> String? {
        readLock.withLock {
            guard let db = readDB else { return nil }
            var stmt: OpaquePointer?
            let sql = """
                SELECT translated_text FROM ai_translations
                WHERE entity_type = ? AND entity_id = ? AND source_hash = ?
                LIMIT 1;
            """
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return nil }
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_text(stmt, 1, entityType, -1, Self.sqliteTransient)
            sqlite3_bind_text(stmt, 2, entityID, -1, Self.sqliteTransient)
            sqlite3_bind_text(stmt, 3, sourceHash, -1, Self.sqliteTransient)
            guard sqlite3_step(stmt) == SQLITE_ROW, let cStr = sqlite3_column_text(stmt, 0) else {
                return nil
            }
            return String(cString: cStr)
        }
    }

    public func upsertAITranslation(
        entityType: String,
        entityID: String,
        sourceHash: String,
        translatedText: String,
        updatedAt: Date = .now
    ) {
        let ts = updatedAt.timeIntervalSince1970
        enqueueWrite { [self] in
            writeLock.withLock {
                guard let db = writeDB else { return }
                var stmt: OpaquePointer?
                let sql = """
                    INSERT OR REPLACE INTO ai_translations (entity_type, entity_id, source_hash, translated_text, updated_at)
                    VALUES (?, ?, ?, ?, ?);
                """
                guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return }
                defer { sqlite3_finalize(stmt) }
                sqlite3_bind_text(stmt, 1, entityType, -1, Self.sqliteTransient)
                sqlite3_bind_text(stmt, 2, entityID, -1, Self.sqliteTransient)
                sqlite3_bind_text(stmt, 3, sourceHash, -1, Self.sqliteTransient)
                sqlite3_bind_text(stmt, 4, translatedText, -1, Self.sqliteTransient)
                sqlite3_bind_double(stmt, 5, ts)
                sqlite3_step(stmt)
            }
        }
    }

    public func aiTranslationCacheStats() -> (count: Int, bytes: Int) {
        readLock.withLock {
            guard let db = readDB else { return (0, 0) }
            var stmt: OpaquePointer?
            let sql = "SELECT COUNT(*), COALESCE(SUM(LENGTH(CAST(translated_text AS BLOB))), 0) FROM ai_translations;"
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return (0, 0) }
            defer { sqlite3_finalize(stmt) }
            guard sqlite3_step(stmt) == SQLITE_ROW else { return (0, 0) }
            return (Int(sqlite3_column_int64(stmt, 0)), Int(sqlite3_column_int64(stmt, 1)))
        }
    }

    public func clearAllAITranslations() {
        flush()
        writeQueue.sync { [self] in
            writeLock.withLock {
                _ = execWriteLocked("DELETE FROM ai_translations;")
            }
        }
    }

    // MARK: - AI Bond Memories (Account-Scoped)

    public func loadAIMemoryPayloads(scope: String) -> [Data] {
        readLock.withLock {
            guard let db = readDB else { return [] }
            var stmt: OpaquePointer?
            let sql = "SELECT payload FROM ai_memories WHERE scope = ? ORDER BY updated_at DESC;"
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return [] }
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_text(stmt, 1, scope, -1, Self.sqliteTransient)
            var result: [Data] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                if let ptr = sqlite3_column_blob(stmt, 0) {
                    let len = Int(sqlite3_column_bytes(stmt, 0))
                    result.append(Data(bytes: ptr, count: len))
                }
            }
            return result
        }
    }

    public func upsertAIMemoryPayload(_ data: Data, id: String, scope: String, updatedAt: Date = .now) {
        let ts = updatedAt.timeIntervalSince1970
        enqueueWrite { [self] in
            writeLock.withLock {
                guard let db = writeDB else { return }
                var stmt: OpaquePointer?
                let sql = """
                    INSERT OR REPLACE INTO ai_memories (scope, memory_id, payload, updated_at)
                    VALUES (?, ?, ?, ?);
                """
                guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return }
                defer { sqlite3_finalize(stmt) }
                sqlite3_bind_text(stmt, 1, scope, -1, Self.sqliteTransient)
                sqlite3_bind_text(stmt, 2, id, -1, Self.sqliteTransient)
                data.withUnsafeBytes { raw in
                    _ = sqlite3_bind_blob(stmt, 3, raw.baseAddress, Int32(data.count), Self.sqliteTransient)
                }
                sqlite3_bind_double(stmt, 4, ts)
                sqlite3_step(stmt)
            }
        }
    }

    public func deleteAIMemory(id: String, scope: String) {
        enqueueWrite { [self] in
            writeLock.withLock {
                guard let db = writeDB else { return }
                var stmt: OpaquePointer?
                let sql = "DELETE FROM ai_memories WHERE scope = ? AND memory_id = ?;"
                guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return }
                defer { sqlite3_finalize(stmt) }
                sqlite3_bind_text(stmt, 1, scope, -1, Self.sqliteTransient)
                sqlite3_bind_text(stmt, 2, id, -1, Self.sqliteTransient)
                sqlite3_step(stmt)
            }
        }
    }

    public func deleteAllAIMemories(scope: String) {
        enqueueWrite { [self] in
            writeLock.withLock {
                guard let db = writeDB else { return }
                var stmt: OpaquePointer?
                let sql = "DELETE FROM ai_memories WHERE scope = ?;"
                guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return }
                defer { sqlite3_finalize(stmt) }
                sqlite3_bind_text(stmt, 1, scope, -1, Self.sqliteTransient)
                sqlite3_step(stmt)
            }
        }
    }

    public func totalBytes() -> Int {
        let paths = [fileURL.path, fileURL.path + "-wal", fileURL.path + "-shm"]
        return paths.reduce(0) { acc, path in
            let size = (try? FileManager.default.attributesOfItem(atPath: path)[.size] as? NSNumber)?.intValue ?? 0
            return acc + size
        }
    }
}
