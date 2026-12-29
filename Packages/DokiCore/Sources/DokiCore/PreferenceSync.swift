import Foundation

/// Preference kinds synced via `/v2/sync` & `/v1/sync/preferences`.
/// Visual UI preferences (appearance, danmaku density/font/opacity/area/lineSpacing)
/// are intentionally excluded so each Apple device keeps screen-appropriate styling.
public enum PreferenceSyncKind: String, Codable, Sendable, Hashable, CaseIterable {
    case manualMemory = "manual_memory"
    case danmakuMapping = "danmaku_mapping"
    case danmakuOffset = "danmaku_offset"
    /// Legacy full-blob blocklist (kept for v1-v3 backwards compatibility).
    case blocklist = "blocklist"
    /// Per-item OR-Set blocklist entry (keyword or regex) with independent tombstones.
    case blocklistItem = "blocklist_item"
    case customSourceRule = "custom_source_rule"
    /// User-subscribed external source aggregation links (URL + name + enable state).
    case sourceSubscription = "source_subscription"
    /// Source enable/disable list, manual priority ordering, demoted media hosts & remember-manual toggle.
    case sourcePolicy = "source_policy"
    /// Playback behavior (skip OP/ED, speed, auto-next, Bangumi sync automation policy).
    case playbackBehavior = "playback_behavior"
    /// Non-visual danmaku logic (showsColor/Scroll/Top/Bottom, textConversion, default offset, source toggles).
    case danmakuLogic = "danmaku_logic"
    /// Per-subject audio & subtitle track language memory.
    case subjectTrack = "subject_track"
    /// Per-subject "hide from continue watching" watermark.
    case hiddenContinue = "hidden_continue"
    /// Recent search history entries merged by recency.
    case searchHistory = "search_history"
    /// Independent cross-device anime collection / follow state (Bangumi-free).
    case collectionState = "collection_state"
    /// Independent cross-device episode watched state (Bangumi-free).
    case watchedEpisode = "watched_episode"
    /// Non-secret AI settings (provider metadata, active profile/persona, privacy & feature toggles).
    case aiSettings = "ai_settings"
    /// Custom or contracted AI persona record (per persona ID).
    case aiPersona = "ai_persona"
    /// Long-term user bond memory record (per memory ID).
    case aiMemory = "ai_memory"
    /// Permanent metadata/episode translation cache entry (per entityType|entityID|sourceHash).
    case aiTranslation = "ai_translation"
    /// Unified AI timeline message or topic divider (stripped of raw base64 image blobs).
    case aiMessage = "ai_message"
    /// Timeline clear-all watermark so clearing history stays cleared across devices.
    case aiTimelineMeta = "ai_timeline_meta"
    /// Opt-in self-hosted SyncServer API key slot (default disabled, stored in Keychain only on device).
    case aiAPIKey = "ai_api_key"
}

/// Cross-device follow/collection state synced via SyncServer independently of Bangumi availability.
public struct SyncedCollectionStatePayload: Codable, Sendable, Equatable, Hashable {
    public var subjectID: String
    public var state: Subject.FollowState
    public var rate: Int?
    public var bgmSubjectID: Int?
    public var title: String?
    public var posterURL: String?
    public var updatedAt: Date

    public init(
        subjectID: String,
        state: Subject.FollowState,
        rate: Int? = nil,
        bgmSubjectID: Int? = nil,
        title: String? = nil,
        posterURL: String? = nil,
        updatedAt: Date = .now
    ) {
        self.subjectID = subjectID
        self.state = state
        self.rate = rate
        self.bgmSubjectID = bgmSubjectID
        self.title = title
        self.posterURL = posterURL
        self.updatedAt = updatedAt
    }
}

/// Cross-device episode watched state synced via SyncServer independently of Bangumi availability.
public struct SyncedWatchedEpisodePayload: Codable, Sendable, Equatable, Hashable {
    public var subjectID: String
    public var episodeID: String
    public var episodeSort: Double?
    public var watched: Bool
    public var bgmSubjectID: Int?
    public var bgmEpisodeID: Int?
    public var updatedAt: Date

    public init(
        subjectID: String,
        episodeID: String,
        episodeSort: Double? = nil,
        watched: Bool,
        bgmSubjectID: Int? = nil,
        bgmEpisodeID: Int? = nil,
        updatedAt: Date = .now
    ) {
        self.subjectID = subjectID
        self.episodeID = episodeID
        self.episodeSort = episodeSort
        self.watched = watched
        self.bgmSubjectID = bgmSubjectID
        self.bgmEpisodeID = bgmEpisodeID
        self.updatedAt = updatedAt
    }
}

/// Per-item blocklist record enabling conflict-free set-union merging across devices.
public struct BlocklistItemPayload: Codable, Sendable, Equatable, Hashable {
    public enum ItemKind: String, Codable, Sendable, Equatable, Hashable {
        case keyword
        case regex
    }

    public var kind: ItemKind
    public var pattern: String
    public var name: String
    public var enabled: Bool

    public init(kind: ItemKind, pattern: String, name: String = "", enabled: Bool = true) {
        self.kind = kind
        self.pattern = pattern
        self.name = name
        self.enabled = enabled
    }

    /// Deterministic record key scoped by kind + normalized pattern so two devices
    /// adding different words never overwrite each other.
    public var recordKey: String {
        let normalized = kind == .keyword ? pattern.lowercased() : pattern
        let prefix = kind == .keyword ? "kw:" : "re:"
        return prefix + String(ResourceCache.digest(prefix + normalized).prefix(24))
    }
}

public struct PreferenceSyncRecordKey: Hashable, Codable, Sendable {
    public let kind: PreferenceSyncKind
    public let recordKey: String

    public init(kind: PreferenceSyncKind, recordKey: String) {
        self.kind = kind
        self.recordKey = recordKey
    }

    public var storageKey: String { "\(kind.rawValue)|\(recordKey)" }
}

public struct PreferenceSyncDeletion: Codable, Hashable, Sendable {
    public let kind: PreferenceSyncKind
    public let recordKey: String
    public let deletedAt: Date

    public init(kind: PreferenceSyncKind, recordKey: String, deletedAt: Date) {
        self.kind = kind
        self.recordKey = recordKey
        self.deletedAt = deletedAt
    }
}

public struct PreferenceSyncState: Codable, Sendable, Equatable {
    public var lastServerSeqByUser: [String: Int]
    public var dirtyKeys: Set<String>
    public var pendingDeletions: [String: Date]
    public var deletedTombstones: [String: Date]
    public var lastSyncedAt: Date?
    public var lastSyncedUserKey: String?
    public var lastError: String?
    // Optional for decoding clients' existing persisted sync state.
    public var editedAtByKey: [String: Date]?
    public var serverID: String?

    public init(
        lastServerSeqByUser: [String: Int] = [:],
        dirtyKeys: Set<String> = [],
        pendingDeletions: [String: Date] = [:],
        deletedTombstones: [String: Date] = [:],
        lastSyncedAt: Date? = nil,
        lastSyncedUserKey: String? = nil,
        lastError: String? = nil
    ) {
        self.lastServerSeqByUser = lastServerSeqByUser
        self.dirtyKeys = dirtyKeys
        self.pendingDeletions = pendingDeletions
        self.deletedTombstones = deletedTombstones
        self.lastSyncedAt = lastSyncedAt
        self.lastSyncedUserKey = lastSyncedUserKey
        self.lastError = lastError
    }

    public mutating func markRecorded(kind: PreferenceSyncKind, recordKey: String, at date: Date = .now) {
        let key = PreferenceSyncRecordKey(kind: kind, recordKey: recordKey).storageKey
        _ = stampEdit(key, at: date)
        dirtyKeys.insert(key)
        pendingDeletions.removeValue(forKey: key)
        deletedTombstones.removeValue(forKey: key)
    }

    public mutating func markDeleted(kind: PreferenceSyncKind, recordKey: String, at date: Date = .now) {
        let key = PreferenceSyncRecordKey(kind: kind, recordKey: recordKey).storageKey
        let stamp = stampEdit(key, at: date)
        dirtyKeys.remove(key)
        pendingDeletions[key] = stamp
        deletedTombstones[key] = stamp
    }

    private mutating func stampEdit(_ key: String, at date: Date) -> Date {
        let previous = editedAtByKey?[key]
        let stamp = previous.map { max(date, $0.addingTimeInterval(0.001)) } ?? date
        var stamps = editedAtByKey ?? [:]
        stamps[key] = stamp
        editedAtByKey = stamps
        return stamp
    }

    public mutating func pruneTombstones(olderThan cutoff: Date) {
        deletedTombstones = deletedTombstones.filter { storageKey, deletedAt in
            pendingDeletions[storageKey] != nil || deletedAt >= cutoff
        }
    }

    public static func parseStorageKey(_ key: String) -> PreferenceSyncRecordKey? {
        guard let sep = key.firstIndex(of: "|") else { return nil }
        let kindRaw = String(key[..<sep])
        let recordKey = String(key[key.index(after: sep)...])
        guard let kind = PreferenceSyncKind(rawValue: kindRaw), !recordKey.isEmpty else { return nil }
        return PreferenceSyncRecordKey(kind: kind, recordKey: recordKey)
    }
}

public struct PreferenceSyncEntryDTO: Codable, Sendable, Equatable {
    public let kind: String
    public let recordKey: String
    public let payload: AnyCodableJSON
    public let updatedAtMs: Int64

    public init(kind: PreferenceSyncKind, recordKey: String, payload: AnyCodableJSON, updatedAtMs: Int64) {
        self.kind = kind.rawValue
        self.recordKey = recordKey
        self.payload = payload
        self.updatedAtMs = updatedAtMs
    }

    public var typedKind: PreferenceSyncKind? {
        PreferenceSyncKind(rawValue: kind)
    }
}

public struct PreferenceSyncDeletionDTO: Codable, Sendable, Equatable {
    public let kind: String
    public let recordKey: String
    public let deletedAtMs: Int64

    public init(deletion: PreferenceSyncDeletion) {
        self.kind = deletion.kind.rawValue
        self.recordKey = deletion.recordKey
        self.deletedAtMs = ProgressSyncMerger.milliseconds(from: deletion.deletedAt)
    }

    public func toDeletion() -> PreferenceSyncDeletion? {
        guard let kind = PreferenceSyncKind(rawValue: kind),
              !recordKey.isEmpty,
              deletedAtMs >= 0 else { return nil }
        return PreferenceSyncDeletion(
            kind: kind,
            recordKey: recordKey,
            deletedAt: ProgressSyncMerger.date(fromMilliseconds: deletedAtMs)
        )
    }
}

public struct PreferenceSyncRequestDTO: Codable, Sendable {
    public let userKey: String
    public let sinceSeq: Int
    public let entries: [PreferenceSyncEntryDTO]
    public let deletions: [PreferenceSyncDeletionDTO]
    public let excludeKinds: [String]?
    public let maxEntries: Int?

    public init(
        userKey: String,
        sinceSeq: Int,
        entries: [PreferenceSyncEntryDTO],
        deletions: [PreferenceSyncDeletionDTO],
        excludeKinds: [String]? = nil,
        maxEntries: Int? = nil
    ) {
        self.userKey = userKey
        self.sinceSeq = sinceSeq
        self.entries = entries
        self.deletions = deletions
        self.excludeKinds = excludeKinds
        self.maxEntries = maxEntries
    }
}

public struct PreferenceSyncResponseDTO: Codable, Sendable, Equatable {
    public let userKey: String
    public let serverSeq: Int
    public let accepted: Int?
    public let entries: [PreferenceSyncEntryDTO]
    public let deletions: [PreferenceSyncDeletionDTO]
    public let rejectedKeys: [String]?
    public let serverID: String?
    public let hasMore: Bool?
    public let remoteAPIKeyAccounts: [String]?

    public init(
        userKey: String,
        serverSeq: Int,
        accepted: Int? = nil,
        entries: [PreferenceSyncEntryDTO] = [],
        deletions: [PreferenceSyncDeletionDTO] = [],
        rejectedKeys: [String]? = nil,
        serverID: String? = nil,
        hasMore: Bool? = nil,
        remoteAPIKeyAccounts: [String]? = nil
    ) {
        self.userKey = userKey
        self.serverSeq = serverSeq
        self.accepted = accepted
        self.entries = entries
        self.deletions = deletions
        self.rejectedKeys = rejectedKeys
        self.serverID = serverID
        self.hasMore = hasMore
        self.remoteAPIKeyAccounts = remoteAPIKeyAccounts
    }
}

/// JSON object/array payload for preference sync (Data-backed for Sendable).
public struct AnyCodableJSON: Codable, Sendable, Equatable {
    public let data: Data

    public init(data: Data) {
        self.data = data
    }

    public init(_ object: Any) throws {
        guard JSONSerialization.isValidJSONObject(object) else {
            throw EncodingError.invalidValue(object, .init(codingPath: [], debugDescription: "Invalid JSON object"))
        }
        self.data = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        let value = try container.decode(JSONValue.self)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        data = try encoder.encode(value)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        let value = try JSONDecoder().decode(JSONValue.self, from: data)
        try container.encode(value)
    }

    public var dictionary: [String: Any]? {
        (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    public var array: [Any]? {
        (try? JSONSerialization.jsonObject(with: data)) as? [Any]
    }

    public func decode<T: Decodable>(_ type: T.Type) throws -> T {
        try JSONDecoder().decode(T.self, from: data)
    }

    public static func encode<T: Encodable>(_ value: T) throws -> AnyCodableJSON {
        AnyCodableJSON(data: try JSONEncoder().encode(value))
    }
}

private enum JSONValue: Codable, Sendable, Equatable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let bool = try? container.decode(Bool.self) {
            self = .bool(bool)
        } else if let int = try? container.decode(Int.self) {
            self = .number(Double(int))
        } else if let double = try? container.decode(Double.self) {
            self = .number(double)
        } else if let string = try? container.decode(String.self) {
            self = .string(string)
        } else if let array = try? container.decode([JSONValue].self) {
            self = .array(array)
        } else if let object = try? container.decode([String: JSONValue].self) {
            self = .object(object)
        } else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unsupported JSON")
        }
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case .bool(let v): try container.encode(v)
        case .number(let v):
            if v.rounded() == v, let i = Int(exactly: v) {
                try container.encode(i)
            } else {
                try container.encode(v)
            }
        case .string(let v): try container.encode(v)
        case .array(let v): try container.encode(v)
        case .object(let v): try container.encode(v)
        }
    }
}

public enum PreferenceSyncMerger {
    public struct LocalEntry: Sendable {
        public let kind: PreferenceSyncKind
        public let recordKey: String
        public let payload: AnyCodableJSON
        public let updatedAt: Date

        public init(kind: PreferenceSyncKind, recordKey: String, payload: AnyCodableJSON, updatedAt: Date) {
            self.kind = kind
            self.recordKey = recordKey
            self.payload = payload
            self.updatedAt = updatedAt
        }
    }

    public struct PushSnapshot: Sendable {
        public let sinceSeq: Int
        public let entries: [LocalEntry]
        public let deletions: [PreferenceSyncDeletion]
        public let excludeKinds: [String]?
        public let maxEntries: Int?
        var editedAtByKey: [String: Date] = [:]
        var serverID: String?

        public init(
            sinceSeq: Int,
            entries: [LocalEntry],
            deletions: [PreferenceSyncDeletion],
            editedAtByKey: [String: Date] = [:],
            serverID: String? = nil,
            excludeKinds: [String]? = nil,
            maxEntries: Int? = nil
        ) {
            self.sinceSeq = sinceSeq
            self.entries = entries
            self.deletions = deletions
            self.editedAtByKey = editedAtByKey
            self.serverID = serverID
            self.excludeKinds = excludeKinds
            self.maxEntries = maxEntries
        }
    }

    public static func makePushSnapshot(
        userKey: String,
        state: PreferenceSyncState,
        excludeKinds: [String]? = nil,
        maxEntries: Int? = nil,
        resolve: (PreferenceSyncKind, String) -> LocalEntry?
    ) -> PushSnapshot {
        let hasSynced = state.lastServerSeqByUser[userKey] != nil
        let sinceSeq = state.lastServerSeqByUser[userKey] ?? 0
        var entries: [LocalEntry] = []
        if hasSynced {
            for storageKey in state.dirtyKeys {
                guard let parsed = PreferenceSyncState.parseStorageKey(storageKey),
                      let entry = resolve(parsed.kind, parsed.recordKey) else { continue }
                entries.append(entry)
            }
        } else {
            for kind in PreferenceSyncKind.allCases {
                // First sync: caller passes a sentinel resolve that enumerates all local keys
                // via resolve(kind, "") returning nil while a separate bulk enumerator is used.
                _ = kind
            }
        }
        let deletions = state.pendingDeletions.compactMap { storageKey, deletedAt -> PreferenceSyncDeletion? in
            guard let parsed = PreferenceSyncState.parseStorageKey(storageKey) else { return nil }
            return PreferenceSyncDeletion(kind: parsed.kind, recordKey: parsed.recordKey, deletedAt: deletedAt)
        }
        return PushSnapshot(
            sinceSeq: sinceSeq,
            entries: entries,
            deletions: deletions,
            editedAtByKey: state.editedAtByKey ?? [:],
            serverID: state.serverID,
            excludeKinds: excludeKinds,
            maxEntries: maxEntries
        )
    }

    public static func makePushSnapshot(
        userKey: String,
        state: PreferenceSyncState,
        allLocal: [LocalEntry],
        excludeKinds: [String]? = nil,
        maxEntries: Int? = nil
    ) -> PushSnapshot {
        let hasSynced = state.lastServerSeqByUser[userKey] != nil
        let sinceSeq = state.lastServerSeqByUser[userKey] ?? 0
        let entries: [LocalEntry]
        if hasSynced {
            let dirty = state.dirtyKeys
            entries = allLocal.filter { entry in
                dirty.contains(PreferenceSyncRecordKey(kind: entry.kind, recordKey: entry.recordKey).storageKey)
            }
        } else {
            entries = allLocal
        }
        let deletions = state.pendingDeletions.compactMap { storageKey, deletedAt -> PreferenceSyncDeletion? in
            guard let parsed = PreferenceSyncState.parseStorageKey(storageKey) else { return nil }
            return PreferenceSyncDeletion(kind: parsed.kind, recordKey: parsed.recordKey, deletedAt: deletedAt)
        }
        return PushSnapshot(
            sinceSeq: sinceSeq,
            entries: entries,
            deletions: deletions,
            editedAtByKey: state.editedAtByKey ?? [:],
            serverID: state.serverID,
            excludeKinds: excludeKinds,
            maxEntries: maxEntries
        )
    }

    public static func applyResponse(
        userKey: String,
        snapshot: PushSnapshot,
        response: PreferenceSyncResponseDTO,
        state: inout PreferenceSyncState,
        applyEntry: (PreferenceSyncKind, String, AnyCodableJSON, Date) -> Void,
        applyDeletion: (PreferenceSyncKind, String, Date) -> Void,
        now: Date = .now
    ) {
        let currentEdits = state.editedAtByKey ?? [:]
        var observedEdits = currentEdits
        let rejected = Set(response.rejectedKeys ?? [])
        func changedInFlight(_ key: String) -> Bool {
            currentEdits[key] != snapshot.editedAtByKey[key]
        }
        for pushed in snapshot.entries {
            let key = PreferenceSyncRecordKey(kind: pushed.kind, recordKey: pushed.recordKey).storageKey
            guard !changedInFlight(key), !rejected.contains(key) else { continue }
            state.dirtyKeys.remove(key)
        }
        for pushedDel in snapshot.deletions {
            let key = PreferenceSyncRecordKey(kind: pushedDel.kind, recordKey: pushedDel.recordKey).storageKey
            if !changedInFlight(key), !rejected.contains(key), let current = state.pendingDeletions[key],
               ProgressSyncMerger.milliseconds(from: current) <= ProgressSyncMerger.milliseconds(from: pushedDel.deletedAt) {
                state.pendingDeletions.removeValue(forKey: key)
            }
        }

        for dto in response.entries {
            guard let kind = dto.typedKind, !dto.recordKey.isEmpty, dto.updatedAtMs >= 0 else { continue }
            let remoteDate = ProgressSyncMerger.date(fromMilliseconds: dto.updatedAtMs)
            let key = PreferenceSyncRecordKey(kind: kind, recordKey: dto.recordKey).storageKey
            guard !changedInFlight(key), !rejected.contains(key) else { continue }
            if let localDeletion = state.pendingDeletions[key] ?? state.deletedTombstones[key],
               ProgressSyncMerger.milliseconds(from: localDeletion) >= dto.updatedAtMs {
                continue
            }
            applyEntry(kind, dto.recordKey, dto.payload, remoteDate)
            observedEdits[key] = max(observedEdits[key] ?? remoteDate, remoteDate)
            state.dirtyKeys.remove(key)
            state.deletedTombstones.removeValue(forKey: key)
        }

        for dto in response.deletions {
            guard let deletion = dto.toDeletion() else { continue }
            let key = PreferenceSyncRecordKey(kind: deletion.kind, recordKey: deletion.recordKey).storageKey
            guard !changedInFlight(key), !rejected.contains(key),
                  currentEdits[key].map({ ProgressSyncMerger.milliseconds(from: $0) <= dto.deletedAtMs }) ?? true else { continue }
            applyDeletion(deletion.kind, deletion.recordKey, deletion.deletedAt)
            observedEdits[key] = max(observedEdits[key] ?? deletion.deletedAt, deletion.deletedAt)
            state.dirtyKeys.remove(key)
            state.deletedTombstones[key] = deletion.deletedAt
        }

        state.lastServerSeqByUser[userKey] = max(state.lastServerSeqByUser[userKey] ?? 0, response.serverSeq)
        state.lastSyncedAt = now
        state.lastSyncedUserKey = userKey
        state.editedAtByKey = observedEdits
        state.serverID = response.serverID ?? state.serverID
        state.lastError = rejected.isEmpty ? nil : "同步服务器拒绝了 \(rejected.count) 项偏好"
        state.pruneTombstones(olderThan: now.addingTimeInterval(-30 * 24 * 3600))
    }
}

public actor PreferenceSyncClient {
    private let transport: any ProgressSyncTransport
    private let ownedSession: URLSession?

    public init(transport: (any ProgressSyncTransport)? = nil) {
        if let transport {
            self.transport = transport
            self.ownedSession = nil
        } else {
            let config = URLSessionConfiguration.ephemeral
            config.httpShouldSetCookies = false
            config.httpCookieStorage = nil
            config.timeoutIntervalForRequest = 10
            config.timeoutIntervalForResource = 25
            let session = URLSession(configuration: config)
            self.transport = session
            self.ownedSession = session
        }
    }

    deinit {
        ownedSession?.invalidateAndCancel()
    }

    public func sync(
        configuration: ProgressSyncConfiguration,
        token: String?,
        userKey: String,
        snapshot: PreferenceSyncMerger.PushSnapshot
    ) async throws -> PreferenceSyncResponseDTO {
        let candidates = configuration.candidateBaseURLs
        guard !candidates.isEmpty else { throw ProgressSyncError.invalidConfiguration }

        let body = PreferenceSyncRequestDTO(
            userKey: userKey,
            sinceSeq: snapshot.sinceSeq,
            entries: snapshot.entries.map {
                PreferenceSyncEntryDTO(
                    kind: $0.kind,
                    recordKey: $0.recordKey,
                    payload: $0.payload,
                    updatedAtMs: ProgressSyncMerger.milliseconds(from: $0.updatedAt)
                )
            },
            deletions: snapshot.deletions.map(PreferenceSyncDeletionDTO.init(deletion:)),
            excludeKinds: snapshot.excludeKinds,
            maxEntries: snapshot.maxEntries
        )
        let encoded = try JSONEncoder().encode(body)

        return try await withFallback(candidates: candidates) { baseURL in
            if let expectedID = snapshot.serverID, baseURL != candidates.first {
                let verifier = ProgressSyncClient(transport: self.transport)
                let health = try await verifier.checkHealth(configuration: .init(serverURL: baseURL.absoluteString), token: token)
                guard health.serverID == expectedID else { throw ProgressSyncError.serverChanged }
            }
            let url = baseURL
                .appendingPathComponent("v1")
                .appendingPathComponent("sync")
                .appendingPathComponent("preferences")
            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.httpBody = encoded
            req.setValue("application/json", forHTTPHeaderField: "Accept")
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.setValue(snapshot.serverID, forHTTPHeaderField: "X-Doki-Sync-Server")
            Self.applyAuth(token, to: &req)
            let data = try await perform(req)
            let response = try JSONDecoder().decode(PreferenceSyncResponseDTO.self, from: data)
            if let expectedID = snapshot.serverID, response.serverID != expectedID { throw ProgressSyncError.serverChanged }
            return response
        }
    }

    private static func applyAuth(_ token: String?, to request: inout URLRequest) {
        guard let trimmed = token?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else {
            return
        }
        request.setValue("Bearer \(trimmed)", forHTTPHeaderField: "Authorization")
    }

    private func perform(_ request: URLRequest) async throws -> Data {
        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await transport.data(for: request)
        } catch is CancellationError {
            throw CancellationError()
        } catch let urlError as URLError where urlError.code == .cancelled {
            throw CancellationError()
        } catch {
            throw ProgressSyncError.unreachable(error.localizedDescription)
        }
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse else {
            throw ProgressSyncError.unreachable("响应无效")
        }
        if http.statusCode == 401 {
            throw ProgressSyncError.unauthorized
        }
        if http.statusCode == 409, request.value(forHTTPHeaderField: "X-Doki-Sync-Server") != nil {
            throw ProgressSyncError.serverChanged
        }
        guard (200..<300).contains(http.statusCode) else {
            throw ProgressSyncError.badResponse(http.statusCode)
        }
        return data
    }

    private func withFallback<T: Sendable>(
        candidates: [URL],
        operation: (URL) async throws -> T
    ) async throws -> T {
        var lastError: any Error = ProgressSyncError.invalidConfiguration
        for baseURL in candidates {
            try Task.checkCancellation()
            do {
                return try await operation(baseURL)
            } catch let error as ProgressSyncError {
                switch error {
                case .unauthorized, .badResponse, .invalidConfiguration, .serverChanged:
                    throw error
                case .unreachable:
                    lastError = error
                }
            }
        }
        throw lastError
    }
}
