import Foundation

public struct ProgressSyncConfiguration: Codable, Sendable, Equatable {
    public var isEnabled: Bool
    public var serverURL: String
    public var fallbackServerURL: String

    public init(
        isEnabled: Bool = false,
        serverURL: String = "",
        fallbackServerURL: String = ""
    ) {
        self.isEnabled = isEnabled
        self.serverURL = serverURL
        self.fallbackServerURL = fallbackServerURL
    }

    public static func normalizeURLString(_ raw: String) -> String {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        if !trimmed.contains("://") {
            trimmed = "http://" + trimmed
        }
        while trimmed.hasSuffix("/") {
            trimmed.removeLast()
        }
        return trimmed
    }

    public static func validatedBaseURL(_ raw: String) -> URL? {
        let normalized = normalizeURLString(raw)
        guard !normalized.isEmpty,
              let components = URLComponents(string: normalized),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = components.host, !host.isEmpty else {
            return nil
        }
        return components.url
    }

    public var primaryURL: URL? { Self.validatedBaseURL(serverURL) }
    public var fallbackURL: URL? { Self.validatedBaseURL(fallbackServerURL) }

    public var candidateBaseURLs: [URL] {
        var result: [URL] = []
        if let primary = primaryURL { result.append(primary) }
        if let fallback = fallbackURL, !result.contains(fallback) {
            result.append(fallback)
        }
        return result
    }

    public var isConfigured: Bool { !candidateBaseURLs.isEmpty }
}

public struct ProgressSyncDeletion: Codable, Hashable, Sendable {
    public let episodeID: String
    public let deletedAt: Date

    public init(episodeID: String, deletedAt: Date) {
        self.episodeID = episodeID
        self.deletedAt = deletedAt
    }
}

public struct ProgressSyncState: Codable, Sendable, Equatable {
    public struct PlaybackWrite: Codable, Sendable, Equatable {
        let sessionID: UUID
        let baseRevision: Int
    }

    public var lastServerSeqByUser: [String: Int]
    public var dirtyEpisodeIDs: Set<String>
    public var pendingDeletions: [String: Date]
    public var deletedTombstones: [String: Date]
    public var pendingClearBefore: Date?
    public var lastClearBeforeByUser: [String: Date]
    public var lastSyncedAt: Date?
    public var lastSyncedUserKey: String?
    public var lastError: String?
    public var playbackWrites: [String: PlaybackWrite]?
    public var remoteRevisions: [String: Int]?
    public var hiddenEpisodeIDs: Set<String>?
    public var serverID: String?
    public var localClearNeedsFullPull: Bool?

    public init(
        lastServerSeqByUser: [String: Int] = [:],
        dirtyEpisodeIDs: Set<String> = [],
        pendingDeletions: [String: Date] = [:],
        deletedTombstones: [String: Date] = [:],
        pendingClearBefore: Date? = nil,
        lastClearBeforeByUser: [String: Date] = [:],
        lastSyncedAt: Date? = nil,
        lastSyncedUserKey: String? = nil,
        lastError: String? = nil
    ) {
        self.lastServerSeqByUser = lastServerSeqByUser
        self.dirtyEpisodeIDs = dirtyEpisodeIDs
        self.pendingDeletions = pendingDeletions
        self.deletedTombstones = deletedTombstones
        self.pendingClearBefore = pendingClearBefore
        self.lastClearBeforeByUser = lastClearBeforeByUser
        self.lastSyncedAt = lastSyncedAt
        self.lastSyncedUserKey = lastSyncedUserKey
        self.lastError = lastError
    }

    public mutating func markRecorded(episodeID: String, sessionID: UUID? = nil, explicitSeek: Bool = false) {
        guard !episodeID.isEmpty else { return }
        dirtyEpisodeIDs.insert(episodeID)
        pendingDeletions.removeValue(forKey: episodeID)
        deletedTombstones.removeValue(forKey: episodeID)
        hiddenEpisodeIDs?.remove(episodeID)
        if let sessionID {
            // Always carry the newest revision we have observed. A stale
            // `baseRevision` makes the server reject a genuinely newer write
            // from a different playback session; keeping it forever turns one
            // lost race into a permanent upload stall.
            let current = playbackWrites?[episodeID]
            let latestRevision = max(current?.baseRevision ?? 0, remoteRevisions?[episodeID] ?? 0)
            if current?.sessionID != sessionID || explicitSeek || current?.baseRevision != latestRevision {
                var writes = playbackWrites ?? [:]
                writes[episodeID] = .init(sessionID: sessionID, baseRevision: latestRevision)
                playbackWrites = writes
            }
        }
    }

    public mutating func hideLocally(episodeIDs: Set<String>) {
        hiddenEpisodeIDs = (hiddenEpisodeIDs ?? []).union(episodeIDs)
        dirtyEpisodeIDs.subtract(episodeIDs)
    }

    /// Marks that the user cleared only this device's local playback history.
    /// Keeps `lastServerSeqByUser` intact so automatic background sync doesn't
    /// immediately re-download old history while still allowing newer watches
    /// from other devices to sync in; a subsequent manual sync resets the
    /// cursor to pull all active cloud records back.
    public mutating func markClearedLocally() {
        dirtyEpisodeIDs.removeAll()
        hiddenEpisodeIDs = nil
        localClearNeedsFullPull = true
    }

    public func shouldFullPullOnManualSync(localIsEmpty: Bool) -> Bool {
        guard pendingClearBefore == nil else { return false }
        return localClearNeedsFullPull == true || localIsEmpty || !(hiddenEpisodeIDs?.isEmpty ?? true)
    }

    public mutating func prepareManualFullPull(userKey: String) {
        lastServerSeqByUser[userKey] = 0
        hiddenEpisodeIDs = nil
    }

    public mutating func markDeleted(episodeID: String, at date: Date = .now) {
        guard !episodeID.isEmpty else { return }
        dirtyEpisodeIDs.remove(episodeID)
        pendingDeletions[episodeID] = date
        deletedTombstones[episodeID] = date
    }

    public mutating func markClearedAll(at date: Date = .now) {
        dirtyEpisodeIDs.removeAll()
        pendingDeletions.removeAll()
        deletedTombstones.removeAll()
        hiddenEpisodeIDs = nil
        localClearNeedsFullPull = nil
        pendingClearBefore = date
    }

    public mutating func pruneTombstones(olderThan cutoff: Date) {
        deletedTombstones = deletedTombstones.filter { episodeID, deletedAt in
            pendingDeletions[episodeID] != nil || deletedAt >= cutoff
        }
    }
}

public struct ProgressSyncHealth: Codable, Sendable, Equatable {
    public let ok: Bool
    public let service: String
    public let version: Int
    public let users: Int
    public let records: Int
    public let preferences: Int?
    public let serverID: String?

    public init(ok: Bool, service: String, version: Int, users: Int, records: Int, preferences: Int? = nil, serverID: String? = nil) {
        self.ok = ok
        self.service = service
        self.version = version
        self.users = users
        self.records = records
        self.preferences = preferences
        self.serverID = serverID
    }
}

public struct ProgressSyncEntryDTO: Codable, Sendable, Equatable {
    public let subjectID: String
    public let episodeID: String
    public let positionSeconds: Double
    public let durationSeconds: Double
    public let updatedAtMs: Int64
    public let sourceID: String?
    public let subjectTitle: String?
    public let episodeTitle: String?
    public let episodeNumber: Int?
    public let episodeSort: Double?
    public let posterURL: String?
    public let bgmSubjectID: Int?
    public let bgmEpisodeID: Int?
    public let playbackSessionID: UUID?
    public let baseRevision: Int?
    public var serverRevision: Int?

    public init(position: PlaybackPosition, write: ProgressSyncState.PlaybackWrite? = nil) {
        self.subjectID = position.subjectID
        self.episodeID = position.episodeID
        self.positionSeconds = position.positionSeconds
        self.durationSeconds = position.durationSeconds
        self.updatedAtMs = ProgressSyncMerger.milliseconds(from: position.updatedAt)
        self.sourceID = position.sourceID
        self.subjectTitle = position.subjectTitle
        self.episodeTitle = position.episodeTitle
        self.episodeNumber = position.episodeNumber
        self.episodeSort = position.episodeSort
        self.posterURL = position.posterURL?.absoluteString
        self.bgmSubjectID = position.bgmSubjectID
        self.bgmEpisodeID = position.bgmEpisodeID
        playbackSessionID = write?.sessionID
        baseRevision = write?.baseRevision
        serverRevision = nil
    }

    public func toPlaybackPosition() -> PlaybackPosition? {
        guard !episodeID.isEmpty,
              !subjectID.isEmpty,
              durationSeconds.isFinite, durationSeconds > 0,
              updatedAtMs >= 0 else {
            return nil
        }
        return PlaybackPosition(
            subjectID: subjectID,
            episodeID: episodeID,
            positionSeconds: positionSeconds,
            durationSeconds: durationSeconds,
            updatedAt: ProgressSyncMerger.date(fromMilliseconds: updatedAtMs),
            sourceID: sourceID,
            subjectTitle: subjectTitle,
            episodeTitle: episodeTitle,
            episodeNumber: episodeNumber,
            episodeSort: episodeSort,
            posterURL: posterURL.flatMap(URL.init(string:)),
            bgmSubjectID: bgmSubjectID,
            bgmEpisodeID: bgmEpisodeID
        )
    }
}

public struct ProgressSyncDeletionDTO: Codable, Sendable, Equatable {
    public let episodeID: String
    public let deletedAtMs: Int64
    public let serverRevision: Int?

    public init(deletion: ProgressSyncDeletion) {
        self.episodeID = deletion.episodeID
        self.deletedAtMs = ProgressSyncMerger.milliseconds(from: deletion.deletedAt)
        self.serverRevision = nil
    }

    public func toDeletion() -> ProgressSyncDeletion? {
        guard !episodeID.isEmpty, deletedAtMs >= 0 else { return nil }
        return ProgressSyncDeletion(
            episodeID: episodeID,
            deletedAt: ProgressSyncMerger.date(fromMilliseconds: deletedAtMs)
        )
    }
}

public struct ProgressSyncRequestDTO: Codable, Sendable {
    public let userKey: String
    public let sinceSeq: Int
    public let entries: [ProgressSyncEntryDTO]
    public let deletions: [ProgressSyncDeletionDTO]
    public let clearBeforeMs: Int64?

    public init(
        userKey: String,
        sinceSeq: Int,
        entries: [ProgressSyncEntryDTO],
        deletions: [ProgressSyncDeletionDTO],
        clearBeforeMs: Int64?
    ) {
        self.userKey = userKey
        self.sinceSeq = sinceSeq
        self.entries = entries
        self.deletions = deletions
        self.clearBeforeMs = clearBeforeMs
    }
}

public struct ProgressSyncResponseDTO: Codable, Sendable, Equatable {
    public let userKey: String
    public let serverSeq: Int
    public let clearBeforeMs: Int64?
    public let accepted: Int?
    public let entries: [ProgressSyncEntryDTO]
    public let deletions: [ProgressSyncDeletionDTO]
    public let conflicts: [String]?
    public let rejectedEpisodeIDs: [String]?
    public let serverID: String?

    public init(
        userKey: String,
        serverSeq: Int,
        clearBeforeMs: Int64? = nil,
        accepted: Int? = nil,
        entries: [ProgressSyncEntryDTO] = [],
        deletions: [ProgressSyncDeletionDTO] = [],
        conflicts: [String]? = nil,
        rejectedEpisodeIDs: [String]? = nil,
        serverID: String? = nil
    ) {
        self.userKey = userKey
        self.serverSeq = serverSeq
        self.clearBeforeMs = clearBeforeMs
        self.accepted = accepted
        self.entries = entries
        self.deletions = deletions
        self.conflicts = conflicts
        self.rejectedEpisodeIDs = rejectedEpisodeIDs
        self.serverID = serverID
    }
}

public enum ProgressSyncError: LocalizedError, Sendable, Equatable {
    case invalidConfiguration
    case unauthorized
    case badResponse(Int)
    case serverChanged
    case unreachable(String)

    public var errorDescription: String? {
        switch self {
        case .invalidConfiguration:
            return "未配置有效的同步服务器地址"
        case .unauthorized:
            return "同步口令错误或未授权（401）"
        case .serverChanged:
            return "同步地址对应的数据库已更换，请检查主用与备用地址"
        case .badResponse(let status):
            return "同步服务器返回异常（HTTP \(status)）"
        case .unreachable(let reason):
            return "无法连接同步服务器：\(reason)"
        }
    }
}

public enum ProgressSyncMerger {
    public struct PushSnapshot: Sendable {
        public let sinceSeq: Int
        public let entries: [PlaybackPosition]
        public let deletions: [ProgressSyncDeletion]
        public let clearBefore: Date?
        var playbackWrites: [String: ProgressSyncState.PlaybackWrite] = [:]
        var serverID: String?

        public init(
            sinceSeq: Int,
            entries: [PlaybackPosition],
            deletions: [ProgressSyncDeletion],
            clearBefore: Date?,
            playbackWrites: [String: ProgressSyncState.PlaybackWrite] = [:],
            serverID: String? = nil
        ) {
            self.sinceSeq = sinceSeq
            self.entries = entries
            self.deletions = deletions
            self.clearBefore = clearBefore
            self.playbackWrites = playbackWrites
            self.serverID = serverID
        }
    }

    public static func userKey(bangumiAccountID: Int) -> String {
        "bgm:\(bangumiAccountID)"
    }

    public static func milliseconds(from date: Date) -> Int64 {
        Int64((date.timeIntervalSince1970 * 1000.0).rounded())
    }

    public static func date(fromMilliseconds ms: Int64) -> Date {
        Date(timeIntervalSince1970: Double(ms) / 1000.0)
    }

    public static func isSyncable(_ position: PlaybackPosition) -> Bool {
        !position.subjectID.hasPrefix("demo-")
            && !position.episodeID.hasPrefix("demo-")
            && position.durationSeconds.isFinite
            && position.durationSeconds > 0
    }

    public static func makePushSnapshot(
        userKey: String,
        book: ProgressBook,
        state: ProgressSyncState
    ) -> PushSnapshot {
        let hasSyncedThisUserBefore = state.lastServerSeqByUser[userKey] != nil
        let sinceSeq = state.lastServerSeqByUser[userKey] ?? 0
        let entries: [PlaybackPosition]
        if hasSyncedThisUserBefore {
            entries = state.dirtyEpisodeIDs.compactMap { id in
                guard let pos = book.position(for: id), isSyncable(pos) else { return nil }
                return pos
            }
        } else {
            entries = book.positions.values.filter(isSyncable)
        }
        let deletions = state.pendingDeletions.compactMap { episodeID, deletedAt -> ProgressSyncDeletion? in
            guard !episodeID.hasPrefix("demo-") else { return nil }
            return ProgressSyncDeletion(episodeID: episodeID, deletedAt: deletedAt)
        }
        return PushSnapshot(
            sinceSeq: sinceSeq,
            entries: entries,
            deletions: deletions,
            clearBefore: state.pendingClearBefore,
            playbackWrites: state.playbackWrites ?? [:],
            serverID: state.serverID
        )
    }

    public static func applyResponse(
        userKey: String,
        snapshot: PushSnapshot,
        response: ProgressSyncResponseDTO,
        book: inout ProgressBook,
        state: inout ProgressSyncState,
        now: Date = .now
    ) {
        // 1. Acknowledge pushed entries only if the server actually accepted
        //    them and their timestamp was not superseded by concurrent local
        //    playback while the network call was in flight.
        let conflicts = Set(response.conflicts ?? [])
        let rejected = Set(response.rejectedEpisodeIDs ?? [])
        let sentEntries = Dictionary(uniqueKeysWithValues: snapshot.entries.map { ($0.episodeID, $0) })
        let serverRevisions = Dictionary(
            response.entries.compactMap { dto in dto.serverRevision.map { (dto.episodeID, $0) } },
            uniquingKeysWith: max
        )
        var remoteRevisions = state.remoteRevisions ?? [:]
        for pushed in snapshot.entries {
            if conflicts.contains(pushed.episodeID) {
                // The server kept another session's value because our base was
                // stale. Keep the record dirty and rebase so the follow-up push
                // can win with the newer local timestamp instead of being
                // silently treated as synced forever.
                if let revision = serverRevisions[pushed.episodeID] {
                    remoteRevisions[pushed.episodeID] = max(remoteRevisions[pushed.episodeID] ?? 0, revision)
                    if let write = state.playbackWrites?[pushed.episodeID] {
                        var writes = state.playbackWrites ?? [:]
                        writes[pushed.episodeID] = .init(sessionID: write.sessionID, baseRevision: revision)
                        state.playbackWrites = writes
                    }
                }
                continue
            }
            guard !rejected.contains(pushed.episodeID) else { continue }
            if let current = book.position(for: pushed.episodeID) {
                if milliseconds(from: current.updatedAt) <= milliseconds(from: pushed.updatedAt) {
                    state.dirtyEpisodeIDs.remove(pushed.episodeID)
                }
            } else {
                state.dirtyEpisodeIDs.remove(pushed.episodeID)
            }
        }
        for pushedDel in snapshot.deletions {
            if !rejected.contains(pushedDel.episodeID), let current = state.pendingDeletions[pushedDel.episodeID],
               milliseconds(from: current) <= milliseconds(from: pushedDel.deletedAt) {
                state.pendingDeletions.removeValue(forKey: pushedDel.episodeID)
            }
        }
        if let pushedClear = snapshot.clearBefore,
           let currentClear = state.pendingClearBefore,
           milliseconds(from: currentClear) <= milliseconds(from: pushedClear) {
            state.pendingClearBefore = nil
        }

        // 2. Apply clearBefore watermark from server/other device.
        let effectiveClearMs: Int64? = [
            response.clearBeforeMs,
            state.lastClearBeforeByUser[userKey].map(milliseconds(from:)),
            state.pendingClearBefore.map(milliseconds(from:))
        ].compactMap { $0 }.max()

        if let clearMs = response.clearBeforeMs {
            let clearDate = date(fromMilliseconds: clearMs)
            let previous = state.lastClearBeforeByUser[userKey]
            if previous == nil || clearMs > milliseconds(from: previous!) {
                state.lastClearBeforeByUser[userKey] = clearDate
            }
            for (episodeID, existing) in book.positions where isSyncable(existing) {
                if milliseconds(from: existing.updatedAt) <= clearMs {
                    book.clear(episodeID: episodeID)
                    state.dirtyEpisodeIDs.remove(episodeID)
                }
            }
        }

        // 3. Apply remote active entries.
        for dto in response.entries {
            guard let remote = dto.toPlaybackPosition(), isSyncable(remote) else { continue }
            if let version = dto.serverRevision {
                remoteRevisions[remote.episodeID] = max(remoteRevisions[remote.episodeID] ?? 0, version)
            }
            guard state.hiddenEpisodeIDs?.contains(remote.episodeID) != true else { continue }
            let remoteMs = milliseconds(from: remote.updatedAt)
            if let clearMs = effectiveClearMs, remoteMs <= clearMs {
                continue
            }
            let localDeletionDate = state.pendingDeletions[remote.episodeID]
                ?? state.deletedTombstones[remote.episodeID]
            if let localDeletionDate, milliseconds(from: localDeletionDate) >= remoteMs {
                continue
            }
            if let existing = book.position(for: remote.episodeID) {
                let existingMs = milliseconds(from: existing.updatedAt)
                let sent = sentEntries[remote.episodeID]
                let changedAfterSend = sent.map { existing != $0 } ?? state.dirtyEpisodeIDs.contains(remote.episodeID)
                let serverResolvedConflict = conflicts.contains(remote.episodeID) && !changedAfterSend
                let versionedUpdate = dto.serverRevision != nil && !changedAfterSend
                // A conflict response contains the server's current row, which
                // may be older than the write we just attempted. The local
                // timestamp wins in that case; we keep it dirty and rebase so
                // the next push can be accepted. Revision metadata must never
                // let an older clock overwrite a newer local write.
                if existingMs > remoteMs {
                    continue
                }
                if existingMs == remoteMs, !serverResolvedConflict, !versionedUpdate {
                    // Preserve local position at identical millisecond, enrich missing metadata.
                    let merged = PlaybackPosition(
                        subjectID: existing.subjectID,
                        episodeID: existing.episodeID,
                        positionSeconds: existing.positionSeconds,
                        durationSeconds: existing.durationSeconds,
                        updatedAt: existing.updatedAt,
                        sourceID: existing.sourceID ?? remote.sourceID,
                        subjectTitle: existing.subjectTitle ?? remote.subjectTitle,
                        episodeTitle: existing.episodeTitle ?? remote.episodeTitle,
                        episodeNumber: existing.episodeNumber ?? remote.episodeNumber,
                        episodeSort: existing.episodeSort ?? remote.episodeSort,
                        posterURL: existing.posterURL ?? remote.posterURL,
                        bgmSubjectID: existing.bgmSubjectID ?? remote.bgmSubjectID,
                        bgmEpisodeID: existing.bgmEpisodeID ?? remote.bgmEpisodeID
                    )
                    book.setRawEntry(merged)
                    continue
                }
                // Remote is strictly newer: accept remote (supports rewind to lower seconds)
                // while retaining any locally cached presentation metadata if remote missed it.
                let merged = PlaybackPosition(
                    subjectID: remote.subjectID,
                    episodeID: remote.episodeID,
                    positionSeconds: remote.positionSeconds,
                    durationSeconds: remote.durationSeconds,
                    updatedAt: remote.updatedAt,
                    sourceID: remote.sourceID ?? existing.sourceID,
                    subjectTitle: remote.subjectTitle ?? existing.subjectTitle,
                    episodeTitle: remote.episodeTitle ?? existing.episodeTitle,
                    episodeNumber: remote.episodeNumber ?? existing.episodeNumber,
                    episodeSort: remote.episodeSort ?? existing.episodeSort,
                    posterURL: remote.posterURL ?? existing.posterURL,
                    bgmSubjectID: remote.bgmSubjectID ?? existing.bgmSubjectID,
                    bgmEpisodeID: remote.bgmEpisodeID ?? existing.bgmEpisodeID
                )
                book.setRawEntry(merged)
                state.dirtyEpisodeIDs.remove(remote.episodeID)
                state.deletedTombstones.removeValue(forKey: remote.episodeID)
            } else {
                book.setRawEntry(remote)
                state.dirtyEpisodeIDs.remove(remote.episodeID)
                state.deletedTombstones.removeValue(forKey: remote.episodeID)
            }
        }

        // 4. Apply remote deletions.
        for dto in response.deletions {
            guard let deletion = dto.toDeletion(), !deletion.episodeID.hasPrefix("demo-") else { continue }
            if let version = dto.serverRevision {
                remoteRevisions[deletion.episodeID] = max(remoteRevisions[deletion.episodeID] ?? 0, version)
            }
            let delMs = milliseconds(from: deletion.deletedAt)
            if let existing = book.position(for: deletion.episodeID) {
                let existingMs = milliseconds(from: existing.updatedAt)
                let superseded = conflicts.contains(deletion.episodeID) && sentEntries[deletion.episodeID] == existing
                if delMs >= existingMs || superseded {
                    book.clear(episodeID: deletion.episodeID)
                    state.dirtyEpisodeIDs.remove(deletion.episodeID)
                    state.deletedTombstones[deletion.episodeID] = deletion.deletedAt
                } else {
                    // Local playback is newer than remote deletion: keep dirty so next push resurrects.
                    state.dirtyEpisodeIDs.insert(deletion.episodeID)
                }
            } else {
                let prior = state.deletedTombstones[deletion.episodeID].map(milliseconds(from:)) ?? -1
                if delMs > prior {
                    state.deletedTombstones[deletion.episodeID] = deletion.deletedAt
                }
            }
        }

        // 5. Update watermark & prune.
        book.prune(limit: 2000)
        state.lastServerSeqByUser[userKey] = max(state.lastServerSeqByUser[userKey] ?? 0, response.serverSeq)
        state.lastSyncedAt = now
        state.lastSyncedUserKey = userKey
        state.remoteRevisions = remoteRevisions
        state.serverID = response.serverID ?? state.serverID
        state.lastError = rejected.isEmpty ? nil : "同步服务器拒绝了 \(rejected.count) 条播放记录"
        state.pruneTombstones(olderThan: now.addingTimeInterval(-30 * 24 * 3600))
    }
}

public struct UnifiedSyncProgressPartDTO: Codable, Sendable {
    public let sinceSeq: Int
    public let entries: [ProgressSyncEntryDTO]
    public let deletions: [ProgressSyncDeletionDTO]
    public let clearBeforeMs: Int64?

    public init(
        sinceSeq: Int,
        entries: [ProgressSyncEntryDTO],
        deletions: [ProgressSyncDeletionDTO],
        clearBeforeMs: Int64?
    ) {
        self.sinceSeq = sinceSeq
        self.entries = entries
        self.deletions = deletions
        self.clearBeforeMs = clearBeforeMs
    }
}

public struct UnifiedSyncPreferencesPartDTO: Codable, Sendable {
    public let sinceSeq: Int
    public let entries: [PreferenceSyncEntryDTO]
    public let deletions: [PreferenceSyncDeletionDTO]
    public let excludeKinds: [String]?
    public let maxEntries: Int?

    public init(
        sinceSeq: Int,
        entries: [PreferenceSyncEntryDTO],
        deletions: [PreferenceSyncDeletionDTO],
        excludeKinds: [String]? = nil,
        maxEntries: Int? = nil
    ) {
        self.sinceSeq = sinceSeq
        self.entries = entries
        self.deletions = deletions
        self.excludeKinds = excludeKinds
        self.maxEntries = maxEntries
    }
}

public struct UnifiedSyncRequestDTO: Codable, Sendable {
    public let userKey: String
    public let progress: UnifiedSyncProgressPartDTO?
    public let preferences: UnifiedSyncPreferencesPartDTO?

    public init(
        userKey: String,
        progress: UnifiedSyncProgressPartDTO?,
        preferences: UnifiedSyncPreferencesPartDTO?
    ) {
        self.userKey = userKey
        self.progress = progress
        self.preferences = preferences
    }
}

public struct UnifiedSyncResponseDTO: Codable, Sendable, Equatable {
    public let userKey: String
    public let serverID: String?
    public let version: Int?
    public let progress: ProgressSyncResponseDTO?
    public let preferences: PreferenceSyncResponseDTO?

    public init(
        userKey: String,
        serverID: String? = nil,
        version: Int? = nil,
        progress: ProgressSyncResponseDTO? = nil,
        preferences: PreferenceSyncResponseDTO? = nil
    ) {
        self.userKey = userKey
        self.serverID = serverID
        self.version = version
        self.progress = progress
        self.preferences = preferences
    }
}

public protocol ProgressSyncTransport: Sendable {
    func data(for request: URLRequest) async throws -> (Data, URLResponse)
}

extension URLSession: ProgressSyncTransport {}

public actor ProgressSyncClient {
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

    public func checkHealth(
        configuration: ProgressSyncConfiguration,
        token: String?
    ) async throws -> ProgressSyncHealth {
        let candidates = configuration.candidateBaseURLs
        guard !candidates.isEmpty else { throw ProgressSyncError.invalidConfiguration }
        return try await withFallback(candidates: candidates) { baseURL in
            let url = baseURL.appendingPathComponent("health")
            var req = URLRequest(url: url)
            req.httpMethod = "GET"
            req.setValue("application/json", forHTTPHeaderField: "Accept")
            Self.applyAuth(token, to: &req)
            let data = try await perform(req)
            return try JSONDecoder().decode(ProgressSyncHealth.self, from: data)
        }
    }

    public func sync(
        configuration: ProgressSyncConfiguration,
        token: String?,
        userKey: String,
        snapshot: ProgressSyncMerger.PushSnapshot
    ) async throws -> ProgressSyncResponseDTO {
        let candidates = configuration.candidateBaseURLs
        guard !candidates.isEmpty else { throw ProgressSyncError.invalidConfiguration }

        let body = ProgressSyncRequestDTO(
            userKey: userKey,
            sinceSeq: snapshot.sinceSeq,
            entries: snapshot.entries.map { ProgressSyncEntryDTO(position: $0, write: snapshot.playbackWrites[$0.episodeID]) },
            deletions: snapshot.deletions.map(ProgressSyncDeletionDTO.init(deletion:)),
            clearBeforeMs: snapshot.clearBefore.map(ProgressSyncMerger.milliseconds(from:))
        )
        let encoded = try JSONEncoder().encode(body)

        return try await withFallback(candidates: candidates) { baseURL in
            if let expectedID = snapshot.serverID, baseURL != candidates.first {
                let health = try await self.checkHealth(configuration: .init(serverURL: baseURL.absoluteString), token: token)
                guard health.serverID == expectedID else { throw ProgressSyncError.serverChanged }
            }
            let url = baseURL
                .appendingPathComponent("v1")
                .appendingPathComponent("sync")
                .appendingPathComponent("progress")
            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.httpBody = encoded
            req.setValue("application/json", forHTTPHeaderField: "Accept")
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.setValue(snapshot.serverID, forHTTPHeaderField: "X-Doki-Sync-Server")
            Self.applyAuth(token, to: &req)
            let data = try await perform(req)
            let response = try JSONDecoder().decode(ProgressSyncResponseDTO.self, from: data)
            if let expectedID = snapshot.serverID, response.serverID != expectedID { throw ProgressSyncError.serverChanged }
            return response
        }
    }

    /// Unified v2 batch push & pull (`POST /v2/sync`), exchanging progress and
    /// preferences in a single HTTP round-trip. Falls back transparently to
    /// v1 endpoints when talking to an older SyncServer (`HTTP 404`).
    public func syncV2(
        configuration: ProgressSyncConfiguration,
        token: String?,
        userKey: String,
        progressSnapshot: ProgressSyncMerger.PushSnapshot?,
        preferenceSnapshot: PreferenceSyncMerger.PushSnapshot?,
        preferenceClient: PreferenceSyncClient? = nil
    ) async throws -> UnifiedSyncResponseDTO {
        let candidates = configuration.candidateBaseURLs
        guard !candidates.isEmpty else { throw ProgressSyncError.invalidConfiguration }

        let expectedID = progressSnapshot?.serverID ?? preferenceSnapshot?.serverID
        let progressPart = progressSnapshot.map { snap in
            UnifiedSyncProgressPartDTO(
                sinceSeq: snap.sinceSeq,
                entries: snap.entries.map { ProgressSyncEntryDTO(position: $0, write: snap.playbackWrites[$0.episodeID]) },
                deletions: snap.deletions.map(ProgressSyncDeletionDTO.init(deletion:)),
                clearBeforeMs: snap.clearBefore.map(ProgressSyncMerger.milliseconds(from:))
            )
        }
        let prefPart = preferenceSnapshot.map { snap in
            UnifiedSyncPreferencesPartDTO(
                sinceSeq: snap.sinceSeq,
                entries: snap.entries.map {
                    PreferenceSyncEntryDTO(
                        kind: $0.kind,
                        recordKey: $0.recordKey,
                        payload: $0.payload,
                        updatedAtMs: ProgressSyncMerger.milliseconds(from: $0.updatedAt)
                    )
                },
                deletions: snap.deletions.map(PreferenceSyncDeletionDTO.init(deletion:)),
                excludeKinds: snap.excludeKinds,
                maxEntries: snap.maxEntries
            )
        }
        let body = UnifiedSyncRequestDTO(userKey: userKey, progress: progressPart, preferences: prefPart)
        let encoded = try JSONEncoder().encode(body)

        do {
            return try await withFallback(candidates: candidates) { baseURL in
                if let expectedID, baseURL != candidates.first {
                    let health = try await self.checkHealth(configuration: .init(serverURL: baseURL.absoluteString), token: token)
                    guard health.serverID == expectedID else { throw ProgressSyncError.serverChanged }
                }
                let url = baseURL
                    .appendingPathComponent("v2")
                    .appendingPathComponent("sync")
                var req = URLRequest(url: url)
                req.httpMethod = "POST"
                req.httpBody = encoded
                req.setValue("application/json", forHTTPHeaderField: "Accept")
                req.setValue("application/json", forHTTPHeaderField: "Content-Type")
                req.setValue(expectedID, forHTTPHeaderField: "X-Doki-Sync-Server")
                Self.applyAuth(token, to: &req)
                let data = try await perform(req)
                let response = try JSONDecoder().decode(UnifiedSyncResponseDTO.self, from: data)
                if let expectedID, response.serverID != expectedID { throw ProgressSyncError.serverChanged }
                return response
            }
        } catch ProgressSyncError.badResponse(404) {
            // Graceful fallback for older v1-v3 SyncServers that don't expose /v2/sync yet.
            var progResp: ProgressSyncResponseDTO?
            var prefResp: PreferenceSyncResponseDTO?
            if let progressSnapshot {
                progResp = try await sync(
                    configuration: configuration,
                    token: token,
                    userKey: userKey,
                    snapshot: progressSnapshot
                )
            }
            if let preferenceSnapshot {
                let client = preferenceClient ?? PreferenceSyncClient(transport: transport)
                do {
                    prefResp = try await client.sync(
                        configuration: configuration,
                        token: token,
                        userKey: userKey,
                        snapshot: preferenceSnapshot
                    )
                } catch ProgressSyncError.badResponse(404) {
                    prefResp = nil
                }
            }
            return UnifiedSyncResponseDTO(
                userKey: userKey,
                serverID: progResp?.serverID ?? prefResp?.serverID,
                version: 3,
                progress: progResp,
                preferences: prefResp
            )
        }
    }

    /// Lightweight read-only pull (`GET /v2/sync`) designed for pre-play micro-sync.
    /// Falls back to `GET /v1/sync/progress` on HTTP 404.
    public func pullV2(
        configuration: ProgressSyncConfiguration,
        token: String?,
        userKey: String,
        progressSinceSeq: Int?,
        preferencesSinceSeq: Int?,
        expectedServerID: String? = nil,
        excludePreferenceKinds: [String]? = nil
    ) async throws -> UnifiedSyncResponseDTO {
        let candidates = configuration.candidateBaseURLs
        guard !candidates.isEmpty else { throw ProgressSyncError.invalidConfiguration }

        do {
            return try await withFallback(candidates: candidates) { baseURL in
                var components = URLComponents(
                    url: baseURL.appendingPathComponent("v2").appendingPathComponent("sync"),
                    resolvingAgainstBaseURL: false
                )!
                var items = [URLQueryItem(name: "user_key", value: userKey)]
                if let progressSinceSeq {
                    items.append(URLQueryItem(name: "progress_since_seq", value: String(progressSinceSeq)))
                }
                if let preferencesSinceSeq {
                    items.append(URLQueryItem(name: "preferences_since_seq", value: String(preferencesSinceSeq)))
                }
                if let excludePreferenceKinds, !excludePreferenceKinds.isEmpty {
                    items.append(URLQueryItem(name: "exclude_kinds", value: excludePreferenceKinds.joined(separator: ",")))
                }
                components.queryItems = items
                var req = URLRequest(url: components.url!)
                req.httpMethod = "GET"
                req.setValue("application/json", forHTTPHeaderField: "Accept")
                Self.applyAuth(token, to: &req)
                let data = try await perform(req)
                let response = try JSONDecoder().decode(UnifiedSyncResponseDTO.self, from: data)
                if let expectedServerID, let sid = response.serverID, sid != expectedServerID {
                    throw ProgressSyncError.serverChanged
                }
                return response
            }
        } catch ProgressSyncError.badResponse(404) {
            guard let progressSinceSeq else {
                return UnifiedSyncResponseDTO(userKey: userKey, serverID: expectedServerID, version: 3)
            }
            let progResp: ProgressSyncResponseDTO = try await withFallback(candidates: candidates) { baseURL in
                var components = URLComponents(
                    url: baseURL
                        .appendingPathComponent("v1")
                        .appendingPathComponent("sync")
                        .appendingPathComponent("progress"),
                    resolvingAgainstBaseURL: false
                )!
                components.queryItems = [
                    URLQueryItem(name: "user_key", value: userKey),
                    URLQueryItem(name: "since_seq", value: String(progressSinceSeq))
                ]
                var req = URLRequest(url: components.url!)
                req.httpMethod = "GET"
                req.setValue("application/json", forHTTPHeaderField: "Accept")
                Self.applyAuth(token, to: &req)
                let data = try await perform(req)
                return try JSONDecoder().decode(ProgressSyncResponseDTO.self, from: data)
            }
            if let expectedServerID, let sid = progResp.serverID, sid != expectedServerID {
                throw ProgressSyncError.serverChanged
            }
            return UnifiedSyncResponseDTO(
                userKey: userKey,
                serverID: progResp.serverID,
                version: 3,
                progress: progResp,
                preferences: nil
            )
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
