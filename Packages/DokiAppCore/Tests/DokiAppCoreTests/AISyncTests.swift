import Foundation
import Testing
import DokiCore
import DokiAI
@testable import DokiAppCore

@MainActor
@Suite("AI Cross-Device Sync End-to-End")
struct AISyncTests {
    private actor MockSyncServer: ProgressSyncTransport {
        struct PrefRow {
            var dto: PreferenceSyncEntryDTO?
            var deletedAtMs: Int64?
            var seq: Int
        }

        let serverID: String
        var prefSeq: [String: Int] = [:]
        var prefRows: [String: [String: PrefRow]] = [:]

        init(serverID: String = "ai-sync-srv-v4") {
            self.serverID = serverID
        }

        func storedKinds(for userKey: String) -> Set<String> {
            let table = prefRows[userKey] ?? [:]
            return Set(table.values.compactMap { row in
                row.deletedAtMs == nil ? row.dto?.kind : nil
            })
        }

        func storedRow(userKey: String, kind: String, recordKey: String) -> PrefRow? {
            prefRows[userKey]?["\(kind)|\(recordKey)"]
        }

        func data(for request: URLRequest) async throws -> (Data, URLResponse) {
            let url = request.url!
            if url.path == "/health" {
                let body = #"{"ok":true,"service":"doki-progress-sync","version":4,"users":1,"records":0,"preferences":0,"serverID":"\#(serverID)"}"#
                return (Data(body.utf8), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            }

            if request.httpMethod == "POST", url.path == "/v2/sync" {
                let req = try JSONDecoder().decode(UnifiedSyncRequestDTO.self, from: request.httpBody ?? Data())
                let progResp = req.progress.map { _ in
                    ProgressSyncResponseDTO(userKey: req.userKey, serverSeq: 0, accepted: 0, entries: [], deletions: [], serverID: serverID)
                }
                let prefResp = req.preferences.map { applyPreferences(userKey: req.userKey, part: $0) }
                let resp = UnifiedSyncResponseDTO(
                    userKey: req.userKey,
                    serverID: serverID,
                    version: 4,
                    progress: progResp,
                    preferences: prefResp
                )
                return (try JSONEncoder().encode(resp), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            }

            if request.httpMethod == "POST", url.path == "/v1/sync/preferences" {
                let req = try JSONDecoder().decode(PreferenceSyncRequestDTO.self, from: request.httpBody ?? Data())
                let part = UnifiedSyncPreferencesPartDTO(
                    sinceSeq: req.sinceSeq,
                    entries: req.entries,
                    deletions: req.deletions
                )
                let resp = applyPreferences(userKey: req.userKey, part: part)
                return (try JSONEncoder().encode(resp), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            }

            return (Data(#"{"error":"not_found"}"#.utf8), HTTPURLResponse(url: url, statusCode: 404, httpVersion: nil, headerFields: nil)!)
        }

        private func applyPreferences(userKey: String, part: UnifiedSyncPreferencesPartDTO) -> PreferenceSyncResponseDTO {
            var seq = prefSeq[userKey] ?? 0
            var table = prefRows[userKey] ?? [:]
            var accepted = 0
            for dto in part.entries {
                let key = "\(dto.kind)|\(dto.recordKey)"
                if let existing = table[key] {
                    if let del = existing.deletedAtMs, dto.updatedAtMs <= del { continue }
                    if let cur = existing.dto, dto.updatedAtMs <= cur.updatedAtMs { continue }
                }
                seq += 1
                table[key] = PrefRow(dto: dto, deletedAtMs: nil, seq: seq)
                accepted += 1
            }
            for del in part.deletions {
                let key = "\(del.kind)|\(del.recordKey)"
                if let existing = table[key] {
                    if let cur = existing.dto, del.deletedAtMs < cur.updatedAtMs { continue }
                    if let prevDel = existing.deletedAtMs, del.deletedAtMs <= prevDel { continue }
                }
                seq += 1
                table[key] = PrefRow(dto: nil, deletedAtMs: del.deletedAtMs, seq: seq)
                accepted += 1
            }
            prefSeq[userKey] = seq
            prefRows[userKey] = table

            let entries = table.values
                .filter { $0.seq > part.sinceSeq && $0.deletedAtMs == nil }
                .sorted { $0.seq < $1.seq }
                .compactMap(\.dto)
            let dels = table
                .filter { $0.value.seq > part.sinceSeq && $0.value.deletedAtMs != nil }
                .sorted { $0.value.seq < $1.value.seq }
                .compactMap { key, row -> PreferenceSyncDeletionDTO? in
                    guard let ms = row.deletedAtMs,
                          let parsed = PreferenceSyncState.parseStorageKey(key) else { return nil }
                    return PreferenceSyncDeletionDTO(
                        deletion: .init(
                            kind: parsed.kind,
                            recordKey: parsed.recordKey,
                            deletedAt: ProgressSyncMerger.date(fromMilliseconds: ms)
                        )
                    )
                }
            return PreferenceSyncResponseDTO(
                userKey: userKey,
                serverSeq: seq,
                accepted: accepted,
                entries: entries,
                deletions: dels,
                serverID: serverID
            )
        }
    }

    private func makeSignedInDevice(
        bangumiID: Int = 8842,
        transport: MockSyncServer,
        serverURL: String = "https://sync.home.example",
        token: String? = "doki_device_token"
    ) throws -> (AppModel, String, InMemoryCredentialStore) {
        let suite = "com.doki.ai-sync-tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let creds = InMemoryCredentialStore()
        try creds.save(Data("bgm-token-1234567890".utf8), name: "bangumi")
        let env = PlatformEnvironment.testing(credentials: creds)
        let app = AppModel(defaults: defaults, environment: env)
        app.usesFixtures = false
        app.demoAccountID = nil
        app.progressSyncClient = ProgressSyncClient(transport: transport)
        app.preferenceSyncClient = PreferenceSyncClient(transport: transport)
        app.cachedAccount = .init(id: bangumiID, username: "demo", nickname: "Demo", avatar: nil)
        app.accountStatus = HubAccountStatus(
            paired: true,
            bangumi: .init(id: bangumiID, username: "demo", nickname: "Demo", avatar: nil),
            binding: "direct:\(bangumiID)"
        )
        app.directAccountID = bangumiID
        app.activateDirectAccountScope(bangumiID)
        try app.saveProgressSyncConfiguration(
            enabled: true,
            serverURL: serverURL,
            fallbackServerURL: "",
            tokenInput: token
        )
        return (app, suite, creds)
    }

    @Test("Settings, personas, memories, translations, and timeline messages sync across two devices while stripping image blobs")
    func fullAICrossDeviceSync() async throws {
        let server = MockSyncServer()
        let (deviceA, suiteA, _) = try makeSignedInDevice(transport: server)
        let (deviceB, suiteB, _) = try makeSignedInDevice(transport: server)
        defer {
            UserDefaults(suiteName: suiteA)?.removePersistentDomain(forName: suiteA)
            UserDefaults(suiteName: suiteB)?.removePersistentDomain(forName: suiteB)
        }

        // Device A configures AI settings, persona, memory, translation, and a message with a base64 image.
        deviceA.ai.selectProvider(.gemini)
        deviceA.ai.updateActiveProfile {
            $0.modelID = "gemini-2.5-pro"
            $0.thinkingEnabled = true
        }
        deviceA.ai.aiSearchEnabled = true
        deviceA.ai.autoTranslateForeignMetadata = true
        deviceA.ai.watchAlongBubblesEnabled = true

        let persona = AIPersona(
            id: "persona-char-frieren",
            name: "芙莉莲",
            sourceCharacterID: 99001,
            workTitle: "葬送的芙莉莲",
            summary: "活了千年的精灵魔法使",
            userAddressing: "旅伴",
            speechStyle: "平淡温柔",
            banterIntensity: .gentle
        )
        deviceA.ai.upsertPersona(persona, activate: true)
        let memory = try #require(deviceA.ai.addOrUpdateMemory(content: "特别喜欢京阿尼和日常治愈番", category: "口味偏好"))

        let sourceText = "葬送のフリーレン 魔王を倒した後の世界"
        let sourceHash = AITranslationLanguageDetector.sourceHash(for: sourceText)
        deviceA.ai.applyRemoteTranslation(
            entityType: AITranslationEntityType.subjectSynopsis.rawValue,
            entityID: "bgm-400602",
            sourceHash: sourceHash,
            translatedText: "葬送的芙莉莲：打倒魔王之后的世界",
            updatedAt: .now
        )
        deviceA.markPreferenceDirty(
            kind: .aiTranslation,
            recordKey: "\(AITranslationEntityType.subjectSynopsis.rawValue)|bgm-400602|\(sourceHash)"
        )

        let msg1 = AIMessageRecord(
            id: "msg-user-1",
            conversationID: AICompanionModel.unifiedConversationID,
            role: .user,
            content: "帮我看看这张截图",
            imageAttachment: AIImageAttachment(
                mimeType: "image/jpeg",
                base64Data: String(repeating: "A", count: 4096),
                caption: "第 1 话截图"
            ),
            state: .completed,
            createdAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
        let msg2 = AIMessageRecord(
            id: "msg-assistant-2",
            conversationID: AICompanionModel.unifiedConversationID,
            role: .assistant,
            content: "这是《葬送的芙莉莲》的经典场景！",
            personaID: persona.id,
            state: .completed,
            createdAt: Date(timeIntervalSince1970: 1_700_000_005)
        )
        deviceA.ai.applyRemoteMessage(msg1)
        deviceA.ai.applyRemoteMessage(msg2)
        deviceA.markPreferenceDirty(kind: .aiMessage, recordKey: msg1.id)
        deviceA.markPreferenceDirty(kind: .aiMessage, recordKey: msg2.id)

        // Device A pushes; Device B pulls.
        await deviceA.syncServerUnified(reason: .manual, suppressToast: true)
        await deviceB.syncServerUnified(reason: .manual, suppressToast: true)

        #expect(deviceB.ai.activeProfile.providerKind == .gemini)
        #expect(deviceB.ai.activeProfile.modelID == "gemini-2.5-pro")
        #expect(deviceB.ai.aiSearchEnabled == true)
        #expect(deviceB.ai.autoTranslateForeignMetadata == true)
        #expect(deviceB.ai.watchAlongBubblesEnabled == true)
        #expect(deviceB.ai.personas.contains(where: { $0.id == persona.id && $0.name == "芙莉莲" }))
        #expect(deviceB.ai.activePersonaID == persona.id)
        #expect(deviceB.ai.memories.contains(where: { $0.id == memory.id && $0.content.contains("京阿尼") }))

        let syncedTranslation = deviceB.ai.cachedTranslation(
            entityType: .subjectSynopsis,
            entityID: "bgm-400602",
            sourceText: sourceText
        )
        #expect(syncedTranslation == "葬送的芙莉莲：打倒魔王之后的世界")

        #expect(deviceB.ai.messages.count == 2)
        #expect(deviceB.ai.messages[0].id == "msg-user-1")
        #expect(deviceB.ai.messages[0].imageAttachment?.base64Data == "")
        #expect(deviceB.ai.messages[0].imageAttachment?.caption == "第 1 话截图")
        #expect(deviceB.ai.messages[1].id == "msg-assistant-2")

        // Device A clears conversation history -> Device B receives watermark and clears old messages too.
        deviceA.ai.clearAllConversations()
        await deviceA.syncServerUnified(reason: .manual, suppressToast: true)
        await deviceB.syncServerUnified(reason: .manual, suppressToast: true)
        #expect(deviceB.ai.messages.isEmpty)
    }

    @Test("API key sync defaults to off, prompts once on save, surfaces remote banner on Device B, and wipes server cleanly")
    func apiKeyOptInPromptImportAndRemoteClear() async throws {
        let server = MockSyncServer()
        let (deviceA, suiteA, credsA) = try makeSignedInDevice(transport: server)
        let (deviceB, suiteB, credsB) = try makeSignedInDevice(transport: server)
        defer {
            UserDefaults(suiteName: suiteA)?.removePersistentDomain(forName: suiteA)
            UserDefaults(suiteName: suiteB)?.removePersistentDomain(forName: suiteB)
        }

        // Default is strictly off.
        #expect(deviceA.syncCategories.syncAIAPIKeys == false)
        #expect(deviceA.pendingAIAPIKeySyncPrompt == false)

        // Saving an API key while SyncServer is configured triggers the 1-time prompt without uploading yet.
        let deepseekProfile = deviceA.ai.profile(for: .deepseek)
        #expect(deviceA.ai.saveAPIKey("sk-deepseek-secret-999", for: deepseekProfile) == nil)
        #expect(deviceA.pendingAIAPIKeySyncPrompt == true)

        await deviceA.syncServerUnified(reason: .manual, suppressToast: true)
        let kindsBeforeOptIn = await server.storedKinds(for: "bgm:8842")
        #expect(!kindsBeforeOptIn.contains("ai_api_key"))

        // User dismisses prompt -> does NOT re-prompt on subsequent key save.
        deviceA.dismissAIAPIKeySyncPrompt()
        #expect(deviceA.pendingAIAPIKeySyncPrompt == false)
        #expect(deviceA.ai.saveTavilyAPIKey("tvly-secret-111") == nil)
        #expect(deviceA.pendingAIAPIKeySyncPrompt == false)

        // User explicitly opts in from Sync Settings -> pushes both saved keys.
        deviceA.syncCategories.syncAIAPIKeys = true
        await deviceA.syncServerUnified(reason: .manual, suppressToast: true)
        let kindsAfterOptIn = await server.storedKinds(for: "bgm:8842")
        #expect(kindsAfterOptIn.contains("ai_api_key"))

        // Device B has syncAIAPIKeys == false: syncing does NOT save keys to B's Keychain,
        // but marks hasRemoteAIAPIKeysAvailable so AI settings can show the 1-tap import banner.
        #expect(deviceB.syncCategories.syncAIAPIKeys == false)
        await deviceB.syncServerUnified(reason: .manual, suppressToast: true)
        #expect(deviceB.ai.apiKey(for: deepseekProfile) == nil)
        #expect(deviceB.ai.tavilyAPIKey() == nil)
        #expect(deviceB.hasRemoteAIAPIKeysAvailable == true)

        // Device B taps "开启并导入" -> resets cursor, pulls keys directly into Keychain.
        deviceB.enableAIAPIKeySyncAndImport()
        await deviceB.syncServerUnified(reason: .manual, suppressToast: true)
        #expect(deviceB.syncCategories.syncAIAPIKeys == true)
        #expect(deviceB.hasRemoteAIAPIKeysAvailable == false)
        #expect(deviceB.ai.apiKey(for: deepseekProfile) == "sk-deepseek-secret-999")
        #expect(deviceB.ai.tavilyAPIKey() == "tvly-secret-111")
        #expect(credsB.read(deepseekProfile.keychainAccountName) != nil)

        // Clearing remote keys while syncAIAPIKeys is still enabled must auto-disable local key sync,
        // wipe SyncServer tombstones, AND preserve local Keychain intact on Device A (no echo wipe).
        #expect(deviceA.syncCategories.syncAIAPIKeys == true)
        await deviceA.clearRemoteAIAPIKeys()
        #expect(deviceA.syncCategories.syncAIAPIKeys == false)
        let rowAfterClear = await server.storedRow(
            userKey: "bgm:8842",
            kind: "ai_api_key",
            recordKey: deepseekProfile.keychainAccountName
        )
        #expect(rowAfterClear?.dto == nil)
        #expect(rowAfterClear?.deletedAtMs != nil)
        #expect(deviceA.ai.apiKey(for: deepseekProfile) == "sk-deepseek-secret-999")
        #expect(credsA.read(deepseekProfile.keychainAccountName) != nil)
    }

    @Test("Same-provider API key conflict uses real save timestamp rather than toggle-enable time, while merging distinct providers")
    func sameProviderConflictUsesRealSaveTimestamp() async throws {
        let server = MockSyncServer()
        let (mac, suiteMac, _) = try makeSignedInDevice(transport: server)
        let (iphone, suitePhone, _) = try makeSignedInDevice(transport: server)
        defer {
            UserDefaults(suiteName: suiteMac)?.removePersistentDomain(forName: suiteMac)
            UserDefaults(suiteName: suitePhone)?.removePersistentDomain(forName: suitePhone)
        }

        let deepseek = mac.ai.profile(for: .deepseek)
        let gemini = iphone.ai.profile(for: .gemini)

        // Mac saved a fresher DeepSeek key at T=5000 and enables key sync first.
        #expect(mac.ai.saveAPIKey("sk-mac-fresh", for: deepseek) == nil)
        mac.ai.setAPIKeyUpdatedAtForTesting(Date(timeIntervalSince1970: 5_000), forAccount: deepseek.keychainAccountName)
        mac.syncCategories.syncAIAPIKeys = true
        await mac.syncServerUnified(reason: .manual, suppressToast: true)

        // iPhone has an OLDER DeepSeek key (T=1000) plus a Gemini key (T=2000), and enables sync LATER.
        #expect(iphone.ai.saveAPIKey("sk-iphone-stale", for: deepseek) == nil)
        iphone.ai.setAPIKeyUpdatedAtForTesting(Date(timeIntervalSince1970: 1_000), forAccount: deepseek.keychainAccountName)
        #expect(iphone.ai.saveAPIKey("sk-iphone-gemini", for: gemini) == nil)
        iphone.ai.setAPIKeyUpdatedAtForTesting(Date(timeIntervalSince1970: 2_000), forAccount: gemini.keychainAccountName)
        iphone.syncCategories.syncAIAPIKeys = true
        await iphone.syncServerUnified(reason: .manual, suppressToast: true)

        // Mac's genuinely fresher DeepSeek key must win on iPhone, not get clobbered by iPhone toggling later.
        #expect(iphone.ai.apiKey(for: deepseek) == "sk-mac-fresh")
        #expect(iphone.ai.apiKey(for: gemini) == "sk-iphone-gemini")

        // Mac pulls and receives iPhone's distinct Gemini key while keeping its fresh DeepSeek key.
        await mac.syncServerUnified(reason: .manual, suppressToast: true)
        #expect(mac.ai.apiKey(for: deepseek) == "sk-mac-fresh")
        #expect(mac.ai.apiKey(for: gemini) == "sk-iphone-gemini")
    }

    @Test("Import banner clears when remote keys are wiped and uses cloud-first overwrite when tapped")
    func importBannerClearsOnRemoteWipeAndImportsCloudFirst() async throws {
        let server = MockSyncServer()
        let (mac, suiteMac, _) = try makeSignedInDevice(transport: server)
        let (iphone, suitePhone, _) = try makeSignedInDevice(transport: server)
        defer {
            UserDefaults(suiteName: suiteMac)?.removePersistentDomain(forName: suiteMac)
            UserDefaults(suiteName: suitePhone)?.removePersistentDomain(forName: suitePhone)
        }

        let deepseek = mac.ai.profile(for: .deepseek)
        #expect(mac.ai.saveAPIKey("sk-cloud-v1", for: deepseek) == nil)
        mac.syncCategories.syncAIAPIKeys = true
        await mac.syncServerUnified(reason: .manual, suppressToast: true)

        // iPhone has syncAIAPIKeys == false -> sees banner.
        await iphone.syncServerUnified(reason: .manual, suppressToast: true)
        #expect(iphone.hasRemoteAIAPIKeysAvailable == true)

        // Mac wipes remote keys -> iPhone syncs -> banner auto-hides, and iPhone's local Keychain is never wiped!
        await mac.clearRemoteAIAPIKeys()
        await iphone.syncServerUnified(reason: .manual, suppressToast: true)
        #expect(iphone.hasRemoteAIAPIKeysAvailable == false)

        // Mac uploads v2 (after the wipe); iPhone has a newer local key -> tapping "开启并导入" still imports cloud v2.
        let futureCloud = Date.now.addingTimeInterval(10)
        let futureLocal = Date.now.addingTimeInterval(20)
        #expect(mac.ai.saveAPIKey("sk-cloud-v2", for: deepseek) == nil)
        mac.ai.setAPIKeyUpdatedAtForTesting(futureCloud, forAccount: deepseek.keychainAccountName)
        mac.syncCategories.syncAIAPIKeys = true
        await mac.syncServerUnified(reason: .manual, suppressToast: true)

        #expect(iphone.ai.saveAPIKey("sk-iphone-local", for: deepseek) == nil)
        iphone.ai.setAPIKeyUpdatedAtForTesting(futureLocal, forAccount: deepseek.keychainAccountName)
        await iphone.syncServerUnified(reason: .manual, suppressToast: true)
        #expect(iphone.hasRemoteAIAPIKeysAvailable == true)
        #expect(iphone.ai.apiKey(for: deepseek) == "sk-iphone-local")

        iphone.enableAIAPIKeySyncAndImport()
        await iphone.syncServerUnified(reason: .manual, suppressToast: true)
        #expect(iphone.ai.apiKey(for: deepseek) == "sk-cloud-v2")
        #expect(iphone.hasRemoteAIAPIKeysAvailable == false)
    }

    @Test("Switching SyncServer URL automatically disables AI API key sync to prevent leaking keys to a new server")
    func switchingServerURLDisablesAPIKeySync() async throws {
        let serverA = MockSyncServer(serverID: "srv-a")
        let serverB = MockSyncServer(serverID: "srv-b")
        let (mac, suiteMac, _) = try makeSignedInDevice(transport: serverA, serverURL: "https://sync-a.example.com")
        defer { UserDefaults(suiteName: suiteMac)?.removePersistentDomain(forName: suiteMac) }

        let deepseek = mac.ai.profile(for: .deepseek)
        #expect(mac.ai.saveAPIKey("sk-home-only-secret", for: deepseek) == nil)
        mac.syncCategories.syncAIAPIKeys = true
        await mac.syncServerUnified(reason: .manual, suppressToast: true)
        #expect(await serverA.storedKinds(for: "bgm:8842").contains("ai_api_key"))

        // Switch transport & URL to a different SyncServer.
        mac.progressSyncClient = ProgressSyncClient(transport: serverB)
        mac.preferenceSyncClient = PreferenceSyncClient(transport: serverB)
        try mac.saveProgressSyncConfiguration(
            enabled: true,
            serverURL: "https://sync-b.example.com",
            fallbackServerURL: "",
            tokenInput: "doki_other_token"
        )
        #expect(mac.syncCategories.syncAIAPIKeys == false)
        await mac.syncServerUnified(reason: .manual, suppressToast: true)
        #expect(!(await serverB.storedKinds(for: "bgm:8842").contains("ai_api_key")))
    }

    @Test("Upgraded device with existing SyncServer cursor automatically seeds pre-existing personas, memories, and chat messages")
    func upgradedDeviceWithExistingCursorSeedsPreExistingAIData() async throws {
        let server = MockSyncServer()
        let (iphone, suitePhone, _) = try makeSignedInDevice(transport: server)
        let (mac, suiteMac, _) = try makeSignedInDevice(transport: server)
        defer {
            UserDefaults(suiteName: suitePhone)?.removePersistentDomain(forName: suitePhone)
            UserDefaults(suiteName: suiteMac)?.removePersistentDomain(forName: suiteMac)
        }

        // Simulate an existing iPhone that created personas, memories & chat BEFORE upgrading to AI sync:
        // write them directly and pretend iPhone had already synced up to server seq 439 with empty dirtyKeys.
        let legacyPersona = AIPersona(
            id: "persona-char-legacy-77",
            name: "千束",
            sourceCharacterID: 77,
            workTitle: "莉可丽丝",
            summary: "元气满满的咖啡厅招牌",
            updatedAt: Date(timeIntervalSince1970: 1_750_000_000)
        )
        iphone.ai.applyRemotePersona(legacyPersona)
        iphone.ai.applyRemoteMemory(AIMemoryRecord(
            id: "mem-legacy-1",
            content: "喜欢轻百合日常番",
            category: "口味偏好",
            updatedAt: Date(timeIntervalSince1970: 1_750_000_010)
        ))
        iphone.ai.applyRemoteMessage(AIMessageRecord(
            id: "msg-legacy-1",
            conversationID: AICompanionModel.unifiedConversationID,
            role: .user,
            content: "历史聊天记录也要同步",
            state: .completed,
            createdAt: Date(timeIntervalSince1970: 1_750_000_020)
        ))

        // Clear seed flags & dirty keys while setting a non-nil pre-upgrade server seq (hasSynced == true).
        let scope = try #require(iphone.homeSyncStorageScope)
        iphone.defaults.removeObject(forKey: "doki.sync.ai-config-seeded.v1." + scope)
        iphone.defaults.removeObject(forKey: "doki.sync.ai-chat-seeded.v1." + scope)
        iphone.preferenceSyncState.dirtyKeys.removeAll()
        iphone.preferenceSyncState.editedAtByKey?.removeAll()
        iphone.preferenceSyncState.lastServerSeqByUser["bgm:8842"] = 0

        await iphone.syncServerUnified(reason: .manual, suppressToast: true)
        await mac.syncServerUnified(reason: .manual, suppressToast: true)

        #expect(mac.ai.personas.contains(where: { $0.id == "persona-char-legacy-77" && $0.name == "千束" }))
        #expect(mac.ai.memories.contains(where: { $0.id == "mem-legacy-1" && $0.content == "喜欢轻百合日常番" }))
        #expect(mac.ai.messages.contains(where: { $0.id == "msg-legacy-1" && $0.content == "历史聊天记录也要同步" }))
    }

    @Test("API key risk evaluator flags public HTTP and missing token accurately")
    func apiKeyRiskEvaluator() {
        let httpsWithToken = AISyncAPIKeyRiskAssessment.evaluate(
            config: ProgressSyncConfiguration(isEnabled: true, serverURL: "https://sync.example.com"),
            hasToken: true
        )
        #expect(httpsWithToken.isElevated == false)

        let lanWithToken = AISyncAPIKeyRiskAssessment.evaluate(
            config: ProgressSyncConfiguration(isEnabled: true, serverURL: "http://192.168.1.50:8787"),
            hasToken: true
        )
        #expect(lanWithToken.isElevated == false)

        let publicHTTP = AISyncAPIKeyRiskAssessment.evaluate(
            config: ProgressSyncConfiguration(isEnabled: true, serverURL: "http://sync.public-host.example:8787"),
            hasToken: true
        )
        #expect(publicHTTP.isElevated == true)

        let missingToken = AISyncAPIKeyRiskAssessment.evaluate(
            config: ProgressSyncConfiguration(isEnabled: true, serverURL: "https://sync.example.com"),
            hasToken: false
        )
        #expect(missingToken.isElevated == true)
    }

    @Test("Local backup archive v3 preserves AI settings, personas, and memories without ever exporting API keys")
    func localBackupExcludesAPIKeys() throws {
        let server = MockSyncServer()
        let (deviceA, suiteA, _) = try makeSignedInDevice(transport: server)
        let (deviceB, suiteB, _) = try makeSignedInDevice(transport: server)
        defer {
            UserDefaults(suiteName: suiteA)?.removePersistentDomain(forName: suiteA)
            UserDefaults(suiteName: suiteB)?.removePersistentDomain(forName: suiteB)
        }

        let profile = deviceA.ai.profile(for: .openai)
        deviceA.ai.selectProvider(.openai)
        deviceA.ai.updateActiveProfile { $0.modelID = "gpt-5" }
        _ = deviceA.ai.saveAPIKey("sk-super-secret-do-not-export", for: profile)
        deviceA.ai.upsertPersona(AIPersona(id: "persona-custom-1", name: "小埋"), activate: true)
        _ = deviceA.ai.addOrUpdateMemory(content: "偏好科幻机战", category: "口味偏好")

        let backupData = try deviceA.exportFullBackupData()
        let rawJSON = String(decoding: backupData, as: UTF8.self)
        #expect(!rawJSON.contains("sk-super-secret-do-not-export"))

        try deviceB.importFullBackupData(backupData)
        #expect(deviceB.ai.activeProfile.providerKind == .openai)
        #expect(deviceB.ai.activeProfile.modelID == "gpt-5")
        #expect(deviceB.ai.personas.contains(where: { $0.id == "persona-custom-1" && $0.name == "小埋" }))
        #expect(deviceB.ai.memories.contains(where: { $0.content == "偏好科幻机战" }))
        #expect(deviceB.ai.apiKey(for: profile) == nil)
    }

    @Test("Batch 1 sync hardening: AES-GCM API key encryption with shared token, IPv6 host check, translation deletion sync, and loopback Ollama guard")
    func batch1SyncHardening() async throws {
        // 1. Public domains starting with fd/fc must NOT be classified as private IPv6 ULA.
        #expect(AISyncAPIKeyRiskAssessment.isPrivateOrLocalHost("fd.example.com") == false)
        #expect(AISyncAPIKeyRiskAssessment.isPrivateOrLocalHost("fc.example.com") == false)
        #expect(AISyncAPIKeyRiskAssessment.isPrivateOrLocalHost("[fd00::1]") == true)
        #expect(AISyncAPIKeyRiskAssessment.isPrivateOrLocalHost("fe80::1") == true)

        // 2. Shared non-`doki_` SyncServer token encrypts API keys with AES-256-GCM on wire/DB.
        let server = MockSyncServer()
        let (deviceA, suiteA, _) = try makeSignedInDevice(transport: server, token: "shared-home-secret-xyz")
        let (deviceB, suiteB, _) = try makeSignedInDevice(transport: server, token: "shared-home-secret-xyz")
        defer {
            UserDefaults(suiteName: suiteA)?.removePersistentDomain(forName: suiteA)
            UserDefaults(suiteName: suiteB)?.removePersistentDomain(forName: suiteB)
        }

        let deepseek = deviceA.ai.profile(for: .deepseek)
        #expect(deviceA.ai.saveAPIKey("sk-e2e-encrypted-value", for: deepseek) == nil)
        deviceA.syncCategories.syncAIAPIKeys = true
        await deviceA.syncServerUnified(reason: .manual, suppressToast: true)

        let storedRow = try #require(await server.storedRow(
            userKey: "bgm:8842",
            kind: "ai_api_key",
            recordKey: deepseek.keychainAccountName
        ))
        let storedDTO = try #require(storedRow.dto)
        let storedPayload = try storedDTO.payload.decode(AISyncAPIKeyPayload.self)
        #expect(storedPayload.secret.isEmpty)
        #expect((storedPayload.encryptedSecret?.isEmpty ?? true) == false)
        #expect(!String(decoding: storedDTO.payload.data, as: UTF8.self).contains("sk-e2e-encrypted-value"))

        deviceB.syncCategories.syncAIAPIKeys = true
        await deviceB.syncServerUnified(reason: .manual, suppressToast: true)
        #expect(deviceB.ai.apiKey(for: deepseek) == "sk-e2e-encrypted-value")

        // 3. Clearing translation cache propagates tombstones to SyncServer.
        let srcText = "葬送のフリーレン テスト"
        let srcHash = AITranslationLanguageDetector.sourceHash(for: srcText)
        let trRecordKey = "\(AITranslationEntityType.subjectSynopsis.rawValue)|bgm-999|\(srcHash)"
        deviceA.ai.applyRemoteTranslation(
            entityType: AITranslationEntityType.subjectSynopsis.rawValue,
            entityID: "bgm-999",
            sourceHash: srcHash,
            translatedText: "测试译文",
            updatedAt: .now
        )
        deviceA.markPreferenceDirty(kind: .aiTranslation, recordKey: trRecordKey)
        await deviceA.syncServerUnified(reason: .manual, suppressToast: true)
        await deviceB.syncServerUnified(reason: .manual, suppressToast: true)
        #expect(deviceB.ai.cachedTranslation(entityType: .subjectSynopsis, entityID: "bgm-999", sourceText: srcText) == "测试译文")

        deviceA.ai.clearAllTranslationsCache()
        await deviceA.syncServerUnified(reason: .manual, suppressToast: true)
        await deviceB.syncServerUnified(reason: .manual, suppressToast: true)
        #expect(deviceB.ai.cachedTranslation(entityType: .subjectSynopsis, entityID: "bgm-999", sourceText: srcText) == nil)

        // 4. Remote loopback Ollama activeProfileID must not hijack local device's active profile.
        deviceB.ai.selectProvider(.gemini)
        let ollamaProfile = AIProviderProfile(
            id: "profile-ollama-local",
            providerKind: .ollama,
            displayName: "Local Ollama",
            baseURL: "http://127.0.0.1:11434/v1",
            modelID: "qwen3:8b"
        )
        let remoteSettings = AISyncSettingsPayload(
            activeProfileID: ollamaProfile.id,
            profiles: [AISyncProfileMetadata(from: ollamaProfile), AISyncProfileMetadata(from: deviceB.ai.activeProfile)],
            activePersonaID: deviceB.ai.activePersonaID,
            allowLibraryContext: true,
            allowProgressContext: true,
            webSearchSettings: AIWebSearchSettings(),
            autoTranslateForeignMetadata: false,
            aiSearchEnabled: false,
            confirmBeforeSendingScreenshot: true,
            watchAlongBubblesEnabled: false
        )
        deviceB.ai.applyRemoteSettings(remoteSettings, updatedAt: Date.now.addingTimeInterval(60))
        #expect(deviceB.ai.activeProfile.providerKind == .gemini)
    }
}
