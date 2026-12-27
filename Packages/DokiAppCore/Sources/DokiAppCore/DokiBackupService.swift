import Foundation
import DokiCore
import DokiAI
import DokiDanmaku
import DokiPlayback

/// Full local device configuration + journal backup archive v3.
/// Never exports API keys or authentication tokens to plaintext backup files.
public struct DokiBackupArchive: Codable, Sendable {
    public var version: Int = 3
    public var exportedAt: Date = .now
    public var appearanceMode: String
    public var pureBlackDark: Bool
    public var visualEffectsLevel: String
    /// Optional so backups written before the loading animation preference existed still decode.
    public var loadingAnimationStyle: String? = nil
    public var bangumiRouteMode: String
    public var bangumiCustomRoot: String
    public var tmdbLanguageOverride: String
    public var artworkBudgetMB: Int
    public var danmakuPreferences: DanmakuPreferences
    public var danmakuOffsets: [String: Double]
    public var danmakuMappings: [String: DanmakuMapping]
    public var playbackPreferences: PlaybackPreferences
    public var sourceSelectionPreferences: SourceSelectionPreferences
    public var subjectTrackPreferences: [String: SubjectTrackPreference]
    public var customOnlineRules: [OnlineSourceRule]
    /// Optional so backups written before multi-subscription links existed still decode.
    public var sourceSubscriptions: [SourceSubscriptionSyncPayload]? = nil
    public var disabledOnlineRuleIDs: [String]
    public var rememberManualSelection: Bool
    public var manualMemories: [String: ManualSourceMemory]
    /// Optional so backups written before per-subject source bindings existed still decode.
    public var subjectSourceBindings: [String: DirectSubjectSourceBinding]? = nil
    public var followOverrides: [String: Subject.FollowState]
    public var manualWatchOverrides: [String: Bool]
    public var progress: ProgressBook
    /// Optional so backups written before reminder state existed still decode.
    public var reminderOverrides: [String: Bool]? = nil
    /// Optional so backups written before unified sync policy existed still decode.
    public var bangumiSyncPolicy: BangumiSyncPolicy? = nil
    public var syncCategories: SyncCategoriesConfig? = nil
    /// Optional non-secret AI settings, personas & bond memories (v3; never includes API keys).
    public var aiSettings: AISyncSettingsPayload? = nil
    public var aiPersonas: [AIPersona]? = nil
    public var aiMemories: [AIMemoryRecord]? = nil
}

@MainActor
public extension AppModel {
    func exportFullBackupData() throws -> Data {
        let archive = DokiBackupArchive(
            appearanceMode: appearanceMode.rawValue,
            pureBlackDark: pureBlackDark,
            visualEffectsLevel: visualEffectsLevel.rawValue,
            loadingAnimationStyle: loadingAnimationStyle.rawValue,
            bangumiRouteMode: bangumiRouteMode.rawValue,
            bangumiCustomRoot: bangumiCustomRoot,
            tmdbLanguageOverride: tmdbLanguageOverride,
            artworkBudgetMB: artworkBudgetMB,
            danmakuPreferences: danmakuPreferences,
            danmakuOffsets: danmakuOffsets.mapValues(\.seconds),
            danmakuMappings: danmakuMappings,
            playbackPreferences: playbackPreferences,
            sourceSelectionPreferences: sourceSelectionPreferences,
            subjectTrackPreferences: subjectTrackPreferences,
            customOnlineRules: customOnlineRules,
            sourceSubscriptions: sourceSubscriptions.map(\.syncPayload),
            disabledOnlineRuleIDs: Array(disabledOnlineRuleIDs).sorted(),
            rememberManualSelection: rememberManualSelection,
            manualMemories: manualMemories,
            subjectSourceBindings: subjectSourceBindings,
            followOverrides: followOverrides,
            manualWatchOverrides: manualWatchOverrides,
            progress: progress,
            reminderOverrides: reminderOverrides,
            bangumiSyncPolicy: bangumiSyncPolicy,
            syncCategories: syncCategories,
            aiSettings: ai.exportSyncSettingsPayload(),
            aiPersonas: ai.syncablePersonas().map(AISyncSanitizer.sanitizePersona),
            aiMemories: ai.memories
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(archive)
    }

    func importFullBackupData(_ data: Data) throws {
        guard data.count <= 8 * 1024 * 1024 else {
            throw DirectServiceError("备份文件过大。")
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let archive = try decoder.decode(DokiBackupArchive.self, from: data)
        guard archive.version >= 1 else {
            throw DirectServiceError("不支持的备份版本。")
        }
        if let mode = AppearanceMode(rawValue: archive.appearanceMode) {
            appearanceMode = mode
        }
        pureBlackDark = archive.pureBlackDark
        if let level = DokiVisualEffectsLevel.fromStoredRawValue(archive.visualEffectsLevel) {
            visualEffectsLevel = level
        }
        if let raw = archive.loadingAnimationStyle,
           let style = DokiLoadingAnimationStyle.fromStoredRawValue(raw) {
            loadingAnimationStyle = style
        }
        if let route = BangumiRouteMode.fromStoredRawValue(archive.bangumiRouteMode) {
            bangumiRouteMode = route
        }
        bangumiCustomRoot = archive.bangumiCustomRoot
        tmdbLanguageOverride = archive.tmdbLanguageOverride
        artworkBudgetMB = ArtworkCacheBudget.normalized(archive.artworkBudgetMB)
        danmakuPreferences = archive.danmakuPreferences.normalized()
        danmakuOffsets = archive.danmakuOffsets.mapValues {
            DanmakuSourceOffset(seconds: $0, updatedAt: .now)
        }
        danmakuMappings = archive.danmakuMappings
        playbackPreferences = archive.playbackPreferences
        sourceSelectionPreferences = archive.sourceSelectionPreferences
        subjectTrackPreferences = archive.subjectTrackPreferences
        customOnlineRules = archive.customOnlineRules.filter(\.supported)
        persistCustomOnlineRules()
        if let importedSubs = archive.sourceSubscriptions {
            for payload in importedSubs {
                guard let validURL = SourceSubscriptionURL.canonicalString(payload.url) else { continue }
                if let idx = sourceSubscriptions.firstIndex(where: { $0.id == payload.id || $0.url == validURL }) {
                    sourceSubscriptions[idx].name = payload.name
                    sourceSubscriptions[idx].enabled = payload.enabled
                    sourceSubscriptions[idx].autoUpdate = payload.autoUpdate
                } else {
                    sourceSubscriptions.append(SourceSubscription(
                        id: payload.id,
                        name: payload.name,
                        url: validURL,
                        enabled: payload.enabled,
                        autoUpdate: payload.autoUpdate,
                        isBuiltInDefault: validURL == activeBuiltInConfig.defaultSourceSubscriptionURL,
                        addedAt: payload.addedAt
                    ))
                }
            }
            persistSourceSubscriptions(syncRemote: false)
        }
        disabledOnlineRuleIDs = Set(archive.disabledOnlineRuleIDs)
        rememberManualSelection = archive.rememberManualSelection
        manualMemories = archive.manualMemories
        if let bindings = archive.subjectSourceBindings {
            subjectSourceBindings = bindings
        }
        if let policy = archive.bangumiSyncPolicy {
            bangumiSyncPolicy = policy
        }
        if let categories = archive.syncCategories {
            syncCategories = categories
        }
        followOverrides.merge(archive.followOverrides) { _, incoming in incoming }
        manualWatchOverrides.merge(archive.manualWatchOverrides) { _, incoming in incoming }
        reminderOverrides = archive.reminderOverrides ?? [:]
        let beforeProgress = progress
        progress.merge(archive.progress)
        // Mark imported progress & preferences dirty so SyncServer receives them
        // instead of silently ignoring or overwriting the restored backup.
        for record in progress.positions.values where beforeProgress.position(for: record.episodeID) != record {
            progressSyncState.markRecorded(episodeID: record.episodeID)
        }
        for subjectID in archive.manualMemories.keys {
            markPreferenceDirty(kind: .manualMemory, recordKey: subjectID)
        }
        for subjectID in (archive.subjectSourceBindings ?? [:]).keys {
            markPreferenceDirty(kind: .sourcePolicy,
                                recordKey: AppModel.sourceBindingRecordKey(subjectID: subjectID))
        }
        for episodeID in archive.danmakuMappings.keys {
            markPreferenceDirty(kind: .danmakuMapping, recordKey: episodeID)
        }
        for sourceID in archive.danmakuOffsets.keys {
            markPreferenceDirty(kind: .danmakuOffset, recordKey: sourceID)
        }
        for key in currentBlocklistItems().keys {
            markPreferenceDirty(kind: .blocklistItem, recordKey: key)
        }
        for rule in customOnlineRules {
            markPreferenceDirty(kind: .customSourceRule, recordKey: rule.id)
        }
        for sub in sourceSubscriptions {
            markPreferenceDirty(kind: .sourceSubscription, recordKey: sub.id)
        }
        if let aiSettings = archive.aiSettings {
            ai.applyRemoteSettings(aiSettings)
            markPreferenceDirty(kind: .aiSettings, recordKey: "global")
        }
        if let aiPersonas = archive.aiPersonas {
            for persona in aiPersonas {
                ai.applyRemotePersona(persona)
                markPreferenceDirty(kind: .aiPersona, recordKey: persona.id)
            }
        }
        if let aiMemories = archive.aiMemories {
            for memory in aiMemories {
                ai.applyRemoteMemory(memory)
                markPreferenceDirty(kind: .aiMemory, recordKey: memory.id)
            }
        }
        markPreferenceDirty(kind: .sourcePolicy, recordKey: "global")
        markPreferenceDirty(kind: .playbackBehavior, recordKey: "global")
        markPreferenceDirty(kind: .danmakuLogic, recordKey: "global")
        for subjectID in archive.subjectTrackPreferences.keys {
            markPreferenceDirty(kind: .subjectTrack, recordKey: subjectID)
        }
        syncBlocklistKeySnapshot()
        installMaintainedSources()
        applyFollowOverrides()
        flushPendingWritesWithoutSync()
        if progressSyncConfig.isEnabled, progressSyncConfig.isConfigured, progressSyncUserKey != nil {
            Task { await syncServerUnified(reason: .mutation, suppressToast: true) }
        }
        refreshTopShelfSnapshot()
        showToast("已恢复完整设置与观看记录")
    }
}
