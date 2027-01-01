import Foundation
import Observation
import DokiCore
import DokiAI

/// Isolated observable hot-channel for the single currently streaming assistant message.
///
/// Mutating `messages[idx]` on every batched token delta invalidates the entire chat screen
/// and forces SwiftUI to re-evaluate all historical message rows. Streaming deltas therefore
/// write into this dedicated object so only the active streaming row re-renders, while
/// low-frequency lifecycle boundaries (first reasoning/content token, round end, tool updates,
/// stop, failure, completion) sync cleanly back into `messages`.
@MainActor
@Observable
public final class AIActiveStreamState {
    public var messageID: String?
    public var content: String = ""
    public var reasoningContent: String = ""
    public var activeToolStatus: String?
    public var toolStatusNotes: [String] = []
    public var toolTraces: [AIToolTraceRecord] = []
    public var textUpdateTick: Int = 0
    public var reasoningUpdateTick: Int = 0

    public init() {}

    public func begin(messageID: String) {
        self.messageID = messageID
        self.content = ""
        self.reasoningContent = ""
        self.activeToolStatus = nil
        self.toolStatusNotes = []
        self.toolTraces = []
        self.textUpdateTick = 0
        self.reasoningUpdateTick = 0
    }

    public func reset() {
        guard messageID != nil
            || !content.isEmpty
            || !reasoningContent.isEmpty
            || activeToolStatus != nil
            || !toolStatusNotes.isEmpty
            || !toolTraces.isEmpty else { return }
        messageID = nil
        content = ""
        reasoningContent = ""
        activeToolStatus = nil
        toolStatusNotes = []
        toolTraces = []
        textUpdateTick = 0
        reasoningUpdateTick = 0
    }
}

/// Standalone observable sub-model owning AI provider profiles, Keychain secret
/// access, Bangumi persona contracts, privacy preferences,
/// multi-conversation SQLite persistence, and multi-turn Function Calling streaming.
@MainActor
@Observable
public final class AICompanionModel {
    private enum StorageKeys {
        static let profiles = "doki.ai.profiles.v1"
        static let activeProfileID = "doki.ai.activeProfileID.v1"
        static let activePersonaID = "doki.ai.activePersonaID.v1"
        static let allowLibraryContext = "doki.ai.allowLibraryContext.v1"
        static let allowProgressContext = "doki.ai.allowProgressContext.v1"
        static let webSearchSettings = "doki.ai.webSearchSettings.v1"
        static let autoTranslateForeignMetadata = "doki.ai.autoTranslateForeignMetadata.v1"
        static let aiSearchEnabled = "doki.ai.searchEnabled.v1"
        static let aiSearchCache = "doki.ai.searchCache.v2"
        static let confirmBeforeSendingScreenshot = "doki.ai.confirmBeforeSendingScreenshot.v1"
        static let watchAlongBubblesEnabled = "doki.ai.watchAlongBubblesEnabled.v1"
        static let timelineClearedBeforePrefix = "doki.ai.timelineClearedBefore.v1."
        static let settingsUpdatedAt = "doki.ai.settingsUpdatedAt.v1"
        static let apiKeyUpdatedAt = "doki.ai.apiKeyUpdatedAt.v1"
        static let lightweightProfileID = "doki.ai.lightweightProfileID.v1"
        static let lightweightModelID = "doki.ai.lightweightModelID.v1"
        static let fallbackProfileID = "doki.ai.fallbackProfileID.v1"
        static let fallbackModelID = "doki.ai.fallbackModelID.v1"
        static let usageLedger = "doki.ai.usageLedger.v1"
    }

    public static let maxToolRounds = 6

    // MARK: - Provider & Keychain State

    public var profiles: [AIProviderProfile] = []
    public var activeProfileID: String = ""
    public var credentialRevision: Int = 0
    /// Optional fast/low-cost profile & model override for translation, AI search, and watch-along cues.
    public var lightweightProfileID: String? = nil
    public var lightweightModelID: String? = nil
    /// Optional automatic failover profile & model override used once when the primary chat model hits 429/5xx/network error.
    public var fallbackProfileID: String? = nil
    public var fallbackModelID: String? = nil
    /// Cumulative token & request statistics segmented by chat / translation / search / watch-along.
    public var usageLedger: AIUsageLedger = AIUsageLedger()

    // MARK: - Persona & Privacy State

    public var personas: [AIPersona] = [AIPersona.dokiDefault]
    public var activePersonaID: String = AIPersona.defaultBuiltInID

    public var allowLibraryContext: Bool = true {
        didSet {
            defaults.set(allowLibraryContext, forKey: StorageKeys.allowLibraryContext)
            emitSyncMutation(.settingsChanged)
        }
    }

    public var allowProgressContext: Bool = true {
        didSet {
            defaults.set(allowProgressContext, forKey: StorageKeys.allowProgressContext)
            emitSyncMutation(.settingsChanged)
        }
    }

    public var webSearchSettings: AIWebSearchSettings = AIWebSearchSettings() {
        didSet {
            if let data = try? JSONEncoder().encode(webSearchSettings) {
                defaults.set(data, forKey: StorageKeys.webSearchSettings)
            }
            emitSyncMutation(.settingsChanged)
        }
    }

    // MARK: - Batch 4: Metadata Translation State & Permanent Cache

    public var autoTranslateForeignMetadata: Bool = false {
        didSet {
            defaults.set(autoTranslateForeignMetadata, forKey: StorageKeys.autoTranslateForeignMetadata)
            emitSyncMutation(.settingsChanged)
        }
    }

    public var aiSearchEnabled: Bool = false {
        didSet {
            defaults.set(aiSearchEnabled, forKey: StorageKeys.aiSearchEnabled)
            emitSyncMutation(.settingsChanged)
        }
    }

    public var aiSearchCacheCount: Int = 0

    private struct AISearchCacheEntry: Codable, Sendable {
        let expansion: AISearchExpansion
        let savedAt: Date
    }

    @ObservationIgnored private var aiSearchCache: [String: AISearchCacheEntry] = [:]
    @ObservationIgnored private static let aiSearchCacheTTL: TimeInterval = 7 * 86_400
    @ObservationIgnored private static let aiSearchCacheMaxEntries = 160
    @ObservationIgnored public var searchExpanderOverride: (@Sendable (String, SearchScope) async throws -> AISearchExpansion)?

    // MARK: - Batch 5: Player Companion, Memories & Tea Party State

    public var confirmBeforeSendingScreenshot: Bool = true {
        didSet {
            defaults.set(confirmBeforeSendingScreenshot, forKey: StorageKeys.confirmBeforeSendingScreenshot)
            emitSyncMutation(.settingsChanged)
        }
    }

    public var watchAlongBubblesEnabled: Bool = false {
        didSet {
            defaults.set(watchAlongBubblesEnabled, forKey: StorageKeys.watchAlongBubblesEnabled)
            emitSyncMutation(.settingsChanged)
        }
    }

    public var memories: [AIMemoryRecord] = []
    public var teaPartySecondPersonaID: String? = nil
    public var watchAlongCuesByEpisode: [String: [AIWatchAlongCue]] = [:]
    public var isGeneratingWatchAlongCues = false

    @ObservationIgnored public var translationCache: [String: String] = [:]
    @ObservationIgnored private var translationMissCache: Set<String> = []
    @ObservationIgnored private var translationGeneration: Int = 0
    @ObservationIgnored private var seasonTranslationAttemptedKeys: Set<String> = []
    @ObservationIgnored private var watchAlongInFlightKeys: Set<String> = []
    public var activeTranslationKeys: Set<String> = []
    public var translationErrors: [String: String] = [:]
    public var showingOriginalTranslationKeys: Set<String> = []
    public var translationCacheRevision: Int = 0

    // MARK: - Connection & Model Discovery State

    public var isTestingConnection = false
    public var connectionResult: AIConnectionCheckResult?
    public var isRefreshingModels = false
    public var modelDiscoveryError: String?

    // MARK: - Conversation, Context & Streaming State

    public var conversations: [AIConversationRecord] = []
    public var activeConversationID: String?
    public var messages: [AIMessageRecord] = []
    public var isStreaming = false
    public var activeToolStatus: String?
    public var lastChatError: String?
    public var activePageContext: AIPageContext?
    public let activeStream = AIActiveStreamState()

    // MARK: - Dependencies

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let credentialStore: any CredentialStore
    @ObservationIgnored private let userDBProvider: () -> DokiUserDB
    @ObservationIgnored private let scopeProvider: () -> String
    @ObservationIgnored private let client: AIProviderClient
    @ObservationIgnored private let translationService: AITranslationService
    @ObservationIgnored private let searchExpanderService: AISearchExpanderService
    @ObservationIgnored private let sourceDiscoveryService: AISourceDiscoveryService
    @ObservationIgnored private let toolExecutor: (any AICompanionToolExecuting)?

    @ObservationIgnored private var loadedScope: String?
    @ObservationIgnored private var hasCustomBuiltInPersona = false
    @ObservationIgnored private var streamingTask: Task<Void, Never>?
    @ObservationIgnored private var streamingGeneration: Int = 0
    @ObservationIgnored private var streamingScope: String?
    @ObservationIgnored private var streamingConversationID: String?
    @ObservationIgnored private var pendingStreamMessageID: String?
    @ObservationIgnored private var pendingStreamText: String = ""
    @ObservationIgnored private var pendingStreamReasoning: String = ""
    @ObservationIgnored private var pendingStreamNeedsSeparator: Bool = false
    @ObservationIgnored private var pendingStreamNeedsReasoningSeparator: Bool = false
    @ObservationIgnored private var pendingStreamLastFlush: ContinuousClock.Instant = .now
    @ObservationIgnored private var pendingStreamFlushTask: Task<Void, Never>?
    @ObservationIgnored private var pendingCollectedCards: [(round: Int, card: AIRichCard)] = []
    @ObservationIgnored private var watchAlongGeneration: Int = 0
    @ObservationIgnored private var messageLoadTask: Task<Void, Never>?
    public static let unifiedConversationID = "doki-main-timeline"
    public static let autoTopicGapInterval: TimeInterval = 4 * 3600

    public let unifiedTimelineEnabled: Bool

    @ObservationIgnored private var conversationPageContexts: [String: AIPageContext] = [:]
    @ObservationIgnored private var connectionTestGeneration: Int = 0
    @ObservationIgnored private var modelDiscoveryGeneration: Int = 0
    /// In-memory cache of Keychain lookups keyed by account name so SwiftUI body
    /// evaluations (`isActiveProviderReady`) never trigger synchronous `SecItemCopyMatching` IPCs.
    @ObservationIgnored private var credentialCache: [String: String?] = [:]
    @ObservationIgnored public var onSyncMutation: ((AISyncMutation) -> Void)?
    @ObservationIgnored private var suppressSyncNotifications = false
    @ObservationIgnored private var pendingRemoteActivePersonaID: String?
    public private(set) var timelineClearedBefore: Date?
    public private(set) var settingsUpdatedAt: Date?
    @ObservationIgnored private var apiKeyUpdatedAtByAccount: [String: TimeInterval] = [:]

    private func emitSyncMutation(_ mutation: AISyncMutation) {
        guard !suppressSyncNotifications else { return }
        if case .settingsChanged = mutation {
            let now = Date.now
            settingsUpdatedAt = now
            defaults.set(now.timeIntervalSince1970, forKey: StorageKeys.settingsUpdatedAt)
        }
        onSyncMutation?(mutation)
    }

    public func apiKeyUpdatedAt(forAccount account: String) -> Date? {
        apiKeyUpdatedAtByAccount[account].map { Date(timeIntervalSince1970: $0) }
    }

    private func recordAPIKeyTimestamp(_ date: Date?, forAccount account: String) {
        if let date {
            apiKeyUpdatedAtByAccount[account] = date.timeIntervalSince1970
        } else {
            apiKeyUpdatedAtByAccount.removeValue(forKey: account)
        }
        defaults.set(apiKeyUpdatedAtByAccount, forKey: StorageKeys.apiKeyUpdatedAt)
    }

    /// Updates the stored modification timestamp for an API key slot (non-secret metadata only).
    public func recordAPIKeyTimestampForSync(_ date: Date, forAccount account: String) {
        recordAPIKeyTimestamp(date, forAccount: account)
    }

    /// Test & migration helper to stamp an explicit historical modification date for an API key slot.
    public func setAPIKeyUpdatedAtForTesting(_ date: Date, forAccount account: String) {
        recordAPIKeyTimestamp(date, forAccount: account)
    }

    private func timelineClearedBeforeStorageKey(for scope: String) -> String {
        StorageKeys.timelineClearedBeforePrefix + scope
    }

    public init(
        defaults: UserDefaults,
        credentialStore: any CredentialStore,
        userDBProvider: @escaping () -> DokiUserDB,
        scopeProvider: @escaping () -> String,
        client: AIProviderClient = AIProviderClient(),
        toolExecutor: (any AICompanionToolExecuting)? = nil,
        unifiedTimelineEnabled: Bool = false
    ) {
        self.defaults = defaults
        self.credentialStore = credentialStore
        self.userDBProvider = userDBProvider
        self.scopeProvider = scopeProvider
        self.client = client
        self.translationService = AITranslationService(client: client)
        self.searchExpanderService = AISearchExpanderService(client: client)
        self.sourceDiscoveryService = AISourceDiscoveryService()
        self.toolExecutor = toolExecutor
        self.unifiedTimelineEnabled = unifiedTimelineEnabled
        suppressSyncNotifications = true
        hydrateProfiles()
        hydratePrivacyPreferences()
        reloadForCurrentScopeIfNeeded(force: true)
        suppressSyncNotifications = false
    }

    // MARK: - Derived Properties

    public var activeProfile: AIProviderProfile {
        if let match = profiles.first(where: { $0.id == activeProfileID }) {
            return match
        }
        return profiles.first ?? AIProviderProfile(providerKind: .deepseek)
    }

    public var activePersona: AIPersona {
        if let match = personas.first(where: { $0.id == activePersonaID }) {
            return match
        }
        return personas.first ?? AIPersona.dokiDefault
    }

    public func persona(for id: String?) -> AIPersona {
        guard let id else { return activePersona }
        if let found = personas.first(where: { $0.id == id }) {
            return found
        }
        // Deleted/unknown persona: always fall back to the built-in Doki persona so
        // historical messages never change face when the user switches active personas.
        return personas.first(where: { $0.id == AIPersona.defaultBuiltInID })
            ?? personas.first(where: { $0.isBuiltIn })
            ?? AIPersona.dokiDefault
    }

    public var activeConversation: AIConversationRecord? {
        guard let activeConversationID else { return nil }
        return conversations.first(where: { $0.id == activeConversationID })
    }

    public var isActiveProviderReady: Bool {
        _ = credentialRevision
        let profile = activeProfile
        if profile.providerKind == .appleFoundation {
            return AIProviderClient.appleFoundationAvailabilityDescription().available
        }
        guard AIProviderClient.isValidBaseURL(for: profile) else {
            return false
        }
        if !profile.providerKind.requiresAPIKey {
            return true
        }
        return !(apiKey(for: profile)?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
    }

    public var settingsSummaryValue: String {
        _ = credentialRevision
        let profile = activeProfile
        if !isActiveProviderReady {
            return "未配置"
        }
        let model = profile.modelID.isEmpty ? profile.providerKind.defaultModelID : profile.modelID
        return "\(profile.providerKind.displayName) · \(model)"
    }

    // MARK: - Persona Management & Bangumi Contract

    public func selectPersona(_ id: String) {
        reloadForCurrentScopeIfNeeded()
        guard personas.contains(where: { $0.id == id }) else { return }
        activePersonaID = id
        if teaPartySecondPersonaID == id {
            teaPartySecondPersonaID = nil
        }
        defaults.set(id, forKey: activePersonaStorageKey(for: currentScope()))
        emitSyncMutation(.settingsChanged)
    }

    public func upsertPersona(_ persona: AIPersona, activate: Bool = true) {
        reloadForCurrentScopeIfNeeded()
        var copy = persona
        copy.updatedAt = .now
        if copy.id == AIPersona.defaultBuiltInID {
            hasCustomBuiltInPersona = true
        }
        if let idx = personas.firstIndex(where: { $0.id == copy.id }) {
            personas[idx] = copy
        } else {
            personas.insert(copy, at: min(1, personas.count))
        }
        persistPersona(copy, scope: currentScope())
        emitSyncMutation(.personaUpserted(copy.id))
        if activate {
            selectPersona(copy.id)
        }
    }

    public func deletePersona(_ id: String) {
        reloadForCurrentScopeIfNeeded()
        guard id != AIPersona.defaultBuiltInID else { return }
        personas.removeAll { $0.id == id }
        userDBProvider().deleteAIPersona(id: id, scope: currentScope())
        emitSyncMutation(.personaDeleted(id))
        if teaPartySecondPersonaID == id {
            teaPartySecondPersonaID = nil
        }
        if activePersonaID == id {
            selectPersona(AIPersona.defaultBuiltInID)
        }
    }

    public func exportPersonaJSON(_ persona: AIPersona) throws -> Data {
        let card = AIPersonaTransferCard(from: persona)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(card)
    }

    @discardableResult
    public func importPersonaJSON(_ data: Data) throws -> AIPersona {
        guard data.count <= 256_000 else {
            throw AIError.decodingFailed("角色卡文件过大（上限 250 KB）。")
        }
        let card = try JSONDecoder().decode(AIPersonaTransferCard.self, from: data)
        let trimmedName = card.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            throw AIError.decodingFailed("角色卡缺少角色名称。")
        }
        let persona = card.makePersona()
        upsertPersona(persona, activate: true)
        return persona
    }

    public func searchCharactersForContract(query: String) async throws -> [SearchEntityResult] {
        guard let toolExecutor else { return [] }
        return try await toolExecutor.searchCharacters(query: query)
    }

    @discardableResult
    public func contractCharacter(_ entity: SearchEntityResult) async -> AIPersona {
        let contracted: AIPersona
        if let toolExecutor {
            contracted = await toolExecutor.contractCharacter(entity)
        } else {
            contracted = AIPersona(
                id: "persona-char-\(entity.bangumiID)",
                name: entity.displayName,
                sourceCharacterID: entity.bangumiID,
                avatarURL: entity.imageURL?.absoluteString,
                summary: entity.subtitle
            )
        }
        upsertPersona(contracted, activate: true)
        return contracted
    }

    // MARK: - Profile & Keychain Management

    public func profile(for kind: AIProviderKind) -> AIProviderProfile {
        if let existing = profiles.first(where: { $0.providerKind == kind }) {
            return existing
        }
        let created = AIProviderProfile(providerKind: kind)
        profiles.append(created)
        persistProfiles()
        return created
    }

    public func selectProvider(_ kind: AIProviderKind) {
        let target = profile(for: kind)
        activeProfileID = target.id
        connectionTestGeneration &+= 1
        modelDiscoveryGeneration &+= 1
        isTestingConnection = false
        isRefreshingModels = false
        connectionResult = nil
        modelDiscoveryError = nil
        persistProfiles()
    }

    public func updateActiveProfile(_ mutate: (inout AIProviderProfile) -> Void) {
        let oldBaseURL: String
        let newBaseURL: String
        if let idx = profiles.firstIndex(where: { $0.id == activeProfileID }) {
            oldBaseURL = profiles[idx].baseURL
            mutate(&profiles[idx])
            newBaseURL = profiles[idx].baseURL
            if oldBaseURL != newBaseURL {
                profiles[idx].discoveredModels = []
            }
        } else {
            var created = activeProfile
            oldBaseURL = created.baseURL
            mutate(&created)
            newBaseURL = created.baseURL
            if oldBaseURL != newBaseURL {
                created.discoveredModels = []
            }
            profiles.append(created)
            activeProfileID = created.id
        }
        if oldBaseURL != newBaseURL {
            connectionTestGeneration &+= 1
            modelDiscoveryGeneration &+= 1
            isTestingConnection = false
            isRefreshingModels = false
            connectionResult = nil
            modelDiscoveryError = nil
        }
        persistProfiles()
    }

    public func apiKey(for profile: AIProviderProfile) -> String? {
        _ = credentialRevision
        return cachedSecret(forAccount: profile.keychainAccountName)
    }

    @discardableResult
    public func saveAPIKey(_ rawKey: String, for profile: AIProviderProfile) -> String? {
        let trimmed = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            credentialStore.clear(profile.keychainAccountName)
            credentialCache[profile.keychainAccountName] = .some(nil)
            recordAPIKeyTimestamp(nil, forAccount: profile.keychainAccountName)
            credentialRevision &+= 1
            connectionTestGeneration &+= 1
            modelDiscoveryGeneration &+= 1
            isTestingConnection = false
            isRefreshingModels = false
            connectionResult = nil
            modelDiscoveryError = nil
            emitSyncMutation(.apiKeyChanged(accountName: profile.keychainAccountName, hasValue: false))
            return nil
        }
        do {
            try credentialStore.save(Data(trimmed.utf8), name: profile.keychainAccountName)
            credentialCache[profile.keychainAccountName] = .some(trimmed)
            recordAPIKeyTimestamp(.now, forAccount: profile.keychainAccountName)
            credentialRevision &+= 1
            connectionTestGeneration &+= 1
            modelDiscoveryGeneration &+= 1
            isTestingConnection = false
            isRefreshingModels = false
            connectionResult = nil
            modelDiscoveryError = nil
            emitSyncMutation(.apiKeyChanged(accountName: profile.keychainAccountName, hasValue: true))
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    public func clearAPIKey(for profile: AIProviderProfile) {
        credentialStore.clear(profile.keychainAccountName)
        credentialCache[profile.keychainAccountName] = .some(nil)
        recordAPIKeyTimestamp(nil, forAccount: profile.keychainAccountName)
        credentialRevision &+= 1
        connectionTestGeneration &+= 1
        modelDiscoveryGeneration &+= 1
        isTestingConnection = false
        isRefreshingModels = false
        connectionResult = nil
        modelDiscoveryError = nil
        emitSyncMutation(.apiKeyChanged(accountName: profile.keychainAccountName, hasValue: false))
    }

    // MARK: - Optional Web Search Fallback Credentials (Tavily)

    public func tavilyAPIKey() -> String? {
        _ = credentialRevision
        return cachedSecret(forAccount: AIWebSearchSettings.tavilyKeychainAccount)
    }

    @discardableResult
    public func saveTavilyAPIKey(_ rawKey: String) -> String? {
        let trimmed = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            credentialStore.clear(AIWebSearchSettings.tavilyKeychainAccount)
            credentialCache[AIWebSearchSettings.tavilyKeychainAccount] = .some(nil)
            recordAPIKeyTimestamp(nil, forAccount: AIWebSearchSettings.tavilyKeychainAccount)
            credentialRevision &+= 1
            emitSyncMutation(.apiKeyChanged(accountName: AIWebSearchSettings.tavilyKeychainAccount, hasValue: false))
            return nil
        }
        do {
            try credentialStore.save(Data(trimmed.utf8), name: AIWebSearchSettings.tavilyKeychainAccount)
            credentialCache[AIWebSearchSettings.tavilyKeychainAccount] = .some(trimmed)
            recordAPIKeyTimestamp(.now, forAccount: AIWebSearchSettings.tavilyKeychainAccount)
            credentialRevision &+= 1
            emitSyncMutation(.apiKeyChanged(accountName: AIWebSearchSettings.tavilyKeychainAccount, hasValue: true))
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    public func clearTavilyAPIKey() {
        credentialStore.clear(AIWebSearchSettings.tavilyKeychainAccount)
        credentialCache[AIWebSearchSettings.tavilyKeychainAccount] = .some(nil)
        recordAPIKeyTimestamp(nil, forAccount: AIWebSearchSettings.tavilyKeychainAccount)
        credentialRevision &+= 1
        emitSyncMutation(.apiKeyChanged(accountName: AIWebSearchSettings.tavilyKeychainAccount, hasValue: false))
    }

    private func cachedSecret(forAccount account: String) -> String? {
        if let entry = credentialCache[account] {
            return entry
        }
        let decoded: String?
        if let data = credentialStore.read(account) {
            let trimmed = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            decoded = trimmed.isEmpty ? nil : trimmed
        } else {
            decoded = nil
        }
        credentialCache[account] = .some(decoded)
        return decoded
    }

    public func runNativeWebSearch(query: String) async -> [AIWebDiscoveryCandidate] {
        guard webSearchSettings.allowNativeWebSearch else { return [] }
        let profile = activeProfile
        let key = apiKey(for: profile)
        return await client.runNativeWebSearch(query: query, profile: profile, apiKey: key)
    }

    public func runGeneralWebSearch(
        query: String,
        limit: Int = 5
    ) async -> (results: [AIWebSearchResult], summary: String?, usedOrigins: [String]) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return ([], nil, []) }
        let settings = webSearchSettings
        let profile = activeProfile
        let key = apiKey(for: profile)
        let tavilyKey = tavilyAPIKey()

        var mergedResults: [AIWebSearchResult] = []
        var summary: String?
        var origins: [String] = []

        // 1. Optional configured Tavily / SearXNG general search
        if settings.fallbackProvider == .tavily || settings.fallbackProvider == .searxng {
            let fallback = await sourceDiscoveryService.searchGeneralWeb(
                query: trimmed,
                settings: settings,
                tavilyAPIKey: tavilyKey,
                limit: limit
            )
            if !fallback.results.isEmpty {
                mergedResults.append(contentsOf: fallback.results)
                if let origin = fallback.origin { origins.append(origin) }
            }
        }

        // 2. Provider native general web search (DeepSeek /v1/tools/search or isolated native search)
        if mergedResults.isEmpty && settings.allowNativeWebSearch {
            let native = await client.runGeneralWebSearch(
                query: trimmed,
                limit: limit,
                profile: profile,
                apiKey: key
            )
            if !native.results.isEmpty {
                mergedResults.append(contentsOf: native.results)
            }
            if let s = native.summary, !s.isEmpty {
                summary = s
            }
            if let origin = native.origin {
                origins.append(origin)
            }
        }

        // Deduplicate by URL (keeping entries without URL intact)
        var seenURLs = Set<String>()
        var deduped: [AIWebSearchResult] = []
        for item in mergedResults {
            let urlKey = item.url.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if urlKey.isEmpty || seenURLs.insert(urlKey).inserted {
                deduped.append(item)
            }
        }
        return (Array(deduped.prefix(limit)), summary, origins)
    }

    // MARK: - Batch 4: Metadata Text Translation & Permanent Local Cache

    public static func translationKey(
        entityType: AITranslationEntityType,
        entityID: String,
        sourceText: String
    ) -> String {
        let hash = AITranslationLanguageDetector.sourceHash(for: sourceText)
        return "\(entityType.rawValue)|\(entityID)|\(hash)"
    }

    private static func episodeSourceKeyText(title: String, synopsis: String?) -> String {
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedSyn = synopsis?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmedSyn.isEmpty ? trimmedTitle : "\(trimmedTitle)\n---\n\(trimmedSyn)"
    }

    /// 0ms synchronous lookup from in-memory map or WAL SQLite `ai_translations` table.
    /// Does not mutate any `@Observable` stored property so it is completely safe to call from SwiftUI `View.body`.
    public func cachedTranslation(
        entityType: AITranslationEntityType,
        entityID: String,
        sourceText: String
    ) -> String? {
        _ = translationCacheRevision
        let trimmed = sourceText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let hash = AITranslationLanguageDetector.sourceHash(for: trimmed)
        let key = "\(entityType.rawValue)|\(entityID)|\(hash)"
        if let hit = translationCache[key] {
            return hit
        }
        if translationMissCache.contains(key) {
            return nil
        }
        if let stored = userDBProvider().loadAITranslation(
            entityType: entityType.rawValue,
            entityID: entityID,
            sourceHash: hash
        ) {
            translationCache[key] = stored
            return stored
        }
        translationMissCache.insert(key)
        return nil
    }

    public func isTranslatingMetadata(
        entityType: AITranslationEntityType,
        entityID: String,
        sourceText: String
    ) -> Bool {
        let key = Self.translationKey(entityType: entityType, entityID: entityID, sourceText: sourceText)
        return activeTranslationKeys.contains(key)
    }

    public func translationError(
        entityType: AITranslationEntityType,
        entityID: String,
        sourceText: String
    ) -> String? {
        let key = Self.translationKey(entityType: entityType, entityID: entityID, sourceText: sourceText)
        return translationErrors[key]
    }

    public func isShowingTranslatedMetadata(
        entityType: AITranslationEntityType,
        entityID: String,
        sourceText: String
    ) -> Bool {
        guard cachedTranslation(entityType: entityType, entityID: entityID, sourceText: sourceText) != nil else {
            return false
        }
        let key = Self.translationKey(entityType: entityType, entityID: entityID, sourceText: sourceText)
        return !showingOriginalTranslationKeys.contains(key)
    }

    public func toggleMetadataTranslationDisplay(
        entityType: AITranslationEntityType,
        entityID: String,
        sourceText: String
    ) {
        let key = Self.translationKey(entityType: entityType, entityID: entityID, sourceText: sourceText)
        if showingOriginalTranslationKeys.contains(key) {
            showingOriginalTranslationKeys.remove(key)
        } else {
            showingOriginalTranslationKeys.insert(key)
        }
    }

    public func translateMetadata(
        entityType: AITranslationEntityType,
        entityID: String,
        sourceText: String,
        glossary: [AITranslationGlossaryEntry] = []
    ) async {
        let trimmed = sourceText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let hash = AITranslationLanguageDetector.sourceHash(for: trimmed)
        let key = "\(entityType.rawValue)|\(entityID)|\(hash)"

        if cachedTranslation(entityType: entityType, entityID: entityID, sourceText: trimmed) != nil {
            showingOriginalTranslationKeys.remove(key)
            translationErrors.removeValue(forKey: key)
            return
        }

        guard !activeTranslationKeys.contains(key) else { return }
        guard isActiveProviderReady else {
            translationErrors[key] = "尚未配置 AI 模型 API Key，请先在「设置 → 看板娘」完成配置。"
            return
        }

        activeTranslationKeys.insert(key)
        translationErrors.removeValue(forKey: key)
        let gen = translationGeneration
        defer {
            if gen == translationGeneration {
                activeTranslationKeys.remove(key)
            }
        }

        do {
            let resolved = resolvedProfile(for: .lightweight)
            let translated = try await translationService.translateText(
                trimmed,
                entityType: entityType,
                glossary: glossary,
                profile: resolved.profile,
                apiKey: resolved.apiKey
            )
            guard gen == translationGeneration else { return }
            recordUsage(
                category: .translation,
                inputTokens: max(1, trimmed.count / 2),
                outputTokens: max(1, translated.count / 2)
            )
            translationCache[key] = translated
            translationMissCache.remove(key)
            showingOriginalTranslationKeys.remove(key)
            userDBProvider().upsertAITranslation(
                entityType: entityType.rawValue,
                entityID: entityID,
                sourceHash: hash,
                translatedText: translated
            )
            emitSyncMutation(.translationUpserted(key))
            translationCacheRevision &+= 1
        } catch is CancellationError {
            // Cancelled cleanly; keep original text intact.
        } catch let error as AIError where error == .cancelled {
            // Navigation-away cancellation is normal: do not surface a red error or lock auto-translate.
        } catch {
            guard gen == translationGeneration else { return }
            translationErrors[key] = error.localizedDescription
        }
    }

    // MARK: - Batch Season Episode Translation

    public func cachedEpisodeTranslation(
        episodeID: String,
        originalTitle: String,
        originalSynopsis: String? = nil
    ) -> AITranslationEpisodeResult? {
        let source = Self.episodeSourceKeyText(title: originalTitle, synopsis: originalSynopsis)
        guard let raw = cachedTranslation(entityType: .episodeMeta, entityID: episodeID, sourceText: source) else {
            return nil
        }
        if let data = raw.data(using: .utf8),
           let decoded = try? JSONDecoder().decode(AITranslationEpisodeResult.self, from: data) {
            return decoded
        }
        return AITranslationEpisodeResult(id: episodeID, title: raw, synopsis: nil)
    }

    public func displayedEpisodeTitle(
        episodeID: String,
        originalTitle: String,
        originalSynopsis: String? = nil
    ) -> String {
        let source = Self.episodeSourceKeyText(title: originalTitle, synopsis: originalSynopsis)
        let key = Self.translationKey(entityType: .episodeMeta, entityID: episodeID, sourceText: source)
        guard !showingOriginalTranslationKeys.contains(key),
              let translated = cachedEpisodeTranslation(
                episodeID: episodeID,
                originalTitle: originalTitle,
                originalSynopsis: originalSynopsis
              ),
              !translated.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return originalTitle
        }
        return translated.title
    }

    public func displayedEpisodeSynopsis(
        episodeID: String,
        originalTitle: String,
        originalSynopsis: String
    ) -> String {
        let trimmed = originalSynopsis.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return originalSynopsis }
        let source = Self.episodeSourceKeyText(title: originalTitle, synopsis: originalSynopsis)
        let key = Self.translationKey(entityType: .episodeMeta, entityID: episodeID, sourceText: source)
        guard !showingOriginalTranslationKeys.contains(key),
              let translated = cachedEpisodeTranslation(
                episodeID: episodeID,
                originalTitle: originalTitle,
                originalSynopsis: originalSynopsis
              )?.synopsis?.trimmingCharacters(in: .whitespacesAndNewlines),
              !translated.isEmpty else {
            return originalSynopsis
        }
        return translated
    }

    public func seasonEpisodeTranslationStatus(
        subjectID: String,
        episodes: [(id: String, title: String, synopsis: String?)]
    ) -> (translatableCount: Int, cachedCount: Int, isTranslating: Bool, showingTranslated: Bool, error: String?) {
        let foreign = episodes.filter { ep in
            AITranslationLanguageDetector.needsTranslation(ep.title, shortTitleMode: true, allowSingleEnglishWord: true)
                || (ep.synopsis.map { AITranslationLanguageDetector.needsTranslation($0) } ?? false)
        }
        guard !foreign.isEmpty else {
            return (0, 0, false, false, nil)
        }
        let batchKey = "season_batch|\(subjectID)"
        var cachedCount = 0
        var visibleTranslated = 0
        for ep in foreign {
            let source = Self.episodeSourceKeyText(title: ep.title, synopsis: ep.synopsis)
            if cachedTranslation(entityType: .episodeMeta, entityID: ep.id, sourceText: source) != nil {
                cachedCount += 1
                let key = Self.translationKey(entityType: .episodeMeta, entityID: ep.id, sourceText: source)
                if !showingOriginalTranslationKeys.contains(key) {
                    visibleTranslated += 1
                }
            }
        }
        return (
            foreign.count,
            cachedCount,
            activeTranslationKeys.contains(batchKey),
            cachedCount > 0 && visibleTranslated > 0,
            translationErrors[batchKey]
        )
    }

    public func toggleSeasonEpisodeTranslations(
        episodes: [(id: String, title: String, synopsis: String?)]
    ) {
        let foreign = episodes.filter { ep in
            AITranslationLanguageDetector.needsTranslation(ep.title, shortTitleMode: true, allowSingleEnglishWord: true)
                || (ep.synopsis.map { AITranslationLanguageDetector.needsTranslation($0) } ?? false)
        }
        let keys = foreign.map { ep in
            Self.translationKey(
                entityType: .episodeMeta,
                entityID: ep.id,
                sourceText: Self.episodeSourceKeyText(title: ep.title, synopsis: ep.synopsis)
            )
        }
        let anyShowingTranslated = keys.contains { !showingOriginalTranslationKeys.contains($0) }
        for k in keys {
            if anyShowingTranslated {
                showingOriginalTranslationKeys.insert(k)
            } else {
                showingOriginalTranslationKeys.remove(k)
            }
        }
    }

    public func hasAttemptedSeasonTranslation(subjectID: String) -> Bool {
        seasonTranslationAttemptedKeys.contains("season_batch|\(subjectID)")
    }

    public func translateSeasonEpisodes(
        subjectID: String,
        subjectTitle: String,
        episodes: [AITranslationEpisodeInput],
        glossary: [AITranslationGlossaryEntry] = []
    ) async {
        let batchKey = "season_batch|\(subjectID)"
        guard !activeTranslationKeys.contains(batchKey) else { return }

        let foreign = episodes.filter { ep in
            AITranslationLanguageDetector.needsTranslation(ep.title, shortTitleMode: true, allowSingleEnglishWord: true)
                || (ep.synopsis.map { AITranslationLanguageDetector.needsTranslation($0) } ?? false)
        }
        guard !foreign.isEmpty else { return }

        var pending: [AITranslationEpisodeInput] = []
        for ep in foreign {
            let source = Self.episodeSourceKeyText(title: ep.title, synopsis: ep.synopsis)
            let key = Self.translationKey(entityType: .episodeMeta, entityID: ep.id, sourceText: source)
            if cachedTranslation(entityType: .episodeMeta, entityID: ep.id, sourceText: source) != nil {
                showingOriginalTranslationKeys.remove(key)
            } else {
                pending.append(ep)
            }
        }
        guard !pending.isEmpty else {
            translationErrors.removeValue(forKey: batchKey)
            return
        }

        guard isActiveProviderReady else {
            translationErrors[batchKey] = "尚未配置 AI 模型 API Key，请先在「设置 → 看板娘」完成配置。"
            return
        }

        activeTranslationKeys.insert(batchKey)
        translationErrors.removeValue(forKey: batchKey)
        let gen = translationGeneration
        defer {
            if gen == translationGeneration {
                activeTranslationKeys.remove(batchKey)
            }
        }

        let pendingByID = Dictionary(uniqueKeysWithValues: pending.map { ($0.id, $0) })
        let persistChunk: @MainActor ([String: AITranslationEpisodeResult]) -> Void = { [weak self] chunkMap in
            guard let self, gen == self.translationGeneration else { return }
            let encoder = JSONEncoder()
            var wroteAny = false
            for (epID, translated) in chunkMap {
                guard let ep = pendingByID[epID] else { continue }
                let cleanTitle = translated.title.trimmingCharacters(in: .whitespacesAndNewlines)
                let cleanSyn = translated.synopsis?.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !cleanTitle.isEmpty || (cleanSyn?.isEmpty == false) else { continue }
                let source = Self.episodeSourceKeyText(title: ep.title, synopsis: ep.synopsis)
                let hash = AITranslationLanguageDetector.sourceHash(for: source)
                let key = "\(AITranslationEntityType.episodeMeta.rawValue)|\(ep.id)|\(hash)"
                let serialized: String
                if let data = try? encoder.encode(translated), let str = String(data: data, encoding: .utf8) {
                    serialized = str
                } else {
                    serialized = cleanTitle
                }
                self.translationCache[key] = serialized
                self.translationMissCache.remove(key)
                self.showingOriginalTranslationKeys.remove(key)
                self.userDBProvider().upsertAITranslation(
                    entityType: AITranslationEntityType.episodeMeta.rawValue,
                    entityID: ep.id,
                    sourceHash: hash,
                    translatedText: serialized
                )
                self.emitSyncMutation(.translationUpserted(key))
                wroteAny = true
            }
            if wroteAny {
                self.translationCacheRevision &+= 1
            }
        }

        do {
            let resolved = resolvedProfile(for: .lightweight)
            let results = try await translationService.translateEpisodesBatch(
                pending,
                subjectTitle: subjectTitle,
                glossary: glossary,
                profile: resolved.profile,
                apiKey: resolved.apiKey,
                onChunkCompleted: { chunkMap in
                    await MainActor.run {
                        persistChunk(chunkMap)
                    }
                }
            )
            guard gen == translationGeneration else { return }
            let inputChars = pending.reduce(0) { $0 + $1.title.count + ($1.synopsis?.count ?? 0) }
            let outputChars = results.values.reduce(0) { $0 + $1.title.count + ($1.synopsis?.count ?? 0) }
            recordUsage(
                category: .translation,
                inputTokens: max(1, inputChars / 2),
                outputTokens: max(1, outputChars / 2)
            )
            persistChunk(results)
            if results.count >= pending.count {
                seasonTranslationAttemptedKeys.insert(batchKey)
            }
        } catch is CancellationError {
            // Cancelled cleanly.
        } catch let error as AIError where error == .cancelled {
            // Navigating away cancels the in-flight batch cleanly; do not lock auto-translate.
        } catch {
            guard gen == translationGeneration else { return }
            // Do NOT mark a failed/partial batch as attempted; `translationErrors[batchKey]`
            // prevents auto-translate loops while letting the user manually tap to retry.
            translationErrors[batchKey] = error.localizedDescription
        }
    }

    public func translationCacheStats() -> (count: Int, formattedSize: String) {
        _ = translationCacheRevision
        userDBProvider().flush()
        let raw = userDBProvider().aiTranslationCacheStats()
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return (raw.count, formatter.string(fromByteCount: Int64(raw.bytes)))
    }

    public func clearAllTranslationsCache() {
        translationGeneration &+= 1
        userDBProvider().flush()
        let existingKeys = userDBProvider()
            .loadRecentAITranslations(limit: 2_000)
            .map(\.syncRecordKey)
        userDBProvider().clearAllAITranslations()
        translationCache.removeAll()
        translationMissCache.removeAll()
        activeTranslationKeys.removeAll()
        seasonTranslationAttemptedKeys.removeAll()
        translationErrors.removeAll()
        showingOriginalTranslationKeys.removeAll()
        translationCacheRevision &+= 1
        for recordKey in existingKeys {
            emitSyncMutation(.translationDeleted(recordKey))
        }
    }

    /// Clears a single metadata entry from cache and forces a fresh translation.
    public func retranslateMetadata(
        entityType: AITranslationEntityType,
        entityID: String,
        sourceText: String,
        glossary: [AITranslationGlossaryEntry] = []
    ) async {
        let trimmed = sourceText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let hash = AITranslationLanguageDetector.sourceHash(for: trimmed)
        let key = "\(entityType.rawValue)|\(entityID)|\(hash)"
        translationCache.removeValue(forKey: key)
        translationMissCache.remove(key)
        showingOriginalTranslationKeys.remove(key)
        translationErrors.removeValue(forKey: key)
        userDBProvider().deleteAITranslation(entityType: entityType.rawValue, entityID: entityID, sourceHash: hash)
        emitSyncMutation(.translationDeleted(key))
        translationCacheRevision &+= 1
        await translateMetadata(
            entityType: entityType,
            entityID: entityID,
            sourceText: trimmed,
            glossary: glossary
        )
    }

    // MARK: - Task Model Routing & Usage Ledger

    /// Returns whether a profile has the credentials required to execute requests.
    public func isProfileReady(_ profile: AIProviderProfile) -> Bool {
        _ = credentialRevision
        if profile.providerKind == .appleFoundation {
            return AIProviderClient.appleFoundationAvailabilityDescription().available
        }
        guard AIProviderClient.isValidBaseURL(for: profile) else {
            return false
        }
        if !profile.providerKind.requiresAPIKey {
            return true
        }
        return !(apiKey(for: profile)?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
    }

    /// Resolves the effective `(profile, apiKey)` for a given task role:
    /// - `.chat`: the primary active profile.
    /// - `.lightweight`: configured fast/low-cost profile (with `thinkingEnabled = false`),
    ///   falling back gracefully to `activeProfile` (with `thinkingEnabled = false`) when unset or unready.
    /// - `.fallback`: configured failover profile (only when distinct from `activeProfile` and ready).
    public func resolvedProfile(for role: AITaskRole) -> (profile: AIProviderProfile, apiKey: String?) {
        switch role {
        case .chat:
            let p = activeProfile
            return (p, apiKey(for: p))
        case .lightweight:
            if let pid = lightweightProfileID,
               var chosen = profiles.first(where: { $0.id == pid }),
               isProfileReady(chosen) {
                if let mid = lightweightModelID?.trimmingCharacters(in: .whitespacesAndNewlines), !mid.isEmpty {
                    chosen.modelID = mid
                }
                chosen.thinkingEnabled = false
                return (chosen, apiKey(for: chosen))
            }
            var base = activeProfile
            if let mid = lightweightModelID?.trimmingCharacters(in: .whitespacesAndNewlines), !mid.isEmpty {
                base.modelID = mid
            }
            base.thinkingEnabled = false
            return (base, apiKey(for: base))
        case .fallback:
            if let pid = fallbackProfileID,
               var chosen = profiles.first(where: { $0.id == pid }),
               isProfileReady(chosen) {
                if let mid = fallbackModelID?.trimmingCharacters(in: .whitespacesAndNewlines), !mid.isEmpty {
                    chosen.modelID = mid
                }
                if chosen.id != activeProfile.id || chosen.modelID != activeProfile.modelID {
                    return (chosen, apiKey(for: chosen))
                }
            }
            let p = activeProfile
            return (p, apiKey(for: p))
        }
    }

    public func resolvedFallbackProfileIfDistinct() -> (profile: AIProviderProfile, apiKey: String?)? {
        guard let pid = fallbackProfileID,
              var chosen = profiles.first(where: { $0.id == pid }),
              isProfileReady(chosen) else {
            return nil
        }
        if let mid = fallbackModelID?.trimmingCharacters(in: .whitespacesAndNewlines), !mid.isEmpty {
            chosen.modelID = mid
        }
        guard chosen.id != activeProfile.id || chosen.modelID != activeProfile.modelID else {
            return nil
        }
        return (chosen, apiKey(for: chosen))
    }

    public func setTaskRoutingSlot(_ role: AITaskRole, profileID: String?, modelID: String? = nil) {
        let cleanPID = profileID?.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedPID = (cleanPID?.isEmpty == false) ? cleanPID : nil
        let cleanMID = modelID?.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedMID = (cleanMID?.isEmpty == false) ? cleanMID : nil
        switch role {
        case .chat:
            if let normalizedPID, profiles.contains(where: { $0.id == normalizedPID }) {
                activeProfileID = normalizedPID
                persistProfiles()
            }
        case .lightweight:
            lightweightProfileID = normalizedPID
            lightweightModelID = normalizedMID
            defaults.set(normalizedPID, forKey: StorageKeys.lightweightProfileID)
            defaults.set(normalizedMID, forKey: StorageKeys.lightweightModelID)
            emitSyncMutation(.settingsChanged)
        case .fallback:
            fallbackProfileID = normalizedPID
            fallbackModelID = normalizedMID
            defaults.set(normalizedPID, forKey: StorageKeys.fallbackProfileID)
            defaults.set(normalizedMID, forKey: StorageKeys.fallbackModelID)
            emitSyncMutation(.settingsChanged)
        }
    }

    public func recordUsage(
        category: AIUsageCategory,
        inputTokens: Int = 0,
        outputTokens: Int = 0,
        requests: Int = 1
    ) {
        usageLedger.record(
            category: category,
            inputTokens: inputTokens,
            outputTokens: outputTokens,
            requests: requests
        )
        if let data = try? JSONEncoder().encode(usageLedger) {
            defaults.set(data, forKey: StorageKeys.usageLedger)
        }
    }

    public func resetUsageLedger() {
        usageLedger = AIUsageLedger()
        defaults.removeObject(forKey: StorageKeys.usageLedger)
    }

    // MARK: - Batch 5: Local Bond Memories CRUD (Memory 2.0)

    @discardableResult
    public func addOrUpdateMemory(
        content: String,
        category: String = "口味偏好",
        id: String? = nil,
        personaID: String? = nil,
        isPinned: Bool? = nil,
        sourceHint: String? = nil,
        expectedScope: String? = nil
    ) -> AIMemoryRecord? {
        reloadForCurrentScopeIfNeeded()
        let scope = currentScope()
        if let expectedScope, expectedScope != scope {
            return nil
        }
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let normalizedContent = String(trimmed.prefix(160))
        let trimmedCat = category.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanCategory = trimmedCat.isEmpty ? "口味偏好" : trimmedCat
        let normalizedCategory = String(cleanCategory.prefix(20))
        let cleanSource = sourceHint?.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedSource = (cleanSource?.isEmpty == false) ? String(cleanSource!.prefix(40)) : nil

        // Resolve by explicit ID first so editing never hijacks a different entry;
        // deduplicate/resolve any conflicting entries in the same scope.
        if let id, let idIdx = memories.firstIndex(where: { $0.id == id }) {
            var updated = memories[idIdx]
            updated.content = normalizedContent
            updated.category = normalizedCategory
            updated.personaID = personaID
            if let isPinned { updated.isPinned = isPinned }
            if let normalizedSource { updated.sourceHint = normalizedSource }
            updated.updatedAt = .now
            memories.remove(at: idIdx)
            let conflictIDs = AIMemoryRecallEngine.detectConflictingMemoryIDs(
                newContent: normalizedContent,
                category: normalizedCategory,
                personaID: updated.personaID,
                in: memories,
                excludingID: updated.id
            )
            if !conflictIDs.isEmpty {
                let conflictSet = Set(conflictIDs)
                memories.removeAll { conflictSet.contains($0.id) }
                for cid in conflictIDs {
                    userDBProvider().deleteAIMemory(id: cid, scope: scope)
                    emitSyncMutation(.memoryDeleted(cid))
                }
            }
            memories.insert(updated, at: 0)
            persistMemory(updated, scope: scope)
            emitSyncMutation(.memoryUpserted(updated.id))
            return updated
        }

        let conflictingIDs = AIMemoryRecallEngine.detectConflictingMemoryIDs(
            newContent: normalizedContent,
            category: normalizedCategory,
            personaID: personaID,
            in: memories
        )
        if let firstConflictID = conflictingIDs.first,
           let existingIdx = memories.firstIndex(where: { $0.id == firstConflictID }) {
            var updated = memories[existingIdx]
            updated.content = normalizedContent
            updated.category = normalizedCategory
            updated.personaID = personaID
            if let isPinned { updated.isPinned = isPinned }
            if let normalizedSource { updated.sourceHint = normalizedSource }
            updated.updatedAt = .now
            memories.remove(at: existingIdx)
            let extraConflicts = Set(conflictingIDs.dropFirst())
            if !extraConflicts.isEmpty {
                memories.removeAll { extraConflicts.contains($0.id) }
                for cid in extraConflicts {
                    userDBProvider().deleteAIMemory(id: cid, scope: scope)
                    emitSyncMutation(.memoryDeleted(cid))
                }
            }
            memories.insert(updated, at: 0)
            persistMemory(updated, scope: scope)
            emitSyncMutation(.memoryUpserted(updated.id))
            return updated
        }

        let created = AIMemoryRecord(
            id: id ?? UUID().uuidString,
            content: normalizedContent,
            category: normalizedCategory,
            personaID: personaID,
            isPinned: isPinned ?? false,
            sourceHint: normalizedSource
        )
        memories.insert(created, at: 0)
        if memories.count > 60 {
            if let evictIdx = memories.lastIndex(where: { !$0.isPinned }) {
                let dropped = memories.remove(at: evictIdx)
                userDBProvider().deleteAIMemory(id: dropped.id, scope: scope)
                emitSyncMutation(.memoryDeleted(dropped.id))
            }
        }
        persistMemory(created, scope: scope)
        emitSyncMutation(.memoryUpserted(created.id))
        return created
    }

    public func toggleMemoryPin(_ id: String) {
        reloadForCurrentScopeIfNeeded()
        guard let idx = memories.firstIndex(where: { $0.id == id }) else { return }
        memories[idx].isPinned.toggle()
        memories[idx].updatedAt = .now
        persistMemory(memories[idx], scope: currentScope())
        emitSyncMutation(.memoryUpserted(id))
    }

    public func setMemoryScope(_ id: String, personaID: String?) {
        reloadForCurrentScopeIfNeeded()
        guard let idx = memories.firstIndex(where: { $0.id == id }) else { return }
        memories[idx].personaID = personaID
        memories[idx].updatedAt = .now
        persistMemory(memories[idx], scope: currentScope())
        emitSyncMutation(.memoryUpserted(id))
    }

    public func toggleMessageStar(_ id: String) {
        reloadForCurrentScopeIfNeeded()
        guard let idx = messages.firstIndex(where: { $0.id == id }) else { return }
        messages[idx].isStarred.toggle()
        persistMessage(messages[idx], scope: currentScope())
    }

    /// Mutates a persisted HITL action proposal card inside a chat message (e.g. pending → executed/undone/cancelled)
    /// and writes the updated record to SQLite so status survives app restarts.
    @discardableResult
    public func updateActionProposalCard(
        messageID: String,
        proposalID: String,
        transform: (inout AIActionProposalCardData) -> Void
    ) -> AIActionProposalCardData? {
        reloadForCurrentScopeIfNeeded()
        let msgIndex: Int?
        if let direct = messages.firstIndex(where: { $0.id == messageID }) {
            msgIndex = direct
        } else {
            msgIndex = messages.firstIndex { msg in
                msg.richCards.contains { card in
                    if case .actionProposal(let data) = card {
                        return data.id == proposalID
                    }
                    return false
                }
            }
        }
        guard let idx = msgIndex else { return nil }
        guard let cardIdx = messages[idx].richCards.firstIndex(where: { card in
            if case .actionProposal(let data) = card {
                return data.id == proposalID
            }
            return false
        }) else { return nil }
        guard case .actionProposal(var updated) = messages[idx].richCards[cardIdx] else { return nil }
        transform(&updated)
        messages[idx].richCards[cardIdx] = .actionProposal(updated)
        persistMessage(messages[idx], scope: currentScope())
        return updated
    }

    public func actionProposalCard(messageID: String, proposalID: String) -> AIActionProposalCardData? {
        let candidates: [AIMessageRecord]
        if let direct = messages.first(where: { $0.id == messageID }) {
            candidates = [direct]
        } else {
            candidates = messages
        }
        for msg in candidates {
            for card in msg.richCards {
                if case .actionProposal(let data) = card, data.id == proposalID {
                    return data
                }
            }
        }
        return nil
    }

    public var starredMessages: [AIMessageRecord] {
        messages.filter { !$0.isTopicDivider && $0.isStarred }
    }

    /// Exports the active topic segment (messages after the latest context-breaking divider)
    /// as clean Markdown suitable for copying or saving as a `.md` file.
    public func exportCurrentTopicMarkdown() -> String {
        let startIndex: Int = {
            if let lastDivider = messages.lastIndex(where: { $0.breaksModelContext }) {
                return lastDivider + 1
            }
            return 0
        }()
        let slice = messages[startIndex...].filter { !$0.isTopicDivider }
        guard !slice.isEmpty else { return "" }
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd HH:mm"
        var lines: [String] = [
            "# Doki 看板娘对话记录",
            "",
            "- 导出时间：\(df.string(from: .now))",
            "- 当前看板娘：\(activePersona.name)",
            ""
        ]
        for msg in slice {
            let speaker: String = {
                switch msg.role {
                case .user: return "我"
                case .assistant:
                    if let pid = msg.personaID,
                       let p = personas.first(where: { $0.id == pid }) {
                        return p.name
                    }
                    return activePersona.name
                case .system, .tool:
                    return "系统"
                }
            }()
            let text = msg.visibleText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            let star = msg.isStarred ? " ★" : ""
            lines.append("## \(speaker)\(star)（\(df.string(from: msg.createdAt))）")
            lines.append("")
            lines.append(text)
            lines.append("")
        }
        return lines.joined(separator: "\n")
    }

    public func deleteMemory(_ id: String) {
        reloadForCurrentScopeIfNeeded()
        memories.removeAll { $0.id == id }
        userDBProvider().deleteAIMemory(id: id, scope: currentScope())
        emitSyncMutation(.memoryDeleted(id))
    }

    public func clearAllMemories() {
        reloadForCurrentScopeIfNeeded()
        let removedIDs = memories.map(\.id)
        memories.removeAll()
        userDBProvider().deleteAllAIMemories(scope: currentScope())
        for id in removedIDs {
            emitSyncMutation(.memoryDeleted(id))
        }
    }

    private func persistMemory(_ memory: AIMemoryRecord, scope: String) {
        if let data = try? JSONEncoder().encode(memory) {
            userDBProvider().upsertAIMemoryPayload(data, id: memory.id, scope: scope, updatedAt: memory.updatedAt)
        }
    }

    // MARK: - Batch 5: Player Watch-Along Micro-Reactions (Independent of Danmaku)

    public func watchAlongKey(episodeID: String) -> String {
        "\(currentScope())|\(episodeID)|\(activePersona.id)"
    }

    public func watchAlongCues(for episodeID: String) -> [AIWatchAlongCue] {
        watchAlongCuesByEpisode[watchAlongKey(episodeID: episodeID)] ?? []
    }

    public func prepareWatchAlongCues(
        subjectTitle: String,
        episodeID: String,
        episodeLabel: String,
        episodeTitle: String,
        episodeSynopsis: String,
        hotspotFractions: [Double] = []
    ) async {
        let key = watchAlongKey(episodeID: episodeID)
        guard watchAlongCuesByEpisode[key] == nil, !watchAlongInFlightKeys.contains(key) else { return }
        guard isActiveProviderReady else { return }

        let scope = currentScope()
        let gen = watchAlongGeneration
        watchAlongInFlightKeys.insert(key)
        isGeneratingWatchAlongCues = !watchAlongInFlightKeys.isEmpty
        defer {
            if gen == watchAlongGeneration {
                watchAlongInFlightKeys.remove(key)
                isGeneratingWatchAlongCues = !watchAlongInFlightKeys.isEmpty
            }
        }

        let persona = activePersona
        let styleLine = persona.speechStyle.trimmingCharacters(in: .whitespacesAndNewlines)
        let addrLine = persona.userAddressing.trimmingCharacters(in: .whitespacesAndNewlines)
        let sanitizedHotspots = hotspotFractions
            .filter { $0.isFinite && $0 >= 0.04 && $0 <= 0.92 }
            .sorted()
        let targetFractions: [Double] = sanitizedHotspots.count >= 3
            ? Array(sanitizedHotspots.prefix(3))
            : [0.08, 0.46, 0.82]
        let f0 = String(format: "%.2f", targetFractions[0])
        let f1 = String(format: "%.2f", targetFractions[1])
        let f2 = String(format: "%.2f", targetFractions[2])
        let hotspotHint = sanitizedHotspots.count >= 3
            ? "（已根据本集弹幕高能密度峰值锚定在 \(Int((targetFractions[0] * 100).rounded()))%、\(Int((targetFractions[1] * 100).rounded()))%、\(Int((targetFractions[2] * 100).rounded()))%）"
            : "（开场 8%、中段 46%、临近片尾 82%）"
        let prompt = """
        你现在扮演「\(persona.name)」陪用户一起看《\(subjectTitle)》\(episodeLabel)（\(episodeTitle)）。
        \(persona.summary.isEmpty ? "" : "角色背景：\(String(persona.summary.prefix(200)))")
        \(styleLine.isEmpty ? "" : "说话风格：\(styleLine)")
        \(addrLine.isEmpty || addrLine == "你" ? "" : "称呼用户为「\(addrLine)」。")
        互动分寸：\(persona.banterIntensity.promptGuidance)
        \(episodeSynopsis.isEmpty ? "" : "本集参考简介：\(String(episodeSynopsis.prefix(200)))")
        请严格按本集节奏生成 3 条简短、不剧透的陪看微吐槽\(hotspotHint)，每条不超过 24 个字，语气自然贴合角色人设。
        progress 必须是 0 到 1 之间的小数，禁止写秒数或百分比整数。
        只输出纯 JSON 数组：`[{"progress":\(f0),"text":"..."},{"progress":\(f1),"text":"..."},{"progress":\(f2),"text":"..."}]`
        """
        let lightweight = resolvedProfile(for: .lightweight)
        let request = AICompletionRequest(
            profile: lightweight.profile,
            apiKey: lightweight.apiKey,
            systemPrompt: "你是二次元看番陪看搭子，只输出合法 JSON 数组，严禁任何额外文字或剧透。",
            messages: [AIChatInputMessage(role: .user, text: prompt)],
            thinkingEnabled: false,
            tools: [],
            webSearchEnabled: false
        )

        var raw = ""
        var cueUsage: AIUsage?
        do {
            for try await event in client.streamCompletion(request) {
                try Task.checkCancellation()
                switch event {
                case .textDelta(let delta):
                    raw += delta
                case .usage(let u):
                    cueUsage = u
                default:
                    break
                }
            }
            guard gen == watchAlongGeneration, currentScope() == scope else { return }
            recordUsage(
                category: .watchAlong,
                inputTokens: cueUsage?.inputTokens ?? max(1, prompt.count / 2),
                outputTokens: cueUsage?.outputTokens ?? max(1, raw.count / 2)
            )
            let parsed = Self.parseWatchAlongCues(from: raw, personaName: persona.name)
            if !parsed.isEmpty {
                watchAlongCuesByEpisode[key] = parsed
            }
        } catch {
            // Silently ignore watch-along generation failures; playback is never affected.
        }
    }

    /// Extracts the first balanced JSON array from model output (ignoring bracket notes
    /// like `[说明]`), normalizes progress values, and guarantees cues stay strictly
    /// inside the episode (never all collapsing to the 95% cap).
    public static func parseWatchAlongCues(from raw: String, personaName: String) -> [AIWatchAlongCue] {
        let candidates = Self.extractBalancedJSONArrays(from: raw)
        let fallbackFractions = [0.08, 0.46, 0.82]
        for slice in candidates {
            guard let data = slice.data(using: .utf8),
                  let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
                continue
            }
            var parsed: [AIWatchAlongCue] = []
            var usedFractions: [Double] = []
            for (idx, item) in arr.enumerated() {
                guard let text = (item["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !text.isEmpty else { continue }
                let fallback = fallbackFractions[min(idx, fallbackFractions.count - 1)]
                let rawProgress: Double
                if let d = item["progress"] as? Double {
                    rawProgress = d
                } else if let n = item["progress"] as? NSNumber {
                    rawProgress = n.doubleValue
                } else if let s = item["progress"] as? String {
                    let clean = s.trimmingCharacters(in: .whitespacesAndNewlines)
                        .replacingOccurrences(of: "%", with: "")
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    rawProgress = Double(clean) ?? fallback
                } else {
                    rawProgress = fallback
                }
                var progress: Double
                if rawProgress.isFinite, rawProgress > 1.0, rawProgress <= 100.0 {
                    // Percentage form (e.g. 8, 46, 82).
                    progress = rawProgress / 100.0
                } else if rawProgress.isFinite, rawProgress >= 0.0, rawProgress <= 1.0 {
                    progress = rawProgress
                } else {
                    // Seconds or out-of-range values: do not jam everything at the 95% cap.
                    progress = fallback
                }
                progress = min(0.92, max(0.03, progress))
                // Keep cues distinct and monotonically spread if the model returned duplicates.
                if usedFractions.contains(where: { abs($0 - progress) < 0.04 }) {
                    progress = fallback
                }
                usedFractions.append(progress)
                parsed.append(
                    AIWatchAlongCue(
                        progressFraction: progress,
                        text: String(text.prefix(32)),
                        personaName: personaName
                    )
                )
            }
            if !parsed.isEmpty {
                return parsed.sorted { $0.progressFraction < $1.progressFraction }
            }
        }
        return []
    }

    private static func extractBalancedJSONArrays(from text: String) -> [String] {
        var results: [String] = []
        var inString = false
        var escaped = false
        var depth = 0
        var startIndex: String.Index?
        var idx = text.startIndex
        while idx < text.endIndex {
            let ch = text[idx]
            if inString {
                if escaped {
                    escaped = false
                } else if ch == "\\" {
                    escaped = true
                } else if ch == "\"" {
                    inString = false
                }
            } else if ch == "\"" {
                inString = true
            } else if ch == "[" {
                if depth == 0 { startIndex = idx }
                depth += 1
            } else if ch == "]" && depth > 0 {
                depth -= 1
                if depth == 0, let start = startIndex {
                    results.append(String(text[start...idx]))
                    startIndex = nil
                }
            }
            idx = text.index(after: idx)
        }
        return results
    }

    // MARK: - Batch 5: Player Episode Recap

    public func sendEpisodeRecap(
        subject: Subject,
        currentEpisode: Episode,
        allEpisodes: [Episode],
        pageContext: AIPageContext
    ) {
        guard allowProgressContext else {
            let bubbleText = "前情回顾：无剧透开看导览"
            let introPrompt = "用户开启了进度隐私保护，未共享具体观看集数。请仅基于《\(subject.title)》的公开基础设定与人物介绍做一段 1 分钟无剧透开看导览，严禁剧透任何后续剧情、反转或结局。"
            sendMessage(introPrompt, displayText: bubbleText, pageContext: pageContext)
            return
        }
        // Exclude specials (OP/ED/PV/SP/总集篇 etc.) and only include regular earlier episodes.
        let prior = allEpisodes
            .filter { ep in
                ep.sort < currentEpisode.sort
                    && ep.sort > 0
                    && !DanmakuEpisodeNumber.isSpecial(ep.title)
            }
            .sorted { $0.sort < $1.sort }
            .suffix(6)
        let currentEpNumber = max(1, Int(currentEpisode.sort.rounded(.down)))
        let spoilerRule = "【防剧透硬约束】用户目前正准备看第 \(currentEpNumber) 话，严禁剧透第 \(currentEpNumber) 话及之后的任何剧情、反转、结局或未登场角色。"
        let priorSummary: String
        let bubbleText: String
        if prior.isEmpty {
            bubbleText = "前情回顾：开看导览"
            priorSummary = "用户即将观看《\(subject.title)》第 \(currentEpNumber) 集，还没有前作分集内容。请结合《\(subject.title)》的基础世界观设定做一段 1 分钟开看导览。\n\(spoilerRule)"
        } else {
            let lines = prior.map { ep in
                let syn = ep.synopsis.trimmingCharacters(in: .whitespacesAndNewlines)
                return "第 \(Int(ep.sort)) 话「\(ep.title)」\(syn.isEmpty ? "" : "：\(String(syn.prefix(120)))")"
            }.joined(separator: "\n")
            bubbleText = "前情回顾：看到第 \(currentEpNumber) 集之前"
            priorSummary = """
            请帮我快速回顾《\(subject.title)》到当前第 \(currentEpNumber) 话之前的前情提要（1 分钟读完，分 3 个要点）。
            \(spoilerRule)
            已看前集资料：
            \(lines)
            """
        }
        sendMessage(priorSummary, displayText: bubbleText, pageContext: pageContext)
    }

    public func testActiveConnection() async {
        connectionTestGeneration &+= 1
        let gen = connectionTestGeneration
        let profile = activeProfile
        let key = apiKey(for: profile)
        isTestingConnection = true
        connectionResult = nil

        let result = await client.testConnection(profile: profile, apiKey: key)
        guard gen == connectionTestGeneration else { return }
        isTestingConnection = false
        connectionResult = result
    }

    public func refreshModelsForActiveProfile() async {
        modelDiscoveryGeneration &+= 1
        let gen = modelDiscoveryGeneration
        let profile = activeProfile
        let targetProfileID = profile.id
        let key = apiKey(for: profile)
        isRefreshingModels = true
        modelDiscoveryError = nil

        do {
            let discovered = try await client.fetchModels(profile: profile, apiKey: key)
            guard gen == modelDiscoveryGeneration, activeProfileID == targetProfileID else { return }
            isRefreshingModels = false
            if discovered.isEmpty {
                modelDiscoveryError = "未返回可用模型列表，可手动输入模型名称。"
            } else if let idx = profiles.firstIndex(where: { $0.id == targetProfileID }) {
                profiles[idx].discoveredModels = discovered
                persistProfiles(notifySync: false)
            }
        } catch {
            guard gen == modelDiscoveryGeneration, activeProfileID == targetProfileID else { return }
            isRefreshingModels = false
            modelDiscoveryError = error.localizedDescription
        }
    }

    // MARK: - Scope & Persistence

    private func activePersonaStorageKey(for scope: String) -> String {
        "\(StorageKeys.activePersonaID).\(scope)"
    }

    public func reloadForCurrentScopeIfNeeded(force: Bool = false) {
        let scope = currentScope()
        guard force || loadedScope != scope else { return }
        // Persist the cancelled state under the OLD scope before switching, so an
        // in-flight A-account stream can never be written into B-account's SQLite.
        stopStreaming()
        watchAlongGeneration &+= 1
        watchAlongInFlightKeys.removeAll()
        messageLoadTask?.cancel()
        messageLoadTask = nil
        loadedScope = scope
        lastChatError = nil
        teaPartySecondPersonaID = nil
        watchAlongCuesByEpisode.removeAll()
        isGeneratingWatchAlongCues = false
        activePageContext = nil
        conversationPageContexts.removeAll()

        let db = userDBProvider()
        db.flush()
        let decoder = JSONDecoder()

        // Hydrate personas
        let storedPersonas = db.loadAIPersonaPayloads(scope: scope)
            .compactMap { try? decoder.decode(AIPersona.self, from: $0) }
        var mergedPersonas: [AIPersona] = []
        if let customBuiltIn = storedPersonas.first(where: { $0.id == AIPersona.defaultBuiltInID }) {
            hasCustomBuiltInPersona = true
            mergedPersonas.append(customBuiltIn)
        } else {
            hasCustomBuiltInPersona = false
            mergedPersonas.append(AIPersona.dokiDefault)
        }
        mergedPersonas.append(contentsOf: storedPersonas.filter { $0.id != AIPersona.defaultBuiltInID })
        personas = mergedPersonas

        let savedPersonaID = defaults.string(forKey: activePersonaStorageKey(for: scope))
            ?? defaults.string(forKey: StorageKeys.activePersonaID)
        if let savedPersonaID, personas.contains(where: { $0.id == savedPersonaID }) {
            activePersonaID = savedPersonaID
        } else {
            activePersonaID = AIPersona.defaultBuiltInID
        }

        // Hydrate bond memories
        memories = db.loadAIMemoryPayloads(scope: scope)
            .compactMap { try? decoder.decode(AIMemoryRecord.self, from: $0) }
            .sorted { $0.updatedAt > $1.updatedAt }

        // Hydrate timeline clear watermark
        let clearTs = defaults.double(forKey: timelineClearedBeforeStorageKey(for: scope))
        timelineClearedBefore = clearTs > 0 ? Date(timeIntervalSince1970: clearTs) : nil

        // Hydrate conversations
        let loaded = db.loadAIConversationPayloads(scope: scope)
            .compactMap { try? decoder.decode(AIConversationRecord.self, from: $0) }
            .sorted { $0.updatedAt > $1.updatedAt }

        if unifiedTimelineEnabled {
            hydrateUnifiedTimeline(from: loaded, scope: scope)
        } else {
            conversations = loaded
            if let first = loaded.first {
                activeConversationID = first.id
                messages = []
                loadMessagesForConversation(conversationID: first.id, scope: scope)
            } else {
                activeConversationID = nil
                messages = []
            }
        }
    }

    /// Merges any legacy multi-conversation history into a single continuous main timeline
    /// (`doki-main-timeline`), inserting soft `newTopic` dividers between former sessions so
    /// zero history is ever lost while keeping LLM context cleanly segmented.
    private func hydrateUnifiedTimeline(from loaded: [AIConversationRecord], scope: String) {
        let db = userDBProvider()
        let legacyConversations = loaded.filter { $0.id != Self.unifiedConversationID }

        if legacyConversations.isEmpty {
            conversations = loaded
            activeConversationID = Self.unifiedConversationID
            if loaded.contains(where: { $0.id == Self.unifiedConversationID }) {
                messages = []
                loadMessagesForConversation(conversationID: Self.unifiedConversationID, scope: scope)
            } else {
                messages = []
            }
            return
        }

        // Migrate legacy sessions + any existing unified messages into one chronological stream.
        let orderedSessions = loaded.sorted { $0.createdAt < $1.createdAt }
        var mergedMessages: [AIMessageRecord] = []
        var earliestDate: Date = orderedSessions.first?.createdAt ?? .now
        var latestDate: Date = orderedSessions.last?.updatedAt ?? .now
        var latestPersonaID: String? = activePersonaID

        for session in orderedSessions {
            let sessionMessages = loadMessagesFromDB(conversationID: session.id, scope: scope)
            guard !sessionMessages.isEmpty else { continue }
            if let firstDate = sessionMessages.first?.createdAt, firstDate < earliestDate {
                earliestDate = firstDate
            }
            if let lastDate = sessionMessages.last?.createdAt, lastDate > latestDate {
                latestDate = lastDate
            }
            if let pid = session.personaID, !pid.isEmpty {
                latestPersonaID = pid
            }

            if !mergedMessages.isEmpty,
               mergedMessages.last?.isTopicDivider != true,
               sessionMessages.first?.isTopicDivider != true {
                let firstTs = sessionMessages.first?.createdAt ?? session.createdAt
                let dividerLabel: String = {
                    let trimmed = session.title.trimmingCharacters(in: .whitespacesAndNewlines)
                    if trimmed.isEmpty || trimmed == "新对话" || trimmed == "主对话" {
                        return "新话题"
                    }
                    return trimmed
                }()
                let divider = AIMessageRecord(
                    conversationID: Self.unifiedConversationID,
                    role: .system,
                    content: dividerLabel,
                    state: .completed,
                    createdAt: firstTs.addingTimeInterval(-0.001),
                    topicDividerKind: .newTopic,
                    resetsModelContext: true
                )
                mergedMessages.append(divider)
            }

            for var msg in sessionMessages {
                msg.conversationID = Self.unifiedConversationID
                mergedMessages.append(msg)
            }
        }

        let unifiedRecord = AIConversationRecord(
            id: Self.unifiedConversationID,
            title: "主对话",
            personaID: latestPersonaID,
            createdAt: earliestDate,
            updatedAt: latestDate
        )
        persistConversation(unifiedRecord, scope: scope)
        for msg in mergedMessages {
            persistMessage(msg, scope: scope)
        }
        for legacy in legacyConversations {
            db.deleteAIConversation(id: legacy.id, scope: scope)
        }
        db.flush()

        conversations = [unifiedRecord]
        activeConversationID = Self.unifiedConversationID
        messages = mergedMessages
    }

    public var hasTrailingTopicDivider: Bool {
        messages.last?.isTopicDivider == true
    }

    public var hasSubstantiveMessages: Bool {
        messages.contains(where: { !$0.isTopicDivider })
    }

    /// Updates the live page context banner without clearing or replacing the main timeline.
    public func stagePageContext(_ context: AIPageContext?) {
        reloadForCurrentScopeIfNeeded()
        activePageContext = context
    }

    /// Appends a soft topic divider marker on the timeline that truncates LLM context
    /// without clearing visible chat history.
    @discardableResult
    public func startNewTopic(
        label: String? = nil,
        kind: AITopicDividerKind = .newTopic,
        context: AIPageContext? = nil,
        resetsModelContext: Bool = true
    ) -> AIMessageRecord? {
        reloadForCurrentScopeIfNeeded()
        if isStreaming {
            stopStreaming()
        }
        lastChatError = nil
        activePageContext = context
        if context == nil, let id = activeConversationID {
            conversationPageContexts.removeValue(forKey: id)
        }
        let scope = currentScope()
        let conversationID = ensureActiveTimelineConversationID(scope: scope, now: .now)
        hydratePendingMessageLoadIfNeeded(conversationID: conversationID, scope: scope)

        let meta = Self.contextMetadata(for: context)
        let resolvedLabel: String = {
            if let label, !label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return label.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if let contextLabel = Self.defaultDividerLabel(for: context) {
                return contextLabel
            }
            return "新话题"
        }()

        // Keep empty timelines clean (no leading orphan divider).
        guard hasSubstantiveMessages else { return nil }

        // Avoid stacking duplicate consecutive dividers; update the trailing one in place.
        if let lastIdx = messages.indices.last, messages[lastIdx].isTopicDivider {
            messages[lastIdx].content = resolvedLabel
            messages[lastIdx].topicDividerKind = kind
            messages[lastIdx].resetsModelContext = resetsModelContext
            messages[lastIdx].contextSubjectID = meta.subjectID
            messages[lastIdx].contextEpisodeLabel = meta.episodeLabel
            messages[lastIdx].isPlayerMessage = meta.isPlayer ? true : nil
            messages[lastIdx].createdAt = .now
            persistMessage(messages[lastIdx], scope: scope)
            return messages[lastIdx]
        }

        let divider = AIMessageRecord(
            conversationID: conversationID,
            role: .system,
            content: resolvedLabel,
            state: .completed,
            createdAt: .now,
            topicDividerKind: kind,
            resetsModelContext: resetsModelContext,
            contextSubjectID: meta.subjectID,
            contextEpisodeLabel: meta.episodeLabel,
            isPlayerMessage: meta.isPlayer ? true : nil
        )
        messages.append(divider)
        persistMessage(divider, scope: scope)
        return divider
    }

    /// Removes an unused trailing topic divider so the user can seamlessly continue the prior context.
    public func undoTrailingTopicDivider() {
        reloadForCurrentScopeIfNeeded()
        guard !isStreaming, let last = messages.last, last.isTopicDivider else { return }
        let scope = currentScope()
        messages.removeLast()
        userDBProvider().deleteAIMessage(id: last.id, scope: scope)
        emitSyncMutation(.messageDeleted(last.id))
    }

    /// Deletes a single message from the timeline and cleans up any adjacent redundant dividers.
    public func deleteMessage(_ id: String) {
        reloadForCurrentScopeIfNeeded()
        guard let idx = messages.firstIndex(where: { $0.id == id }) else { return }
        if isStreaming, activeStream.messageID == id {
            stopStreaming()
        }
        let scope = currentScope()
        let removed = messages.remove(at: idx)
        userDBProvider().deleteAIMessage(id: removed.id, scope: scope)
        emitSyncMutation(.messageDeleted(removed.id))
        pruneRedundantTopicDividers(scope: scope)
    }

    /// Edits a previous user message in place, discards all subsequent messages from the
    /// timeline (memory, SQLite, and sync tombstones), and triggers a fresh assistant turn.
    @discardableResult
    public func editAndResendMessage(_ id: String, newText: String) -> Bool {
        reloadForCurrentScopeIfNeeded()
        guard let conversationID = activeConversationID else { return false }
        let scope = currentScope()
        hydratePendingMessageLoadIfNeeded(conversationID: conversationID, scope: scope)
        guard let idx = messages.firstIndex(where: { $0.id == id && $0.role == .user }) else { return false }
        let trimmed = newText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty || messages[idx].imageAttachment != nil else { return false }
        guard isActiveProviderReady else {
            lastChatError = "尚未配置当前 AI 模型凭据，请先在「设置 → 看板娘」完成配置。"
            return false
        }
        if isStreaming {
            stopStreaming()
        }
        if idx + 1 < messages.count {
            let tail = Array(messages[(idx + 1)...])
            messages.removeSubrange((idx + 1)...)
            for dropped in tail {
                userDBProvider().deleteAIMessage(id: dropped.id, scope: scope)
                emitSyncMutation(.messageDeleted(dropped.id))
            }
        }
        messages[idx].content = trimmed.isEmpty ? "帮我看看这张图片里的内容" : trimmed
        messages[idx].displayContent = nil
        messages[idx].createdAt = .now
        persistMessage(messages[idx], scope: scope)
        lastChatError = nil
        startAssistantTurn(conversationID: conversationID, scope: scope, pageContext: activePageContext)
        return true
    }

    /// Returns the watch-along slice of the unified timeline belonging to a specific anime.
    public func playerMessages(forSubjectID subjectID: String) -> [AIMessageRecord] {
        messages.filter { msg in
            msg.isPlayerMessage == true && msg.contextSubjectID == subjectID
        }
    }

    /// Full-text search across substantive timeline messages (body, rich cards, persona, episode tag).
    /// Returns newest matches first.
    public func searchMessages(query: String) -> [AIMessageRecord] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        var results: [AIMessageRecord] = []
        for msg in messages.reversed() {
            guard !msg.isTopicDivider else { continue }
            if msg.visibleText.localizedCaseInsensitiveContains(trimmed) {
                results.append(msg)
                continue
            }
            if let ep = msg.contextEpisodeLabel, ep.localizedCaseInsensitiveContains(trimmed) {
                results.append(msg)
                continue
            }
            if msg.role == .assistant,
               persona(for: msg.personaID).name.localizedCaseInsensitiveContains(trimmed) {
                results.append(msg)
                continue
            }
            if msg.richCards.contains(where: { Self.richCardMatches($0, query: trimmed) }) {
                results.append(msg)
            }
        }
        return results
    }

    private static func richCardMatches(_ card: AIRichCard, query: String) -> Bool {
        switch card {
        case .subject(let s):
            return s.title.localizedCaseInsensitiveContains(query)
                || (s.originalTitle?.localizedCaseInsensitiveContains(query) ?? false)
                || (s.subtitle?.localizedCaseInsensitiveContains(query) ?? false)
        case .studio(let st):
            return st.name.localizedCaseInsensitiveContains(query)
                || (st.subtitle?.localizedCaseInsensitiveContains(query) ?? false)
        case .credit(let c):
            return c.name.localizedCaseInsensitiveContains(query)
                || (c.aliases?.contains(where: { $0.localizedCaseInsensitiveContains(query) }) ?? false)
                || (c.subtitle?.localizedCaseInsensitiveContains(query) ?? false)
        case .sourceCandidate(let sc):
            return sc.suggestedName.localizedCaseInsensitiveContains(query)
                || sc.url.localizedCaseInsensitiveContains(query)
        case .sourceDoctor(let sd):
            return sd.subjectTitle.localizedCaseInsensitiveContains(query)
                || sd.headline.localizedCaseInsensitiveContains(query)
                || sd.detail.localizedCaseInsensitiveContains(query)
        case .seriesRoadmap(let sr):
            return sr.seriesTitle.localizedCaseInsensitiveContains(query)
        case .castOverlap(let co):
            return co.subjectTitle.localizedCaseInsensitiveContains(query)
                || co.items.contains(where: { $0.personName.localizedCaseInsensitiveContains(query) })
        case .reviewDraft(let rd):
            return rd.subjectTitle.localizedCaseInsensitiveContains(query)
                || rd.draftText.localizedCaseInsensitiveContains(query)
        case .watchReport(let wr):
            return wr.periodTitle.localizedCaseInsensitiveContains(query)
                || wr.headline.localizedCaseInsensitiveContains(query)
        case .actionProposal(let ap):
            return ap.title.localizedCaseInsensitiveContains(query)
                || ap.summary.localizedCaseInsensitiveContains(query)
                || (ap.subjectTitle?.localizedCaseInsensitiveContains(query) ?? false)
        }
    }

    private func pruneRedundantTopicDividers(scope: String) {
        var i = 0
        while i < messages.count {
            let current = messages[i]
            guard current.isTopicDivider else {
                i += 1
                continue
            }
            let isLeadingOrphan = (i == 0 && !(current.isPlayerMessage ?? false))
            let isConsecutiveDuplicate = (i + 1 < messages.count && messages[i + 1].isTopicDivider)
            let isTrailingAfterDelete = (i == messages.count - 1 && !hasSubstantiveMessages)
            if isLeadingOrphan || isConsecutiveDuplicate || isTrailingAfterDelete {
                let removed = messages.remove(at: i)
                userDBProvider().deleteAIMessage(id: removed.id, scope: scope)
                emitSyncMutation(.messageDeleted(removed.id))
            } else {
                i += 1
            }
        }
    }

    private func ensureActiveTimelineConversationID(scope: String, now: Date) -> String {
        if unifiedTimelineEnabled {
            let id = Self.unifiedConversationID
            activeConversationID = id
            if !conversations.contains(where: { $0.id == id }) {
                let mainRecord = AIConversationRecord(
                    id: id,
                    title: "主对话",
                    personaID: activePersona.id,
                    createdAt: now,
                    updatedAt: now
                )
                conversations.insert(mainRecord, at: 0)
                persistConversation(mainRecord, scope: scope)
            }
            return id
        }
        if let existing = activeConversationID, conversations.contains(where: { $0.id == existing }) {
            return existing
        }
        let newConv = AIConversationRecord(
            title: "新对话",
            personaID: activePersona.id,
            createdAt: now,
            updatedAt: now
        )
        conversations.insert(newConv, at: 0)
        activeConversationID = newConv.id
        persistConversation(newConv, scope: scope)
        return newConv.id
    }

    private static func contextMetadata(for pageContext: AIPageContext?) -> (subjectID: String?, episodeLabel: String?, isPlayer: Bool) {
        guard let pageContext else { return (nil, nil, false) }
        switch pageContext {
        case .player(let subjectID, _, _, let episodeLabel, _, _, _):
            return (subjectID, episodeLabel, true)
        case .subject(let id, _, _, _, _, _, _, _, _):
            return (id, nil, false)
        case .studio, .credit, .broadcast:
            return (nil, nil, false)
        }
    }

    private static func defaultDividerLabel(for pageContext: AIPageContext?) -> String? {
        guard let pageContext else { return nil }
        switch pageContext {
        case .player(_, let subjectTitle, _, let episodeLabel, _, _, _):
            return "陪看 · 《\(subjectTitle)》\(episodeLabel)"
        case .subject(_, let title, _, _, _, _, _, _, _):
            return "关于《\(title)》"
        case .studio(_, _, let name, _):
            return "关于厂牌 · \(name)"
        case .credit(_, let isCharacter, let name, _, _):
            return "关于\(isCharacter ? "角色" : "影人") · \(name)"
        case .broadcast(_, let dateLabel, _):
            return "\(dateLabel)放送"
        }
    }

    private func insertAutomaticTopicDividerIfNeeded(
        conversationID: String,
        scope: String,
        effectiveContext: AIPageContext?,
        now: Date
    ) {
        guard unifiedTimelineEnabled else { return }
        let meta = Self.contextMetadata(for: effectiveContext)

        // When the very first message on an empty timeline comes from the player drawer,
        // tag it with a subtle player watch-along header so it stands out in the main timeline.
        guard let lastReal = messages.last(where: { !$0.isTopicDivider }) else {
            if meta.isPlayer, let label = Self.defaultDividerLabel(for: effectiveContext),
               messages.last?.isTopicDivider != true {
                let divider = AIMessageRecord(
                    conversationID: conversationID,
                    role: .system,
                    content: label,
                    state: .completed,
                    createdAt: now.addingTimeInterval(-0.001),
                    topicDividerKind: .playerWatchAlong,
                    resetsModelContext: true,
                    contextSubjectID: meta.subjectID,
                    contextEpisodeLabel: meta.episodeLabel,
                    isPlayerMessage: true
                )
                messages.append(divider)
                persistMessage(divider, scope: scope)
            }
            return
        }

        // Respect an explicit trailing divider the user just placed; only enrich it if a
        // player/subject context arrived afterwards.
        if let lastIdx = messages.indices.last, messages[lastIdx].isTopicDivider {
            if meta.isPlayer, messages[lastIdx].isPlayerMessage != true {
                messages[lastIdx].content = Self.defaultDividerLabel(for: effectiveContext) ?? messages[lastIdx].content
                messages[lastIdx].topicDividerKind = .playerWatchAlong
                messages[lastIdx].contextSubjectID = meta.subjectID
                messages[lastIdx].contextEpisodeLabel = meta.episodeLabel
                messages[lastIdx].isPlayerMessage = true
                persistMessage(messages[lastIdx], scope: scope)
            } else if case .subject(let sid, let title, _, _, _, _, _, _, _) = effectiveContext,
                      messages[lastIdx].contextSubjectID == nil,
                      messages[lastIdx].content == "新话题" {
                messages[lastIdx].content = "关于《\(title)》"
                messages[lastIdx].topicDividerKind = .contextSwitch
                messages[lastIdx].contextSubjectID = sid
                persistMessage(messages[lastIdx], scope: scope)
            }
            return
        }

        let isTimeGap = now.timeIntervalSince(lastReal.createdAt) >= Self.autoTopicGapInterval
            || !Calendar.current.isDate(lastReal.createdAt, inSameDayAs: now)

        var newDivider: AIMessageRecord?

        if meta.isPlayer, let label = Self.defaultDividerLabel(for: effectiveContext) {
            let sameAnimePlayer = (lastReal.isPlayerMessage == true && lastReal.contextSubjectID == meta.subjectID)
            if !sameAnimePlayer || isTimeGap {
                newDivider = AIMessageRecord(
                    conversationID: conversationID,
                    role: .system,
                    content: label,
                    state: .completed,
                    createdAt: now.addingTimeInterval(-0.001),
                    topicDividerKind: .playerWatchAlong,
                    resetsModelContext: true,
                    contextSubjectID: meta.subjectID,
                    contextEpisodeLabel: meta.episodeLabel,
                    isPlayerMessage: true
                )
            } else if lastReal.contextEpisodeLabel != meta.episodeLabel {
                // Same anime, next episode: insert a visual episode marker while preserving
                // continuity so earlier episode context still helps answer follow-ups.
                newDivider = AIMessageRecord(
                    conversationID: conversationID,
                    role: .system,
                    content: label,
                    state: .completed,
                    createdAt: now.addingTimeInterval(-0.001),
                    topicDividerKind: .playerWatchAlong,
                    resetsModelContext: false,
                    contextSubjectID: meta.subjectID,
                    contextEpisodeLabel: meta.episodeLabel,
                    isPlayerMessage: true
                )
            }
        } else if case .subject(let sid, let title, _, _, _, _, _, _, _) = effectiveContext {
            if lastReal.contextSubjectID != sid || isTimeGap {
                newDivider = AIMessageRecord(
                    conversationID: conversationID,
                    role: .system,
                    content: "关于《\(title)》",
                    state: .completed,
                    createdAt: now.addingTimeInterval(-0.001),
                    topicDividerKind: .contextSwitch,
                    resetsModelContext: true,
                    contextSubjectID: sid
                )
            }
        } else if case .studio(_, _, let name, _) = effectiveContext {
            let label = "关于厂牌 · \(name)"
            let latestDividerLabel = messages.last(where: { $0.isTopicDivider })?.content
            if latestDividerLabel != label || isTimeGap {
                newDivider = AIMessageRecord(
                    conversationID: conversationID,
                    role: .system,
                    content: label,
                    state: .completed,
                    createdAt: now.addingTimeInterval(-0.001),
                    topicDividerKind: .contextSwitch,
                    resetsModelContext: true
                )
            }
        } else if case .broadcast(_, let dateLabel, _) = effectiveContext {
            let label = "关于\(dateLabel)放送"
            let latestDividerLabel = messages.last(where: { $0.isTopicDivider })?.content
            if latestDividerLabel != label || isTimeGap {
                newDivider = AIMessageRecord(
                    conversationID: conversationID,
                    role: .system,
                    content: label,
                    state: .completed,
                    createdAt: now.addingTimeInterval(-0.001),
                    topicDividerKind: .contextSwitch,
                    resetsModelContext: true
                )
            }
        } else if isTimeGap || lastReal.isPlayerMessage == true || lastReal.contextSubjectID != nil {
            newDivider = AIMessageRecord(
                conversationID: conversationID,
                role: .system,
                content: "新话题",
                state: .completed,
                createdAt: now.addingTimeInterval(-0.001),
                topicDividerKind: .newTopic,
                resetsModelContext: true
            )
        }

        if let divider = newDivider {
            messages.append(divider)
            persistMessage(divider, scope: scope)
        }
    }

    public func createNewConversation(context: AIPageContext? = nil) {
        reloadForCurrentScopeIfNeeded()
        stopStreaming()
        messageLoadTask?.cancel()
        messageLoadTask = nil
        lastChatError = nil
        activePageContext = context
        activeConversationID = nil
        messages = []
    }

    /// Clears the active work/page association from both the live banner and the
    /// conversation's remembered mapping, so clearing or starting a fresh chat
    /// cannot silently restore the previous work's context.
    public func clearPageContext() {
        activePageContext = nil
        guard let id = activeConversationID else { return }
        conversationPageContexts.removeValue(forKey: id)
    }

    /// Opens (or starts) the conversation dedicated to the player watch-along drawer.
    /// Reuses the current conversation only when it already belongs to the same anime;
    /// otherwise starts a fresh player conversation so unrelated main-chat history never leaks in.
    public func openPlayerConversation(context: AIPageContext) {
        reloadForCurrentScopeIfNeeded()
        if unifiedTimelineEnabled {
            activePageContext = context
            return
        }
        guard case .player(let subjectID, _, _, _, _, _, _) = context else {
            activePageContext = context
            return
        }
        let matchesCurrent: Bool = {
            guard let activeConversationID else { return false }
            let existing = conversationPageContexts[activeConversationID] ?? activePageContext
            guard let existing else { return false }
            switch existing {
            case .player(let id, _, _, _, _, _, _):
                return id == subjectID
            case .subject(let id, _, _, _, _, _, _, _, _):
                return id == subjectID
            default:
                return false
            }
        }()
        if matchesCurrent, let activeConversationID {
            activePageContext = context
            conversationPageContexts[activeConversationID] = context
        } else {
            createNewConversation(context: context)
        }
    }

    /// Called when leaving the player: keeps the anime context for all player conversations
    /// belonging to this subject, downgraded to a detail-page subject context so no stale
    /// playback timestamp remains.
    public func leavePlayerConversation(
        subjectID: String,
        episodeSort: Double,
        fallbackContext: AIPageContext? = nil
    ) {
        if unifiedTimelineEnabled {
            if let ctx = activePageContext,
               case .player(let id, _, _, _, _, _, _) = ctx,
               id == subjectID {
                activePageContext = nil
            }
            if let activeConversationID,
               case .player(let id, _, _, _, _, _, _) = conversationPageContexts[activeConversationID],
               id == subjectID {
                conversationPageContexts.removeValue(forKey: activeConversationID)
            }
            return
        }

        let watchedBeforeCurrent = max(0, Int(episodeSort.rounded(.down)) - 1)
        func downgraded(for title: String) -> AIPageContext {
            if let fallbackContext {
                return fallbackContext
            }
            return .subject(
                id: subjectID,
                title: title,
                year: nil,
                rating: nil,
                watchedEpisodes: watchedBeforeCurrent,
                totalEpisodes: nil,
                furthestEpisode: watchedBeforeCurrent
            )
        }

        for (convID, stored) in conversationPageContexts {
            if case .player(let id, let title, _, _, _, _, _) = stored, id == subjectID {
                conversationPageContexts[convID] = downgraded(for: title)
            }
        }
        if let ctx = activePageContext,
           case .player(let id, let title, _, _, _, _, _) = ctx,
           id == subjectID {
            let next = downgraded(for: title)
            activePageContext = next
            if let activeConversationID {
                conversationPageContexts[activeConversationID] = next
            }
        }
    }

    /// Restores the active conversation's remembered page context after transient UI clears.
    /// In unified timeline mode, there is a single lifelong timeline so historical page contexts
    /// must never auto-resurrect after closing a contextual drawer/sheet or switching views.
    public func restoreActiveConversationContextIfNeeded() {
        guard !unifiedTimelineEnabled else { return }
        guard activePageContext == nil, let id = activeConversationID else { return }
        if let ctx = conversationPageContexts[id] {
            activePageContext = ctx
        }
    }

    public func selectConversation(_ id: String) {
        reloadForCurrentScopeIfNeeded()
        guard activeConversationID != id else { return }
        stopStreaming()
        messageLoadTask?.cancel()
        messageLoadTask = nil
        lastChatError = nil
        // Switching conversations must never leak a previous work's page context.
        activePageContext = conversationPageContexts[id]
        userDBProvider().flush()
        activeConversationID = id
        loadMessagesForConversation(conversationID: id, scope: currentScope())
        if let conv = conversations.first(where: { $0.id == id }),
           let pid = conv.personaID,
           personas.contains(where: { $0.id == pid }) {
            selectPersona(pid)
        }
    }

    @discardableResult
    public func renameConversation(_ id: String, title rawTitle: String) -> Bool {
        reloadForCurrentScopeIfNeeded()
        let normalized = rawTitle
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else { return false }
        guard let idx = conversations.firstIndex(where: { $0.id == id }) else { return false }
        let clamped = String(normalized.prefix(60))
        guard conversations[idx].title != clamped else { return true }
        conversations[idx].title = clamped
        persistConversation(conversations[idx], scope: currentScope())
        return true
    }

    public func deleteConversation(_ id: String) {
        reloadForCurrentScopeIfNeeded()
        if activeConversationID == id {
            stopStreaming()
            messageLoadTask?.cancel()
            messageLoadTask = nil
        }
        conversationPageContexts.removeValue(forKey: id)
        let scope = currentScope()
        userDBProvider().deleteAIConversation(id: id, scope: scope)
        conversations.removeAll { $0.id == id }
        if activeConversationID == id {
            lastChatError = nil
            if let next = conversations.first {
                activePageContext = conversationPageContexts[next.id]
                userDBProvider().flush()
                activeConversationID = next.id
                loadMessagesForConversation(conversationID: next.id, scope: scope)
                if let pid = next.personaID,
                   personas.contains(where: { $0.id == pid }) {
                    selectPersona(pid)
                }
            } else {
                activeConversationID = nil
                activePageContext = nil
                messages = []
            }
        }
    }

    public func clearAllConversations() {
        reloadForCurrentScopeIfNeeded()
        stopStreaming()
        messageLoadTask?.cancel()
        messageLoadTask = nil
        lastChatError = nil
        conversationPageContexts.removeAll()
        let scope = currentScope()
        let now = Date.now
        userDBProvider().deleteAllAIData(scope: scope)
        timelineClearedBefore = now
        defaults.set(now.timeIntervalSince1970, forKey: timelineClearedBeforeStorageKey(for: scope))
        conversations = []
        activeConversationID = nil
        activePageContext = nil
        messages = []
        emitSyncMutation(.timelineCleared(now))
    }

    // MARK: - Streaming Chat Execution with Multi-turn Tool Calling & Dual-Persona Tea Party

    public func sendMessage(
        _ rawText: String,
        displayText: String? = nil,
        pageContext: AIPageContext? = nil,
        imageAttachment: AIImageAttachment? = nil
    ) {
        reloadForCurrentScopeIfNeeded()
        let text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty || imageAttachment != nil else { return }
        guard isActiveProviderReady else {
            lastChatError = "尚未配置当前 AI 模型凭据，请先在「设置 → 看板娘」完成配置。"
            return
        }
        let effectiveText = text.isEmpty ? "帮我看看这张画面里的内容" : text

        if isStreaming {
            stopStreaming()
        }
        let scope = currentScope()
        if let existing = activeConversationID, conversations.contains(where: { $0.id == existing }) {
            hydratePendingMessageLoadIfNeeded(conversationID: existing, scope: scope)
        } else {
            messageLoadTask?.cancel()
            messageLoadTask = nil
        }

        if let pageContext {
            activePageContext = pageContext
        }

        lastChatError = nil
        let now = Date.now
        let persona = activePersona
        let effectiveContext = pageContext ?? activePageContext
        let meta = Self.contextMetadata(for: effectiveContext)

        let conversationID: String
        if unifiedTimelineEnabled {
            conversationID = ensureActiveTimelineConversationID(scope: scope, now: now)
            hydratePendingMessageLoadIfNeeded(conversationID: conversationID, scope: scope)
            insertAutomaticTopicDividerIfNeeded(
                conversationID: conversationID,
                scope: scope,
                effectiveContext: effectiveContext,
                now: now
            )
        } else if let existing = activeConversationID, conversations.contains(where: { $0.id == existing }) {
            conversationID = existing
        } else {
            let titleSource = displayText ?? effectiveText
            let newConv = AIConversationRecord(
                title: Self.deriveConversationTitle(from: titleSource),
                personaID: persona.id,
                createdAt: now,
                updatedAt: now
            )
            conversations.insert(newConv, at: 0)
            activeConversationID = newConv.id
            persistConversation(newConv, scope: scope)
            conversationID = newConv.id
        }
        if !unifiedTimelineEnabled, let activePageContext {
            conversationPageContexts[conversationID] = activePageContext
        }

        let userMessage = AIMessageRecord(
            conversationID: conversationID,
            role: .user,
            content: effectiveText,
            displayContent: displayText,
            personaID: persona.id,
            imageAttachment: imageAttachment,
            state: .completed,
            createdAt: now,
            contextSubjectID: meta.subjectID,
            contextEpisodeLabel: meta.episodeLabel,
            isPlayerMessage: meta.isPlayer ? true : nil
        )
        messages.append(userMessage)
        persistMessage(userMessage, scope: scope)
        touchConversation(id: conversationID, scope: scope, titleIfDefault: displayText ?? effectiveText, personaID: persona.id)

        startAssistantTurn(conversationID: conversationID, scope: scope, pageContext: effectiveContext)
    }

    public func retryLastMessage() {
        reloadForCurrentScopeIfNeeded()
        guard let conversationID = activeConversationID, !isStreaming else { return }
        let scope = currentScope()
        hydratePendingMessageLoadIfNeeded(conversationID: conversationID, scope: scope)
        guard messages.contains(where: { $0.role == .user }) else { return }
        guard isActiveProviderReady else {
            lastChatError = "尚未配置当前 AI 模型凭据，请先在「设置 → 看板娘」完成配置。"
            return
        }
        // Pop ALL trailing assistant bubbles (including Tea Party partner replies) from memory AND SQLite.
        while let last = messages.last, last.role == .assistant {
            let removed = messages.removeLast()
            userDBProvider().deleteAIMessage(id: removed.id, scope: scope)
        }
        // If a stray context-breaking divider sits at the very tail with no user turn after it,
        // pop it so we don't dispatch an empty `workingMessages` array to the provider.
        while let last = messages.last, last.breaksModelContext {
            let removed = messages.removeLast()
            userDBProvider().deleteAIMessage(id: removed.id, scope: scope)
            emitSyncMutation(.messageDeleted(removed.id))
        }
        let activeSliceAfterReset: ArraySlice<AIMessageRecord> = {
            if let lastReset = messages.lastIndex(where: { $0.breaksModelContext }) {
                return messages[(lastReset + 1)...]
            }
            return messages[...]
        }()
        guard activeSliceAfterReset.contains(where: { $0.role == .user }) else { return }
        lastChatError = nil
        startAssistantTurn(conversationID: conversationID, scope: scope, pageContext: activePageContext)
    }

    public func stopStreaming() {
        guard isStreaming || streamingTask != nil else { return }
        // Commit any buffered streaming deltas before invalidating the generation so
        // manual stops never drop the last few characters.
        flushPendingStreamBuffers()
        let collectedForCancelledTurn = pendingCollectedCards
        let collectedOwnerMessageID = pendingStreamMessageID
        clearPendingStreamState()

        streamingGeneration &+= 1
        streamingTask?.cancel()
        streamingTask = nil
        isStreaming = false
        activeToolStatus = nil

        // Persist under the scope that owns the in-flight stream, never the current account.
        let ownerScope = streamingScope ?? currentScope()
        streamingScope = nil
        streamingConversationID = nil
        if let idx = messages.indices.last,
           messages[idx].role == .assistant,
           messages[idx].state == .streaming {
            let trimmedText = messages[idx].content.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedText.isEmpty || !messages[idx].richCards.isEmpty {
                if !trimmedText.isEmpty,
                   messages[idx].richCards.isEmpty,
                   messages[idx].id == collectedOwnerMessageID,
                   !collectedForCancelledTurn.isEmpty {
                    messages[idx].richCards = Self.selectRelevantCards(
                        collectedForCancelledTurn,
                        replyText: messages[idx].content,
                        limit: 10
                    )
                }
                messages[idx].state = .cancelled
                persistMessage(messages[idx], scope: ownerScope)
            } else {
                // Never persist an empty ghost bubble (e.g. stopped during thinking/tool phase).
                let emptyBubble = messages.remove(at: idx)
                userDBProvider().deleteAIMessage(id: emptyBubble.id, scope: ownerScope)
            }
        }
    }

    private func clearPendingStreamState() {
        pendingStreamFlushTask?.cancel()
        pendingStreamFlushTask = nil
        pendingStreamMessageID = nil
        pendingStreamText.removeAll(keepingCapacity: false)
        pendingStreamReasoning.removeAll(keepingCapacity: false)
        pendingStreamNeedsSeparator = false
        pendingStreamNeedsReasoningSeparator = false
        pendingCollectedCards.removeAll(keepingCapacity: false)
        activeStream.reset()
    }

    private func resetPendingDeltaStrings() {
        pendingStreamText.removeAll(keepingCapacity: true)
        pendingStreamReasoning.removeAll(keepingCapacity: true)
        pendingStreamNeedsSeparator = false
        pendingStreamNeedsReasoningSeparator = false
    }

    private func enqueueStreamDelta(
        messageID: String,
        conversationID: String,
        generation: Int,
        textDelta: String? = nil,
        reasoningDelta: String? = nil,
        needsRoundSeparator: Bool = false,
        needsReasoningSeparator: Bool = false
    ) {
        if pendingStreamMessageID != messageID {
            flushPendingStreamBuffers(commitToMessages: true)
            pendingStreamMessageID = messageID
            activeStream.begin(messageID: messageID)
        }
        var shouldFlushImmediately = false
        if let reasoningDelta, !reasoningDelta.isEmpty {
            if needsReasoningSeparator && pendingStreamReasoning.isEmpty {
                pendingStreamNeedsReasoningSeparator = true
            }
            if activeStream.reasoningContent.isEmpty && pendingStreamReasoning.isEmpty {
                shouldFlushImmediately = true
            }
            pendingStreamReasoning += reasoningDelta
        }
        if let textDelta, !textDelta.isEmpty {
            if needsRoundSeparator && pendingStreamText.isEmpty {
                pendingStreamNeedsSeparator = true
            }
            if activeStream.content.isEmpty && pendingStreamText.isEmpty {
                shouldFlushImmediately = true
            }
            pendingStreamText += textDelta
        }

        let elapsed = ContinuousClock.now - pendingStreamLastFlush
        if shouldFlushImmediately || elapsed >= .milliseconds(66) {
            flushPendingStreamBuffers(
                expectedGeneration: generation,
                expectedConversationID: conversationID,
                commitToMessages: false
            )
            return
        }

        if pendingStreamFlushTask == nil {
            pendingStreamFlushTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(66))
                guard let self, !Task.isCancelled else { return }
                self.flushPendingStreamBuffers(
                    expectedGeneration: generation,
                    expectedConversationID: conversationID,
                    commitToMessages: false
                )
            }
        }
    }

    private func flushPendingStreamBuffers(
        expectedGeneration: Int? = nil,
        expectedConversationID: String? = nil,
        commitToMessages: Bool = true
    ) {
        pendingStreamFlushTask?.cancel()
        pendingStreamFlushTask = nil
        guard let messageID = pendingStreamMessageID else {
            resetPendingDeltaStrings()
            return
        }
        if let expectedGeneration, expectedGeneration != streamingGeneration {
            resetPendingDeltaStrings()
            return
        }
        if let expectedConversationID, expectedConversationID != activeConversationID {
            resetPendingDeltaStrings()
            return
        }

        let hasPendingReasoning = !pendingStreamReasoning.isEmpty
        let hasPendingText = !pendingStreamText.isEmpty
        if !hasPendingReasoning && !hasPendingText && !commitToMessages {
            return
        }

        if activeStream.messageID != messageID {
            activeStream.begin(messageID: messageID)
            if let idx = messages.firstIndex(where: { $0.id == messageID }) {
                activeStream.content = messages[idx].content
                activeStream.reasoningContent = messages[idx].reasoningContent ?? ""
                activeStream.toolStatusNotes = messages[idx].toolStatusNotes
            }
        }

        let wasReasoningEmpty = activeStream.reasoningContent.isEmpty
        let wasTextEmpty = activeStream.content.isEmpty

        if hasPendingReasoning {
            if pendingStreamNeedsReasoningSeparator {
                activeStream.reasoningContent += "\n\n"
                pendingStreamNeedsReasoningSeparator = false
            }
            activeStream.reasoningContent += pendingStreamReasoning
            pendingStreamReasoning.removeAll(keepingCapacity: true)
            activeStream.reasoningUpdateTick &+= 1
        }
        if hasPendingText {
            if pendingStreamNeedsSeparator {
                activeStream.content += "\n\n"
                pendingStreamNeedsSeparator = false
            }
            activeStream.content += pendingStreamText
            pendingStreamText.removeAll(keepingCapacity: true)
            activeStream.textUpdateTick &+= 1
        }
        if hasPendingReasoning || hasPendingText {
            pendingStreamLastFlush = .now
        }

        // Sync back into `messages` only on first appearance of reasoning/content or explicit
        // lifecycle commit boundaries (round end, stop, error, completion) so SwiftUI never
        // re-diffs all historical rows at 15-20Hz during streaming.
        let shouldSyncFirstAppearance = (hasPendingReasoning && wasReasoningEmpty) || (hasPendingText && wasTextEmpty)
        guard commitToMessages || shouldSyncFirstAppearance else { return }
        guard let idx = messages.firstIndex(where: { $0.id == messageID }) else {
            resetPendingDeltaStrings()
            return
        }

        if !activeStream.reasoningContent.isEmpty,
           messages[idx].reasoningContent != activeStream.reasoningContent {
            messages[idx].reasoningContent = activeStream.reasoningContent
        }
        if messages[idx].content != activeStream.content {
            messages[idx].content = activeStream.content
        }
    }

    private func startAssistantTurn(
        conversationID: String,
        scope: String,
        pageContext: AIPageContext?
    ) {
        let profile = activeProfile
        let key = apiKey(for: profile)
        let effectivePersona = activePersona

        let tools: [AIToolDefinition] = (profile.providerKind != .appleFoundation && profile.currentModelDescriptor.supportsToolCalling)
            ? (toolExecutor?.availableTools() ?? [])
            : []

        let latestUserQuery = messages.last(where: { $0.role == .user && !$0.isTopicDivider })?.visibleText ?? ""
        let systemPrompt = effectivePersona.buildSystemPrompt(
            pageContext: pageContext,
            memories: memories,
            allowProgressContext: allowProgressContext,
            supportsToolCalling: !tools.isEmpty,
            userQuery: latestUserQuery
        )

        let maxHistoryChars = profile.providerKind == .appleFoundation ? 3_200 : 24_000
        var workingMessages = Self.buildWorkingMessages(
            from: messages,
            maxHistoryCharacters: maxHistoryChars,
            personaName: { [personas] id in
                guard let id else { return "" }
                return personas.first(where: { $0.id == id })?.name ?? ""
            }
        )

        let hasLiveVisionImage = workingMessages.contains { msg in
            msg.allImageAttachments.contains { !$0.base64Data.isEmpty }
        }
        let effectiveModelID: String = {
            if profile.providerKind == .deepseek,
               hasLiveVisionImage,
               !profile.currentModelDescriptor.supportsVision {
                return "deepseek-flash"
            }
            return profile.modelID
        }()

        let assistantID = UUID().uuidString
        let turnMeta = Self.contextMetadata(for: pageContext)
        let placeholder = AIMessageRecord(
            id: assistantID,
            conversationID: conversationID,
            role: .assistant,
            content: "",
            reasoningContent: nil,
            modelID: effectiveModelID,
            providerKind: profile.providerKind,
            personaID: effectivePersona.id,
            toolStatusNotes: [],
            toolTraces: [],
            richCards: [],
            state: .streaming,
            createdAt: .now,
            contextSubjectID: turnMeta.subjectID,
            contextEpisodeLabel: turnMeta.episodeLabel,
            isPlayerMessage: turnMeta.isPlayer ? true : nil
        )
        messages.append(placeholder)

        streamingGeneration &+= 1
        let gen = streamingGeneration
        clearPendingStreamState()
        pendingStreamMessageID = assistantID
        pendingStreamLastFlush = .now
        activeStream.begin(messageID: assistantID)
        streamingScope = scope
        streamingConversationID = conversationID
        isStreaming = true
        activeToolStatus = nil

        streamingTask = Task { [weak self] in
            guard let self else { return }
            var currentTargetMsgID = assistantID
            var collectedCards: [(round: Int, card: AIRichCard)] = []
            var toolTraces: [AIToolTraceRecord] = []
            var totalInputTokens = 0
            var totalOutputTokens = 0
            var hasUsage = false
            do {
                var toolCallCache: [String: AIToolExecutionOutput] = [:]
                var toolNotes: [String] = []
                var hasToolHistory = false
                var clearedFillerText: String?
                var memoryWritesThisTurn = 0

                for round in 0..<Self.maxToolRounds {
                    try Task.checkCancellation()
                    let isFinalRound = round == Self.maxToolRounds - 1
                    let roundSystemPrompt = isFinalRound && hasToolHistory
                        ? systemPrompt + "\n【系统提示】工具信息已收集完毕，本轮禁止再调用工具或输出任何工具调用标签（包括 DSML/XML/JSON 调用块），请直接用自然语言整合以上工具结果完整回复用户。"
                        : systemPrompt
                    // Keep `tools` present whenever tool_use/tool_result history exists (DeepSeek, OpenAI,
                    // Anthropic & Gemini all expect consistent tool schemas across a tool loop) and use
                    // `toolChoice: "none"` on the final synthesis round.
                    let roundTools: [AIToolDefinition] = {
                        if !isFinalRound { return tools }
                        return hasToolHistory ? tools : []
                    }()
                    let roundToolChoice: String? = (isFinalRound && hasToolHistory && !roundTools.isEmpty) ? "none" : nil

                    var activeTurnProfile = profile
                    var activeTurnKey = key
                    var usedFallbackThisTurn = false
                    func buildRequest(for p: AIProviderProfile, apiKey k: String?) -> AICompletionRequest {
                        AICompletionRequest(
                            profile: p,
                            apiKey: k,
                            systemPrompt: roundSystemPrompt,
                            messages: workingMessages,
                            thinkingEnabled: p.thinkingEnabled,
                            tools: roundTools,
                            toolChoice: roundToolChoice
                        )
                    }

                    var roundText = ""
                    var roundReasoning = ""
                    var roundReasoningSignature: String?
                    var roundReasoningBlocks: [AIReasoningBlock] = []
                    var roundRedactedReasoning: [String] = []
                    var roundToolCalls: [AIToolCall] = []
                    let previousDisplayed = self.activeStream.messageID == assistantID
                        ? self.activeStream.content
                        : (self.messages.first(where: { $0.id == assistantID })?.content ?? "")
                    let previousReasoning = self.activeStream.messageID == assistantID
                        ? self.activeStream.reasoningContent
                        : (self.messages.first(where: { $0.id == assistantID })?.reasoningContent ?? "")
                    var needsRoundSeparator = round > 0
                        && !previousDisplayed.isEmpty
                        && !previousDisplayed.hasSuffix("\n")
                    var needsReasoningSeparator = round > 0
                        && !previousReasoning.isEmpty
                        && !previousReasoning.hasSuffix("\n")

                    @MainActor
                    func consumeStream(request: AICompletionRequest) async throws {
                        for try await event in self.client.streamCompletion(request) {
                            guard gen == self.streamingGeneration,
                                  self.activeConversationID == conversationID else { return }
                            guard self.messages.contains(where: { $0.id == assistantID }) else { return }

                            switch event {
                            case .reasoningDelta(let delta):
                                if !delta.isEmpty {
                                    let sep = needsReasoningSeparator
                                    needsReasoningSeparator = false
                                    roundReasoning += delta
                                    self.enqueueStreamDelta(
                                        messageID: assistantID,
                                        conversationID: conversationID,
                                        generation: gen,
                                        reasoningDelta: delta,
                                        needsReasoningSeparator: sep
                                    )
                                }
                            case .reasoningSignature(let sig):
                                roundReasoningSignature = (roundReasoningSignature ?? "") + sig
                            case .reasoningBlock(let block):
                                roundReasoningBlocks.append(block)
                            case .redactedReasoning(let data):
                                roundRedactedReasoning.append(data)
                            case .textDelta(let delta):
                                if !delta.isEmpty {
                                    let sep = needsRoundSeparator
                                    needsRoundSeparator = false
                                    roundText += delta
                                    self.enqueueStreamDelta(
                                        messageID: assistantID,
                                        conversationID: conversationID,
                                        generation: gen,
                                        textDelta: delta,
                                        needsRoundSeparator: sep
                                    )
                                }
                            case .toolCall(let call):
                                roundToolCalls.append(call)
                            case .usage(let usage):
                                hasUsage = true
                                totalInputTokens += max(0, usage.inputTokens)
                                totalOutputTokens += max(0, usage.outputTokens)
                            case .finished:
                                break
                            }
                        }
                    }

                    do {
                        try await consumeStream(request: buildRequest(for: activeTurnProfile, apiKey: activeTurnKey))
                    } catch {
                        let isRecoverable: Bool = {
                            if let aiErr = error as? AIError {
                                switch aiErr {
                                case .httpStatus(let code, _):
                                    return code == 429 || (500...599).contains(code)
                                case .networkFailure, .providerUnavailable:
                                    return true
                                default:
                                    return false
                                }
                            }
                            return false
                        }()
                        if round == 0,
                           roundText.isEmpty,
                           roundToolCalls.isEmpty,
                           !usedFallbackThisTurn,
                           isRecoverable,
                           let fallback = self.resolvedFallbackProfileIfDistinct() {
                            usedFallbackThisTurn = true
                            activeTurnProfile = fallback.profile
                            activeTurnKey = fallback.apiKey
                            let note = "主模型暂不可用，已自动切换备用模型（\(fallback.profile.modelID)）"
                            toolNotes.append(note)
                            toolTraces.append(AIToolTraceRecord(
                                toolName: "model_fallback",
                                label: "故障自动切换备用模型",
                                summaryNote: note,
                                status: .succeeded
                            ))
                            if let idx = self.messages.firstIndex(where: { $0.id == assistantID }) {
                                self.messages[idx].modelID = fallback.profile.modelID
                                self.messages[idx].providerKind = fallback.profile.providerKind
                            }
                            try await consumeStream(request: buildRequest(for: activeTurnProfile, apiKey: activeTurnKey))
                        } else {
                            throw error
                        }
                    }

                    self.flushPendingStreamBuffers(expectedGeneration: gen, expectedConversationID: conversationID)
                    guard gen == self.streamingGeneration else { return }

                    if roundToolCalls.isEmpty || self.toolExecutor == nil || isFinalRound {
                        // Final round (or no tool calls): this round's text is the real answer.
                        break
                    }

                    // Track a short transitional filler (<=80 chars) to replace with the final
                    // answer, but NEVER wipe an earlier round's substantive prose (>80 chars).
                    let trimmedPreTool = roundText.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmedPreTool.isEmpty && trimmedPreTool.count <= 80 {
                        if let idx = self.messages.firstIndex(where: { $0.id == assistantID }) {
                            let existing = self.messages[idx].content
                            if !existing.isEmpty, existing.hasSuffix(roundText) {
                                clearedFillerText = roundText
                                var trimmed = String(existing.dropLast(roundText.count))
                                while trimmed.hasSuffix("\n") {
                                    trimmed.removeLast()
                                }
                                self.messages[idx].content = trimmed
                                if self.activeStream.messageID == assistantID {
                                    self.activeStream.content = trimmed
                                    self.activeStream.textUpdateTick &+= 1
                                }
                            }
                        }
                    }

                    hasToolHistory = true
                    // Preserve `roundReasoning` (+ per-block signatures) so DeepSeek/Anthropic/Gemini
                    // thinking multi-turn tool loops stay valid (no HTTP 400).
                    workingMessages.append(
                        AIChatInputMessage(
                            role: .assistant,
                            text: roundText,
                            reasoningContent: roundReasoning.isEmpty ? nil : roundReasoning,
                            reasoningSignature: roundReasoningSignature,
                            reasoningBlocks: roundReasoningBlocks,
                            redactedReasoningData: roundRedactedReasoning,
                            toolCalls: roundToolCalls
                        )
                    )

                    let uniqueToolNames = Set(roundToolCalls.map(\.name))
                    let toolStatus: String
                    if uniqueToolNames.count == 1, let toolName = uniqueToolNames.first {
                        toolStatus = Self.friendlyToolStatus(for: toolName)
                    } else {
                        toolStatus = "正在查阅站内相关资料…"
                    }
                    self.activeToolStatus = toolStatus
                    if self.activeStream.messageID == assistantID {
                        self.activeStream.activeToolStatus = toolStatus
                    }

                    // Execute parallel tool calls under structured concurrency so cancelling
                    // `streamingTask` immediately cancels every in-flight tool and prevents
                    // cross-account writes after a scope switch. Deduplicate identical read-only
                    // tool calls already executed in an earlier round of this turn.
                    let allowLibrary = self.allowLibraryContext
                    let allowProgress = self.allowProgressContext
                    var callsToRun: [AIToolCall] = []
                    var cachedByCallID: [String: AIToolExecutionOutput] = [:]
                    var inRoundSeenKeys = Set<String>()
                    for call in roundToolCalls {
                        if call.name == "save_user_memory" {
                            if memoryWritesThisTurn >= 2 {
                                cachedByCallID[call.id] = AIToolExecutionOutput(
                                    toolCallID: call.id,
                                    toolName: call.name,
                                    content: #"{"skipped":true,"reason":"memory_write_limit_reached","hint":"单轮最多保存 2 条长期记忆，请合并后再记录。"}"#,
                                    summaryNote: nil,
                                    cards: []
                                )
                                continue
                            }
                            memoryWritesThisTurn += 1
                            callsToRun.append(call)
                            continue
                        }
                        let cacheKey = Self.canonicalToolCallKey(name: call.name, argumentsJSON: call.argumentsJSON)
                        if let cached = toolCallCache[cacheKey] {
                            cachedByCallID[call.id] = AIToolExecutionOutput(
                                toolCallID: call.id,
                                toolName: call.name,
                                content: cached.content,
                                summaryNote: nil,
                                cards: []
                            )
                        } else if !inRoundSeenKeys.insert(cacheKey).inserted {
                            // Duplicate identical call emitted twice in the same round: run once and reuse below.
                            continue
                        } else {
                            callsToRun.append(call)
                        }
                    }

                    let executedResults = await self.executeToolCallsConcurrently(
                        callsToRun,
                        allowLibrary: allowLibrary,
                        allowProgress: allowProgress,
                        scope: scope
                    )
                    try Task.checkCancellation()
                    guard gen == self.streamingGeneration else { return }

                    var executedByKey: [String: AIToolExecutionOutput] = [:]
                    for (call, result) in zip(callsToRun, executedResults) {
                        let output = result.output
                        let traceStatus = Self.classifyToolTraceStatus(output: output)
                        toolTraces.append(AIToolTraceRecord(
                            id: call.id,
                            toolName: call.name,
                            label: Self.friendlyToolStatus(for: call.name),
                            summaryNote: output.summaryNote,
                            status: traceStatus,
                            durationMs: result.durationMs
                        ))
                        if call.name != "save_user_memory" {
                            let skipCache = call.name == "web_search" && traceStatus != .succeeded
                            let cacheKey = Self.canonicalToolCallKey(name: call.name, argumentsJSON: call.argumentsJSON)
                            if !skipCache {
                                toolCallCache[cacheKey] = output
                            }
                            executedByKey[cacheKey] = output
                        }
                    }

                    let executedByID = Dictionary(uniqueKeysWithValues: executedResults.map { ($0.output.toolCallID, $0.output) })
                    let outputs: [AIToolExecutionOutput] = roundToolCalls.compactMap { call in
                        if let cached = cachedByCallID[call.id] { return cached }
                        if let ran = executedByID[call.id] { return ran }
                        let cacheKey = Self.canonicalToolCallKey(name: call.name, argumentsJSON: call.argumentsJSON)
                        if let shared = executedByKey[cacheKey] {
                            return AIToolExecutionOutput(
                                toolCallID: call.id,
                                toolName: call.name,
                                content: shared.content,
                                summaryNote: nil,
                                cards: []
                            )
                        }
                        return nil
                    }

                    self.activeToolStatus = nil
                    if self.activeStream.messageID == assistantID {
                        self.activeStream.activeToolStatus = nil
                    }
                    for output in outputs {
                        if let note = output.summaryNote, !note.isEmpty {
                            toolNotes.append(note)
                        }
                        // Append every round's cards without pre-dropping duplicate IDs so
                        // `selectRelevantCards` can upgrade earlier exploratory `.search`/`.credit`
                        // cards when a later round returns authoritative `.detail`/profile data.
                        for card in output.cards {
                            collectedCards.append((round: round, card: card))
                        }
                        workingMessages.append(
                            AIChatInputMessage(
                                role: .tool,
                                text: output.content,
                                toolCallID: output.toolCallID,
                                toolName: output.toolName
                            )
                        )
                    }
                    self.pendingCollectedCards = collectedCards
                    if self.activeStream.messageID == assistantID {
                        self.activeStream.toolStatusNotes = toolNotes
                        self.activeStream.toolTraces = toolTraces
                    }
                    if let idx = self.messages.firstIndex(where: { $0.id == assistantID }) {
                        // Stage rich cards until the written reply finishes so anime cards never
                        // pop in ahead of the assistant's text or jump while text streams above them.
                        self.messages[idx].toolStatusNotes = toolNotes
                        self.messages[idx].toolTraces = toolTraces
                    }
                }

                self.flushPendingStreamBuffers(expectedGeneration: gen, expectedConversationID: conversationID)
                guard gen == self.streamingGeneration else { return }

                // If the model spent its final round emitting only leaked internal tool markup
                // (e.g. DeepSeek DSML) after collecting valid tool results, run one clean no-tool
                // synthesis fallback so the user receives a natural-language answer instead of
                // empty/XML failure.
                if hasToolHistory,
                   let idx = self.messages.firstIndex(where: { $0.id == assistantID }) {
                    let sanitized = AIProtocolMarkupSanitizer.stripInternalToolMarkup(self.messages[idx].content)
                    if sanitized != self.messages[idx].content {
                        self.messages[idx].content = sanitized
                        if self.activeStream.messageID == assistantID {
                            self.activeStream.content = sanitized
                            self.activeStream.textUpdateTick &+= 1
                        }
                    }
                    if sanitized.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        let toolDigest = workingMessages
                            .filter { $0.role == .tool }
                            .suffix(6)
                            .map { msg -> String in
                                let name = msg.toolName ?? "tool"
                                return "[\(name)] \(String(msg.text.prefix(1_200)))"
                            }
                            .joined(separator: "\n")
                        var fallbackMessages = workingMessages.filter { $0.role != .tool && $0.toolCalls.isEmpty }
                        if !toolDigest.isEmpty {
                            fallbackMessages.append(
                                AIChatInputMessage(
                                    role: .user,
                                    text: "【站内与联网工具已返回以下核实结果，工具调用已全部结束，禁止输出任何工具调用代码或 DSML 标签】\n\(toolDigest)\n\n请直接基于以上信息用自然语言回答用户刚才的问题。"
                                )
                            )
                        }
                        if !fallbackMessages.isEmpty {
                            let fallbackRequest = AICompletionRequest(
                                profile: profile,
                                apiKey: key,
                                systemPrompt: systemPrompt + "\n【系统提示】请直接用自然语言总结回复，严禁输出任何工具调用或 XML/DSML 标签。",
                                messages: fallbackMessages,
                                thinkingEnabled: false,
                                tools: [],
                                toolChoice: nil
                            )
                            for try await event in self.client.streamCompletion(fallbackRequest) {
                                guard gen == self.streamingGeneration,
                                      self.activeConversationID == conversationID else { return }
                                switch event {
                                case .textDelta(let delta) where !delta.isEmpty:
                                    self.enqueueStreamDelta(
                                        messageID: assistantID,
                                        conversationID: conversationID,
                                        generation: gen,
                                        textDelta: delta,
                                        needsRoundSeparator: false
                                    )
                                case .usage(let usage):
                                    hasUsage = true
                                    totalInputTokens += max(0, usage.inputTokens)
                                    totalOutputTokens += max(0, usage.outputTokens)
                                default:
                                    break
                                }
                            }
                            self.flushPendingStreamBuffers(expectedGeneration: gen, expectedConversationID: conversationID)
                            guard gen == self.streamingGeneration else { return }
                        }
                    }
                }

                let turnUsage: AIUsage? = hasUsage
                    ? AIUsage(inputTokens: totalInputTokens, outputTokens: totalOutputTokens)
                    : nil

                var primaryReplyText = ""
                if let idx = self.messages.firstIndex(where: { $0.id == assistantID }) {
                    var content = AIProtocolMarkupSanitizer.stripInternalToolMarkup(self.messages[idx].content)
                    if content != self.messages[idx].content {
                        self.messages[idx].content = content
                    }
                    // If the model only emitted transitional filler before tools and never produced
                    // a final synthesis text, restore the filler rather than showing an empty bubble.
                    if content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                       let filler = clearedFillerText, !filler.isEmpty {
                        content = filler
                        self.messages[idx].content = filler
                    }
                    let trimmedReply = content.trimmingCharacters(in: .whitespacesAndNewlines)
                    let curatedCards = Self.selectRelevantCards(collectedCards, replyText: content, limit: 10)
                    if trimmedReply.isEmpty {
                        // Never leave a blank `.completed` bubble: surface as failed so Retry is offered,
                        // while preserving any verified tool cards (e.g. Source Doctor / candidates).
                        let failure = AIError.emptyResponse.localizedDescription
                        self.messages[idx].state = .failed(failure)
                        self.messages[idx].toolStatusNotes = toolNotes
                        self.messages[idx].toolTraces = toolTraces
                        self.messages[idx].usage = turnUsage
                        self.messages[idx].richCards = curatedCards
                        self.lastChatError = failure
                        self.persistMessage(self.messages[idx], scope: scope)
                        self.clearPendingStreamState()
                        self.isStreaming = false
                        self.activeToolStatus = nil
                        self.streamingTask = nil
                        self.streamingScope = nil
                        self.streamingConversationID = nil
                        return
                    }
                    primaryReplyText = content
                    self.messages[idx].state = .completed
                    self.messages[idx].toolStatusNotes = toolNotes
                    self.messages[idx].toolTraces = toolTraces
                    self.messages[idx].usage = turnUsage
                    self.messages[idx].richCards = curatedCards
                    self.recordUsage(
                        category: .chat,
                        inputTokens: turnUsage?.inputTokens ?? max(1, latestUserQuery.count / 2),
                        outputTokens: turnUsage?.outputTokens ?? max(1, content.count / 2)
                    )
                    self.pendingCollectedCards.removeAll(keepingCapacity: false)
                    self.persistMessage(self.messages[idx], scope: scope)
                    self.touchConversation(id: conversationID, scope: scope, titleIfDefault: nil, personaID: effectivePersona.id)
                }

                // Dual-Persona Tea Party: invite the 2nd contracted persona to chime in!
                if let partnerID = self.teaPartySecondPersonaID,
                   partnerID != effectivePersona.id,
                   let partner = self.personas.first(where: { $0.id == partnerID }),
                   !primaryReplyText.isEmpty {
                    let partnerMsgID = UUID().uuidString
                    currentTargetMsgID = partnerMsgID
                    self.pendingStreamMessageID = partnerMsgID
                    self.pendingStreamLastFlush = .now
                    self.activeStream.begin(messageID: partnerMsgID)
                    let partnerPlaceholder = AIMessageRecord(
                        id: partnerMsgID,
                        conversationID: conversationID,
                        role: .assistant,
                        content: "",
                        modelID: effectiveModelID,
                        providerKind: profile.providerKind,
                        personaID: partner.id,
                        state: .streaming,
                        createdAt: .now,
                        contextSubjectID: turnMeta.subjectID,
                        contextEpisodeLabel: turnMeta.episodeLabel,
                        isPlayerMessage: turnMeta.isPlayer ? true : nil
                    )
                    self.messages.append(partnerPlaceholder)

                    let teaPrompt = partner.buildSystemPrompt(
                        pageContext: pageContext,
                        memories: self.memories,
                        allowProgressContext: self.allowProgressContext,
                        supportsToolCalling: false
                    ) + "\n【双角色茶话会模式】刚才「\(effectivePersona.name)」已经回复了用户。请你以「\(partner.name)」的口吻自然接话、吐槽或补充不同视角，保持简短有趣（2-4 句话），不要重复对方已经说过的信息。"
                    // Exclude the primary persona's just-finished reply (`assistantID`) from the
                    // partner's `assistant` history so the partner never mistakes it for its own
                    // prior turn; instead pass the primary reply (with card anchors) via the
                    // dedicated Tea Party handoff prompt.
                    let primaryHistorySummary = self.messages
                        .first(where: { $0.id == assistantID })
                        .map(Self.assistantHistoryTextWithCards(for:)) ?? primaryReplyText
                    let partnerHistorySource = self.messages.filter { $0.id != partnerMsgID && $0.id != assistantID }
                    let cleanHistory = Self.buildWorkingMessages(
                        from: partnerHistorySource,
                        maxHistoryCharacters: maxHistoryChars,
                        personaName: { [personas = self.personas] id in
                            guard let id else { return "" }
                            return personas.first(where: { $0.id == id })?.name ?? ""
                        }
                    )
                    let partnerMessages = Self.buildTeaPartyPartnerMessages(
                        workingMessages: cleanHistory,
                        primaryPersonaName: effectivePersona.name,
                        primaryReplyText: primaryHistorySummary,
                        partnerName: partner.name
                    )
                    let partnerReq = AICompletionRequest(
                        profile: profile,
                        apiKey: key,
                        systemPrompt: teaPrompt,
                        messages: partnerMessages,
                        thinkingEnabled: false,
                        tools: [],
                        webSearchEnabled: false
                    )
                    var partnerUsage: AIUsage?
                    for try await event in self.client.streamCompletion(partnerReq) {
                        guard gen == self.streamingGeneration,
                              self.activeConversationID == conversationID else { return }
                        guard self.messages.contains(where: { $0.id == partnerMsgID }) else { return }
                        switch event {
                        case .textDelta(let delta) where !delta.isEmpty:
                            self.enqueueStreamDelta(
                                messageID: partnerMsgID,
                                conversationID: conversationID,
                                generation: gen,
                                textDelta: delta
                            )
                        case .usage(let u):
                            partnerUsage = AIUsage(
                                inputTokens: (partnerUsage?.inputTokens ?? 0) + max(0, u.inputTokens),
                                outputTokens: (partnerUsage?.outputTokens ?? 0) + max(0, u.outputTokens)
                            )
                        default:
                            break
                        }
                    }
                    self.flushPendingStreamBuffers(expectedGeneration: gen, expectedConversationID: conversationID)
                    // Re-check generation BEFORE persisting to avoid a stale write race.
                    guard gen == self.streamingGeneration else { return }
                    if let pidx = self.messages.firstIndex(where: { $0.id == partnerMsgID }) {
                        let trimmedPartner = self.messages[pidx].content.trimmingCharacters(in: .whitespacesAndNewlines)
                        if trimmedPartner.isEmpty {
                            self.messages.remove(at: pidx)
                        } else {
                            self.messages[pidx].state = .completed
                            self.messages[pidx].usage = partnerUsage
                            self.persistMessage(self.messages[pidx], scope: scope)
                        }
                    }
                }

                guard gen == self.streamingGeneration else { return }
                self.clearPendingStreamState()
                self.isStreaming = false
                self.activeToolStatus = nil
                self.streamingTask = nil
                self.streamingScope = nil
                self.streamingConversationID = nil
            } catch let error as AIError where error == .cancelled {
                self.flushPendingStreamBuffers(expectedGeneration: gen, expectedConversationID: conversationID)
                guard gen == self.streamingGeneration else { return }
                self.clearPendingStreamState()
                self.isStreaming = false
                self.activeToolStatus = nil
                self.streamingTask = nil
                self.streamingScope = nil
                self.streamingConversationID = nil
                if let idx = self.messages.firstIndex(where: { $0.id == currentTargetMsgID }) {
                    let trimmedText = self.messages[idx].content.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmedText.isEmpty || !self.messages[idx].richCards.isEmpty {
                        if !trimmedText.isEmpty,
                           self.messages[idx].richCards.isEmpty,
                           currentTargetMsgID == assistantID,
                           !collectedCards.isEmpty {
                            self.messages[idx].richCards = Self.selectRelevantCards(
                                collectedCards,
                                replyText: self.messages[idx].content,
                                limit: 10
                            )
                        }
                        if currentTargetMsgID == assistantID {
                            self.messages[idx].toolTraces = toolTraces
                            if hasUsage {
                                self.messages[idx].usage = AIUsage(inputTokens: totalInputTokens, outputTokens: totalOutputTokens)
                            }
                        }
                        self.messages[idx].state = .cancelled
                        self.persistMessage(self.messages[idx], scope: scope)
                    } else {
                        let emptyBubble = self.messages.remove(at: idx)
                        self.userDBProvider().deleteAIMessage(id: emptyBubble.id, scope: scope)
                    }
                }
            } catch {
                self.flushPendingStreamBuffers(expectedGeneration: gen, expectedConversationID: conversationID)
                guard gen == self.streamingGeneration else { return }
                self.clearPendingStreamState()
                self.isStreaming = false
                self.activeToolStatus = nil
                self.streamingTask = nil
                self.streamingScope = nil
                self.streamingConversationID = nil
                let message = error.localizedDescription
                self.lastChatError = message
                if let idx = self.messages.firstIndex(where: { $0.id == currentTargetMsgID }) {
                    if currentTargetMsgID == assistantID {
                        if self.messages[idx].richCards.isEmpty, !collectedCards.isEmpty {
                            self.messages[idx].richCards = Self.selectRelevantCards(
                                collectedCards,
                                replyText: self.messages[idx].content,
                                limit: 10
                            )
                        }
                        self.messages[idx].toolTraces = toolTraces
                        if hasUsage {
                            self.messages[idx].usage = AIUsage(inputTokens: totalInputTokens, outputTokens: totalOutputTokens)
                        }
                    }
                    self.messages[idx].state = .failed(message)
                    self.persistMessage(self.messages[idx], scope: scope)
                }
            }
        }
    }

    /// Builds the provider history with recent images retained, duplicate-role turns merged
    /// without dropping images, and an overall character budget so long chats never blow
    /// small context windows.
    public static func buildWorkingMessages(
        from messages: [AIMessageRecord],
        maxHistoryCharacters: Int,
        personaName: (String?) -> String = { _ in "" }
    ) -> [AIChatInputMessage] {
        // Soft topic dividers truncate prior LLM context while preserving full visible history.
        let activeSlice: [AIMessageRecord]
        if let lastResetIndex = messages.lastIndex(where: { $0.breaksModelContext }) {
            activeSlice = Array(messages[(lastResetIndex + 1)...])
        } else {
            activeSlice = messages
        }
        let eligibleHistory = activeSlice.filter { msg in
            guard msg.role == .user || msg.role == .assistant else { return false }
            if msg.role == .assistant {
                if case .failed = msg.state { return false }
                if msg.state == .streaming { return false }
            }
            return !msg.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || msg.imageAttachment != nil
                || (msg.role == .assistant && !msg.richCards.isEmpty)
        }
        let recentWindowStart = max(0, eligibleHistory.count - 6)
        var retainedImageIDs = Set<String>()
        for msg in eligibleHistory[recentWindowStart...].reversed() where msg.role == .user {
            if let att = msg.imageAttachment, !att.base64Data.isEmpty {
                retainedImageIDs.insert(msg.id)
                if retainedImageIDs.count >= 2 { break }
            }
        }
        // Only attach `[已展示卡片: ...]` anchors to the latest 2 assistant turns so stale
        // cards from many turns ago do not pollute fresh topic reasoning.
        let assistantIndices = eligibleHistory.indices.filter { eligibleHistory[$0].role == .assistant }
        let anchoredAssistantIndices = Set(assistantIndices.suffix(2))

        // Trim oldest history once total characters exceed budget (always keep latest 2 turns).
        var startIdx = 0
        let perMessage = eligibleHistory.enumerated().map { idx, msg -> String in
            if msg.role == .assistant {
                return anchoredAssistantIndices.contains(idx)
                    ? assistantHistoryTextWithCards(for: msg)
                    : msg.content
            }
            if let img = msg.imageAttachment {
                let cap = img.caption?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let keepImage = retainedImageIDs.contains(msg.id)
                if keepImage {
                    return (!cap.isEmpty && !msg.content.contains(cap)) ? "\(msg.content)\n[画面来源：\(cap)]" : msg.content
                }
                let note = cap.isEmpty ? "[此前发送过一张图片]" : "[此前发送过画面截屏：\(cap)]"
                return "\(msg.displayContent ?? msg.content)\n\(note)"
            }
            return msg.content
        }
        var totalChars = perMessage.reduce(0) { $0 + $1.count }
        while startIdx < max(0, eligibleHistory.count - 2), totalChars > maxHistoryCharacters {
            totalChars -= perMessage[startIdx].count
            startIdx += 1
        }
        // Anthropic Messages / Gemini strictly require the history to start on a `user` turn.
        while startIdx < eligibleHistory.count - 1 && eligibleHistory[startIdx].role != .user {
            startIdx += 1
        }
        var workingMessages: [AIChatInputMessage] = []
        var workingPersonaIDs: [String?] = []
        var workingAssistantLabeled: [Bool] = []
        for offset in startIdx..<eligibleHistory.count {
            let msg = eligibleHistory[offset]
            let effectiveText = perMessage[offset]
            let keepImage = msg.role == .user && retainedImageIDs.contains(msg.id)
            let attachment = keepImage ? msg.imageAttachment : nil
            if let prev = workingMessages.last, prev.role == msg.role {
                var mergedText: String
                if msg.role == .assistant {
                    // Consecutive assistant bubbles (Tea Party) must stay attributed to their
                    // speaker, without re-prefixing an already-labeled merged slot on 3+ bubbles.
                    let alreadyLabeled = workingAssistantLabeled.last ?? false
                    let prevName = alreadyLabeled ? "" : personaName(workingPersonaIDs.last ?? nil)
                    let curName = personaName(msg.personaID)
                    let prevBlock = prevName.isEmpty ? prev.text : "【\(prevName)】\(prev.text)"
                    let curBlock = curName.isEmpty ? effectiveText : "【\(curName)】\(effectiveText)"
                    mergedText = [prevBlock, curBlock].filter { !$0.isEmpty }.joined(separator: "\n\n")
                    workingAssistantLabeled[workingAssistantLabeled.count - 1] = true
                } else {
                    mergedText = [prev.text, effectiveText].filter { !$0.isEmpty }.joined(separator: "\n\n")
                }
                var extras = prev.extraImageAttachments
                if let attachment {
                    if prev.imageAttachment == nil {
                        // Attach as primary below.
                    } else if prev.imageAttachment != attachment {
                        extras.append(attachment)
                    }
                }
                let primaryImage = prev.imageAttachment ?? attachment
                workingMessages[workingMessages.count - 1] = AIChatInputMessage(
                    role: prev.role,
                    text: mergedText,
                    imageAttachment: primaryImage,
                    extraImageAttachments: extras
                )
            } else {
                workingMessages.append(
                    AIChatInputMessage(
                        role: msg.role,
                        text: effectiveText,
                        imageAttachment: attachment
                    )
                )
                workingPersonaIDs.append(msg.personaID)
                workingAssistantLabeled.append(false)
            }
        }
        return workingMessages
    }

    /// Builds the Tea Party partner's request: full cleaned conversation history
    /// (including cards and screenshots), with the partner's own prior replies clearly
    /// labeled and the primary persona's latest reply appended.
    private static func buildTeaPartyPartnerMessages(
        workingMessages: [AIChatInputMessage],
        primaryPersonaName: String,
        primaryReplyText: String,
        partnerName: String
    ) -> [AIChatInputMessage] {
        var result = workingMessages
        if let last = result.last {
            if last.role == .user {
                let existing = last.text.trimmingCharacters(in: .whitespacesAndNewlines)
                let merged = "\(existing)\n\n（「\(primaryPersonaName)」刚刚回复：\(String(primaryReplyText.prefix(600)))）\n\n现在请你以「\(partnerName)」的身份接话或补充不同视角（2-4 句）。"
                result[result.count - 1] = AIChatInputMessage(
                    role: last.role,
                    text: merged,
                    imageAttachment: last.imageAttachment,
                    extraImageAttachments: last.extraImageAttachments
                )
            } else {
                result.append(AIChatInputMessage(role: .user, text: "（「\(primaryPersonaName)」刚刚回复：\(String(primaryReplyText.prefix(600)))）\n\n现在请你以「\(partnerName)」的身份接话或补充不同视角（2-4 句）。"))
            }
        } else {
            result.append(AIChatInputMessage(role: .user, text: "（「\(primaryPersonaName)」刚刚回复：\(String(primaryReplyText.prefix(600)))）\n\n现在请你以「\(partnerName)」的身份接话或补充不同视角（2-4 句）。"))
        }
        return result
    }

    private struct ToolRunOutcome: Sendable {
        let output: AIToolExecutionOutput
        let durationMs: Int
    }

    public static let perToolTimeoutSeconds: Double = 15

    private func invokeToolExecutor(
        _ call: AIToolCall,
        allowLibrary: Bool,
        allowProgress: Bool,
        scope: String
    ) async -> ToolRunOutcome {
        let start = Date()
        guard let executor = toolExecutor else {
            return ToolRunOutcome(
                output: AIToolExecutionOutput(toolCallID: call.id, toolName: call.name, content: "{}"),
                durationMs: 0
            )
        }
        let output = await executor.execute(
            call,
            allowLibrary: allowLibrary,
            allowProgress: allowProgress,
            scope: scope
        )
        let elapsedMs = max(0, Int(Date().timeIntervalSince(start) * 1000))
        return ToolRunOutcome(output: output, durationMs: elapsedMs)
    }

    private func executeSingleTool(
        _ call: AIToolCall,
        allowLibrary: Bool,
        allowProgress: Bool,
        scope: String
    ) async -> ToolRunOutcome {
        guard !Task.isCancelled, toolExecutor != nil else {
            return ToolRunOutcome(
                output: AIToolExecutionOutput(toolCallID: call.id, toolName: call.name, content: "{}"),
                durationMs: 0
            )
        }
        let timeoutSec = Self.perToolTimeoutSeconds
        return await withTaskGroup(of: ToolRunOutcome?.self) { group in
            group.addTask {
                await self.invokeToolExecutor(
                    call,
                    allowLibrary: allowLibrary,
                    allowProgress: allowProgress,
                    scope: scope
                )
            }
            group.addTask {
                try? await Task.sleep(for: .seconds(timeoutSec))
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            if let first {
                return first
            }
            return ToolRunOutcome(
                output: AIToolExecutionOutput(
                    toolCallID: call.id,
                    toolName: call.name,
                    content: #"{"error":"tool_timeout","message":"工具查询超时，请尝试其他工具或直接基于已有信息回答。"}"#,
                    summaryNote: "查询超时"
                ),
                durationMs: Int(timeoutSec * 1000)
            )
        }
    }

    private func executeToolCallsConcurrently(
        _ calls: [AIToolCall],
        allowLibrary: Bool,
        allowProgress: Bool,
        scope: String
    ) async -> [ToolRunOutcome] {
        await withTaskGroup(of: (Int, ToolRunOutcome).self) { group in
            for (index, call) in calls.enumerated() {
                group.addTask {
                    let result = await self.executeSingleTool(
                        call,
                        allowLibrary: allowLibrary,
                        allowProgress: allowProgress,
                        scope: scope
                    )
                    return (index, result)
                }
            }
            var ordered = Array<ToolRunOutcome?>(repeating: nil, count: calls.count)
            for await (index, result) in group {
                ordered[index] = result
            }
            return ordered.compactMap { $0 }
        }
    }

    private static func classifyToolTraceStatus(output: AIToolExecutionOutput) -> AIToolTraceRecord.Status {
        let raw = output.content.trimmingCharacters(in: .whitespacesAndNewlines)
        if raw.contains("\"error\"") {
            return .failed
        }
        if output.toolName == "web_search",
           (raw.contains("\"results\":[]") || raw.contains("\"results\": []")) && !raw.contains("\"summary\"") {
            return .empty
        }
        if let note = output.summaryNote,
           note.contains("未找到") || note.contains("暂未返回") || note.contains("未授权") {
            return .empty
        }
        return .succeeded
    }

    private func hydratePendingMessageLoadIfNeeded(conversationID: String, scope: String) {
        guard messageLoadTask != nil else { return }
        messageLoadTask?.cancel()
        messageLoadTask = nil
        let payloads = userDBProvider().loadAIMessagePayloads(conversationID: conversationID, scope: scope)
        messages = Self.decodeMessages(from: payloads)
    }

    private func loadMessagesForConversation(conversationID: String, scope: String) {
        messageLoadTask?.cancel()
        messageLoadTask = nil
        let payloads = userDBProvider().loadAIMessagePayloads(conversationID: conversationID, scope: scope)
        let totalBytes = payloads.reduce(0) { $0 + $1.count }
        if totalBytes <= 200_000 {
            // Small conversations load synchronously so callers/tests observe messages at once.
            messages = Self.decodeMessages(from: payloads)
            return
        }
        // Large histories (many base64 screenshots) decode off the main thread to keep UI smooth.
        messages = []
        messageLoadTask = Task { [weak self] in
            let loaded = await Task.detached(priority: .userInitiated) {
                Self.decodeMessages(from: payloads)
            }.value
            guard let self, !Task.isCancelled else { return }
            self.messageLoadTask = nil
            guard self.activeConversationID == conversationID,
                  self.currentScope() == scope,
                  !self.isStreaming else { return }
            self.messages = loaded
        }
    }

    // MARK: - Private Helpers

    /// Formats a compact, structured summary of cards rendered on a prior assistant turn
    /// so follow-up references like "第二部" / "刚才那个" resolve accurately without UI bloat.
    public static func assistantHistoryTextWithCards(for message: AIMessageRecord) -> String {
        let base = message.content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !message.richCards.isEmpty else { return message.content }
        let items: [String] = message.richCards.prefix(8).enumerated().map { idx, card in
            let n = idx + 1
            switch card {
            case .subject(let s):
                var meta: [String] = ["id=\(s.id)"]
                if let y = s.year { meta.append("\(y)") }
                if let r = s.rating { meta.append(String(format: "评分%.1f", r)) }
                return "\(n). 番剧《\(s.title)》(\(meta.joined(separator: ", ")))"
            case .studio(let st):
                var meta: [String] = []
                if let cid = st.curatedStudioID, !cid.isEmpty { meta.append("curatedID=\(cid)") }
                if let pid = st.bangumiPersonID, pid > 0 { meta.append("personID=\(pid)") }
                return "\(n). 厂牌「\(st.name)」(\(meta.joined(separator: ", ")))"
            case .credit(let c):
                return "\(n). \(c.isCharacter ? "角色" : "人物")「\(c.name)」(bangumi_id=\(c.bangumiID))"
            case .sourceCandidate(let sc):
                return "\(n). 片源订阅「\(sc.suggestedName)」(\(sc.usableRuleCount)个可用规则)"
            case .sourceDoctor(let sd):
                return "\(n). 片源诊断《\(sd.subjectTitle)》(\(sd.headline))"
            case .seriesRoadmap(let sr):
                let titles = sr.steps.prefix(5).map(\.title).joined(separator: " → ")
                return "\(n). 系列路线图《\(sr.seriesTitle)》(\(titles))"
            case .castOverlap(let co):
                return "\(n). 声优羁绊《\(co.subjectTitle)》(\(co.items.count)人重合)"
            case .reviewDraft(let rd):
                return "\(n). 短评草稿《\(rd.subjectTitle)》"
            case .watchReport(let wr):
                return "\(n). 宅力报告「\(wr.periodTitle)」(已看\(wr.completedCount)/在追\(wr.watchingCount))"
            case .actionProposal(let ap):
                return "\(n). 操作提案「\(ap.title)」(\(ap.afterSummary), status=\(ap.status.rawValue))"
            }
        }
        let anchor = "[已展示卡片: \(items.joined(separator: "; "))]"
        return base.isEmpty ? anchor : "\(base)\n\(anchor)"
    }

    /// Deduplicates, upgrades, grounds, and converges tool cards against the assistant's
    /// final written reply so:
    /// 1) Exploratory / unmentioned trial hits from ANY tool (not only `.search`) never leak;
    /// 2) Parent credit/studio profile cards share Tier 0 with their works and survive truncation;
    /// 3) Subject cards from overlapping tools (`.credit` + `.detail` + `.library`) merge into
    ///    one unified panel instead of fragmenting into 3 duplicate panels;
    /// 4) High-information specialty cards suppress redundant loose subject panels.
    public static func selectRelevantCards(
        _ entries: [(round: Int, card: AIRichCard)],
        replyText: String,
        limit: Int
    ) -> [AIRichCard] {
        guard limit > 0, !entries.isEmpty else { return [] }

        struct TrackedCard {
            let firstOrder: Int
            var bestRound: Int
            var card: AIRichCard
        }

        // Entity-owned sections (`.credit` / `.studio`) take precedence over `.detail`
        // so a follow-up `get_subject_detail` enriches metadata without ripping a work
        // out of its person/studio card into a second "相关作品" panel.
        func subjectSectionPriority(_ card: AISubjectCardData) -> Int {
            switch card.section {
            case .credit, .studio: return 6
            case .detail: return 5
            case .recommendation, .catalog, .broadcast: return 4
            case .library: return card.isBackgroundContext == true ? 1 : 3
            case .search: return 1
            case .related, nil: return 0
            }
        }

        func mergedSubject(old: AISubjectCardData, newer: AISubjectCardData) -> AISubjectCardData {
            let oldPri = subjectSectionPriority(old)
            let newPri = subjectSectionPriority(newer)
            let primary = newPri > oldPri ? newer : old
            let secondary = newPri > oldPri ? old : newer
            return AISubjectCardData(
                id: primary.id,
                title: primary.title.isEmpty ? secondary.title : primary.title,
                originalTitle: primary.originalTitle ?? secondary.originalTitle,
                subtitle: (primary.subtitle?.isEmpty == false) ? primary.subtitle : secondary.subtitle,
                posterURL: (primary.posterURL?.isEmpty == false) ? primary.posterURL : secondary.posterURL,
                rating: primary.rating ?? secondary.rating,
                year: primary.year ?? secondary.year,
                totalEpisodes: primary.totalEpisodes ?? secondary.totalEpisodes,
                section: primary.section ?? secondary.section,
                groupLabel: primary.groupLabel ?? (newPri > oldPri ? nil : secondary.groupLabel),
                popularityCount: primary.popularityCount ?? secondary.popularityCount,
                groupAction: primary.groupAction ?? secondary.groupAction,
                listHeadline: primary.listHeadline ?? secondary.listHeadline,
                isBackgroundContext: primary.isBackgroundContext
            )
        }

        func mergedAliases(_ a: [String]?, _ b: [String]?) -> [String]? {
            var seen = Set<String>()
            var combined: [String] = []
            for item in (a ?? []) + (b ?? []) {
                let trimmed = item.trimmingCharacters(in: .whitespacesAndNewlines)
                let key = SubjectSearch.key(trimmed)
                guard !trimmed.isEmpty, !key.isEmpty, seen.insert(key).inserted else { continue }
                combined.append(trimmed)
            }
            return combined.isEmpty ? nil : combined
        }

        func mergedCredit(old: AICreditCardData, newer: AICreditCardData) -> AICreditCardData {
            let preferNewer = (old.isExploratory == true && newer.isExploratory != true)
                || (newer.totalWorkCount ?? 0) > (old.totalWorkCount ?? 0)
                || ((old.subtitle?.isEmpty ?? true) && !(newer.subtitle?.isEmpty ?? true))
                || ((old.avatarURL?.isEmpty ?? true) && !(newer.avatarURL?.isEmpty ?? true))
            let primary = preferNewer ? newer : old
            let secondary = preferNewer ? old : newer
            let isExploratory: Bool? = (old.isExploratory != true || newer.isExploratory != true) ? nil : true
            return AICreditCardData(
                id: primary.id,
                bangumiID: primary.bangumiID,
                isCharacter: primary.isCharacter,
                name: primary.name.isEmpty ? secondary.name : primary.name,
                subtitle: (primary.subtitle?.isEmpty == false) ? primary.subtitle : secondary.subtitle,
                avatarURL: (primary.avatarURL?.isEmpty == false) ? primary.avatarURL : secondary.avatarURL,
                totalWorkCount: max(old.totalWorkCount ?? 0, newer.totalWorkCount ?? 0) > 0
                    ? max(old.totalWorkCount ?? 0, newer.totalWorkCount ?? 0)
                    : nil,
                aliases: mergedAliases(primary.aliases, secondary.aliases),
                isExploratory: isExploratory
            )
        }

        func mergedStudio(old: AIStudioCardData, newer: AIStudioCardData) -> AIStudioCardData {
            let preferNewer = (old.isExploratory == true && newer.isExploratory != true)
                || ((old.subtitle?.isEmpty ?? true) && !(newer.subtitle?.isEmpty ?? true))
                || ((old.artworkURL?.isEmpty ?? true) && !(newer.artworkURL?.isEmpty ?? true))
            let primary = preferNewer ? newer : old
            let secondary = preferNewer ? old : newer
            let isExploratory: Bool? = (old.isExploratory != true || newer.isExploratory != true) ? nil : true
            return AIStudioCardData(
                id: primary.id,
                curatedStudioID: primary.curatedStudioID ?? secondary.curatedStudioID,
                bangumiPersonID: primary.bangumiPersonID ?? secondary.bangumiPersonID,
                name: primary.name.isEmpty ? secondary.name : primary.name,
                subtitle: (primary.subtitle?.isEmpty == false) ? primary.subtitle : secondary.subtitle,
                artworkURL: (primary.artworkURL?.isEmpty == false) ? primary.artworkURL : secondary.artworkURL,
                aliases: mergedAliases(primary.aliases, secondary.aliases),
                isExploratory: isExploratory
            )
        }

        var tracked: [TrackedCard] = []
        var indexByID: [String: Int] = [:]
        for (order, entry) in entries.enumerated() {
            let card = entry.card
            if let existingIdx = indexByID[card.id] {
                tracked[existingIdx].bestRound = max(tracked[existingIdx].bestRound, entry.round)
                switch (tracked[existingIdx].card, card) {
                case (.subject(let old), .subject(let newer)):
                    tracked[existingIdx].card = .subject(mergedSubject(old: old, newer: newer))
                case (.credit(let old), .credit(let newer)):
                    tracked[existingIdx].card = .credit(mergedCredit(old: old, newer: newer))
                case (.studio(let old), .studio(let newer)):
                    tracked[existingIdx].card = .studio(mergedStudio(old: old, newer: newer))
                default:
                    break
                }
            } else {
                indexByID[card.id] = tracked.count
                tracked.append(TrackedCard(firstOrder: order, bestRound: entry.round, card: card))
            }
        }

        let replyKey = SubjectSearch.key(replyText)
        let hasSubstantiveReply = replyKey.count >= 4

        func textMatchesReply(_ raw: String?) -> Bool {
            guard hasSubstantiveReply, let raw else { return false }
            let key = SubjectSearch.key(raw)
            guard key.count >= 2 else { return false }
            if replyKey.contains(key) { return true }
            let seriesKey = SubjectSearch.key(AppModelAIToolExecutor.seriesDedupKey(for: raw))
            if seriesKey.count >= 2 && seriesKey != key && replyKey.contains(seriesKey) {
                return true
            }
            for sep in ["：", ":", "（", "(", " - ", "—", "～", "~"] {
                if let range = raw.range(of: sep) {
                    let prefixKey = SubjectSearch.key(String(raw[..<range.lowerBound]))
                    if prefixKey.count >= 2 && replyKey.contains(prefixKey) {
                        return true
                    }
                }
            }
            return false
        }

        func isSpecialtyCard(_ card: AIRichCard) -> Bool {
            switch card {
            case .sourceCandidate, .sourceDoctor, .seriesRoadmap, .castOverlap, .reviewDraft, .watchReport, .actionProposal:
                return true
            default:
                return false
            }
        }

        func cardMatchesReply(_ card: AIRichCard) -> Bool {
            switch card {
            case .subject(let s):
                return textMatchesReply(s.title) || textMatchesReply(s.originalTitle)
            case .credit(let c):
                if textMatchesReply(c.name) { return true }
                return (c.aliases ?? []).contains(where: { textMatchesReply($0) })
            case .studio(let st):
                if textMatchesReply(st.name) { return true }
                if (st.aliases ?? []).contains(where: { textMatchesReply($0) }) { return true }
                if let cid = st.curatedStudioID {
                    for alias in DiscoveryCuration.studioAliases(for: cid) {
                        if textMatchesReply(alias) { return true }
                    }
                }
                return false
            case .seriesRoadmap(let sr):
                return !sr.steps.isEmpty
            case .castOverlap(let co):
                return !co.items.isEmpty
            case .reviewDraft(let rd):
                return !rd.draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            case .sourceCandidate, .sourceDoctor, .watchReport, .actionProposal:
                return true
            }
        }

        func isAuthoritativeAnchor(_ card: AIRichCard) -> Bool {
            switch card {
            case .sourceCandidate, .sourceDoctor, .seriesRoadmap, .castOverlap, .reviewDraft, .watchReport, .actionProposal:
                return true
            case .subject(let s):
                switch s.section {
                case .detail, .credit, .studio, .recommendation, .catalog, .broadcast:
                    return true
                case .library:
                    return s.isBackgroundContext != true
                case .search, .related, nil:
                    return false
                }
            case .credit(let c):
                return c.isExploratory != true
            case .studio(let st):
                return st.isExploratory != true
            }
        }

        // Precompute direct mentions and group-level mentions.
        var mentionedIDs = Set<String>()
        var mentionedCreditGroupKeys = Set<String>()
        var mentionedStudioGroupKeys = Set<String>()
        var mentionedSections = Set<AISubjectCardSection>()
        var maxMentionedRound = -1

        for item in tracked {
            if cardMatchesReply(item.card) {
                mentionedIDs.insert(item.card.id)
                maxMentionedRound = max(maxMentionedRound, item.bestRound)
                switch item.card {
                case .credit(let c):
                    let key = SubjectSearch.key(c.name)
                    if !key.isEmpty { mentionedCreditGroupKeys.insert(key) }
                case .studio(let st):
                    let key = SubjectSearch.key(st.name)
                    if !key.isEmpty { mentionedStudioGroupKeys.insert(key) }
                case .subject(let s):
                    if let sec = s.section { mentionedSections.insert(sec) }
                    if s.section == .credit, let label = s.groupLabel {
                        let key = SubjectSearch.key(label)
                        if !key.isEmpty { mentionedCreditGroupKeys.insert(key) }
                    } else if s.section == .studio, let label = s.groupLabel {
                        let key = SubjectSearch.key(label)
                        if !key.isEmpty { mentionedStudioGroupKeys.insert(key) }
                    }
                default:
                    break
                }
            }
        }

        let anyMentioned = !mentionedIDs.isEmpty
        let hasAuthoritative = tracked.contains { isAuthoritativeAnchor($0.card) }
        let replySignalsNoHit = hasSubstantiveReply && !anyMentioned && [
            "没找到", "没有找到", "未找到", "找不到", "查无此", "暂未找到", "没有查到", "未命中"
        ].contains(where: { replyText.contains($0) })
        let latestSearchRound = tracked
            .filter {
                if case .subject(let s) = $0.card { return s.section == .search }
                return false
            }
            .map(\.bestRound)
            .max()

        var droppedCreditGroupKeys = Set<String>()
        var droppedStudioGroupKeys = Set<String>()

        var survivors: [TrackedCard] = []
        for item in tracked {
            let isMentioned = mentionedIDs.contains(item.card.id)
            switch item.card {
            case .subject(let s) where s.section == .search:
                if replySignalsNoHit { continue }
                if hasSubstantiveReply {
                    if anyMentioned || hasAuthoritative {
                        if isMentioned { survivors.append(item) }
                    } else if let latestSearchRound {
                        if item.bestRound == latestSearchRound { survivors.append(item) }
                    } else {
                        survivors.append(item)
                    }
                } else {
                    survivors.append(item)
                }

            case .subject(let s) where s.section == .detail:
                // Drop unmentioned single-subject lookups once the reply names other confirmed targets.
                if hasSubstantiveReply && anyMentioned && !isMentioned {
                    continue
                }
                survivors.append(item)

            case .subject(let s) where s.section == .catalog || s.section == .recommendation || s.section == .broadcast:
                if hasSubstantiveReply && anyMentioned && !isMentioned {
                    // If the reply picked specific works from this or another tool, drop unmentioned catalog/rec/broadcast cards.
                    if let sec = s.section, mentionedSections.contains(sec) {
                        continue
                    }
                    // Also drop an entire unused catalog/broadcast batch when the reply answered via another entity/tool.
                    if !mentionedCreditGroupKeys.isEmpty || !mentionedStudioGroupKeys.isEmpty || mentionedSections.contains(.detail) || item.bestRound < maxMentionedRound {
                        continue
                    }
                }
                survivors.append(item)

            case .credit(let c):
                let groupKey = SubjectSearch.key(c.name)
                let groupMentioned = isMentioned || (!groupKey.isEmpty && mentionedCreditGroupKeys.contains(groupKey))
                if hasSubstantiveReply && anyMentioned && !groupMentioned {
                    if c.isExploratory == true || item.bestRound < maxMentionedRound {
                        if !groupKey.isEmpty { droppedCreditGroupKeys.insert(groupKey) }
                        continue
                    }
                }
                survivors.append(item)

            case .studio(let st):
                let groupKey = SubjectSearch.key(st.name)
                let groupMentioned = isMentioned || (!groupKey.isEmpty && mentionedStudioGroupKeys.contains(groupKey))
                if hasSubstantiveReply && anyMentioned && !groupMentioned {
                    if st.isExploratory == true || item.bestRound < maxMentionedRound {
                        if !groupKey.isEmpty { droppedStudioGroupKeys.insert(groupKey) }
                        continue
                    }
                }
                survivors.append(item)

            default:
                survivors.append(item)
            }
        }

        // Remove representative works attached to any dropped wrong-round credit/studio.
        if !droppedCreditGroupKeys.isEmpty || !droppedStudioGroupKeys.isEmpty {
            survivors.removeAll { item in
                guard case .subject(let s) = item.card,
                      let label = s.groupLabel else { return false }
                let key = SubjectSearch.key(label)
                if s.section == .credit && droppedCreditGroupKeys.contains(key) { return true }
                if s.section == .studio && droppedStudioGroupKeys.contains(key) { return true }
                return false
            }
        }

        // Stage A: When high-information specialty cards exist (roadmap, cast overlap, watch report,
        // source doctor, source candidates, review draft), suppress redundant loose subject panels
        // (`.detail`/`.search`/`.library` echoes or IDs already inside the specialty card), while
        // preserving distinct `.catalog`/`.recommendation`/`.broadcast` discovery lists.
        let hasSpecialty = survivors.contains { isSpecialtyCard($0.card) }
        if hasSpecialty {
            var specialtyCoveredSubjectIDs = Set<String>()
            for item in survivors {
                switch item.card {
                case .seriesRoadmap(let sr):
                    for step in sr.steps { specialtyCoveredSubjectIDs.insert(step.id) }
                case .castOverlap(let co):
                    for ov in co.items {
                        for w in ov.sharedWorks { specialtyCoveredSubjectIDs.insert(w.id) }
                    }
                case .reviewDraft(let rd):
                    specialtyCoveredSubjectIDs.insert(rd.subjectID)
                case .sourceDoctor(let sd):
                    if let sid = sd.subjectID { specialtyCoveredSubjectIDs.insert(sid) }
                case .actionProposal(let ap):
                    if let sid = ap.subjectID { specialtyCoveredSubjectIDs.insert(sid) }
                default:
                    break
                }
            }
            survivors.removeAll { item in
                guard case .subject(let s) = item.card else { return false }
                if specialtyCoveredSubjectIDs.contains(s.id) { return true }
                switch s.section {
                case .catalog, .recommendation, .broadcast:
                    return false
                default:
                    return true
                }
            }
        }

        // Stage B: Suppress generic background `get_user_library` cards whenever any primary non-library
        // card survived (never split out a separate "追番清单" panel under a person/studio/subject answer).
        let hasPrimaryNonLibrary = survivors.contains { item in
            switch item.card {
            case .subject(let s):
                return s.section != .library
            case .credit, .studio, .sourceCandidate, .sourceDoctor, .seriesRoadmap, .castOverlap, .reviewDraft, .watchReport, .actionProposal:
                return true
            }
        }

        // Stage C: Primary entity archive convergence (Credit / Studio with attached works).
        // When a primary non-exploratory credit or studio card owns works (`.credit` / `.studio`),
        // absorb any extra mentioned subjects (`.detail` / `.library` / `.search`) into that single
        // archive list and drop unmentioned stray subjects so the reply renders ONE clean archive card.
        let primaryCreditOwner: AICreditCardData? = {
            let candidates = survivors.compactMap { item -> AICreditCardData? in
                guard case .credit(let c) = item.card, c.isExploratory != true else { return nil }
                return c
            }
            guard candidates.count == 1, let sole = candidates.first else { return nil }
            let key = SubjectSearch.key(sole.name)
            let ownsWorks = survivors.contains { item in
                guard case .subject(let s) = item.card, s.section == .credit else { return false }
                return SubjectSearch.key(s.groupLabel ?? "") == key
            }
            return ownsWorks ? sole : nil
        }()

        let primaryStudioOwner: AIStudioCardData? = {
            guard primaryCreditOwner == nil else { return nil }
            let candidates = survivors.compactMap { item -> AIStudioCardData? in
                guard case .studio(let st) = item.card, st.isExploratory != true else { return nil }
                return st
            }
            guard candidates.count == 1, let sole = candidates.first else { return nil }
            let key = SubjectSearch.key(sole.name)
            let ownsWorks = survivors.contains { item in
                guard case .subject(let s) = item.card, s.section == .studio else { return false }
                return SubjectSearch.key(s.groupLabel ?? "") == key
            }
            return ownsWorks ? sole : nil
        }()

        if let owner = primaryCreditOwner {
            let ownerKey = SubjectSearch.key(owner.name)
            let templateWork = survivors.compactMap { item -> AISubjectCardData? in
                guard case .subject(let s) = item.card,
                      s.section == .credit,
                      SubjectSearch.key(s.groupLabel ?? "") == ownerKey else { return nil }
                return s
            }.first
            var consolidated: [TrackedCard] = []
            for var item in survivors {
                switch item.card {
                case .credit:
                    consolidated.append(item)
                case .subject(var s):
                    if s.section == .credit && SubjectSearch.key(s.groupLabel ?? "") == ownerKey {
                        consolidated.append(item)
                    } else if s.section == .catalog || s.section == .recommendation || s.section == .broadcast {
                        // Preserve distinct discovery/recommendation/broadcast lists from multi-intent turns.
                        consolidated.append(item)
                    } else if mentionedIDs.contains(item.card.id) && s.section != .library {
                        // Fold mentioned detail/search works into the same person archive card.
                        s.section = .credit
                        s.groupLabel = owner.name
                        s.listHeadline = s.listHeadline ?? templateWork?.listHeadline
                        s.groupAction = s.groupAction ?? templateWork?.groupAction
                        s.isBackgroundContext = nil
                        item.card = .subject(s)
                        consolidated.append(item)
                    } else if s.section == .library && mentionedIDs.contains(item.card.id) {
                        // Mentioned watched work from a fallback library lookup folds cleanly into the archive.
                        s.section = .credit
                        s.groupLabel = owner.name
                        s.listHeadline = s.listHeadline ?? templateWork?.listHeadline
                        s.groupAction = s.groupAction ?? templateWork?.groupAction
                        s.isBackgroundContext = nil
                        item.card = .subject(s)
                        consolidated.append(item)
                    }
                    // Drop unmentioned stray subjects / background library noise.
                default:
                    consolidated.append(item)
                }
            }
            survivors = consolidated
        } else if let owner = primaryStudioOwner {
            let ownerKey = SubjectSearch.key(owner.name)
            let templateWork = survivors.compactMap { item -> AISubjectCardData? in
                guard case .subject(let s) = item.card,
                      s.section == .studio,
                      SubjectSearch.key(s.groupLabel ?? "") == ownerKey else { return nil }
                return s
            }.first
            var consolidated: [TrackedCard] = []
            for var item in survivors {
                switch item.card {
                case .studio:
                    consolidated.append(item)
                case .subject(var s):
                    if s.section == .studio && SubjectSearch.key(s.groupLabel ?? "") == ownerKey {
                        consolidated.append(item)
                    } else if s.section == .catalog || s.section == .recommendation || s.section == .broadcast {
                        // Preserve distinct discovery/recommendation/broadcast lists from multi-intent turns.
                        consolidated.append(item)
                    } else if mentionedIDs.contains(item.card.id) {
                        s.section = .studio
                        s.groupLabel = owner.name
                        s.listHeadline = s.listHeadline ?? templateWork?.listHeadline
                        s.groupAction = s.groupAction ?? templateWork?.groupAction
                        s.isBackgroundContext = nil
                        item.card = .subject(s)
                        consolidated.append(item)
                    }
                default:
                    consolidated.append(item)
                }
            }
            survivors = consolidated
        } else if hasPrimaryNonLibrary {
            survivors.removeAll { item in
                guard case .subject(let s) = item.card,
                      s.section == .library else { return false }
                return s.isBackgroundContext == true || !mentionedIDs.contains(item.card.id)
            }
            // Also collapse remaining mixed loose subject sections (e.g. `.detail` + `.search` + `.library`)
            // into ONE unified section so a single reply never renders 2-3 fragmented anime panels.
            let looseSubjects = survivors.compactMap { item -> AISubjectCardData? in
                if case .subject(let s) = item.card { return s }
                return nil
            }
            let distinctGroups = Set(looseSubjects.map { ($0.section?.rawValue ?? "related") + "|" + ($0.groupLabel ?? "") })
            if distinctGroups.count > 1, let winning = looseSubjects.max(by: { lhs, rhs in
                let lp = subjectSectionPriority(lhs)
                let rp = subjectSectionPriority(rhs)
                if lp != rp { return lp < rp }
                return false
            }) {
                let targetSection = winning.section ?? .detail
                let targetLabel = targetSection == .detail ? nil : winning.groupLabel
                let targetHeadline = winning.listHeadline
                survivors = survivors.map { item in
                    guard case .subject(var s) = item.card else { return item }
                    var copy = item
                    s.section = targetSection
                    s.groupLabel = targetLabel
                    s.listHeadline = s.listHeadline ?? targetHeadline
                    copy.card = .subject(s)
                    return copy
                }
            }
        }

        // Rank surviving cards:
        // - Parent credit/studio cards whose group matched the reply share Tier 0 AND lead their works
        //   so they are NEVER truncated away by `limit`.
        func relevanceTier(for item: TrackedCard) -> Int {
            switch item.card {
            case .sourceCandidate, .sourceDoctor, .seriesRoadmap, .castOverlap, .reviewDraft, .watchReport, .actionProposal:
                return 0
            case .credit(let c):
                let key = SubjectSearch.key(c.name)
                if mentionedIDs.contains(item.card.id) || (!key.isEmpty && mentionedCreditGroupKeys.contains(key)) {
                    return 0
                }
                return c.isExploratory == true ? 2 : 1
            case .studio(let st):
                let key = SubjectSearch.key(st.name)
                if mentionedIDs.contains(item.card.id) || (!key.isEmpty && mentionedStudioGroupKeys.contains(key)) {
                    return 0
                }
                return st.isExploratory == true ? 2 : 1
            case .subject(let s):
                if mentionedIDs.contains(item.card.id) { return 0 }
                if s.section == .credit, let label = s.groupLabel, mentionedCreditGroupKeys.contains(SubjectSearch.key(label)) {
                    return 0
                }
                if s.section == .studio, let label = s.groupLabel, mentionedStudioGroupKeys.contains(SubjectSearch.key(label)) {
                    return 0
                }
                return s.section == .search ? 2 : 1
            }
        }

        // When a primary entity archive owner exists, guarantee its profile card comes strictly before its works.
        func archiveLeadRank(for item: TrackedCard) -> Int {
            if let owner = primaryCreditOwner {
                if case .credit(let c) = item.card, c.id == owner.id { return 0 }
                return 1
            }
            if let owner = primaryStudioOwner {
                if case .studio(let st) = item.card, st.id == owner.id { return 0 }
                return 1
            }
            return 0
        }

        survivors.sort { lhs, rhs in
            let lt = relevanceTier(for: lhs)
            let rt = relevanceTier(for: rhs)
            if lt != rt { return lt < rt }
            let la = archiveLeadRank(for: lhs)
            let ra = archiveLeadRank(for: rhs)
            if la != ra { return la < ra }
            return lhs.firstOrder < rhs.firstOrder
        }

        // Cap ordinary subject rows to 6 (keeping profile header + specialty cards intact).
        let maxSubjectRows = min(limit, 6)
        var emittedSubjects = 0
        var finalCards: [AIRichCard] = []
        for item in survivors {
            if finalCards.count >= limit { break }
            if case .subject = item.card {
                guard emittedSubjects < maxSubjectRows else { continue }
                emittedSubjects += 1
            }
            finalCards.append(item.card)
        }
        return finalCards
    }

    public static func canonicalToolCallKey(name: String, argumentsJSON: String) -> String {
        let trimmed = argumentsJSON.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let data = trimmed.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data),
              JSONSerialization.isValidJSONObject(obj),
              let canonicalData = try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys]),
              let canonical = String(data: canonicalData, encoding: .utf8) else {
            return "\(name)|\(trimmed)"
        }
        return "\(name)|\(canonical)"
    }

    private static func friendlyToolStatus(for toolName: String) -> String {
        switch toolName {
        case "search_anime_entities": return "正在搜索站内番剧、厂牌与角色…"
        case "get_subject_detail": return "正在读取作品档案、演职员与口碑…"
        case "get_studio_works": return "正在查阅动画厂牌代表作…"
        case "browse_anime_catalog": return "正在按题材、年份与评分筛选站内片库…"
        case "web_search": return "正在联网检索最新情报…"
        case "get_broadcast_schedule": return "正在查询放送排期表…"
        case "get_user_library": return "正在查看你的追番清单与评分…"
        case "get_character_or_person": return "正在查阅 Bangumi 人物档案…"
        case "discover_source_subscriptions": return "正在联网搜寻并实测校验片源订阅…"
        case "verify_source_subscription_urls": return "正在本地实测校验候选订阅链接…"
        case "diagnose_subject_sources": return "正在诊断片源健康与搜索匹配状态…"
        case "get_series_roadmap": return "正在梳理系列入坑路线图与观看状态…"
        case "get_cast_overlap": return "正在交叉比对声优与制作班底羁绊…"
        case "get_taste_recommendations": return "正在按你的口味画像精选高分未看番…"
        case "save_user_memory": return "正在记下这条专属羁绊记忆…"
        case "draft_bangumi_review": return "正在生成可一键回填的 Bangumi 短评…"
        case "get_watch_report": return "正在汇总你的看番统计与宅力报告…"
        case "propose_collection_update": return "正在准备追番状态修改提案…"
        case "propose_episode_progress": return "正在准备观看进度更新提案…"
        case "propose_start_playback": return "正在准备起播提案…"
        case "propose_airing_reminder": return "正在准备开播提醒变更提案…"
        case "propose_memory_change": return "正在准备羁绊记忆修改提案…"
        case "identify_anime_scene": return "正在通过 trace.moe 识别动画画面与时间戳…"
        case "get_player_scene_context": return "正在读取当前画面附近的字幕与弹幕热梗…"
        default: return "正在查询站内数据…"
        }
    }

    func currentScope() -> String {
        let raw = scopeProvider().trimmingCharacters(in: .whitespacesAndNewlines)
        return raw.isEmpty ? "device" : raw
    }

    private func hydrateProfiles() {
        if let data = defaults.data(forKey: StorageKeys.profiles),
           let decoded = try? JSONDecoder().decode([AIProviderProfile].self, from: data),
           !decoded.isEmpty {
            profiles = decoded
        } else {
            profiles = [AIProviderProfile(providerKind: .deepseek)]
        }

        if let savedID = defaults.string(forKey: StorageKeys.activeProfileID),
           profiles.contains(where: { $0.id == savedID }) {
            activeProfileID = savedID
        } else {
            activeProfileID = profiles[0].id
        }
        lightweightProfileID = defaults.string(forKey: StorageKeys.lightweightProfileID)
        lightweightModelID = defaults.string(forKey: StorageKeys.lightweightModelID)
        fallbackProfileID = defaults.string(forKey: StorageKeys.fallbackProfileID)
        fallbackModelID = defaults.string(forKey: StorageKeys.fallbackModelID)
        if let usageData = defaults.data(forKey: StorageKeys.usageLedger),
           let decodedUsage = try? JSONDecoder().decode(AIUsageLedger.self, from: usageData) {
            usageLedger = decodedUsage
        } else {
            usageLedger = AIUsageLedger()
        }
    }

    private func hydratePrivacyPreferences() {
        if defaults.object(forKey: StorageKeys.allowLibraryContext) != nil {
            allowLibraryContext = defaults.bool(forKey: StorageKeys.allowLibraryContext)
        } else {
            allowLibraryContext = true
        }
        if defaults.object(forKey: StorageKeys.allowProgressContext) != nil {
            allowProgressContext = defaults.bool(forKey: StorageKeys.allowProgressContext)
        } else {
            allowProgressContext = true
        }
        if let data = defaults.data(forKey: StorageKeys.webSearchSettings),
           let decoded = try? JSONDecoder().decode(AIWebSearchSettings.self, from: data) {
            webSearchSettings = decoded
        } else {
            webSearchSettings = AIWebSearchSettings()
        }
        autoTranslateForeignMetadata = defaults.bool(forKey: StorageKeys.autoTranslateForeignMetadata)
        aiSearchEnabled = defaults.bool(forKey: StorageKeys.aiSearchEnabled)
        hydrateAISearchCache()
        if defaults.object(forKey: StorageKeys.confirmBeforeSendingScreenshot) != nil {
            confirmBeforeSendingScreenshot = defaults.bool(forKey: StorageKeys.confirmBeforeSendingScreenshot)
        } else {
            confirmBeforeSendingScreenshot = true
        }
        watchAlongBubblesEnabled = defaults.bool(forKey: StorageKeys.watchAlongBubblesEnabled)
        let savedSettingsTs = defaults.double(forKey: StorageKeys.settingsUpdatedAt)
        settingsUpdatedAt = savedSettingsTs > 0 ? Date(timeIntervalSince1970: savedSettingsTs) : nil
        if let rawDict = defaults.dictionary(forKey: StorageKeys.apiKeyUpdatedAt) {
            var parsed: [String: TimeInterval] = [:]
            for (k, v) in rawDict {
                if let ts = v as? TimeInterval {
                    parsed[k] = ts
                } else if let num = v as? NSNumber {
                    parsed[k] = num.doubleValue
                }
            }
            apiKeyUpdatedAtByAccount = parsed
        }
    }

    private func hydrateAISearchCache() {
        guard let data = defaults.data(forKey: StorageKeys.aiSearchCache),
              let decoded = try? JSONDecoder().decode([String: AISearchCacheEntry].self, from: data) else {
            aiSearchCache = [:]
            aiSearchCacheCount = 0
            return
        }
        let now = Date()
        aiSearchCache = decoded.filter { now.timeIntervalSince($0.value.savedAt) < Self.aiSearchCacheTTL }
        aiSearchCacheCount = aiSearchCache.count
    }

    private func persistAISearchCache() {
        if aiSearchCache.count > Self.aiSearchCacheMaxEntries {
            let sortedKeys = aiSearchCache
                .sorted { $0.value.savedAt > $1.value.savedAt }
                .prefix(Self.aiSearchCacheMaxEntries)
                .map(\.key)
            let keep = Set(sortedKeys)
            aiSearchCache = aiSearchCache.filter { keep.contains($0.key) }
        }
        aiSearchCacheCount = aiSearchCache.count
        if let data = try? JSONEncoder().encode(aiSearchCache) {
            defaults.set(data, forKey: StorageKeys.aiSearchCache)
        }
    }

    public func clearAISearchCache() {
        aiSearchCache.removeAll()
        aiSearchCacheCount = 0
        defaults.removeObject(forKey: StorageKeys.aiSearchCache)
    }

    public func expandSearchQuery(
        _ query: String,
        scope: SearchScope,
        force: Bool = false,
        preferThinking: Bool = false
    ) async throws -> AISearchExpansion {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return AISearchExpansion(summary: nil, candidates: [])
        }
        let cacheKey = "v\(AISearchExpanderService.promptVersion)|\(scope.rawValue)|\(SubjectSearch.key(trimmed))"
        let now = Date()
        if !force,
           let cached = aiSearchCache[cacheKey],
           now.timeIntervalSince(cached.savedAt) < Self.aiSearchCacheTTL {
            return cached.expansion
        }

        let expansion: AISearchExpansion
        if let override = searchExpanderOverride {
            expansion = try await override(trimmed, scope)
        } else {
            let resolved = resolvedProfile(for: .lightweight)
            expansion = try await searchExpanderService.expand(
                query: trimmed,
                scope: scope.rawValue,
                profile: resolved.profile,
                apiKey: resolved.apiKey,
                thinkingEnabled: preferThinking,
                allowThinkingFallback: true
            )
            recordUsage(
                category: .search,
                inputTokens: max(1, trimmed.count),
                outputTokens: max(1, (expansion.summary?.count ?? 0) + expansion.candidates.count * 24)
            )
        }

        if !expansion.candidates.isEmpty {
            aiSearchCache[cacheKey] = AISearchCacheEntry(expansion: expansion, savedAt: Date())
            persistAISearchCache()
        }
        return expansion
    }

    private func persistProfiles(notifySync: Bool = true) {
        if let data = try? JSONEncoder().encode(profiles) {
            defaults.set(data, forKey: StorageKeys.profiles)
        }
        defaults.set(activeProfileID, forKey: StorageKeys.activeProfileID)
        if notifySync {
            emitSyncMutation(.settingsChanged)
        }
    }

    private func persistPersona(_ persona: AIPersona, scope: String) {
        if let data = try? JSONEncoder().encode(persona) {
            userDBProvider().upsertAIPersonaPayload(data, id: persona.id, scope: scope, updatedAt: persona.updatedAt)
        }
    }

    private nonisolated static func decodeMessages(from payloads: [Data]) -> [AIMessageRecord] {
        let decoder = JSONDecoder()
        return payloads
            .compactMap { try? decoder.decode(AIMessageRecord.self, from: $0) }
            .map { msg in
                var copy = msg
                if copy.state == .streaming {
                    copy.state = .cancelled
                }
                return copy
            }
    }

    private func loadMessagesFromDB(conversationID: String, scope: String) -> [AIMessageRecord] {
        Self.decodeMessages(from: userDBProvider().loadAIMessagePayloads(conversationID: conversationID, scope: scope))
    }

    private func persistConversation(_ record: AIConversationRecord, scope: String) {
        if let data = try? JSONEncoder().encode(record) {
            userDBProvider().upsertAIConversationPayload(data, id: record.id, scope: scope, updatedAt: record.updatedAt)
        }
    }

    private func persistMessage(_ record: AIMessageRecord, scope: String) {
        if let data = try? JSONEncoder().encode(record) {
            userDBProvider().upsertAIMessagePayload(
                data,
                id: record.id,
                conversationID: record.conversationID,
                scope: scope,
                createdAt: record.createdAt
            )
            if record.state.isTerminal {
                emitSyncMutation(.messageUpserted(record.id))
            }
        }
    }

    // MARK: - Cross-Device Sync Export & Remote Apply

    public func exportSyncSettingsPayload() -> AISyncSettingsPayload {
        reloadForCurrentScopeIfNeeded()
        let syncableSlotID: (String?) -> String? = { pid in
            guard let pid, let p = self.profiles.first(where: { $0.id == pid }) else { return nil }
            if p.providerKind == .ollama,
               let host = URL(string: p.baseURL)?.host?.lowercased(),
               host == "localhost" || host == "127.0.0.1" || host == "::1" {
                return nil
            }
            return pid
        }
        return AISyncSettingsPayload(
            activeProfileID: activeProfileID,
            profiles: profiles.map(AISyncProfileMetadata.init(from:)),
            activePersonaID: activePersonaID,
            allowLibraryContext: allowLibraryContext,
            allowProgressContext: allowProgressContext,
            webSearchSettings: webSearchSettings,
            autoTranslateForeignMetadata: autoTranslateForeignMetadata,
            aiSearchEnabled: aiSearchEnabled,
            confirmBeforeSendingScreenshot: confirmBeforeSendingScreenshot,
            watchAlongBubblesEnabled: watchAlongBubblesEnabled,
            lightweightProfileID: syncableSlotID(lightweightProfileID),
            lightweightModelID: syncableSlotID(lightweightProfileID) != nil ? lightweightModelID : nil,
            fallbackProfileID: syncableSlotID(fallbackProfileID),
            fallbackModelID: syncableSlotID(fallbackProfileID) != nil ? fallbackModelID : nil
        )
    }

    public func syncablePersonas() -> [AIPersona] {
        reloadForCurrentScopeIfNeeded()
        return personas.filter { persona in
            persona.id != AIPersona.defaultBuiltInID || hasCustomBuiltInPersona
        }
    }

    public func syncableTimelineMessages(limit: Int = AISyncSanitizer.maxSyncedMessages) -> [AIMessageRecord] {
        reloadForCurrentScopeIfNeeded()
        let scope = currentScope()
        let db = userDBProvider()
        db.flush()
        let convID = unifiedTimelineEnabled ? Self.unifiedConversationID : (activeConversationID ?? Self.unifiedConversationID)
        let loaded = loadMessagesFromDB(conversationID: convID, scope: scope)
        let cutoff = timelineClearedBefore
        let eligible = loaded.filter { msg in
            guard msg.state.isTerminal else { return false }
            if let cutoff, msg.createdAt <= cutoff { return false }
            return true
        }
        if eligible.count <= limit {
            return eligible
        }
        return Array(eligible.suffix(limit))
    }

    public func allSavedAPIKeyAccounts() -> [String] {
        allSavedAPIKeys().map(\.account)
    }

    public func allSavedAPIKeys() -> [(account: String, secret: String)] {
        var accounts: [String] = []
        var seen = Set<String>()
        for kind in AIProviderKind.allCases where kind.requiresAPIKey {
            let acc = AIProviderProfile(providerKind: kind).keychainAccountName
            if seen.insert(acc).inserted { accounts.append(acc) }
        }
        for profile in profiles where profile.providerKind.requiresAPIKey {
            if seen.insert(profile.keychainAccountName).inserted {
                accounts.append(profile.keychainAccountName)
            }
        }
        if seen.insert(AIWebSearchSettings.tavilyKeychainAccount).inserted {
            accounts.append(AIWebSearchSettings.tavilyKeychainAccount)
        }
        return accounts.compactMap { acc in
            guard let secret = cachedSecret(forAccount: acc), !secret.isEmpty else { return nil }
            return (account: acc, secret: secret)
        }
    }

    public func applyRemoteSettings(_ remote: AISyncSettingsPayload, updatedAt: Date? = nil) {
        reloadForCurrentScopeIfNeeded()
        if let updatedAt, let localUpdatedAt = settingsUpdatedAt, localUpdatedAt > updatedAt {
            return
        }
        suppressSyncNotifications = true
        defer { suppressSyncNotifications = false }

        let existingByID = Dictionary(uniqueKeysWithValues: profiles.map { ($0.id, $0) })
        var merged: [AIProviderProfile] = []
        var seenIDs = Set<String>()
        for meta in remote.profiles {
            let preservedModels = existingByID[meta.id]?.discoveredModels ?? []
            merged.append(meta.toProfile(preservingDiscoveredModels: preservedModels))
            seenIDs.insert(meta.id)
        }
        for local in profiles where !seenIDs.contains(local.id) {
            merged.append(local)
        }
        if !merged.isEmpty {
            profiles = merged
        }
        var targetProfileID = remote.activeProfileID
        if let chosen = profiles.first(where: { $0.id == targetProfileID }) {
            #if os(tvOS)
            if chosen.providerKind == .appleFoundation {
                targetProfileID = profiles.first(where: { $0.providerKind != .appleFoundation })?.id ?? activeProfileID
            }
            #endif
            // Never let a Mac/remote device's loopback Ollama endpoint (`localhost`/`127.0.0.1`)
            // hijack this device's active profile when another profile is already active locally.
            if chosen.providerKind == .ollama,
               targetProfileID != activeProfileID,
               let host = URL(string: chosen.baseURL)?.host?.lowercased(),
               host == "localhost" || host == "127.0.0.1" || host == "::1" {
                targetProfileID = activeProfileID
            }
        }
        if profiles.contains(where: { $0.id == targetProfileID }) {
            activeProfileID = targetProfileID
        }
        persistProfiles(notifySync: false)

        if personas.contains(where: { $0.id == remote.activePersonaID }) {
            pendingRemoteActivePersonaID = nil
            activePersonaID = remote.activePersonaID
            defaults.set(remote.activePersonaID, forKey: activePersonaStorageKey(for: currentScope()))
        } else {
            pendingRemoteActivePersonaID = remote.activePersonaID
        }
        allowLibraryContext = remote.allowLibraryContext
        allowProgressContext = remote.allowProgressContext
        webSearchSettings = remote.webSearchSettings
        autoTranslateForeignMetadata = remote.autoTranslateForeignMetadata
        aiSearchEnabled = remote.aiSearchEnabled
        confirmBeforeSendingScreenshot = remote.confirmBeforeSendingScreenshot
        watchAlongBubblesEnabled = remote.watchAlongBubblesEnabled
        if let remoteLightPID = remote.lightweightProfileID,
           profiles.contains(where: { $0.id == remoteLightPID }) {
            lightweightProfileID = remoteLightPID
            lightweightModelID = remote.lightweightModelID
            defaults.set(lightweightProfileID, forKey: StorageKeys.lightweightProfileID)
            defaults.set(lightweightModelID, forKey: StorageKeys.lightweightModelID)
        }
        if let remoteFallbackPID = remote.fallbackProfileID,
           profiles.contains(where: { $0.id == remoteFallbackPID }) {
            fallbackProfileID = remoteFallbackPID
            fallbackModelID = remote.fallbackModelID
            defaults.set(fallbackProfileID, forKey: StorageKeys.fallbackProfileID)
            defaults.set(fallbackModelID, forKey: StorageKeys.fallbackModelID)
        }
        if let updatedAt {
            settingsUpdatedAt = updatedAt
            defaults.set(updatedAt.timeIntervalSince1970, forKey: StorageKeys.settingsUpdatedAt)
        }
    }

    public func applyRemotePersona(_ remote: AIPersona) {
        reloadForCurrentScopeIfNeeded()
        suppressSyncNotifications = true
        defer { suppressSyncNotifications = false }

        if let idx = personas.firstIndex(where: { $0.id == remote.id }) {
            if personas[idx].updatedAt > remote.updatedAt { return }
            var merged = remote
            // Preserve local avatar if remote omitted it due to size guard while remote didn't explicitly change it.
            if merged.customAvatarData == nil, let localAvatar = personas[idx].customAvatarData, merged.avatarURL == personas[idx].avatarURL {
                merged.customAvatarData = localAvatar
            }
            personas[idx] = merged
            if merged.id == AIPersona.defaultBuiltInID {
                hasCustomBuiltInPersona = true
            }
            persistPersona(merged, scope: currentScope())
        } else {
            if remote.id == AIPersona.defaultBuiltInID {
                hasCustomBuiltInPersona = true
                if let idx = personas.firstIndex(where: { $0.id == AIPersona.defaultBuiltInID }) {
                    personas[idx] = remote
                } else {
                    personas.insert(remote, at: 0)
                }
            } else {
                personas.insert(remote, at: min(1, personas.count))
            }
            persistPersona(remote, scope: currentScope())
        }
        if pendingRemoteActivePersonaID == remote.id {
            pendingRemoteActivePersonaID = nil
            activePersonaID = remote.id
            defaults.set(remote.id, forKey: activePersonaStorageKey(for: currentScope()))
        }
    }

    public func applyRemoteDeletePersona(id: String) {
        reloadForCurrentScopeIfNeeded()
        guard id != AIPersona.defaultBuiltInID else { return }
        suppressSyncNotifications = true
        defer { suppressSyncNotifications = false }

        personas.removeAll { $0.id == id }
        userDBProvider().deleteAIPersona(id: id, scope: currentScope())
        if teaPartySecondPersonaID == id {
            teaPartySecondPersonaID = nil
        }
        if activePersonaID == id {
            activePersonaID = AIPersona.defaultBuiltInID
            defaults.set(activePersonaID, forKey: activePersonaStorageKey(for: currentScope()))
        }
    }

    public func applyRemoteMemory(_ remote: AIMemoryRecord) {
        reloadForCurrentScopeIfNeeded()
        suppressSyncNotifications = true
        defer { suppressSyncNotifications = false }

        let scope = currentScope()
        if let idx = memories.firstIndex(where: { $0.id == remote.id }) {
            if memories[idx].updatedAt > remote.updatedAt { return }
            memories[idx] = remote
        } else {
            memories.append(remote)
        }
        memories.sort { $0.updatedAt > $1.updatedAt }
        if memories.count > 40 {
            let dropped = memories.removeLast()
            userDBProvider().deleteAIMemory(id: dropped.id, scope: scope)
        }
        persistMemory(remote, scope: scope)
    }

    public func applyRemoteDeleteMemory(id: String) {
        reloadForCurrentScopeIfNeeded()
        suppressSyncNotifications = true
        defer { suppressSyncNotifications = false }

        memories.removeAll { $0.id == id }
        userDBProvider().deleteAIMemory(id: id, scope: currentScope())
    }

    public func applyRemoteTranslation(
        entityType: String,
        entityID: String,
        sourceHash: String,
        translatedText: String,
        updatedAt: Date
    ) {
        let key = "\(entityType)|\(entityID)|\(sourceHash)"
        translationCache[key] = translatedText
        translationMissCache.remove(key)
        userDBProvider().upsertAITranslation(
            entityType: entityType,
            entityID: entityID,
            sourceHash: sourceHash,
            translatedText: translatedText,
            updatedAt: updatedAt
        )
        translationCacheRevision &+= 1
    }

    public func applyRemoteDeleteTranslation(entityType: String, entityID: String, sourceHash: String) {
        let key = "\(entityType)|\(entityID)|\(sourceHash)"
        translationCache.removeValue(forKey: key)
        userDBProvider().deleteAITranslation(entityType: entityType, entityID: entityID, sourceHash: sourceHash)
        translationCacheRevision &+= 1
    }

    public func applyRemoteTimelineClearedBefore(_ cutoff: Date) {
        reloadForCurrentScopeIfNeeded()
        if let local = timelineClearedBefore, local >= cutoff { return }
        suppressSyncNotifications = true
        defer { suppressSyncNotifications = false }

        let scope = currentScope()
        timelineClearedBefore = cutoff
        defaults.set(cutoff.timeIntervalSince1970, forKey: timelineClearedBeforeStorageKey(for: scope))
        userDBProvider().deleteAIMessages(scope: scope, createdAtOrBefore: cutoff)
        let activeID = activeStream.messageID
        messages.removeAll { msg in
            msg.id != activeID && msg.createdAt <= cutoff
        }
    }

    public func applyRemoteMessage(_ remote: AIMessageRecord) {
        reloadForCurrentScopeIfNeeded()
        guard remote.state.isTerminal else { return }
        if let cutoff = timelineClearedBefore, remote.createdAt <= cutoff { return }
        if isStreaming, activeStream.messageID == remote.id { return }

        suppressSyncNotifications = true
        defer { suppressSyncNotifications = false }

        let scope = currentScope()
        let convID = unifiedTimelineEnabled ? Self.unifiedConversationID : remote.conversationID
        if activeConversationID == convID {
            hydratePendingMessageLoadIfNeeded(conversationID: convID, scope: scope)
        }
        var incoming = remote
        incoming.conversationID = convID
        if incoming.state == .streaming {
            incoming.state = .cancelled
        }

        // Ensure unified timeline conversation row exists in DB and memory.
        if unifiedTimelineEnabled {
            if !conversations.contains(where: { $0.id == convID }) {
                let record = AIConversationRecord(
                    id: convID,
                    title: "主对话",
                    personaID: incoming.personaID ?? activePersona.id,
                    createdAt: incoming.createdAt,
                    updatedAt: incoming.createdAt
                )
                conversations.insert(record, at: 0)
                persistConversation(record, scope: scope)
            }
            if activeConversationID == nil {
                activeConversationID = convID
            }
        }

        if let idx = messages.firstIndex(where: { $0.id == incoming.id }) {
            // Preserve local original imageAttachment bytes when remote copy had base64 stripped.
            if let localAtt = messages[idx].imageAttachment,
               !localAtt.base64Data.isEmpty,
               (incoming.imageAttachment?.base64Data.isEmpty ?? true) {
                incoming.imageAttachment = localAtt
            }
            messages[idx] = incoming
        } else if activeConversationID == convID {
            messages.append(incoming)
            messages.sort { lhs, rhs in
                if lhs.createdAt != rhs.createdAt {
                    return lhs.createdAt < rhs.createdAt
                }
                return lhs.id < rhs.id
            }
            // Deduplicate adjacent identical topic dividers produced when two devices
            // independently switch into the same context around the same time.
            var deduped: [AIMessageRecord] = []
            deduped.reserveCapacity(messages.count)
            for msg in messages {
                if msg.isTopicDivider,
                   let prev = deduped.last,
                   prev.isTopicDivider,
                   prev.topicDividerKind == msg.topicDividerKind,
                   prev.content == msg.content,
                   prev.contextSubjectID == msg.contextSubjectID {
                    continue
                }
                deduped.append(msg)
            }
            messages = deduped
        }
        persistMessage(incoming, scope: scope)
    }

    public func applyRemoteDeleteMessage(id: String) {
        reloadForCurrentScopeIfNeeded()
        if isStreaming, activeStream.messageID == id { return }
        suppressSyncNotifications = true
        defer { suppressSyncNotifications = false }

        let scope = currentScope()
        messages.removeAll { $0.id == id }
        userDBProvider().deleteAIMessage(id: id, scope: scope)
    }

    public func applyRemoteAPIKey(
        account: String,
        secret: String,
        updatedAt: Date? = nil,
        forceOverwrite: Bool = false
    ) {
        let trimmed = secret.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        guard account.hasPrefix("ai.key.") || account == AIWebSearchSettings.tavilyKeychainAccount else { return }
        if !forceOverwrite, let updatedAt, let localUpdated = apiKeyUpdatedAt(forAccount: account), localUpdated > updatedAt {
            return
        }
        if cachedSecret(forAccount: account) == trimmed {
            if let updatedAt {
                recordAPIKeyTimestamp(max(updatedAt, apiKeyUpdatedAt(forAccount: account) ?? updatedAt), forAccount: account)
            }
            return
        }
        if (try? credentialStore.save(Data(trimmed.utf8), name: account)) != nil {
            credentialCache[account] = .some(trimmed)
            if let updatedAt {
                recordAPIKeyTimestamp(updatedAt, forAccount: account)
            }
            credentialRevision &+= 1
            connectionResult = nil
        }
    }

    public func applyRemoteDeleteAPIKey(account: String) {
        guard account.hasPrefix("ai.key.") || account == AIWebSearchSettings.tavilyKeychainAccount else { return }
        credentialStore.clear(account)
        credentialCache[account] = .some(nil)
        recordAPIKeyTimestamp(nil, forAccount: account)
        credentialRevision &+= 1
        connectionResult = nil
    }

    private func touchConversation(id: String, scope: String, titleIfDefault: String?, personaID: String?) {
        guard let idx = conversations.firstIndex(where: { $0.id == id }) else { return }
        conversations[idx].updatedAt = .now
        if let personaID {
            conversations[idx].personaID = personaID
        }
        if let titleIfDefault, conversations[idx].title == "新对话" {
            conversations[idx].title = Self.deriveConversationTitle(from: titleIfDefault)
        }
        let updated = conversations.remove(at: idx)
        conversations.insert(updated, at: 0)
        persistConversation(updated, scope: scope)
    }

    private static func deriveConversationTitle(from prompt: String) -> String {
        let singleLine = prompt
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !singleLine.isEmpty else { return "新对话" }
        return String(singleLine.prefix(24))
    }
}
