import Foundation
import DokiCore
import DokiAI
#if canImport(CryptoKit)
import CryptoKit
#endif
#if canImport(ImageIO) && canImport(UniformTypeIdentifiers)
import ImageIO
import UniformTypeIdentifiers
#endif

// MARK: - AI Sync Mutation & Payloads

public enum AISyncMutation: Sendable, Equatable {
    case settingsChanged
    case personaUpserted(String)
    case personaDeleted(String)
    case memoryUpserted(String)
    case memoryDeleted(String)
    case translationUpserted(String)
    case translationDeleted(String)
    case messageUpserted(String)
    case messageDeleted(String)
    case timelineCleared(Date)
    case apiKeyChanged(accountName: String, hasValue: Bool)
}

public struct AISyncProfileMetadata: Codable, Sendable, Equatable, Hashable {
    public var id: String
    public var providerKind: AIProviderKind
    public var displayName: String
    public var baseURL: String
    public var modelID: String
    public var thinkingEnabled: Bool
    public var thinkingEffort: AIThinkingEffort

    public init(from profile: AIProviderProfile) {
        self.id = profile.id
        self.providerKind = profile.providerKind
        self.displayName = profile.displayName
        self.baseURL = profile.baseURL
        self.modelID = profile.modelID
        self.thinkingEnabled = profile.thinkingEnabled
        self.thinkingEffort = profile.thinkingEffort
    }

    public init(
        id: String,
        providerKind: AIProviderKind,
        displayName: String,
        baseURL: String,
        modelID: String,
        thinkingEnabled: Bool = true,
        thinkingEffort: AIThinkingEffort = .medium
    ) {
        self.id = id
        self.providerKind = providerKind
        self.displayName = displayName
        self.baseURL = baseURL
        self.modelID = modelID
        self.thinkingEnabled = thinkingEnabled
        self.thinkingEffort = thinkingEffort
    }

    public func toProfile(preservingDiscoveredModels existing: [AIModelDescriptor] = []) -> AIProviderProfile {
        AIProviderProfile(
            id: id,
            providerKind: providerKind,
            displayName: displayName,
            baseURL: baseURL,
            modelID: modelID,
            thinkingEnabled: thinkingEnabled,
            thinkingEffort: thinkingEffort,
            discoveredModels: existing
        )
    }
}

/// Non-secret AI settings synced across devices (never contains API keys or cached model lists).
public struct AISyncSettingsPayload: Codable, Sendable, Equatable {
    public var activeProfileID: String
    public var profiles: [AISyncProfileMetadata]
    public var activePersonaID: String
    public var allowLibraryContext: Bool
    public var allowProgressContext: Bool
    public var webSearchSettings: AIWebSearchSettings
    public var autoTranslateForeignMetadata: Bool
    public var aiSearchEnabled: Bool
    public var confirmBeforeSendingScreenshot: Bool
    public var watchAlongBubblesEnabled: Bool
    public var lightweightProfileID: String?
    public var lightweightModelID: String?
    public var fallbackProfileID: String?
    public var fallbackModelID: String?

    public init(
        activeProfileID: String,
        profiles: [AISyncProfileMetadata],
        activePersonaID: String,
        allowLibraryContext: Bool,
        allowProgressContext: Bool,
        webSearchSettings: AIWebSearchSettings,
        autoTranslateForeignMetadata: Bool,
        aiSearchEnabled: Bool,
        confirmBeforeSendingScreenshot: Bool,
        watchAlongBubblesEnabled: Bool,
        lightweightProfileID: String? = nil,
        lightweightModelID: String? = nil,
        fallbackProfileID: String? = nil,
        fallbackModelID: String? = nil
    ) {
        self.activeProfileID = activeProfileID
        self.profiles = profiles
        self.activePersonaID = activePersonaID
        self.allowLibraryContext = allowLibraryContext
        self.allowProgressContext = allowProgressContext
        self.webSearchSettings = webSearchSettings
        self.autoTranslateForeignMetadata = autoTranslateForeignMetadata
        self.aiSearchEnabled = aiSearchEnabled
        self.confirmBeforeSendingScreenshot = confirmBeforeSendingScreenshot
        self.watchAlongBubblesEnabled = watchAlongBubblesEnabled
        self.lightweightProfileID = lightweightProfileID
        self.lightweightModelID = lightweightModelID
        self.fallbackProfileID = fallbackProfileID
        self.fallbackModelID = fallbackModelID
    }
}

public struct AISyncTranslationPayload: Codable, Sendable, Equatable {
    public var entityType: String
    public var entityID: String
    public var sourceHash: String
    public var translatedText: String

    public init(entityType: String, entityID: String, sourceHash: String, translatedText: String) {
        self.entityType = entityType
        self.entityID = entityID
        self.sourceHash = sourceHash
        self.translatedText = translatedText
    }
}

public struct AISyncTimelineMetaPayload: Codable, Sendable, Equatable {
    public var clearedBeforeMs: Int64

    public init(clearedBeforeMs: Int64) {
        self.clearedBeforeMs = clearedBeforeMs
    }
}

/// Opt-in self-hosted SyncServer API key record. Stored ONLY in system Keychain on-device.
/// When a shared (non-per-device) SyncServer token is configured, `encryptedSecret` holds
/// AES-256-GCM ciphertext derived via HKDF-SHA256 so SQLite backups never expose plaintext keys.
public struct AISyncAPIKeyPayload: Codable, Sendable, Equatable {
    public var account: String
    public var secret: String
    public var encryptedSecret: String?
    public var encryptionVersion: Int?

    public init(
        account: String,
        secret: String,
        encryptedSecret: String? = nil,
        encryptionVersion: Int? = nil
    ) {
        self.account = account
        self.secret = secret
        self.encryptedSecret = encryptedSecret
        self.encryptionVersion = encryptionVersion
    }
}

public enum AISyncAPIKeyCipher {
    /// Returns true when the configured SyncServer token is a shared server token (not a
    /// `doki_`-prefixed per-device token that differs across devices), enabling E2E encryption.
    public static func supportsSharedTokenEncryption(_ token: String?) -> Bool {
        guard let trimmed = token?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty,
              !trimmed.hasPrefix("doki_") else {
            return false
        }
        return true
    }

    public static func encrypt(
        secret: String,
        account: String,
        token: String,
        userKey: String
    ) -> String? {
        #if canImport(CryptoKit)
        guard supportsSharedTokenEncryption(token),
              let plaintext = secret.data(using: .utf8),
              let key = deriveKey(token: token, userKey: userKey, account: account),
              let sealed = try? AES.GCM.seal(plaintext, using: key),
              let combined = sealed.combined else {
            return nil
        }
        return combined.base64EncodedString()
        #else
        return nil
        #endif
    }

    public static func decrypt(
        encryptedBase64: String,
        account: String,
        token: String,
        userKey: String
    ) -> String? {
        #if canImport(CryptoKit)
        guard supportsSharedTokenEncryption(token),
              let combined = Data(base64Encoded: encryptedBase64),
              let key = deriveKey(token: token, userKey: userKey, account: account),
              let box = try? AES.GCM.SealedBox(combined: combined),
              let plaintext = try? AES.GCM.open(box, using: key) else {
            return nil
        }
        return String(data: plaintext, encoding: .utf8)
        #else
        return nil
        #endif
    }

    #if canImport(CryptoKit)
    private static func deriveKey(token: String, userKey: String, account: String) -> SymmetricKey? {
        guard let ikmData = token.trimmingCharacters(in: .whitespacesAndNewlines).data(using: .utf8),
              !ikmData.isEmpty,
              let salt = "doki-ai-apikey-v1|\(userKey)".data(using: .utf8),
              let info = account.data(using: .utf8) else {
            return nil
        }
        return HKDF<SHA256>.deriveKey(
            inputKeyMaterial: SymmetricKey(data: ikmData),
            salt: salt,
            info: info,
            outputByteCount: 32
        )
    }
    #endif
}

// MARK: - Risk Assessment for Opt-In API Key Sync

public struct AISyncAPIKeyRiskAssessment: Sendable, Equatable {
    public let isElevated: Bool
    public let summary: String

    public init(isElevated: Bool, summary: String) {
        self.isElevated = isElevated
        self.summary = summary
    }

    public static func evaluate(
        config: ProgressSyncConfiguration,
        hasToken: Bool
    ) -> AISyncAPIKeyRiskAssessment {
        let urls = config.candidateBaseURLs
        let hasPublicHTTP = urls.contains { url in
            url.scheme?.lowercased() == "http" && !isPrivateOrLocalHost(url.host)
        }
        if hasPublicHTTP {
            return AISyncAPIKeyRiskAssessment(
                isElevated: true,
                summary: "当前同步服务器使用非加密公网 HTTP 地址，上传 API Key 存在泄露风险。建议改用 HTTPS 或内网地址后再开启。"
            )
        }
        if !hasToken {
            return AISyncAPIKeyRiskAssessment(
                isElevated: true,
                summary: "当前同步服务器未设置访问口令，任何能访问该地址的设备都可能读取 API Key。建议先在服务端启用访问口令。"
            )
        }
        return AISyncAPIKeyRiskAssessment(
            isElevated: false,
            summary: "API Key 将保存在你的自建同步服务器数据库中，仅建议在个人可信服务器上开启；本机仍仅保存在系统钥匙串中。"
        )
    }

    public static func isPrivateOrLocalHost(_ host: String?) -> Bool {
        guard let raw = host?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !raw.isEmpty else {
            return false
        }
        let cleaned = raw.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        let isIPv6Local = cleaned.contains(":") && (
            cleaned.hasPrefix("fd")
                || cleaned.hasPrefix("fc")
                || cleaned.hasPrefix("fe80:")
        )
        if cleaned == "localhost"
            || cleaned == "::1"
            || cleaned.hasSuffix(".local")
            || cleaned.hasSuffix(".lan")
            || cleaned.hasSuffix(".internal")
            || cleaned.hasSuffix(".ts.net")
            || isIPv6Local {
            return true
        }
        let parts = cleaned.split(separator: ".").compactMap { Int($0) }
        guard parts.count == 4, parts.allSatisfy({ (0...255).contains($0) }) else {
            return false
        }
        let (a, b) = (parts[0], parts[1])
        if a == 127 || a == 10 { return true }
        if a == 192 && b == 168 { return true }
        if a == 172 && (16...31).contains(b) { return true }
        // Carrier-grade NAT / Tailscale (100.64.0.0/10)
        if a == 100 && (64...127).contains(b) { return true }
        return false
    }
}

// MARK: - Sync Payload Sanitization Helpers

public enum AISyncSanitizer {
    public static let maxPersonaAvatarBytes = 128 * 1024
    public static let hardPersonaAvatarLimitBytes = 160 * 1024
    public static let maxSyncedMessages = 300
    public static let maxSyncedTranslations = 500
    public static let maxReasoningChars = 24_000
    public static let maxContentChars = 48_000

    public static func sanitizePersona(_ persona: AIPersona) -> AIPersona {
        var copy = persona
        if let rawData = copy.customAvatarData, rawData.count > maxPersonaAvatarBytes {
            if let compressed = downscaleJPEG(rawData, maxPixelSize: 256, maxBytes: maxPersonaAvatarBytes) {
                copy.customAvatarData = compressed
            } else if rawData.count > hardPersonaAvatarLimitBytes {
                copy.customAvatarData = nil
            }
        }
        return copy
    }

    public static func sanitizeMessage(_ message: AIMessageRecord) -> AIMessageRecord {
        var copy = message
        if var att = copy.imageAttachment, !att.base64Data.isEmpty {
            att.base64Data = ""
            if att.caption?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true {
                att.caption = "原图仅保存在发送设备"
            }
            copy.imageAttachment = att
        }
        if copy.content.count > maxContentChars {
            copy.content = String(copy.content.prefix(maxContentChars))
        }
        if let reasoning = copy.reasoningContent, reasoning.count > maxReasoningChars {
            copy.reasoningContent = String(reasoning.prefix(maxReasoningChars))
        }
        return copy
    }

    private static func downscaleJPEG(_ data: Data, maxPixelSize: Int, maxBytes: Int) -> Data? {
        #if canImport(ImageIO) && canImport(UniformTypeIdentifiers)
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
        for quality in [0.72, 0.55, 0.4] {
            let output = NSMutableData()
            guard let dest = CGImageDestinationCreateWithData(
                output as CFMutableData,
                UTType.jpeg.identifier as CFString,
                1,
                nil
            ) else { continue }
            let props: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: quality]
            CGImageDestinationAddImage(dest, cgImage, props as CFDictionary)
            guard CGImageDestinationFinalize(dest) else { continue }
            if output.length <= maxBytes {
                return output as Data
            }
        }
        return nil
        #else
        return nil
        #endif
    }
}

// MARK: - AppModel AI Sync Wiring

@MainActor
public extension AppModel {
    private static let aiAPIKeySyncPromptedKey = "doki.sync.aiAPIKeyPrompted.v1"
    private static let aiRemoteAPIKeyAccountsKeyPrefix = "doki.sync.remoteAIAPIKeyAccounts.v1."
    private static let aiConfigSeededKeyPrefix = "doki.sync.ai-config-seeded.v1."
    private static let aiChatSeededKeyPrefix = "doki.sync.ai-chat-seeded.v1."

    /// One-time per-account migration for upgraded devices that already synced with SyncServer
    /// before AI sync existed (`lastServerSeqByUser[userKey] != nil`). Because incremental pushes
    /// only upload `dirtyKeys`, pre-existing personas, memories, translations, AI settings, and
    /// chat history must be seeded once with their real historical timestamps.
    func seedExistingAIDataForPreferenceSyncIfNeeded() {
        guard !usesFixtures, !applyingRemotePreferences else { return }
        guard let scopeName = homeSyncStorageScope, !scopeName.isEmpty else { return }

        var seededAny = false

        if syncCategories.syncAIConfig {
            let configKey = Self.aiConfigSeededKeyPrefix + scopeName
            if defaults.object(forKey: configKey) == nil {
                defaults.set(true, forKey: configKey)
                ai.reloadForCurrentScopeIfNeeded()

                let settingsDate = ai.settingsUpdatedAt ?? Date(timeIntervalSince1970: 1)
                let settingsStorageKey = PreferenceSyncRecordKey(kind: .aiSettings, recordKey: "global").storageKey
                if preferenceSyncState.editedAtByKey?[settingsStorageKey] == nil {
                    preferenceSyncState.markRecorded(kind: .aiSettings, recordKey: "global", at: settingsDate)
                    seededAny = true
                }

                for persona in ai.syncablePersonas() {
                    let key = PreferenceSyncRecordKey(kind: .aiPersona, recordKey: persona.id).storageKey
                    if preferenceSyncState.editedAtByKey?[key] == nil && preferenceSyncState.deletedTombstones[key] == nil {
                        preferenceSyncState.markRecorded(kind: .aiPersona, recordKey: persona.id, at: persona.updatedAt)
                        seededAny = true
                    }
                }

                for memory in ai.memories {
                    let key = PreferenceSyncRecordKey(kind: .aiMemory, recordKey: memory.id).storageKey
                    if preferenceSyncState.editedAtByKey?[key] == nil && preferenceSyncState.deletedTombstones[key] == nil {
                        preferenceSyncState.markRecorded(kind: .aiMemory, recordKey: memory.id, at: memory.updatedAt)
                        seededAny = true
                    }
                }

                userDB.flush()
                for tr in userDB.loadRecentAITranslations(limit: AISyncSanitizer.maxSyncedTranslations) {
                    let recordKey = tr.syncRecordKey
                    let key = PreferenceSyncRecordKey(kind: .aiTranslation, recordKey: recordKey).storageKey
                    if preferenceSyncState.editedAtByKey?[key] == nil && preferenceSyncState.deletedTombstones[key] == nil {
                        preferenceSyncState.markRecorded(kind: .aiTranslation, recordKey: recordKey, at: tr.updatedAt)
                        seededAny = true
                    }
                }
            }
        }

        if syncCategories.syncAIChatHistory {
            let chatKey = Self.aiChatSeededKeyPrefix + scopeName
            if defaults.object(forKey: chatKey) == nil {
                defaults.set(true, forKey: chatKey)
                ai.reloadForCurrentScopeIfNeeded()

                if let cleared = ai.timelineClearedBefore {
                    let key = PreferenceSyncRecordKey(kind: .aiTimelineMeta, recordKey: "global").storageKey
                    if preferenceSyncState.editedAtByKey?[key] == nil {
                        preferenceSyncState.markRecorded(kind: .aiTimelineMeta, recordKey: "global", at: cleared)
                        seededAny = true
                    }
                }

                for msg in ai.syncableTimelineMessages(limit: AISyncSanitizer.maxSyncedMessages) {
                    let key = PreferenceSyncRecordKey(kind: .aiMessage, recordKey: msg.id).storageKey
                    if preferenceSyncState.editedAtByKey?[key] == nil && preferenceSyncState.deletedTombstones[key] == nil {
                        preferenceSyncState.markRecorded(kind: .aiMessage, recordKey: msg.id, at: msg.createdAt)
                        seededAny = true
                    }
                }
            }
        }

        if seededAny {
            persistPreferenceSyncState()
        }
    }

    var aiAPIKeySyncRiskAssessment: AISyncAPIKeyRiskAssessment {
        AISyncAPIKeyRiskAssessment.evaluate(
            config: progressSyncConfig,
            hasToken: hasSavedProgressSyncToken
        )
    }

    var shouldPromptForAIAPIKeySync: Bool {
        !usesFixtures
            && progressSyncConfig.isEnabled
            && progressSyncConfig.isConfigured
            && progressSyncUserKey != nil
            && !syncCategories.syncAIAPIKeys
            && !defaults.bool(forKey: Self.aiAPIKeySyncPromptedKey)
    }

    func restoreRemoteAIAPIKeysAvailableFlag() {
        let scope = accountScope ?? "device"
        let accounts = defaults.stringArray(forKey: Self.aiRemoteAPIKeyAccountsKeyPrefix + scope) ?? []
        remoteAIAPIKeyAccounts = Set(accounts)
        hasRemoteAIAPIKeysAvailable = !remoteAIAPIKeyAccounts.isEmpty
    }

    func recordRemoteAIAPIKeyAccount(_ account: String) {
        guard !account.isEmpty else { return }
        remoteAIAPIKeyAccounts.insert(account)
        persistRemoteAIAPIKeyAccounts()
    }

    func removeRemoteAIAPIKeyAccount(_ account: String) {
        remoteAIAPIKeyAccounts.remove(account)
        persistRemoteAIAPIKeyAccounts()
    }

    func clearRemoteAIAPIKeyAccounts() {
        remoteAIAPIKeyAccounts.removeAll()
        persistRemoteAIAPIKeyAccounts()
    }

    func syncRemoteAPIKeyAccountsFromServer(_ accounts: [String]) {
        remoteAIAPIKeyAccounts = Set(accounts.filter { !$0.isEmpty })
        persistRemoteAIAPIKeyAccounts()
    }

    func excludedPreferenceSyncKinds() -> [String]? {
        syncCategories.syncAIAPIKeys ? nil : [PreferenceSyncKind.aiAPIKey.rawValue]
    }

    func setRemoteAIAPIKeysAvailable(_ available: Bool) {
        if available {
            if remoteAIAPIKeyAccounts.isEmpty {
                remoteAIAPIKeyAccounts.insert(AIProviderProfile(providerKind: .deepseek).keychainAccountName)
            }
        } else {
            remoteAIAPIKeyAccounts.removeAll()
        }
        persistRemoteAIAPIKeyAccounts()
    }

    private func persistRemoteAIAPIKeyAccounts() {
        hasRemoteAIAPIKeysAvailable = !remoteAIAPIKeyAccounts.isEmpty
        if !usesFixtures {
            let scope = accountScope ?? "device"
            defaults.set(Array(remoteAIAPIKeyAccounts).sorted(), forKey: Self.aiRemoteAPIKeyAccountsKeyPrefix + scope)
        }
    }

    func enableAIAPIKeySyncFromPrompt() {
        defaults.set(true, forKey: Self.aiAPIKeySyncPromptedKey)
        pendingAIAPIKeySyncPrompt = false
        if !syncCategories.syncAIAPIKeys {
            syncCategories.syncAIAPIKeys = true
        }
    }

    func dismissAIAPIKeySyncPrompt() {
        defaults.set(true, forKey: Self.aiAPIKeySyncPromptedKey)
        pendingAIAPIKeySyncPrompt = false
    }

    /// Enables opt-in API key sync from the "remote keys available" banner and pulls remote keys
    /// first without pushing stale local keys over the server's values.
    func enableAIAPIKeySyncAndImport() {
        defaults.set(true, forKey: Self.aiAPIKeySyncPromptedKey)
        pendingAIAPIKeySyncPrompt = false
        clearRemoteAIAPIKeyAccounts()
        preferRemoteAIAPIKeysOnNextPull = true
        if !syncCategories.syncAIAPIKeys {
            syncCategories.syncAIAPIKeys = true
        } else {
            resetPreferenceCursorForCategoryPull()
            schedulePreferenceSync(reason: .mutation)
        }
    }

    /// Disables local AI API key sync and wipes all AI API key records stored on the SyncServer
    /// (overwriting server `payload_json` to `{}`) without deleting any keys saved in local Keychain.
    func clearRemoteAIAPIKeys() async {
        guard !usesFixtures else { return }
        guard progressSyncConfig.isEnabled, progressSyncConfig.isConfigured, progressSyncUserKey != nil else {
            showToast("请先开启并配置同步服务器")
            return
        }
        // Disable local API key sync BEFORE sending deletions so server echo tombstones
        // never delete this device's local Keychain credentials and future syncs won't re-upload them.
        if syncCategories.syncAIAPIKeys {
            syncCategories.syncAIAPIKeys = false
        }
        var accounts = Set(AIProviderKind.allCases.map { AIProviderProfile(providerKind: $0).keychainAccountName })
        for profile in ai.profiles {
            accounts.insert(profile.keychainAccountName)
        }
        accounts.insert(AIWebSearchSettings.tavilyKeychainAccount)
        for account in accounts {
            markPreferenceDeleted(kind: .aiAPIKey, recordKey: account)
        }
        clearRemoteAIAPIKeyAccounts()
        await syncServerUnified(reason: .mutation, suppressToast: true)
        if preferenceSyncState.lastError == nil {
            showToast("已关闭密钥同步并清除云端 API Key（本机钥匙串已保留）")
        }
    }

    func handleAISyncMutation(_ mutation: AISyncMutation) {
        guard !usesFixtures, !applyingRemotePreferences else { return }
        switch mutation {
        case .settingsChanged:
            guard syncCategories.syncAIConfig else { return }
            markPreferenceDirty(kind: .aiSettings, recordKey: "global")
            scheduleDebouncedPreferenceSync()

        case .personaUpserted(let id):
            guard syncCategories.syncAIConfig else { return }
            markPreferenceDirty(kind: .aiPersona, recordKey: id)
            scheduleDebouncedPreferenceSync()

        case .personaDeleted(let id):
            guard syncCategories.syncAIConfig else { return }
            markPreferenceDeleted(kind: .aiPersona, recordKey: id)
            scheduleDebouncedPreferenceSync()

        case .memoryUpserted(let id):
            guard syncCategories.syncAIConfig else { return }
            markPreferenceDirty(kind: .aiMemory, recordKey: id)
            scheduleDebouncedPreferenceSync()

        case .memoryDeleted(let id):
            guard syncCategories.syncAIConfig else { return }
            markPreferenceDeleted(kind: .aiMemory, recordKey: id)
            scheduleDebouncedPreferenceSync()

        case .translationUpserted(let key):
            guard syncCategories.syncAIConfig else { return }
            markPreferenceDirty(kind: .aiTranslation, recordKey: key)
            scheduleDebouncedPreferenceSync()

        case .translationDeleted(let key):
            guard syncCategories.syncAIConfig else { return }
            markPreferenceDeleted(kind: .aiTranslation, recordKey: key)
            scheduleDebouncedPreferenceSync()

        case .messageUpserted(let id):
            guard syncCategories.syncAIChatHistory else { return }
            markPreferenceDirty(kind: .aiMessage, recordKey: id)
            scheduleDebouncedPreferenceSync()

        case .messageDeleted(let id):
            guard syncCategories.syncAIChatHistory else { return }
            markPreferenceDeleted(kind: .aiMessage, recordKey: id)
            scheduleDebouncedPreferenceSync()

        case .timelineCleared:
            guard syncCategories.syncAIChatHistory else { return }
            let messagePrefix = PreferenceSyncKind.aiMessage.rawValue + "|"
            preferenceSyncState.dirtyKeys = preferenceSyncState.dirtyKeys.filter { !$0.hasPrefix(messagePrefix) }
            markPreferenceDirty(kind: .aiTimelineMeta, recordKey: "global")
            scheduleDebouncedPreferenceSync()

        case .apiKeyChanged(let accountName, let hasValue):
            if syncCategories.syncAIAPIKeys {
                if hasValue {
                    markPreferenceDirty(kind: .aiAPIKey, recordKey: accountName)
                } else {
                    markPreferenceDeleted(kind: .aiAPIKey, recordKey: accountName)
                }
                scheduleDebouncedPreferenceSync()
            } else if hasValue && shouldPromptForAIAPIKeySync {
                pendingAIAPIKeySyncPrompt = true
            }
        }
    }

    func handleSyncCategoriesChanged(from old: SyncCategoriesConfig, to new: SyncCategoriesConfig) {
        guard !usesFixtures, !applyingRemotePreferences else { return }
        var needsSync = false

        if !old.syncAIConfig && new.syncAIConfig {
            if let settingsDate = ai.settingsUpdatedAt {
                markPreferenceDirty(kind: .aiSettings, recordKey: "global", at: settingsDate)
            }
            for persona in ai.syncablePersonas() {
                markPreferenceDirty(kind: .aiPersona, recordKey: persona.id, at: persona.updatedAt)
            }
            for memory in ai.memories {
                markPreferenceDirty(kind: .aiMemory, recordKey: memory.id, at: memory.updatedAt)
            }
            for tr in userDB.loadRecentAITranslations(limit: AISyncSanitizer.maxSyncedTranslations) {
                markPreferenceDirty(kind: .aiTranslation, recordKey: tr.syncRecordKey, at: tr.updatedAt)
            }
            resetPreferenceCursorForCategoryPull()
            needsSync = true
        }

        if !old.syncAIChatHistory && new.syncAIChatHistory {
            if let cleared = ai.timelineClearedBefore {
                markPreferenceDirty(kind: .aiTimelineMeta, recordKey: "global", at: cleared)
            }
            for msg in ai.syncableTimelineMessages(limit: AISyncSanitizer.maxSyncedMessages) {
                markPreferenceDirty(kind: .aiMessage, recordKey: msg.id, at: msg.createdAt)
            }
            resetPreferenceCursorForCategoryPull()
            needsSync = true
        }

        if !old.syncAIAPIKeys && new.syncAIAPIKeys {
            defaults.set(true, forKey: Self.aiAPIKeySyncPromptedKey)
            pendingAIAPIKeySyncPrompt = false
            clearRemoteAIAPIKeyAccounts()
            if !preferRemoteAIAPIKeysOnNextPull {
                // Stamp each local key with its TRUE last-saved timestamp (or epoch+1s for legacy
                // un-timestamped keys) so turning the toggle on never fabricates `.now` to overwrite
                // a genuinely newer key already synced from another device.
                for account in ai.allSavedAPIKeyAccounts() {
                    var realDate = ai.apiKeyUpdatedAt(forAccount: account) ?? Date(timeIntervalSince1970: 1)
                    let storageKey = PreferenceSyncRecordKey(kind: .aiAPIKey, recordKey: account).storageKey
                    if let tombstone = preferenceSyncState.deletedTombstones[storageKey], realDate <= tombstone {
                        // This device previously wiped remote keys; user explicitly opted back in,
                        // so bump past our own clear tombstone to allow re-uploading.
                        realDate = tombstone.addingTimeInterval(1)
                        ai.recordAPIKeyTimestampForSync(realDate, forAccount: account)
                    }
                    markPreferenceDirty(kind: .aiAPIKey, recordKey: account, at: realDate)
                }
            }
            resetPreferenceCursorForCategoryPull()
            needsSync = true
        } else if old.syncAIAPIKeys && !new.syncAIAPIKeys {
            preferRemoteAIAPIKeysOnNextPull = false
            let prefix = PreferenceSyncKind.aiAPIKey.rawValue + "|"
            preferenceSyncState.dirtyKeys = preferenceSyncState.dirtyKeys.filter { !$0.hasPrefix(prefix) }
            persistPreferenceSyncState()
        }

        if needsSync {
            schedulePreferenceSync(reason: .mutation)
        }
    }

    private func resetPreferenceCursorForCategoryPull() {
        if let userKey = progressSyncUserKey,
           preferenceSyncState.lastServerSeqByUser[userKey] != nil {
            preferenceSyncState.lastServerSeqByUser[userKey] = 0
            persistPreferenceSyncState()
        }
    }

    // MARK: - Collect Local AI Sync Entries

    func collectLocalAIPreferenceEntries(
        editDateProvider: (PreferenceSyncKind, String) -> Date
    ) -> [PreferenceSyncMerger.LocalEntry] {
        var entries: [PreferenceSyncMerger.LocalEntry] = []

        if syncCategories.syncAIConfig {
            let settingsPayload = ai.exportSyncSettingsPayload()
            if let encoded = try? AnyCodableJSON.encode(settingsPayload) {
                let realSettingsDate = ai.settingsUpdatedAt ?? Date(timeIntervalSince1970: 1)
                entries.append(.init(
                    kind: .aiSettings,
                    recordKey: "global",
                    payload: encoded,
                    updatedAt: max(realSettingsDate, editDateProvider(.aiSettings, "global"))
                ))
            }

            for persona in ai.syncablePersonas() {
                let sanitized = AISyncSanitizer.sanitizePersona(persona)
                guard let encoded = try? AnyCodableJSON.encode(sanitized) else { continue }
                entries.append(.init(
                    kind: .aiPersona,
                    recordKey: persona.id,
                    payload: encoded,
                    updatedAt: max(persona.updatedAt, editDateProvider(.aiPersona, persona.id))
                ))
            }

            for memory in ai.memories {
                guard let encoded = try? AnyCodableJSON.encode(memory) else { continue }
                entries.append(.init(
                    kind: .aiMemory,
                    recordKey: memory.id,
                    payload: encoded,
                    updatedAt: max(memory.updatedAt, editDateProvider(.aiMemory, memory.id))
                ))
            }

            userDB.flush()
            for tr in userDB.loadRecentAITranslations(limit: AISyncSanitizer.maxSyncedTranslations) {
                let payloadObj = AISyncTranslationPayload(
                    entityType: tr.entityType,
                    entityID: tr.entityID,
                    sourceHash: tr.sourceHash,
                    translatedText: tr.translatedText
                )
                guard let encoded = try? AnyCodableJSON.encode(payloadObj) else { continue }
                let key = tr.syncRecordKey
                entries.append(.init(
                    kind: .aiTranslation,
                    recordKey: key,
                    payload: encoded,
                    updatedAt: max(tr.updatedAt, editDateProvider(.aiTranslation, key))
                ))
            }
        }

        if syncCategories.syncAIChatHistory {
            if let clearedBefore = ai.timelineClearedBefore {
                let meta = AISyncTimelineMetaPayload(
                    clearedBeforeMs: ProgressSyncMerger.milliseconds(from: clearedBefore)
                )
                if let encoded = try? AnyCodableJSON.encode(meta) {
                    entries.append(.init(
                        kind: .aiTimelineMeta,
                        recordKey: "global",
                        payload: encoded,
                        updatedAt: max(clearedBefore, editDateProvider(.aiTimelineMeta, "global"))
                    ))
                }
            }

            for msg in ai.syncableTimelineMessages(limit: AISyncSanitizer.maxSyncedMessages) {
                let sanitized = AISyncSanitizer.sanitizeMessage(msg)
                guard let encoded = try? AnyCodableJSON.encode(sanitized) else { continue }
                entries.append(.init(
                    kind: .aiMessage,
                    recordKey: msg.id,
                    payload: encoded,
                    updatedAt: max(msg.createdAt, editDateProvider(.aiMessage, msg.id))
                ))
            }
        }

        if syncCategories.syncAIAPIKeys && !preferRemoteAIAPIKeysOnNextPull {
            let syncToken = savedProgressSyncToken()
            let syncUserKey = progressSyncUserKey ?? ""
            for (account, secret) in ai.allSavedAPIKeys() {
                let payloadObj: AISyncAPIKeyPayload
                if let syncToken,
                   !syncUserKey.isEmpty,
                   let cipher = AISyncAPIKeyCipher.encrypt(
                       secret: secret,
                       account: account,
                       token: syncToken,
                       userKey: syncUserKey
                   ) {
                    payloadObj = AISyncAPIKeyPayload(
                        account: account,
                        secret: "",
                        encryptedSecret: cipher,
                        encryptionVersion: 1
                    )
                } else {
                    payloadObj = AISyncAPIKeyPayload(account: account, secret: secret)
                }
                guard let encoded = try? AnyCodableJSON.encode(payloadObj) else { continue }
                let realKeyDate = ai.apiKeyUpdatedAt(forAccount: account) ?? Date(timeIntervalSince1970: 1)
                entries.append(.init(
                    kind: .aiAPIKey,
                    recordKey: account,
                    payload: encoded,
                    updatedAt: realKeyDate
                ))
            }
        }

        return entries
    }

    // MARK: - Apply Remote AI Sync Entries & Deletions

    func applyRemoteAIPreference(
        kind: PreferenceSyncKind,
        recordKey: String,
        payload: AnyCodableJSON,
        updatedAt: Date
    ) {
        switch kind {
        case .aiSettings:
            guard let remote = try? payload.decode(AISyncSettingsPayload.self) else { return }
            applyingRemotePreferences = true
            ai.applyRemoteSettings(remote, updatedAt: updatedAt)
            applyingRemotePreferences = false

        case .aiPersona:
            guard var remote = try? payload.decode(AIPersona.self) else { return }
            remote.updatedAt = max(remote.updatedAt, updatedAt)
            applyingRemotePreferences = true
            ai.applyRemotePersona(remote)
            applyingRemotePreferences = false

        case .aiMemory:
            guard var remote = try? payload.decode(AIMemoryRecord.self) else { return }
            remote.updatedAt = max(remote.updatedAt, updatedAt)
            applyingRemotePreferences = true
            ai.applyRemoteMemory(remote)
            applyingRemotePreferences = false

        case .aiTranslation:
            guard let remote = try? payload.decode(AISyncTranslationPayload.self),
                  !remote.entityType.isEmpty,
                  !remote.entityID.isEmpty,
                  !remote.sourceHash.isEmpty,
                  !remote.translatedText.isEmpty else { return }
            applyingRemotePreferences = true
            ai.applyRemoteTranslation(
                entityType: remote.entityType,
                entityID: remote.entityID,
                sourceHash: remote.sourceHash,
                translatedText: remote.translatedText,
                updatedAt: updatedAt
            )
            applyingRemotePreferences = false

        case .aiTimelineMeta:
            guard let remote = try? payload.decode(AISyncTimelineMetaPayload.self),
                  remote.clearedBeforeMs > 0 else { return }
            let cutoff = ProgressSyncMerger.date(fromMilliseconds: remote.clearedBeforeMs)
            applyingRemotePreferences = true
            ai.applyRemoteTimelineClearedBefore(cutoff)
            applyingRemotePreferences = false

        case .aiMessage:
            guard let remote = try? payload.decode(AIMessageRecord.self) else { return }
            applyingRemotePreferences = true
            ai.applyRemoteMessage(remote)
            applyingRemotePreferences = false

        case .aiAPIKey:
            guard let remote = try? payload.decode(AISyncAPIKeyPayload.self),
                  remote.account == recordKey else { return }
            let resolvedSecret: String?
            if let encrypted = remote.encryptedSecret, !encrypted.isEmpty {
                if let syncToken = savedProgressSyncToken(),
                   let syncUserKey = progressSyncUserKey {
                    resolvedSecret = AISyncAPIKeyCipher.decrypt(
                        encryptedBase64: encrypted,
                        account: remote.account,
                        token: syncToken,
                        userKey: syncUserKey
                    )
                } else {
                    resolvedSecret = nil
                }
            } else {
                resolvedSecret = remote.secret
            }
            guard let finalSecret = resolvedSecret?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !finalSecret.isEmpty else { return }
            applyingRemotePreferences = true
            ai.applyRemoteAPIKey(
                account: remote.account,
                secret: finalSecret,
                updatedAt: updatedAt,
                forceOverwrite: preferRemoteAIAPIKeysOnNextPull
            )
            applyingRemotePreferences = false
            removeRemoteAIAPIKeyAccount(remote.account)

        default:
            break
        }
    }

    func applyRemoteAIPreferenceDeletion(kind: PreferenceSyncKind, recordKey: String) {
        switch kind {
        case .aiPersona:
            applyingRemotePreferences = true
            ai.applyRemoteDeletePersona(id: recordKey)
            applyingRemotePreferences = false

        case .aiMemory:
            applyingRemotePreferences = true
            ai.applyRemoteDeleteMemory(id: recordKey)
            applyingRemotePreferences = false

        case .aiTranslation:
            let parts = recordKey.split(separator: "|", maxSplits: 2, omittingEmptySubsequences: false)
            guard parts.count == 3 else { return }
            applyingRemotePreferences = true
            ai.applyRemoteDeleteTranslation(
                entityType: String(parts[0]),
                entityID: String(parts[1]),
                sourceHash: String(parts[2])
            )
            applyingRemotePreferences = false

        case .aiMessage:
            applyingRemotePreferences = true
            ai.applyRemoteDeleteMessage(id: recordKey)
            applyingRemotePreferences = false

        case .aiAPIKey:
            // Never destructively wipe another device's local Keychain when a remote key is cleared
            // from SyncServer (e.g. "清除同步服务器上的 AI API Key"); only remove banner slot state.
            removeRemoteAIAPIKeyAccount(recordKey)

        case .aiSettings, .aiTimelineMeta:
            break

        default:
            break
        }
    }
}
