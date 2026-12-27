import Foundation

public struct CollectionEdits: Codable, Sendable, Equatable {
    /// Zero explicitly clears the rating. Nil leaves the remote field alone.
    public var rate: Int?
    public var comment: String?
    public var tags: [String]?
    public var isPrivate: Bool?

    public init(rate: Int? = nil, comment: String? = nil, tags: [String]? = nil, isPrivate: Bool? = nil) {
        self.rate = rate
        self.comment = comment
        self.tags = tags
        self.isPrivate = isPrivate
    }

    public var isEmpty: Bool { rate == nil && comment == nil && tags == nil && isPrivate == nil }

    func merging(_ edits: CollectionEdits) -> CollectionEdits {
        .init(rate: edits.rate ?? rate, comment: edits.comment ?? comment,
              tags: edits.tags ?? tags, isPrivate: edits.isPrivate ?? isPrivate)
    }
}

/// User-configurable Bangumi tracking automation policy (inspired by Animeko).
public struct BangumiSyncPolicy: Codable, Sendable, Equatable {
    /// Automatically collect an uncollected subject as "在看" before writing watched episodes,
    /// eliminating Bangumi HTTP 400 rejections.
    public var autoCollectOnWatch: Bool
    /// Automatically promote "想看" / "搁置" to "在看" when watching or marking an episode watched.
    public var autoAdvanceToWatching: Bool
    /// Automatically promote a "在看" finished anime to "看过" once all aired main episodes are watched.
    public var autoCompleteWhenAllWatched: Bool
    /// Auto-watch threshold percentage: `90` (default), `80`, or `0` (disabled).
    public var watchThresholdPercent: Int

    public init(
        autoCollectOnWatch: Bool = true,
        autoAdvanceToWatching: Bool = true,
        autoCompleteWhenAllWatched: Bool = true,
        watchThresholdPercent: Int = 90
    ) {
        self.autoCollectOnWatch = autoCollectOnWatch
        self.autoAdvanceToWatching = autoAdvanceToWatching
        self.autoCompleteWhenAllWatched = autoCompleteWhenAllWatched
        self.watchThresholdPercent = watchThresholdPercent
    }

    private enum CodingKeys: String, CodingKey {
        case autoCollectOnWatch, autoAdvanceToWatching, autoCompleteWhenAllWatched, watchThresholdPercent
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        autoCollectOnWatch = try c.decodeIfPresent(Bool.self, forKey: .autoCollectOnWatch) ?? true
        autoAdvanceToWatching = try c.decodeIfPresent(Bool.self, forKey: .autoAdvanceToWatching) ?? true
        autoCompleteWhenAllWatched = try c.decodeIfPresent(Bool.self, forKey: .autoCompleteWhenAllWatched) ?? true
        let rawThreshold = try c.decodeIfPresent(Int.self, forKey: .watchThresholdPercent) ?? 90
        watchThresholdPercent = [0, 80, 90].contains(rawThreshold) ? rawThreshold : 90
    }

    public var thresholdLabel: String {
        switch watchThresholdPercent {
        case 0: "关闭自动标记"
        case 80: "80%"
        default: "90%"
        }
    }
}

/// Per-category toggles for SyncServer cross-device synchronization.
public struct SyncCategoriesConfig: Codable, Sendable, Equatable {
    public var syncProgress: Bool
    public var syncSources: Bool
    public var syncDanmaku: Bool
    public var syncBehavior: Bool
    public var syncSearchHistory: Bool
    /// Syncs AI personas, long-term bond memories, non-secret AI settings & translation cache.
    public var syncAIConfig: Bool
    /// Syncs unified AI timeline chat messages and topic dividers (without raw image blobs).
    public var syncAIChatHistory: Bool
    /// Opt-in sync of AI provider & web-search API keys to the user's self-hosted SyncServer.
    /// Defaults to `false` so credentials never leave the device unless explicitly opted in.
    public var syncAIAPIKeys: Bool

    public init(
        syncProgress: Bool = true,
        syncSources: Bool = true,
        syncDanmaku: Bool = true,
        syncBehavior: Bool = true,
        syncSearchHistory: Bool = true,
        syncAIConfig: Bool = true,
        syncAIChatHistory: Bool? = nil,
        syncAIAPIKeys: Bool = false
    ) {
        self.syncProgress = syncProgress
        self.syncSources = syncSources
        self.syncDanmaku = syncDanmaku
        self.syncBehavior = syncBehavior
        self.syncSearchHistory = syncSearchHistory
        self.syncAIConfig = syncAIConfig
        #if os(tvOS)
        self.syncAIChatHistory = syncAIChatHistory ?? false
        #else
        self.syncAIChatHistory = syncAIChatHistory ?? true
        #endif
        self.syncAIAPIKeys = syncAIAPIKeys
    }

    private enum CodingKeys: String, CodingKey {
        case syncProgress, syncSources, syncDanmaku, syncBehavior, syncSearchHistory
        case syncAIConfig, syncAIChatHistory, syncAIAPIKeys
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        syncProgress = try c.decodeIfPresent(Bool.self, forKey: .syncProgress) ?? true
        syncSources = try c.decodeIfPresent(Bool.self, forKey: .syncSources) ?? true
        syncDanmaku = try c.decodeIfPresent(Bool.self, forKey: .syncDanmaku) ?? true
        syncBehavior = try c.decodeIfPresent(Bool.self, forKey: .syncBehavior) ?? true
        syncSearchHistory = try c.decodeIfPresent(Bool.self, forKey: .syncSearchHistory) ?? true
        syncAIConfig = try c.decodeIfPresent(Bool.self, forKey: .syncAIConfig) ?? true
        #if os(tvOS)
        let defaultChatSync = false
        #else
        let defaultChatSync = true
        #endif
        syncAIChatHistory = try c.decodeIfPresent(Bool.self, forKey: .syncAIChatHistory) ?? defaultChatSync
        syncAIAPIKeys = try c.decodeIfPresent(Bool.self, forKey: .syncAIAPIKeys) ?? false
    }

    public func allows(_ kind: PreferenceSyncKind) -> Bool {
        switch kind {
        case .manualMemory, .customSourceRule, .sourceSubscription, .sourcePolicy:
            syncSources
        case .danmakuMapping, .danmakuOffset, .blocklist, .blocklistItem, .danmakuLogic:
            syncDanmaku
        case .playbackBehavior, .subjectTrack:
            syncBehavior
        case .hiddenContinue, .collectionState, .watchedEpisode:
            syncProgress
        case .searchHistory:
            syncSearchHistory
        case .aiSettings, .aiPersona, .aiMemory, .aiTranslation:
            syncAIConfig
        case .aiMessage, .aiTimelineMeta:
            syncAIChatHistory
        case .aiAPIKey:
            syncAIAPIKeys
        }
    }
}

public struct AccountIntent: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var scope: String
    public var entity: String
    public var value: Int
    public var expectedRevision: String
    public var conflict = false
    /// Bangumi subject that owns an episode intent, so the sync engine can use
    /// the batch episode endpoint. Optional for migration from the old queue.
    public var parent: String?
    public var createdAt: Date?
    public var collectionEdits: CollectionEdits?
    public var collectionStatusUnchanged: Bool?
    public var blockedHTTPStatus: Int?
    public var autoGenerated: Bool?
    public var failureMessage: String?
}
/// Durable FIFO: never rewrite an event ID or retry it with a different payload.
/// One entity keeps only its latest target value; different entities preserve
/// their relative order. This is a state queue, not an event log: replaying an
/// older "已看" after a newer "未看" would silently undo the user's intent.
public struct AccountIntentQueue: Codable, Sendable {
    public var items: [AccountIntent] = []
    public var revisions: [String: String] = [:]
    public var cursors: [String: String] = [:]
    public init() {}
    public mutating func enqueue(
        scope: String, entity: String, value: Int, parent: String? = nil,
        collectionEdits: CollectionEdits? = nil, changeCollectionStatus: Bool = true,
        autoGenerated: Bool = false
    ) {
        let key = scope + "|" + entity
        let previous = items.last { $0.scope == scope && $0.entity == entity }
        let base = previous.map { String((Int64($0.expectedRevision) ?? 0) + 1) } ?? revisions[key] ?? "0"
        let edits = (previous?.collectionEdits ?? .init()).merging(collectionEdits ?? .init())
        let previousChangesStatus = previous.map { $0.collectionStatusUnchanged != true } ?? false
        let unchanged = !changeCollectionStatus && !previousChangesStatus
        let target = !changeCollectionStatus && previousChangesStatus ? previous?.value ?? value : value
        items.append(.init(id: UUID().uuidString, scope: scope, entity: entity, value: target,
                           expectedRevision: base, parent: parent, createdAt: .now,
                           collectionEdits: edits.isEmpty ? nil : edits,
                           collectionStatusUnchanged: unchanged ? true : nil,
                           autoGenerated: autoGenerated ? true : nil))
    }
    public mutating func acknowledge(_ item: AccountIntent, revision: String) {
        revisions[item.scope + "|" + item.entity] = revision
        items.removeAll { $0.id == item.id }
    }
    public mutating func discard(id: String) {
        items.removeAll { $0.id == id }
    }
    public mutating func discardBlocked(scope: String) {
        items.removeAll { $0.scope == scope && $0.blockedHTTPStatus != nil }
    }
    public func pendingItems(for scope: String) -> [AccountIntent] {
        items.filter { $0.scope == scope }
    }
    public func failedItems(for scope: String) -> [AccountIntent] {
        items.filter { $0.scope == scope && $0.blockedHTTPStatus != nil }
    }
}
