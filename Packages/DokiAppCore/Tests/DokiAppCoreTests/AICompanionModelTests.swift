import Foundation
import Testing
@testable import DokiAppCore
import DokiCore
import DokiAI
import DokiDanmaku
import DokiPlayback

private final class StubAIHTTPTransport: AIHTTPTransport, @unchecked Sendable {
    let lock = NSLock()
    var streamHandler: @Sendable (URLRequest) async throws -> AIHTTPStreamResponse
    var dataHandler: @Sendable (URLRequest) async throws -> AIHTTPResponse

    init(
        dataHandler: @escaping @Sendable (URLRequest) async throws -> AIHTTPResponse = { _ in
            AIHTTPResponse(
                statusCode: 200,
                body: Data("{\"data\":[{\"id\":\"deepseek-flash\"},{\"id\":\"deepseek-v4-pro\"}]}".utf8)
            )
        },
        streamHandler: @escaping @Sendable (URLRequest) async throws -> AIHTTPStreamResponse = { _ in
            AIHTTPStreamResponse(statusCode: 200, chunks: AsyncThrowingStream { $0.finish() })
        }
    ) {
        self.dataHandler = dataHandler
        self.streamHandler = streamHandler
    }

    func data(for request: URLRequest) async throws -> AIHTTPResponse {
        try await dataHandler(request)
    }

    func stream(for request: URLRequest) async throws -> AIHTTPStreamResponse {
        try await streamHandler(request)
    }
}

@MainActor
@Suite("AICompanionModel Batch 1 Tests")
struct AICompanionModelTests {
    private func makeModel(
        transport: StubAIHTTPTransport = StubAIHTTPTransport(),
        scope: String = "device",
        dbURL: URL? = nil,
        suiteName: String? = nil,
        store: InMemoryCredentialStore? = nil
    ) -> (model: AICompanionModel, db: DokiUserDB, suite: String, store: InMemoryCredentialStore, dbURL: URL) {
        let resolvedSuite = suiteName ?? "doki.ai.test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: resolvedSuite)!
        let resolvedDBURL = dbURL ?? FileManager.default.temporaryDirectory
            .appendingPathComponent("doki-ai-test-\(UUID().uuidString).sqlite")
        let db = DokiUserDB(fileURL: resolvedDBURL)
        let credStore = store ?? InMemoryCredentialStore()
        let currentScope = scope
        let model = AICompanionModel(
            defaults: defaults,
            credentialStore: credStore,
            userDBProvider: { db },
            scopeProvider: { currentScope },
            client: AIProviderClient(transport: transport)
        )
        return (model, db, resolvedSuite, credStore, resolvedDBURL)
    }

    @Test("Default profile is DeepSeek deepseek-flash and Keychain persistence survives re-hydration")
    func profileAndKeychainPersistence() async {
        let suite = "doki.ai.persist.\(UUID().uuidString)"
        let dbURL = FileManager.default.temporaryDirectory.appendingPathComponent("doki-ai-persist-\(UUID().uuidString).sqlite")
        let store = InMemoryCredentialStore()

        let first = makeModel(dbURL: dbURL, suiteName: suite, store: store)
        #expect(first.model.activeProfile.providerKind == .deepseek)
        #expect(first.model.activeProfile.modelID == "deepseek-flash")
        #expect(!first.model.isActiveProviderReady)

        let saveError = first.model.saveAPIKey("sk-deepseek-12345", for: first.model.activeProfile)
        #expect(saveError == nil)
        #expect(first.model.isActiveProviderReady)
        #expect(first.model.settingsSummaryValue == "DeepSeek · deepseek-flash")

        first.model.updateActiveProfile { profile in
            profile.thinkingEnabled = false
        }

        // Simulate app relaunch with same UserDefaults suite & Keychain store.
        let second = makeModel(dbURL: dbURL, suiteName: suite, store: store)
        #expect(second.model.activeProfile.providerKind == .deepseek)
        #expect(second.model.activeProfile.thinkingEnabled == false)
        #expect(second.model.apiKey(for: second.model.activeProfile) == "sk-deepseek-12345")
        #expect(second.model.isActiveProviderReady)

        // Ensure Keychain secret is never leaked into UserDefaults.
        let defaultsDict = UserDefaults(suiteName: suite)!.dictionaryRepresentation()
        let dumped = String(describing: defaultsDict)
        #expect(!dumped.contains("sk-deepseek-12345"))
    }

    @Test("Streaming message updates reasoning + content and persists across restart")
    func streamingAndSQLitePersistence() async throws {
        let transport = StubAIHTTPTransport(streamHandler: { _ in
            let chunks = [
                Data("data: {\"choices\":[{\"delta\":{\"reasoning_content\":\"思考中\"}}]}\n\n".utf8),
                Data("data: {\"choices\":[{\"delta\":{\"content\":\"欢迎来到 Doki！\"}}]}\n\n".utf8),
                Data("data: [DONE]\n\n".utf8)
            ]
            return AIHTTPStreamResponse(
                statusCode: 200,
                chunks: AsyncThrowingStream { cont in
                    for c in chunks { cont.yield(c) }
                    cont.finish()
                }
            )
        })

        let suite = "doki.ai.stream.\(UUID().uuidString)"
        let dbURL = FileManager.default.temporaryDirectory.appendingPathComponent("doki-ai-stream-\(UUID().uuidString).sqlite")
        let store = InMemoryCredentialStore()

        let first = makeModel(transport: transport, dbURL: dbURL, suiteName: suite, store: store)
        _ = first.model.saveAPIKey("sk-deepseek-live", for: first.model.activeProfile)

        first.model.sendMessage("推荐一部轻松的日常番")
        for _ in 0..<50 where first.model.isStreaming {
            try await Task.sleep(for: .milliseconds(20))
        }
        first.db.flush()

        #expect(!first.model.isStreaming)
        #expect(first.model.conversations.count == 1)
        #expect(first.model.messages.count == 2)
        #expect(first.model.messages[1].reasoningContent == "思考中")
        #expect(first.model.messages[1].content == "欢迎来到 Doki！")
        #expect(first.model.messages[1].state == .completed)

        // Relaunch and confirm SQLite restores the conversation and messages.
        let relaunched = makeModel(transport: transport, dbURL: dbURL, suiteName: suite, store: store)
        #expect(relaunched.model.conversations.count == 1)
        #expect(relaunched.model.messages.count == 2)
        #expect(relaunched.model.messages[1].content == "欢迎来到 Doki！")
    }

    @Test("Stopping an in-flight stream marks assistant message cancelled without losing partial text")
    func stopStreamingPreservesPartialOutput() async throws {
        let transport = StubAIHTTPTransport(streamHandler: { _ in
            return AIHTTPStreamResponse(
                statusCode: 200,
                chunks: AsyncThrowingStream { cont in
                    cont.yield(Data("data: {\"choices\":[{\"delta\":{\"content\":\"部分回复\"}}]}\n\n".utf8))
                    Task {
                        try? await Task.sleep(for: .seconds(10))
                        cont.finish()
                    }
                }
            )
        })

        let ctx = makeModel(transport: transport)
        _ = ctx.model.saveAPIKey("sk-key", for: ctx.model.activeProfile)
        ctx.model.sendMessage("写一段长故事")

        for _ in 0..<40 where (ctx.model.messages.last?.content.isEmpty ?? true) {
            try await Task.sleep(for: .milliseconds(20))
        }
        ctx.model.stopStreaming()
        ctx.db.flush()

        #expect(!ctx.model.isStreaming)
        #expect(ctx.model.messages.last?.content == "部分回复")
        #expect(ctx.model.messages.last?.state == .cancelled)
    }

    @Test("Account scope isolation keeps conversations separate between guest and signed-in accounts")
    func accountScopeIsolation() async throws {
        let dbURL = FileManager.default.temporaryDirectory.appendingPathComponent("doki-ai-scope-\(UUID().uuidString).sqlite")
        let db = DokiUserDB(fileURL: dbURL)
        let store = InMemoryCredentialStore()
        let defaults = UserDefaults(suiteName: "doki.ai.scope.\(UUID().uuidString)")!
        var activeScope = "device"

        let transport = StubAIHTTPTransport(streamHandler: { _ in
            AIHTTPStreamResponse(
                statusCode: 200,
                chunks: AsyncThrowingStream { cont in
                    cont.yield(Data("data: {\"choices\":[{\"delta\":{\"content\":\"OK\"}}]}\n\n".utf8))
                    cont.yield(Data("data: [DONE]\n\n".utf8))
                    cont.finish()
                }
            )
        })

        let model = AICompanionModel(
            defaults: defaults,
            credentialStore: store,
            userDBProvider: { db },
            scopeProvider: { activeScope },
            client: AIProviderClient(transport: transport)
        )
        _ = model.saveAPIKey("sk-key", for: model.activeProfile)
        model.sendMessage("游客消息")
        for _ in 0..<50 where model.isStreaming {
            try await Task.sleep(for: .milliseconds(20))
        }
        db.flush()
        #expect(model.conversations.count == 1)

        activeScope = "direct:10086"
        model.reloadForCurrentScopeIfNeeded()
        #expect(model.conversations.isEmpty)
        #expect(model.messages.isEmpty)

        activeScope = "device"
        model.reloadForCurrentScopeIfNeeded()
        #expect(model.conversations.count == 1)
    }

    @Test("Multi-turn tool calling executes Doki tool and attaches deduplicated rich cards")
    func multiTurnToolCallingAndRichCards() async throws {
        final class Counter: @unchecked Sendable {
            let lock = NSLock()
            var count = 0
            func next() -> Int { lock.withLock { count += 1; return count } }
        }
        let roundCounter = Counter()

        let transport = StubAIHTTPTransport(streamHandler: { _ in
            let turn = roundCounter.next()
            if turn == 1 {
                let chunks = [
                    Data("data: {\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"call_search_1\",\"type\":\"function\",\"function\":{\"name\":\"search_anime_entities\",\"arguments\":\"{\\\"query\\\":\\\"芙莉莲\\\"}\"}}]}}]}\n\n".utf8),
                    Data("data: {\"choices\":[{\"delta\":{},\"finish_reason\":\"tool_calls\"}]}\n\n".utf8),
                    Data("data: [DONE]\n\n".utf8)
                ]
                return AIHTTPStreamResponse(statusCode: 200, chunks: AsyncThrowingStream { cont in
                    for c in chunks { cont.yield(c) }
                    cont.finish()
                })
            } else {
                let chunks = [
                    Data("data: {\"choices\":[{\"delta\":{\"content\":\"为你查到了《葬送的芙莉莲》，点下方卡片可以直接看详情哦！\"}}]}\n\n".utf8),
                    Data("data: [DONE]\n\n".utf8)
                ]
                return AIHTTPStreamResponse(statusCode: 200, chunks: AsyncThrowingStream { cont in
                    for c in chunks { cont.yield(c) }
                    cont.finish()
                })
            }
        })

        @MainActor
        final class MockExecutor: AICompanionToolExecuting {
            var executedCalls: [AIToolCall] = []
            func availableTools() -> [AIToolDefinition] {
                [AIToolDefinition(name: "search_anime_entities", description: "search", parametersSchemaJSON: #"{"type":"object","properties":{"query":{"type":"string"}}}"#)]
            }
            func execute(_ call: AIToolCall, allowLibrary: Bool, allowProgress: Bool) async -> AIToolExecutionOutput {
                executedCalls.append(call)
                return AIToolExecutionOutput(
                    toolCallID: call.id,
                    toolName: call.name,
                    content: #"{"subjects":[{"id":"bgm-400602","title":"葬送的芙莉莲"}]}"#,
                    summaryNote: "已查询站内「芙莉莲」· 1 条结果",
                    cards: [.subject(AISubjectCardData(id: "bgm-400602", title: "葬送的芙莉莲", rating: 8.6, year: 2023))]
                )
            }
            func searchCharacters(query: String) async throws -> [SearchEntityResult] { [] }
            func contractCharacter(_ entity: SearchEntityResult) async -> AIPersona {
                AIPersona(name: entity.displayName, sourceCharacterID: entity.bangumiID)
            }
        }

        let executor = MockExecutor()
        let dbURL = FileManager.default.temporaryDirectory.appendingPathComponent("doki-ai-tools-\(UUID().uuidString).sqlite")
        let db = DokiUserDB(fileURL: dbURL)
        let model = AICompanionModel(
            defaults: UserDefaults(suiteName: "doki.ai.tools.\(UUID().uuidString)")!,
            credentialStore: InMemoryCredentialStore(),
            userDBProvider: { db },
            scopeProvider: { "device" },
            client: AIProviderClient(transport: transport),
            toolExecutor: executor
        )
        _ = model.saveAPIKey("sk-key", for: model.activeProfile)
        model.sendMessage("帮我查一下芙莉莲")

        for _ in 0..<80 where model.isStreaming {
            try await Task.sleep(for: .milliseconds(20))
        }
        db.flush()

        #expect(executor.executedCalls.count == 1)
        #expect(model.messages.last?.content.contains("葬送的芙莉莲") == true)
        #expect(model.messages.last?.toolStatusNotes == ["已查询站内「芙莉莲」· 1 条结果"])
        #expect(model.messages.last?.richCards.count == 1)
    }

    @Test("Persona persistence, JSON export/import, and built-in deletion guard work cleanly")
    func personaContractAndImportExport() throws {
        let suite = "doki.ai.persona.\(UUID().uuidString)"
        let dbURL = FileManager.default.temporaryDirectory.appendingPathComponent("doki-ai-persona-\(UUID().uuidString).sqlite")
        let store = InMemoryCredentialStore()

        let first = makeModel(dbURL: dbURL, suiteName: suite, store: store)
        let custom = AIPersona(
            name: "高木同学",
            sourceCharacterID: 44123,
            workTitle: "擅长捉弄的高木同学",
            userAddressing: "西片",
            speechStyle: "笑眯眯地逗你",
            banterIntensity: .balanced
        )
        first.model.upsertPersona(custom, activate: true)
        first.db.flush()

        #expect(first.model.activePersona.name == "高木同学")
        let exported = try first.model.exportPersonaJSON(custom)

        // Built-in persona cannot be deleted.
        first.model.deletePersona(AIPersona.defaultBuiltInID)
        #expect(first.model.personas.contains(where: { $0.id == AIPersona.defaultBuiltInID }))

        // Rehydrate from SQLite
        let second = makeModel(dbURL: dbURL, suiteName: suite, store: store)
        #expect(second.model.personas.contains(where: { $0.name == "高木同学" }))
        #expect(second.model.activePersona.name == "高木同学")

        // Import exported JSON
        let imported = try second.model.importPersonaJSON(exported)
        #expect(imported.name == "高木同学")
        #expect(imported.userAddressing == "西片")
    }

    @Test("Source verification tool filters HTTP, token params, and zero-rule feeds without silently adding subscriptions")
    func sourceVerificationAntiHallucinationAndNoSilentAdd() async throws {
        let app = AppModel(
            defaults: UserDefaults(suiteName: "doki.ai.verify.\(UUID().uuidString)")!,
            environment: .testing(credentials: InMemoryCredentialStore())
        )
        #expect(app.sourceSubscriptions.isEmpty)

        let rawCatalogJSON = Data("""
        {
          "name": "社区聚合在线源",
          "mediaSources": [
            {
              "id": "demo-anime-site",
              "factoryId": "web-selector",
              "version": 2,
              "arguments": {
                "name": "示例在线番剧站",
                "tier": "t0",
                "searchConfig": {
                  "searchUrl": "https://video.example.org/search?q={keyword}",
                  "subjectFormatId": "a",
                  "channelFormatId": "index-grouped"
                }
              }
            },
            {
              "id": "demo-bt-skip",
              "factoryId": "mikan",
              "version": 1,
              "arguments": { "name": "蜜柑BT" }
            }
          ]
        }
        """.utf8)
        let decodedReport = try SourceRuleCatalog.decodeSubscription(rawCatalogJSON)

        let executor = AppModelAIToolExecutor(
            model: app,
            subscriptionPreviewer: { url, _ in
                if url.contains("bt-only") {
                    let report = SourceSubscriptionParseReport(
                        catalogName: "纯 BT 源",
                        rules: [],
                        totalEntries: 3,
                        skippedNonOnline: 3
                    )
                    return SourceSubscriptionPreview(
                        url: url,
                        suggestedName: "纯 BT 源",
                        report: report,
                        platformSupportedCount: 0,
                        alreadySubscribed: false
                    )
                }
                if url.contains("valid-anime") {
                    return SourceSubscriptionPreview(
                        url: url,
                        suggestedName: decodedReport.catalogName ?? "社区聚合在线源",
                        report: decodedReport,
                        platformSupportedCount: decodedReport.rules.count,
                        alreadySubscribed: false
                    )
                }
                throw DirectServiceError("HTTP 404")
            }
        )

        let call = AIToolCall(
            id: "call_verify_1",
            name: "verify_source_subscription_urls",
            argumentsJSON: """
            {
              "urls": [
                "http://insecure.example/a.json",
                "https://bad.example/s.json?token=leak123",
                "https://feeds.example/bt-only.json",
                "https://dead.example/404.json",
                "https://community.example/valid-anime.json"
              ]
            }
            """
        )

        let output = await executor.execute(call, allowLibrary: true, allowProgress: true)
        #expect(output.cards.count == 1)
        if case .sourceCandidate(let card) = output.cards.first {
            #expect(card.url == "https://community.example/valid-anime.json")
            #expect(card.usableRuleCount == 1)
            #expect(card.sampleSiteNames == ["示例在线番剧站"])
            #expect(card.formatSummary == "Animeko 在线源")
        } else {
            Issue.record("Expected verified sourceCandidate rich card")
        }
        // Strict safety invariant: verifying a subscription NEVER silently commits it.
        #expect(app.sourceSubscriptions.isEmpty)
    }

    @Test("Source Doctor diagnoses missing subscriptions and builds clean alternative search keywords")
    func sourceDoctorDiagnosisAndKeywordSuggestions() async {
        let app = AppModel(
            defaults: UserDefaults(suiteName: "doki.ai.doctor.\(UUID().uuidString)")!,
            environment: .testing(credentials: InMemoryCredentialStore())
        )
        let subject = Subject(
            id: "bgm-test-season2",
            bgmSubjectId: 999999,
            title: "葬送的芙莉莲：旅途篇 第二季",
            originalTitle: "葬送のフリーレン",
            tagline: "",
            synopsis: "奇幻旅途",
            year: 2026,
            season: "2026春",
            genres: ["奇幻"],
            posterAsset: nil,
            backdropAsset: nil,
            accentHex: "3B82F6",
            rating: 8.6,
            totalEpisodes: 12,
            weekday: 5,
            broadcastTime: "23:00",
            followState: .watching,
            updateState: .available,
            isSeasonPick: true,
            aliases: ["芙莉莲", "Frieren"]
        )
        app.catalogSubjects[subject.id] = subject

        let keywords = AppModelAIToolExecutor.buildAlternativeSearchKeywords(for: subject)
        #expect(keywords.contains("葬送的芙莉莲：旅途篇"))
        #expect(keywords.contains("葬送的芙莉莲"))
        #expect(keywords.contains("芙莉莲"))

        let executor = AppModelAIToolExecutor(model: app)
        let call = AIToolCall(
            id: "call_doctor_1",
            name: "diagnose_subject_sources",
            argumentsJSON: #"{"subject_id":"bgm-test-season2"}"#
        )
        let output = await executor.execute(call, allowLibrary: true, allowProgress: true)
        #expect(output.cards.count == 1)
        if case .sourceDoctor(let doctor) = output.cards.first {
            #expect(doctor.severity == AISourceDoctorCardData.Severity.missingSubscriptions)
            #expect(doctor.subjectID == subject.id)
            #expect(doctor.canTriggerSourceSearch)
            #expect(!doctor.suggestedKeywords.isEmpty)
        } else {
            Issue.record("Expected sourceDoctor rich card")
        }
    }

    @Test("Metadata translation persists permanently in DokiUserDB, reuses 0ms cache on restart, and preserves original on error")
    func metadataTranslationCacheToggleBatchAndOfflineError() async throws {
        final class CallCounter: @unchecked Sendable {
            let lock = NSLock()
            var count = 0
            func inc() -> Int { lock.withLock { count += 1; return count } }
        }
        let calls = CallCounter()
        let suite = "doki.ai.translate.\(UUID().uuidString)"
        let dbURL = FileManager.default.temporaryDirectory.appendingPathComponent("doki-ai-tr-\(UUID().uuidString).sqlite")
        let store = InMemoryCredentialStore()

        let transport = StubAIHTTPTransport(streamHandler: { req in
            _ = calls.inc()
            let body = req.httpBody.map { String(decoding: $0, as: UTF8.self) } ?? ""
            let reply: String
            if body.contains("ep-101") {
                reply = #"[{"id":"ep-101","title":"启程之日"},{"id":"ep-102","title":"星夜的约定"}]"#
            } else {
                reply = "这是一个关于千年精灵踏上重新认识人类之旅的故事。"
            }
            let escaped = (try? String(data: JSONEncoder().encode(reply), encoding: .utf8)) ?? "\"\""
            let sse = "data: {\"choices\":[{\"delta\":{\"content\":\(escaped)}}]}\n\ndata: [DONE]\n\n"
            return AIHTTPStreamResponse(statusCode: 200, chunks: AsyncThrowingStream { cont in
                cont.yield(Data(sse.utf8))
                cont.finish()
            })
        })

        let db1 = DokiUserDB(fileURL: dbURL)
        let model1 = AICompanionModel(
            defaults: UserDefaults(suiteName: suite)!,
            credentialStore: store,
            userDBProvider: { db1 },
            scopeProvider: { "device" },
            client: AIProviderClient(transport: transport)
        )
        _ = model1.saveAPIKey("sk-key", for: model1.activeProfile)

        let jpSynopsis = "千年以上生きるエルフが、人間を知るための旅に出る物語。"
        await model1.translateMetadata(
            entityType: .subjectSynopsis,
            entityID: "bgm-400602",
            sourceText: jpSynopsis
        )
        db1.flush()

        #expect(calls.count == 1)
        #expect(model1.isShowingTranslatedMetadata(entityType: .subjectSynopsis, entityID: "bgm-400602", sourceText: jpSynopsis))
        #expect(model1.cachedTranslation(entityType: .subjectSynopsis, entityID: "bgm-400602", sourceText: jpSynopsis) == "这是一个关于千年精灵踏上重新认识人类之旅的故事。")

        // Toggle back to original Japanese and back to translated with 0 extra API calls.
        model1.toggleMetadataTranslationDisplay(entityType: .subjectSynopsis, entityID: "bgm-400602", sourceText: jpSynopsis)
        #expect(!model1.isShowingTranslatedMetadata(entityType: .subjectSynopsis, entityID: "bgm-400602", sourceText: jpSynopsis))
        model1.toggleMetadataTranslationDisplay(entityType: .subjectSynopsis, entityID: "bgm-400602", sourceText: jpSynopsis)
        #expect(model1.isShowingTranslatedMetadata(entityType: .subjectSynopsis, entityID: "bgm-400602", sourceText: jpSynopsis))

        // Batch season episode translation executes 1 API call for 2 episodes.
        await model1.translateSeasonEpisodes(
            subjectID: "bgm-400602",
            subjectTitle: "葬送的芙莉莲",
            episodes: [
                AITranslationEpisodeInput(id: "ep-101", numberLabel: "第 1 话", title: "旅立ちの日"),
                AITranslationEpisodeInput(id: "ep-102", numberLabel: "第 2 话", title: "星夜の約束")
            ]
        )
        db1.flush()
        #expect(calls.count == 2)
        #expect(model1.displayedEpisodeTitle(episodeID: "ep-101", originalTitle: "旅立ちの日") == "启程之日")
        #expect(model1.displayedEpisodeTitle(episodeID: "ep-102", originalTitle: "星夜の約束") == "星夜的约定")

        // Simulate app restart with fresh AICompanionModel reading from same SQLite DB -> 0ms cache hit, 0 network calls!
        let db2 = DokiUserDB(fileURL: dbURL)
        let offlineTransport = StubAIHTTPTransport(streamHandler: { _ in
            throw AIError.networkFailure("offline")
        })
        let model2 = AICompanionModel(
            defaults: UserDefaults(suiteName: suite)!,
            credentialStore: store,
            userDBProvider: { db2 },
            scopeProvider: { "device" },
            client: AIProviderClient(transport: offlineTransport)
        )
        #expect(model2.cachedTranslation(entityType: .subjectSynopsis, entityID: "bgm-400602", sourceText: jpSynopsis) == "这是一个关于千年精灵踏上重新认识人类之旅的故事。")
        #expect(model2.displayedEpisodeTitle(episodeID: "ep-101", originalTitle: "旅立ちの日") == "启程之日")
        #expect(model2.translationCacheStats().count == 3)

        // Offline translation of uncached Japanese text surfaces error while keeping cache clean.
        let uncachedBio = "日本の女性声優。代表作に多数の人気アニメがある。"
        await model2.translateMetadata(entityType: .personBio, entityID: "person-1", sourceText: uncachedBio)
        #expect(model2.cachedTranslation(entityType: .personBio, entityID: "person-1", sourceText: uncachedBio) == nil)
        #expect(model2.translationError(entityType: .personBio, entityID: "person-1", sourceText: uncachedBio) != nil)

        // Clearing translation cache empties both SQLite and in-memory state.
        model2.clearAllTranslationsCache()
        db2.flush()
        #expect(model2.translationCacheStats().count == 0)
        #expect(model2.cachedTranslation(entityType: .subjectSynopsis, entityID: "bgm-400602", sourceText: jpSynopsis) == nil)
    }

    @Test("Bond memories persist in SQLite, review drafts clamp to 380 chars, and dual-persona tea party appends second turn")
    func bondMemoriesReviewDraftAndDualPersonaTeaParty() async throws {
        let suite = "doki.ai.b5.\(UUID().uuidString)"
        let dbURL = FileManager.default.temporaryDirectory.appendingPathComponent("doki-ai-b5-\(UUID().uuidString).sqlite")
        let store = InMemoryCredentialStore()

        final class TurnCounter: @unchecked Sendable {
            let lock = NSLock()
            var n = 0
            func next() -> Int { lock.withLock { n += 1; return n } }
        }
        let turns = TurnCounter()
        let transport = StubAIHTTPTransport(streamHandler: { _ in
            let idx = turns.next()
            let text = idx == 1 ? "我是第一角色芙莉莲的回复。" : "我是第二角色高木同学的接话吐槽！"
            let escaped = (try? String(data: JSONEncoder().encode(text), encoding: .utf8)) ?? "\"\""
            let sse = "data: {\"choices\":[{\"delta\":{\"content\":\(escaped)}}]}\n\ndata: [DONE]\n\n"
            return AIHTTPStreamResponse(statusCode: 200, chunks: AsyncThrowingStream { cont in
                cont.yield(Data(sse.utf8))
                cont.finish()
            })
        })

        let db1 = DokiUserDB(fileURL: dbURL)
        let model1 = AICompanionModel(
            defaults: UserDefaults(suiteName: suite)!,
            credentialStore: store,
            userDBProvider: { db1 },
            scopeProvider: { "device" },
            client: AIProviderClient(transport: transport)
        )
        _ = model1.saveAPIKey("sk-key", for: model1.activeProfile)

        // Bond memories persist and reload cleanly.
        let mem = try #require(model1.addOrUpdateMemory(content: "偏爱治愈日常、讨厌刀子", category: "口味偏好"))
        db1.flush()
        #expect(model1.memories.count == 1)

        // Dual-persona tea party triggers second character automatically.
        let partner = AIPersona(id: "persona-takagi", name: "高木同学", workTitle: "擅长捉弄的高木同学")
        model1.upsertPersona(partner, activate: false)
        model1.teaPartySecondPersonaID = partner.id

        model1.sendMessage("今晚看什么好？")
        for _ in 0..<80 where model1.isStreaming {
            try await Task.sleep(for: .milliseconds(20))
        }
        db1.flush()
        let assistantReplies = model1.messages.filter { $0.role == .assistant }
        #expect(assistantReplies.count == 2)
        #expect(assistantReplies[1].personaID == partner.id)
        #expect(assistantReplies[1].content.contains("高木同学"))

        // Rehydrate memories from SQLite and verify deletion.
        let db2 = DokiUserDB(fileURL: dbURL)
        let model2 = AICompanionModel(
            defaults: UserDefaults(suiteName: suite)!,
            credentialStore: store,
            userDBProvider: { db2 },
            scopeProvider: { "device" }
        )
        #expect(model2.memories.contains(where: { $0.id == mem.id }))
        model2.deleteMemory(mem.id)
        db2.flush()
        #expect(model2.memories.isEmpty)

        // Review draft tool strictly clamps to <= 380 characters.
        let app = AppModel(
            defaults: UserDefaults(suiteName: "doki.ai.review.\(UUID().uuidString)")!,
            environment: .testing(credentials: InMemoryCredentialStore())
        )
        app.usesFixtures = true
        let sampleTitle = app.library.subjects.first?.title ?? "星海邮差"
        let executor = AppModelAIToolExecutor(model: app)
        let longText = String(repeating: "神作", count: 250) // 500 chars
        let reviewOut = await executor.execute(
            AIToolCall(
                id: "call_rev",
                name: "draft_bangumi_review",
                argumentsJSON: #"{"query":"\#(sampleTitle)","draft_text":"\#(longText)","suggested_rate":9,"tags":["奇幻","治愈"]}"#
            ),
            allowLibrary: true,
            allowProgress: true
        )
        if case .reviewDraft(let card) = reviewOut.cards.first {
            #expect(card.draftText.count == 380)
            #expect(card.suggestedRate == 9)
        } else {
            Issue.record("Expected reviewDraft rich card")
        }
    }

    @Test("QA regression: retry deletes SQLite orphans & Tea Party partner failures preserve primary reply")
    func qaRetrySQLiteCleanupAndTeaPartyErrorIsolation() async throws {
        final class Counter: @unchecked Sendable {
            let lock = NSLock()
            var n = 0
            func next() -> Int { lock.withLock { n += 1; return n } }
        }
        let counter = Counter()
        let transport = StubAIHTTPTransport(streamHandler: { _ in
            let turn = counter.next()
            if turn == 2 {
                // Fail Tea Party partner on turn 2
                throw AIError.httpStatus(429, "rate limit")
            }
            let text = "回复 #\(turn)"
            let escaped = (try? String(data: JSONEncoder().encode(text), encoding: .utf8)) ?? "\"\""
            let sse = "data: {\"choices\":[{\"delta\":{\"content\":\(escaped)}}]}\n\ndata: [DONE]\n\n"
            return AIHTTPStreamResponse(statusCode: 200, chunks: AsyncThrowingStream { cont in
                cont.yield(Data(sse.utf8))
                cont.finish()
            })
        })

        let suite = "doki.ai.qa.retry.\(UUID().uuidString)"
        let dbURL = FileManager.default.temporaryDirectory.appendingPathComponent("doki-ai-qa-retry-\(UUID().uuidString).sqlite")
        let store = InMemoryCredentialStore()
        let ctx = makeModel(transport: transport, dbURL: dbURL, suiteName: suite, store: store)
        _ = ctx.model.saveAPIKey("sk-key", for: ctx.model.activeProfile)

        let partner = AIPersona(id: "persona-partner", name: "高木同学")
        ctx.model.upsertPersona(partner, activate: false)
        ctx.model.teaPartySecondPersonaID = partner.id

        ctx.model.sendMessage("你好呀")
        for _ in 0..<80 where ctx.model.isStreaming {
            try await Task.sleep(for: .milliseconds(20))
        }
        ctx.db.flush()

        // Primary reply must stay `.completed`, while partner bubble is `.failed` (not stuck `.streaming`!).
        let assistantsAfterFail = ctx.model.messages.filter { $0.role == .assistant }
        #expect(assistantsAfterFail.count == 2)
        #expect(assistantsAfterFail[0].state == .completed)
        #expect(assistantsAfterFail[0].content == "回复 #1")
        if case .failed = assistantsAfterFail[1].state {
            // Expected
        } else {
            Issue.record("Expected partner bubble to transition to .failed")
        }

        // Now retry: must pop BOTH assistant bubbles from memory AND SQLite before regenerating!
        ctx.model.teaPartySecondPersonaID = nil
        ctx.model.retryLastMessage()
        for _ in 0..<80 where ctx.model.isStreaming {
            try await Task.sleep(for: .milliseconds(20))
        }
        ctx.db.flush()

        #expect(ctx.model.messages.count == 2)
        #expect(ctx.model.messages[1].content == "回复 #3")

        // Relaunch from SQLite and verify NO zombie old assistant messages resurrected!
        let relaunched = makeModel(transport: transport, dbURL: dbURL, suiteName: suite, store: store)
        #expect(relaunched.model.messages.count == 2)
        #expect(relaunched.model.messages[1].content == "回复 #3")
    }

    @Test("QA regression: clearAllTranslationsCache is immediately synchronous and selectProvider cancels stale model refresh")
    func qaTranslationCacheSyncClearAndProviderSwitchRace() async throws {
        let suite = "doki.ai.qa.race.\(UUID().uuidString)"
        let dbURL = FileManager.default.temporaryDirectory.appendingPathComponent("doki-ai-qa-race-\(UUID().uuidString).sqlite")
        let slowModelsTransport = StubAIHTTPTransport(
            dataHandler: { _ in
                try await Task.sleep(for: .milliseconds(120))
                return AIHTTPResponse(statusCode: 200, body: Data(#"{"data":[{"id":"deepseek-leaked-model"}]}"#.utf8))
            },
            streamHandler: { _ in
                let sse = "data: {\"choices\":[{\"delta\":{\"content\":\"翻译结果\"}}]}\n\ndata: [DONE]\n\n"
                return AIHTTPStreamResponse(statusCode: 200, chunks: AsyncThrowingStream { c in
                    c.yield(Data(sse.utf8))
                    c.finish()
                })
            }
        )

        let ctx = makeModel(transport: slowModelsTransport, dbURL: dbURL, suiteName: suite)
        _ = ctx.model.saveAPIKey("sk-ds", for: ctx.model.activeProfile)

        await ctx.model.translateMetadata(entityType: .subjectSynopsis, entityID: "bgm-1", sourceText: "日本語のあらすじです。")
        #expect(ctx.model.translationCacheStats().count == 1)

        // Immediately check stats without manual db.flush()!
        ctx.model.clearAllTranslationsCache()
        #expect(ctx.model.translationCacheStats().count == 0)

        // Start refreshing DeepSeek models, then immediately switch to OpenAI before response arrives.
        let refreshTask = Task {
            await ctx.model.refreshModelsForActiveProfile()
        }
        try await Task.sleep(for: .milliseconds(20))
        ctx.model.selectProvider(.openai)
        await refreshTask.value

        #expect(ctx.model.activeProfile.providerKind == .openai)
        #expect(!ctx.model.activeProfile.discoveredModels.contains(where: { $0.id == "deepseek-leaked-model" }))
    }

    @Test("Agent intelligence: cross-turn card context anchors, clean filler replacement, and upgraded catalog/studio/mood tools")
    func agentCrossTurnContextAndUpgradedTools() async throws {
        final class RecordedBodies: @unchecked Sendable {
            let lock = NSLock()
            var bodies: [[String: Any]] = []
            func append(_ json: [String: Any]) { lock.withLock { bodies.append(json) } }
            func all() -> [[String: Any]] { lock.withLock { bodies } }
        }
        let recorded = RecordedBodies()
        let transport = StubAIHTTPTransport(streamHandler: { req in
            if let data = req.httpBody,
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                recorded.append(json)
            }
            let callCount = recorded.all().count
            if callCount == 1 {
                // Round 1: emits short filler + tool call
                let sse = """
                data: {"choices":[{"delta":{"content":"好的，我帮你查一下…"}}]}

                data: {"choices":[{"delta":{"tool_calls":[{"index":0,"id":"c1","type":"function","function":{"name":"get_studio_works","arguments":"{\\"studio\\":\\"京阿尼\\"}"}}]}}]}

                data: {"choices":[{"delta":{},"finish_reason":"tool_calls"}]}

                data: [DONE]

                """
                return AIHTTPStreamResponse(statusCode: 200, chunks: AsyncThrowingStream { c in
                    c.yield(Data(sse.utf8)); c.finish()
                })
            } else if callCount == 2 {
                // Round 2: clean final answer referencing card
                let sse = """
                data: {"choices":[{"delta":{"content":"京阿尼高分代表作推荐《冰菓》和《紫罗兰永恒花园》！"}}]}

                data: [DONE]

                """
                return AIHTTPStreamResponse(statusCode: 200, chunks: AsyncThrowingStream { c in
                    c.yield(Data(sse.utf8)); c.finish()
                })
            } else {
                // Follow-up turn 2: verify card anchor was injected in prior assistant message
                let sse = """
                data: {"choices":[{"delta":{"content":"第二部是《紫罗兰永恒花园》！"}}]}

                data: [DONE]

                """
                return AIHTTPStreamResponse(statusCode: 200, chunks: AsyncThrowingStream { c in
                    c.yield(Data(sse.utf8)); c.finish()
                })
            }
        })

        @MainActor
        final class StudioStubExecutor: AICompanionToolExecuting {
            func availableTools() -> [AIToolDefinition] {
                [AIToolDefinition(name: "get_studio_works", description: "studio", parametersSchemaJSON: #"{"type":"object","properties":{"studio":{"type":"string"}}}"#)]
            }
            func execute(_ call: AIToolCall, allowLibrary: Bool, allowProgress: Bool) async -> AIToolExecutionOutput {
                AIToolExecutionOutput(
                    toolCallID: call.id,
                    toolName: call.name,
                    content: #"{"studio":"京都动画","works":[{"id":"bgm-27364","title":"冰菓","rating":8.2},{"id":"bgm-183878","title":"紫罗兰永恒花园","rating":7.6}]}"#,
                    summaryNote: "已查阅厂牌「京都动画」评分最高作品 · 2 部",
                    cards: [
                        .subject(AISubjectCardData(id: "bgm-27364", title: "冰菓", rating: 8.2, year: 2012)),
                        .subject(AISubjectCardData(id: "bgm-183878", title: "紫罗兰永恒花园", rating: 7.6, year: 2018))
                    ]
                )
            }
            func searchCharacters(query: String) async throws -> [SearchEntityResult] { [] }
            func contractCharacter(_ entity: SearchEntityResult) async -> AIPersona { AIPersona(name: entity.displayName) }
        }

        let dbURL = FileManager.default.temporaryDirectory.appendingPathComponent("doki-ai-ctx-\(UUID().uuidString).sqlite")
        let db = DokiUserDB(fileURL: dbURL)
        let model = AICompanionModel(
            defaults: UserDefaults(suiteName: "doki.ai.ctx.\(UUID().uuidString)")!,
            credentialStore: InMemoryCredentialStore(),
            userDBProvider: { db },
            scopeProvider: { "device" },
            client: AIProviderClient(transport: transport),
            toolExecutor: StudioStubExecutor()
        )
        _ = model.saveAPIKey("sk-ds", for: model.activeProfile)

        // Turn 1
        model.sendMessage("京阿尼有什么高分代表作？")
        for _ in 0..<80 where model.isStreaming {
            try await Task.sleep(for: .milliseconds(20))
        }
        // Short filler "好的，我帮你查一下…" should be replaced by clean final reply!
        let turn1Reply = model.messages.last?.content ?? ""
        #expect(!turn1Reply.contains("我帮你查一下"))
        #expect(turn1Reply.contains("冰菓"))
        #expect(model.messages.last?.richCards.count == 2)

        // Turn 2: follow-up referencing "第二部"
        model.sendMessage("第二部讲什么的？")
        for _ in 0..<80 where model.isStreaming {
            try await Task.sleep(for: .milliseconds(20))
        }
        let bodies = recorded.all()
        #expect(bodies.count == 3)
        let turn2Msgs = (bodies.last?["messages"] as? [[String: Any]]) ?? []
        let assistantHistory = turn2Msgs.first(where: { ($0["role"] as? String) == "assistant" })?["content"] as? String ?? ""
        #expect(assistantHistory.contains("[已展示卡片:"))
        #expect(assistantHistory.contains("bgm-183878"))
        #expect(assistantHistory.contains("紫罗兰永恒花园"))

        // Mood mapping & upgraded AppModelAIToolExecutor fixture tests
        #expect(AppModelAIToolExecutor.mapMoodToBangumiTags("轻松治愈下饭") == ["日常", "治愈"])
        #expect(AppModelAIToolExecutor.mapMoodToBangumiTags("悬疑烧脑反转") == ["悬疑"])

        let app = AppModel(
            defaults: UserDefaults(suiteName: "doki.ai.tools.v2.\(UUID().uuidString)")!,
            environment: .testing(credentials: InMemoryCredentialStore())
        )
        app.usesFixtures = true
        let executor = AppModelAIToolExecutor(model: app)
        let toolNames = Set(executor.availableTools().map(\.name))
        #expect(toolNames.contains("get_studio_works"))
        #expect(toolNames.contains("browse_anime_catalog"))
        #expect(toolNames.contains("web_search"))

        let studioOut = await executor.execute(
            AIToolCall(id: "t1", name: "get_studio_works", argumentsJSON: #"{"studio":"京阿尼","sort":"score","limit":3}"#),
            allowLibrary: true,
            allowProgress: true
        )
        #expect(studioOut.content.contains("京都动画"))
        #expect(!studioOut.cards.isEmpty)

        let catalogOut = await executor.execute(
            AIToolCall(id: "t2", name: "browse_anime_catalog", argumentsJSON: #"{"tags":["科幻"],"sort":"score","limit":3}"#),
            allowLibrary: true,
            allowProgress: true
        )
        #expect(catalogOut.content.contains("items"))
        #expect(!catalogOut.cards.isEmpty)

        let weekOut = await executor.execute(
            AIToolCall(id: "t3", name: "get_broadcast_schedule", argumentsJSON: #"{"scope":"week"}"#),
            allowLibrary: true,
            allowProgress: true
        )
        #expect(weekOut.content.contains("\"scope\":\"week\""))
        #expect(weekOut.content.contains("today_weekday"))
    }

    @Test("Follow-up turn retains recent user image attachment and injects screenshot caption")
    func visionFollowUpRetainsImageAndCaption() async throws {
        final class RecordedBodies: @unchecked Sendable {
            let lock = NSLock()
            var bodies: [[String: Any]] = []
            func append(_ json: [String: Any]) { lock.withLock { bodies.append(json) } }
            func all() -> [[String: Any]] { lock.withLock { bodies } }
        }
        let recorded = RecordedBodies()
        let transport = StubAIHTTPTransport(streamHandler: { req in
            if let data = req.httpBody,
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                recorded.append(json)
            }
            let sse = "data: {\"choices\":[{\"delta\":{\"content\":\"看到了画面里的角色！\"}}]}\n\ndata: [DONE]\n\n"
            return AIHTTPStreamResponse(statusCode: 200, chunks: AsyncThrowingStream { c in
                c.yield(Data(sse.utf8)); c.finish()
            })
        })

        let ctx = makeModel(transport: transport)
        _ = ctx.model.saveAPIKey("sk-ds", for: ctx.model.activeProfile)

        let img = AIImageAttachment(
            mimeType: "image/jpeg",
            base64Data: Data("fake-jpeg".utf8).base64EncodedString(),
            detail: "high",
            caption: "《彻夜之歌》第 5 话 10:22"
        )
        ctx.model.sendMessage("这个人是谁啊", imageAttachment: img)
        for _ in 0..<80 where ctx.model.isStreaming {
            try await Task.sleep(for: .milliseconds(20))
        }

        // Follow-up text turn right after an image turn must STILL send the image + caption!
        ctx.model.sendMessage("是谁？")
        for _ in 0..<80 where ctx.model.isStreaming {
            try await Task.sleep(for: .milliseconds(20))
        }

        let bodies = recorded.all()
        #expect(bodies.count == 2)
        let followUpMessages = (bodies[1]["messages"] as? [[String: Any]]) ?? []
        let firstUser = followUpMessages.first(where: { ($0["role"] as? String) == "user" })
        let parts = (firstUser?["content"] as? [[String: Any]]) ?? []
        #expect(parts.contains(where: { ($0["type"] as? String) == "image_url" }))
        let textPart = parts.first(where: { ($0["type"] as? String) == "text" })?["text"] as? String ?? ""
        #expect(textPart.contains("《彻夜之歌》第 5 话 10:22"))
    }

    @Test(
        "Live end-to-end real-question agent evaluation (opt-in via DOKI_LIVE_AGENT_TEST=1)",
        .enabled(if: ProcessInfo.processInfo.environment["DOKI_LIVE_AGENT_TEST"] == "1")
    )
    func liveAgentRealQuestionsEvaluation() async throws {
        guard let apiKey = ProcessInfo.processInfo.environment["DEEPSEEK_API_KEY"]?.trimmingCharacters(in: .whitespacesAndNewlines),
              !apiKey.isEmpty else {
            Issue.record("DEEPSEEK_API_KEY is required when DOKI_LIVE_AGENT_TEST=1")
            return
        }

        let app = AppModel(
            defaults: UserDefaults(suiteName: "doki.ai.live.eval.\(UUID().uuidString)")!,
            environment: .testing(credentials: InMemoryCredentialStore())
        )
        app.usesFixtures = false
        let ai = app.ai
        ai.selectProvider(.deepseek)
        ai.updateActiveProfile { p in
            p.modelID = "deepseek-flash"
            p.thinkingEnabled = true
        }
        _ = ai.saveAPIKey(apiKey, for: ai.activeProfile)

        // Seed realistic local watched library so person/studio watched-intersection works live too.
        let seededWatched: [(Int, String, Int, Double, Int)] = [
            (1424, "轻音少女", 2009, 8.3, 9),
            (2585, "某科学的超电磁炮", 2009, 7.6, 8),
            (207195, "摇曳露营△", 2018, 8.2, 9),
            (135275, "为美好的世界献上祝福！", 2016, 7.7, 8)
        ]
        for (bgmID, title, year, rating, userRate) in seededWatched {
            let sid = "bgm-\(bgmID)"
            app.catalogSubjects[sid] = Subject(
                id: sid, bgmSubjectId: bgmID, title: title, originalTitle: title,
                tagline: "", synopsis: "", year: year, season: "TV", genres: ["日常", "动画"],
                posterAsset: nil, backdropAsset: nil, accentHex: "FB7299",
                rating: rating, totalEpisodes: 12, weekday: 1, broadcastTime: "",
                followState: .completed, updateState: .available, isSeasonPick: false
            )
            app.followOverrides[sid] = .completed
            app.accountCollectionRates[sid] = userRate
        }

        func ask(_ prompt: String, newChat: Bool, pageContext: AIPageContext? = nil) async throws -> AIMessageRecord {
            if newChat {
                ai.createNewConversation(context: pageContext)
            }
            let start = ContinuousClock.now
            ai.sendMessage(prompt, pageContext: pageContext)
            for _ in 0..<900 where ai.isStreaming {
                try await Task.sleep(for: .milliseconds(100))
            }
            let elapsed = start.duration(to: .now)
            let reply = try #require(ai.messages.last(where: { $0.role == .assistant }))
            let sections = Set(reply.richCards.compactMap { card -> String? in
                if case .subject(let s) = card { return "\(s.section?.rawValue ?? "nil")|\(s.listHeadline ?? "")|\(s.groupLabel ?? "")" }
                return nil
            })
            print("\n====================")
            print("Q (\(newChat ? "新对话" : "追问")): \(prompt)")
            print("耗时: \(elapsed)")
            print("状态: \(reply.state)")
            print("工具记录: \(reply.toolStatusNotes)")
            print("卡片(\(reply.richCards.count), 番剧分组=\(sections.count)): \(reply.richCards.map { card -> String in switch card { case .subject(let s): return "番剧[\(s.section?.rawValue ?? "-")/\(s.listHeadline ?? "-")]《\(s.title)》(\(s.rating.map { String(format: "%.1f", $0) } ?? "-"))"; case .studio(let st): return "厂牌「\(st.name)」"; case .credit(let c): return "人物「\(c.name)」"; default: return card.id } })")
            print("回复:\n\(reply.content)")
            print("====================\n")
            return reply
        }

        // Q1: 声优 × 我看过哪些作品（用户原话复现：必须保留人物档案卡 + 单一「我看过的作品」分组，绝不裂出三张面板！）
        let r0 = try await ask("丰崎爱生有哪些作品我看过？", newChat: true)
        #expect(r0.state == .completed)
        #expect(!r0.toolStatusNotes.isEmpty)
        #expect(r0.richCards.contains { if case .credit = $0 { return true }; return false })
        let r0SubjectSections = Set(r0.richCards.compactMap { card -> AISubjectCardSection? in
            if case .subject(let s) = card { return s.section }
            return nil
        })
        #expect(r0SubjectSections.count <= 1)
        #expect(!r0SubjectSections.contains(.library))

        // Q2: 声优普通介绍（含日文新字体名匹配，确保人物卡不被截断）
        let r0b = try await ask("介绍一下丰崎爱生和她的代表作", newChat: true)
        #expect(r0b.state == .completed)
        #expect(r0b.richCards.contains { if case .credit = $0 { return true }; return false })

        // Q3: 厂牌高分代表作
        let r1 = try await ask("帮我查一下京阿尼评分最高的代表作，推荐 3 部并说说各自亮点", newChat: true)
        #expect(r1.state == .completed)
        #expect(!r1.toolStatusNotes.isEmpty)
        #expect(!r1.content.isEmpty)

        // Q4: 紧接 Q3 的跨轮指代追问（检验是否不再失忆！）
        let r2 = try await ask("刚才提到的第二部主要声优是谁？大家对它口碑怎么样？", newChat: false)
        #expect(r2.state == .completed)
        #expect(!r2.content.isEmpty)

        // Q5: 题材 + 年份真实片库筛选
        let r3 = try await ask("2025 年以来有什么高分的科幻或悬疑动画？推荐 3 部", newChat: true)
        #expect(r3.state == .completed)
        #expect(!r3.toolStatusNotes.isEmpty)
        #expect(!r3.content.isEmpty)

        // Q6: 实时日期 + 放送表
        let r4 = try await ask("今天是几号周几？今晚有什么新番更新？", newChat: true)
        #expect(r4.state == .completed)
        #expect(!r4.toolStatusNotes.isEmpty)
        #expect(!r4.content.isEmpty)

        // Q7: 情绪氛围推荐（检验不再是假标题搜索！）
        let r5 = try await ask("下班好累，给我推荐几部轻松治愈下饭的日常番", newChat: true)
        #expect(r5.state == .completed)
        #expect(!r5.toolStatusNotes.isEmpty)
        #expect(!r5.content.isEmpty)

        // Q8: 通用联网搜索（站外最新情报）
        let r6 = try await ask("帮我联网查一下《葬送的芙莉莲》动画第二季是什么时候播出的？", newChat: true)
        #expect(r6.state == .completed)
        #expect(!r6.toolStatusNotes.isEmpty)
        #expect(!r6.content.isEmpty)

        // Q9: 携带无关页面上下文开启新话题（检验不把旧页面番剧串台进卡片）
        let staleContext = AIPageContext.subject(
            id: "bgm-400602",
            title: "葬送的芙莉莲",
            year: 2023,
            rating: 8.6,
            watchedEpisodes: 6,
            totalEpisodes: 28
        )
        let r7 = try await ask("最近加班好累，随便陪我聊聊天放松一下吧", newChat: true, pageContext: staleContext)
        #expect(r7.state == .completed)
        #expect(r7.richCards.isEmpty)
    }

    // MARK: - 28-Bug Regression Suite

    @Test("Bug #1/#19/#20/#26: page context isolation, built-in persona edit, progress privacy, scope-safe stop, persona fallback")
    func contextIsolationSpoilerPrivacyAndScopeStop() async throws {
        final class Recorder: @unchecked Sendable {
            let lock = NSLock()
            var bodies: [[String: Any]] = []
            func append(_ json: [String: Any]) { lock.withLock { bodies.append(json) } }
            func all() -> [[String: Any]] { lock.withLock { bodies } }
        }
        let recorded = Recorder()
        let transport = StubAIHTTPTransport(streamHandler: { req in
            if let data = req.httpBody,
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                recorded.append(json)
            }
            let sse = "data: {\"choices\":[{\"delta\":{\"content\":\"收到\"}}]}\n\ndata: [DONE]\n\n"
            return AIHTTPStreamResponse(statusCode: 200, chunks: AsyncThrowingStream { c in
                c.yield(Data(sse.utf8)); c.finish()
            })
        })
        let ctx = makeModel(transport: transport)
        _ = ctx.model.saveAPIKey("sk-key", for: ctx.model.activeProfile)

        // Bug #19: built-in persona edit is honored when building system prompt.
        let builtIn = try #require(ctx.model.personas.first(where: { $0.id == AIPersona.defaultBuiltInID }))
        var edited = builtIn
        edited.userAddressing = "指挥官"
        ctx.model.upsertPersona(edited, activate: true)
        #expect(ctx.model.activePersona.userAddressing == "指挥官")
        ctx.model.sendMessage("你好")
        for _ in 0..<80 where ctx.model.isStreaming {
            try await Task.sleep(for: .milliseconds(20))
        }
        let firstBody = try #require(recorded.all().first)
        let firstMsgs = try #require(firstBody["messages"] as? [[String: Any]])
        let systemText = try #require(firstMsgs.first(where: { ($0["role"] as? String) == "system" })?["content"] as? String)
        #expect(systemText.contains("指挥官"))
        #expect(!systemText.contains("剧透盾"))

        // Bug #20: progress privacy strips watched count / playback time / watching count.
        ctx.model.allowProgressContext = false
        let detailCtx = AIPageContext.subject(id: "bgm-1", title: "测试番", year: 2025, rating: 8.0, watchedEpisodes: 7, totalEpisodes: 12)
        let playerCtx = AIPageContext.player(subjectID: "bgm-1", subjectTitle: "测试番", episodeID: "ep-5", episodeLabel: "第 5 话", episodeTitle: "第五话", episodeSort: 5, currentTimeSeconds: 195)
        let detailPrompt = detailCtx.promptSummary(allowingProgress: false)
        #expect(!detailPrompt.contains("已看集数"))
        #expect(!detailPrompt.contains("7 集"))
        let playerPrompt = playerCtx.promptSummary(allowingProgress: false)
        #expect(!playerPrompt.contains("03:15"))
        let subtitle = try #require(playerCtx.badgeSubtitle)
        #expect(subtitle.contains("03:15"))
        #expect(!subtitle.contains("剧透"))
        // Broadcast context strips watching count too.
        let broadcastCtx = AIPageContext.broadcast(weekday: 3, dateLabel: "周三", watchingCount: 4)
        #expect(!broadcastCtx.promptSummary(allowingProgress: false).contains("4 部"))

        // Bug #1: switching conversations clears/restores page context; leaving player keeps anime context.
        let convA = AIConversationRecord(title: "A")
        let convB = AIConversationRecord(title: "B")
        ctx.model.conversations = [convA, convB]
        ctx.model.activeConversationID = convA.id
        ctx.model.activePageContext = detailCtx
        ctx.model.sendMessage("查一下", pageContext: detailCtx)
        for _ in 0..<80 where ctx.model.isStreaming {
            try await Task.sleep(for: .milliseconds(20))
        }
        ctx.model.selectConversation(convB.id)
        #expect(ctx.model.activePageContext == nil)
        ctx.model.selectConversation(convA.id)
        #expect(ctx.model.activePageContext == detailCtx)
        // Player conversation: same anime reuses, different anime starts fresh.
        ctx.model.openPlayerConversation(context: playerCtx)
        #expect(ctx.model.activeConversationID == convA.id)
        ctx.model.leavePlayerConversation(subjectID: "bgm-1", episodeSort: 5)
        if case .subject(let id, let title, _, _, _, _, _, _, _) = ctx.model.activePageContext {
            #expect(id == "bgm-1")
            #expect(title == "测试番")
        } else {
            Issue.record("Expected downgraded subject context after leaving player")
        }
        let otherPlayer = AIPageContext.player(subjectID: "bgm-999", subjectTitle: "另一部番", episodeID: "ep-1", episodeLabel: "第 1 话", episodeTitle: "", episodeSort: 1, currentTimeSeconds: 0)
        ctx.model.openPlayerConversation(context: otherPlayer)
        #expect(ctx.model.activeConversationID != convA.id)
        #expect(ctx.model.activePageContext == otherPlayer)

        // Bug #26a: switching account scope while streaming must persist cancellation under the OLD scope.
        var currentScope = "device"
        let dbURL = FileManager.default.temporaryDirectory.appendingPathComponent("doki-ai-scope-stop-\(UUID().uuidString).sqlite")
        let db = DokiUserDB(fileURL: dbURL)
        let slowTransport = StubAIHTTPTransport(streamHandler: { _ in
            AIHTTPStreamResponse(statusCode: 200, chunks: AsyncThrowingStream { c in
                c.yield(Data("data: {\"choices\":[{\"delta\":{\"content\":\"A账号回复\"}}]}\n\n".utf8))
                Task {
                    try? await Task.sleep(for: .seconds(10))
                    c.finish()
                }
            })
        })
        let scoped = AICompanionModel(
            defaults: UserDefaults(suiteName: "doki.ai.scope.stop.\(UUID().uuidString)")!,
            credentialStore: InMemoryCredentialStore(),
            userDBProvider: { db },
            scopeProvider: { currentScope },
            client: AIProviderClient(transport: slowTransport)
        )
        _ = scoped.saveAPIKey("sk-key", for: scoped.activeProfile)
        scoped.sendMessage("A账号的问题")
        for _ in 0..<60 where (scoped.messages.last?.content.isEmpty ?? true) {
            try await Task.sleep(for: .milliseconds(20))
        }
        currentScope = "direct:20001"
        scoped.reloadForCurrentScopeIfNeeded()
        db.flush()
        #expect(scoped.conversations.isEmpty)
        #expect(scoped.messages.isEmpty)
        // B account SQLite has no conversations from A.
        let bConvPayloads = db.loadAIConversationPayloads(scope: "direct:20001")
        #expect(bConvPayloads.isEmpty)
        let decoder = JSONDecoder()
        let aConvs = db.loadAIConversationPayloads(scope: "device").compactMap { try? decoder.decode(AIConversationRecord.self, from: $0) }
        #expect(aConvs.count == 1)
        let aMsgs = db.loadAIMessagePayloads(conversationID: aConvs[0].id, scope: "device").compactMap { try? decoder.decode(AIMessageRecord.self, from: $0) }
        #expect(aMsgs.count == 2)
        #expect(aMsgs.last?.state == .cancelled)
        #expect(aMsgs.last?.content == "A账号回复")

        // Bug #26b: stopping during reasoning (no visible text) removes the empty ghost bubble.
        let reasonTransport = StubAIHTTPTransport(streamHandler: { _ in
            AIHTTPStreamResponse(statusCode: 200, chunks: AsyncThrowingStream { c in
                c.yield(Data("data: {\"choices\":[{\"delta\":{\"reasoning_content\":\"思考中\"}}]}\n\n".utf8))
                Task {
                    try? await Task.sleep(for: .seconds(10))
                    c.finish()
                }
            })
        })
        let ghostCtx = makeModel(transport: reasonTransport)
        _ = ghostCtx.model.saveAPIKey("sk-key", for: ghostCtx.model.activeProfile)
        ghostCtx.model.sendMessage("思考阶段点停止")
        for _ in 0..<60 where (ghostCtx.model.messages.last?.reasoningContent?.isEmpty ?? true) {
            try await Task.sleep(for: .milliseconds(20))
        }
        ghostCtx.model.stopStreaming()
        ghostCtx.db.flush()
        #expect(ghostCtx.model.messages.count == 1) // only the user message remains
        #expect(ghostCtx.model.messages.last?.role == .user)

        // Bug #26c: deleted persona falls back to built-in Doki, never the currently active persona.
        let custom = AIPersona(id: "persona-gone", name: "已删除角色")
        ctx.model.upsertPersona(custom, activate: true)
        ctx.model.deletePersona(custom.id)
        let fallback = ctx.model.persona(for: "persona-gone")
        #expect(fallback.id == AIPersona.defaultBuiltInID)
    }

    @Test("Bug #2/#4/#5/#6/#7/#8/#18: multi-image merge, filler preservation, blank bubble retry, history budget, card order, recap display text, parallel tools")
    func streamingHistoryCardsRecapAndParallelTools() async throws {
        // Bug #2: consecutive user messages (after failed assistant filtered) keep BOTH images.
        let img1 = AIImageAttachment(mimeType: "image/jpeg", base64Data: "AQ==", detail: "high", caption: "《A》第 1 话 00:10")
        let img2 = AIImageAttachment(mimeType: "image/jpeg", base64Data: "Ag==", detail: "high", caption: "《B》第 2 话 00:20")
        let history: [AIMessageRecord] = [
            AIMessageRecord(conversationID: "c", role: .user, content: "图一", imageAttachment: img1),
            AIMessageRecord(conversationID: "c", role: .assistant, content: "", state: .failed("网络错误")),
            AIMessageRecord(conversationID: "c", role: .user, content: "图二", imageAttachment: img2)
        ]
        let built = AICompanionModel.buildWorkingMessages(from: history, maxHistoryCharacters: 24_000)
        #expect(built.count == 1)
        #expect(built[0].allImageAttachments.count == 2)
        #expect(built[0].text.contains("《A》第 1 话 00:10"))
        #expect(built[0].text.contains("《B》第 2 话 00:20"))

        // Bug #6: history budget trims oldest turns.
        var longHistory: [AIMessageRecord] = []
        for i in 0..<12 {
            longHistory.append(AIMessageRecord(conversationID: "c", role: .user, content: "问题\(i)" + String(repeating: "啊", count: 400)))
            longHistory.append(AIMessageRecord(conversationID: "c", role: .assistant, content: "回答\(i)" + String(repeating: "嗯", count: 400)))
        }
        let trimmed = AICompanionModel.buildWorkingMessages(from: longHistory, maxHistoryCharacters: 2_000)
        #expect(trimmed.count < longHistory.count)
        #expect(trimmed.count >= 2)
        #expect(trimmed.last?.text.contains("回答11") == true)

        // Bug #7: card order preserved exactly as executed (no reordering at completion).
        let execTransport = StubAIHTTPTransport(streamHandler: { _ in
            let sse = """
            data: {"choices":[{"delta":{"tool_calls":[{"index":0,"id":"c1","type":"function","function":{"name":"search_anime_entities","arguments":"{}"}},{"index":1,"id":"c2","type":"function","function":{"name":"search_anime_entities","arguments":"{}"}}]}}]}

            data: {"choices":[{"delta":{},"finish_reason":"tool_calls"}]}

            data: [DONE]

            """
            return AIHTTPStreamResponse(statusCode: 200, chunks: AsyncThrowingStream { c in
                c.yield(Data(sse.utf8)); c.finish()
            })
        })
        _ = execTransport
        // Bug #8: parallel tool calls run concurrently (both begin before either finishes).
        final class ConcurrencyProbe: @unchecked Sendable {
            let lock = NSLock()
            var active = 0
            var maxActive = 0
            func enter() { lock.withLock { active += 1; maxActive = max(maxActive, active) } }
            func leave() { lock.withLock { active -= 1 } }
        }
        let probe = ConcurrencyProbe()
        let parallelTransport = StubAIHTTPTransport(streamHandler: { _ in
            let sse = """
            data: {"choices":[{"delta":{"tool_calls":[{"index":0,"id":"c1","type":"function","function":{"name":"slow_tool","arguments":"{\\"n\\":1}"}},{"index":1,"id":"c2","type":"function","function":{"name":"slow_tool","arguments":"{\\"n\\":2}"}}]}}]}

            data: {"choices":[{"delta":{},"finish_reason":"tool_calls"}]}

            data: [DONE]

            """
            return AIHTTPStreamResponse(statusCode: 200, chunks: AsyncThrowingStream { c in
                c.yield(Data(sse.utf8)); c.finish()
            })
        })
        let turnCounter = ConcurrencyProbe()
        final class CallCount: @unchecked Sendable {
            let lock = NSLock()
            var n = 0
            func next() -> Int { lock.withLock { n += 1; return n } }
        }
        let streamCalls = CallCount()
        let parallelTransport2 = StubAIHTTPTransport(streamHandler: { _ in
            let call = streamCalls.next()
            if call == 1 {
                let sse = """
                data: {"choices":[{"delta":{"tool_calls":[{"index":0,"id":"c1","type":"function","function":{"name":"slow_tool","arguments":"{\\"n\\":1}"}},{"index":1,"id":"c2","type":"function","function":{"name":"slow_tool","arguments":"{\\"n\\":2}"}}]}}]}

                data: {"choices":[{"delta":{},"finish_reason":"tool_calls"}]}

                data: [DONE]

                """
                return AIHTTPStreamResponse(statusCode: 200, chunks: AsyncThrowingStream { c in
                    c.yield(Data(sse.utf8)); c.finish()
                })
            }
            let sse = "data: {\"choices\":[{\"delta\":{\"content\":\"并行完成\"}}]}\n\ndata: [DONE]\n\n"
            return AIHTTPStreamResponse(statusCode: 200, chunks: AsyncThrowingStream { c in
                c.yield(Data(sse.utf8)); c.finish()
            })
        })
        @MainActor
        final class SlowExecutor: AICompanionToolExecuting {
            let probe: ConcurrencyProbe
            init(probe: ConcurrencyProbe) { self.probe = probe }
            func availableTools() -> [AIToolDefinition] {
                [AIToolDefinition(name: "slow_tool", description: "slow", parametersSchemaJSON: #"{"type":"object","properties":{"n":{"type":"integer"}}}"#)]
            }
            func execute(_ call: AIToolCall, allowLibrary: Bool, allowProgress: Bool) async -> AIToolExecutionOutput {
                probe.enter()
                defer { probe.leave() }
                try? await Task.sleep(for: .milliseconds(120))
                let n = call.decodedArguments()["n"] as? Int ?? 0
                return AIToolExecutionOutput(
                    toolCallID: call.id,
                    toolName: call.name,
                    content: "{\"n\":\(n)}",
                    summaryNote: "tool \(n)",
                    cards: [.subject(AISubjectCardData(id: "bgm-\(n)", title: "作品\(n)"))]
                )
            }
            func searchCharacters(query: String) async throws -> [SearchEntityResult] { [] }
            func contractCharacter(_ entity: SearchEntityResult) async -> AIPersona { AIPersona(name: entity.displayName) }
        }
        let pDB = DokiUserDB(fileURL: FileManager.default.temporaryDirectory.appendingPathComponent("doki-ai-par-\(UUID().uuidString).sqlite"))
        let pModel = AICompanionModel(
            defaults: UserDefaults(suiteName: "doki.ai.par.\(UUID().uuidString)")!,
            credentialStore: InMemoryCredentialStore(),
            userDBProvider: { pDB },
            scopeProvider: { "device" },
            client: AIProviderClient(transport: parallelTransport2),
            toolExecutor: SlowExecutor(probe: probe)
        )
        _ = pModel.saveAPIKey("sk-key", for: pModel.activeProfile)
        let start = ContinuousClock.now
        pModel.sendMessage("并行工具")
        for _ in 0..<120 where pModel.isStreaming {
            try await Task.sleep(for: .milliseconds(20))
        }
        let elapsed = start.duration(to: .now)
        #expect(probe.maxActive == 2)
        #expect(elapsed < .milliseconds(2000))
        #expect(pModel.messages.last?.content == "并行完成")
        let cardIDs = (pModel.messages.last?.richCards ?? []).compactMap { card -> String? in
            if case .subject(let s) = card { return s.id }
            return nil
        }
        #expect(cardIDs == ["bgm-1", "bgm-2"])
        _ = parallelTransport
        _ = turnCounter

        // Bug #4: substantive Round-0 text (>80 chars) must NOT be erased by a short Round-1 filler.
        let multiRoundCalls = CallCount()
        let longProse = String(repeating: "这是一段很重要的分析内容，", count: 12) // > 80 chars
        let roundTransport = StubAIHTTPTransport(streamHandler: { _ in
            let call = multiRoundCalls.next()
            if call == 1 {
                let escaped = (try? String(data: JSONEncoder().encode(longProse), encoding: .utf8)) ?? "\"\""
                let sse = """
                data: {"choices":[{"delta":{"content":\(escaped)}}]}

                data: {"choices":[{"delta":{"tool_calls":[{"index":0,"id":"c1","type":"function","function":{"name":"slow_tool","arguments":"{}"}}]}}]}

                data: {"choices":[{"delta":{},"finish_reason":"tool_calls"}]}

                data: [DONE]

                """
                return AIHTTPStreamResponse(statusCode: 200, chunks: AsyncThrowingStream { c in
                    c.yield(Data(sse.utf8)); c.finish()
                })
            } else if call == 2 {
                let sse = """
                data: {"choices":[{"delta":{"content":"好的，我再查一下…"}}]}

                data: {"choices":[{"delta":{"tool_calls":[{"index":0,"id":"c2","type":"function","function":{"name":"slow_tool","arguments":"{}"}}]}}]}

                data: {"choices":[{"delta":{},"finish_reason":"tool_calls"}]}

                data: [DONE]

                """
                return AIHTTPStreamResponse(statusCode: 200, chunks: AsyncThrowingStream { c in
                    c.yield(Data(sse.utf8)); c.finish()
                })
            } else {
                let sse = "data: {\"choices\":[{\"delta\":{\"content\":\"最终结论\"}}]}\n\ndata: [DONE]\n\n"
                return AIHTTPStreamResponse(statusCode: 200, chunks: AsyncThrowingStream { c in
                    c.yield(Data(sse.utf8)); c.finish()
                })
            }
        })
        let rModel = AICompanionModel(
            defaults: UserDefaults(suiteName: "doki.ai.round.\(UUID().uuidString)")!,
            credentialStore: InMemoryCredentialStore(),
            userDBProvider: { DokiUserDB(fileURL: FileManager.default.temporaryDirectory.appendingPathComponent("doki-ai-round-\(UUID().uuidString).sqlite")) },
            scopeProvider: { "device" },
            client: AIProviderClient(transport: roundTransport),
            toolExecutor: SlowExecutor(probe: ConcurrencyProbe())
        )
        _ = rModel.saveAPIKey("sk-key", for: rModel.activeProfile)
        rModel.sendMessage("多轮工具")
        for _ in 0..<150 where rModel.isStreaming {
            try await Task.sleep(for: .milliseconds(20))
        }
        let finalText = rModel.messages.last?.content ?? ""
        #expect(finalText.contains(longProse))
        #expect(!finalText.contains("我再查一下"))
        #expect(finalText.contains("最终结论"))

        // Bug #5: final round with only reasoning/no text never leaves a blank `.completed` bubble.
        let emptyTransport = StubAIHTTPTransport(streamHandler: { _ in
            let sse = "data: {\"choices\":[{\"delta\":{\"reasoning_content\":\"只有思考\"}}]}\n\ndata: {\"choices\":[{\"delta\":{},\"finish_reason\":\"length\"}]}\n\ndata: [DONE]\n\n"
            return AIHTTPStreamResponse(statusCode: 200, chunks: AsyncThrowingStream { c in
                c.yield(Data(sse.utf8)); c.finish()
            })
        })
        let eModel = AICompanionModel(
            defaults: UserDefaults(suiteName: "doki.ai.empty.\(UUID().uuidString)")!,
            credentialStore: InMemoryCredentialStore(),
            userDBProvider: { DokiUserDB(fileURL: FileManager.default.temporaryDirectory.appendingPathComponent("doki-ai-empty-\(UUID().uuidString).sqlite")) },
            scopeProvider: { "device" },
            client: AIProviderClient(transport: emptyTransport)
        )
        _ = eModel.saveAPIKey("sk-key", for: eModel.activeProfile)
        eModel.sendMessage("只思考不回答")
        for _ in 0..<100 where eModel.isStreaming {
            try await Task.sleep(for: .milliseconds(20))
        }
        if case .failed = eModel.messages.last?.state {
            // expected: failed so retry is available
        } else {
            Issue.record("Expected failed state for empty final reply, got \(String(describing: eModel.messages.last?.state))")
        }

        // Bug #18: spoiler-free recap shows a clean bubble text, keeps the instruction for the model,
        // and excludes specials (OP/ED) from prior episodes.
        let recapTransport = StubAIHTTPTransport(streamHandler: { req in
            if let data = req.httpBody,
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let msgs = json["messages"] as? [[String: Any]] {
                let userTexts = msgs.filter { ($0["role"] as? String) == "user" }.map { $0["content"] as? String ?? "" }
                #expect(!userTexts.contains(where: { $0.contains("第 2 话") && $0.contains("已看前集资料") && $0.contains("OP 主题曲") }))
            }
            let sse = "data: {\"choices\":[{\"delta\":{\"content\":\"前情提要\"}}]}\n\ndata: [DONE]\n\n"
            return AIHTTPStreamResponse(statusCode: 200, chunks: AsyncThrowingStream { c in
                c.yield(Data(sse.utf8)); c.finish()
            })
        })
        let recapCtx = makeModel(transport: recapTransport)
        _ = recapCtx.model.saveAPIKey("sk-key", for: recapCtx.model.activeProfile)
        let subject = Subject(
            id: "bgm-recap", bgmSubjectId: 1, title: "测试番", originalTitle: "", tagline: "", synopsis: "",
            year: 2025, season: "TV", genres: [], posterAsset: nil, backdropAsset: nil, accentHex: "3B82F6",
            rating: 8.0, totalEpisodes: 12, weekday: 1, broadcastTime: "", followState: .watching,
            updateState: .available, isSeasonPick: false
        )
        let ep1 = Episode(id: "ep-1", bgmEpisodeId: 1, subjectID: subject.id, number: 1, sort: 1, title: "第一话", synopsis: "第一集简介", durationSeconds: 1440, airDate: nil, availability: .available)
        let epOp = Episode(id: "ep-op", bgmEpisodeId: 9, subjectID: subject.id, number: 0, sort: 1.5, title: "OP 主题曲", synopsis: "无", durationSeconds: 90, airDate: nil, availability: .available)
        let ep2 = Episode(id: "ep-2", bgmEpisodeId: 2, subjectID: subject.id, number: 2, sort: 2, title: "第二话", synopsis: "第二集简介", durationSeconds: 1440, airDate: nil, availability: .available)
        let ctx2 = AIPageContext.player(subjectID: subject.id, subjectTitle: subject.title, episodeID: ep2.id, episodeLabel: "第 2 话", episodeTitle: ep2.title, episodeSort: 2, currentTimeSeconds: 0)
        recapCtx.model.sendEpisodeRecap(subject: subject, currentEpisode: ep2, allEpisodes: [ep1, epOp, ep2], pageContext: ctx2)
        for _ in 0..<80 where recapCtx.model.isStreaming {
            try await Task.sleep(for: .milliseconds(20))
        }
        let recapUserMsg = recapCtx.model.messages.first(where: { $0.role == .user })
        #expect(recapUserMsg?.visibleText == "前情回顾：看到第 2 集之前")
        #expect(recapUserMsg?.content.contains("请帮我快速回顾") == true)
        #expect(recapUserMsg?.content.contains("OP 主题曲") == false)
        #expect(recapCtx.model.conversations.first?.title == "前情回顾：看到第 2 集之前")
    }

    @Test("Bug #22/#23/#24: review draft rejects missing subject; roadmap exceeds 8 with relations; creator works enriched")
    func toolsReviewDraftRoadmapAndEnrichment() async throws {
        let app = AppModel(
            defaults: UserDefaults(suiteName: "doki.ai.tools.bug.\(UUID().uuidString)")!,
            environment: .testing(credentials: InMemoryCredentialStore())
        )
        app.usesFixtures = false
        let executor = AppModelAIToolExecutor(model: app)

        // Bug #24: invalid subject id with no resolvable query -> error, NO reviewDraft card.
        let missing = await executor.execute(
            AIToolCall(id: "r1", name: "draft_bangumi_review", argumentsJSON: #"{"subject_id":"not-a-valid-id","draft_text":"写得很好"}"#),
            allowLibrary: true,
            allowProgress: true
        )
        #expect(missing.content.contains("subject_not_found"))
        #expect(missing.cards.isEmpty)

        // Bug #23: long series (>8 entries) is not truncated at 8 and carries relation labels.
        app.usesFixtures = false
        final class SeriesProbe: @unchecked Sendable {
            let lock = NSLock()
            var relationFetched = 0
            func inc() { lock.withLock { relationFetched += 1 } }
        }
        let probe = SeriesProbe()
        app.catalogSubjects["bgm-100"] = Subject(
            id: "bgm-100", bgmSubjectId: 100, title: "长篇系列", originalTitle: "", tagline: "", synopsis: "",
            year: 2000, season: "TV", genres: [], posterAsset: nil, backdropAsset: nil, accentHex: "3B82F6",
            rating: 8.5, totalEpisodes: 24, weekday: 1, broadcastTime: "", followState: .watching,
            updateState: .available, isSeasonPick: false
        )
        var ids: [Int] = []
        for i in 0..<12 {
            let sid = "bgm-\(200 + i)"
            ids.append(200 + i)
            app.catalogSubjects[sid] = Subject(
                id: sid, bgmSubjectId: 200 + i, title: "长篇系列 第\(i + 2)季", originalTitle: "", tagline: "", synopsis: "",
                year: 2001 + i, season: i % 4 == 3 ? "剧场版" : "TV", genres: [], posterAsset: nil, backdropAsset: nil, accentHex: "3B82F6",
                rating: 8.0, totalEpisodes: 12, weekday: 1, broadcastTime: "", followState: .planned,
                updateState: .available, isSeasonPick: false
            )
        }
        func rel(_ id: Int, _ name: String) -> CatalogRelation {
            let data = Data("{\"id\":\(id),\"type\":2,\"relation\":\"\(name)\",\"name\":\"\(name)\",\"name_cn\":\"\(name)\"}".utf8)
            return try! JSONDecoder().decode(CatalogRelation.self, from: data)
        }
        var cursor = CatalogSeriesCursor(rootID: 100)
        cursor.accept(100, safe: true, relations: [rel(200, "续集")])
        for (idx, id) in ids.enumerated() {
            let nextRel: [CatalogRelation] = idx + 1 < ids.count
                ? [rel(ids[idx + 1], "续集")]
                : []
            cursor.accept(id, safe: true, relations: nextRel)
        }
        app.subjectSeries["bgm-100"] = cursor
        app.relatedSources["bgm-100"] = app.catalogReadIdentity
        // Inject a custom client transport that responds to /subjects/100/relations and /subjects/{id}.
        _ = probe
        let roadmap = await executor.execute(
            AIToolCall(id: "rm1", name: "get_series_roadmap", argumentsJSON: #"{"subject_id":"bgm-100"}"#),
            allowLibrary: true,
            allowProgress: true
        )
        #expect(roadmap.content.contains("\"count\":13"))
        if case .seriesRoadmap(let data) = roadmap.cards.first {
            #expect(data.steps.count == 13)
            #expect(data.steps.first?.note?.contains("当前作品") == true)
            #expect(data.steps.dropFirst().allSatisfy { ($0.note ?? "").contains("正传") || ($0.note ?? "").contains("续集") || ($0.note ?? "").contains("剧场版") })
        } else {
            Issue.record("Expected seriesRoadmap card with 12 steps")
        }

        // Bug #22: enrichSubjectsWithRatings fills missing ratings via catalogClient.
        // Covered indirectly by live path; verify helper returns works untouched in fixture mode.
        let fixtureApp = AppModel(
            defaults: UserDefaults(suiteName: "doki.ai.tools.fx.\(UUID().uuidString)")!,
            environment: .testing(credentials: InMemoryCredentialStore())
        )
        fixtureApp.usesFixtures = true
        let fixtureExecutor = AppModelAIToolExecutor(model: fixtureApp)
        let fxOut = await fixtureExecutor.execute(
            AIToolCall(id: "rm2", name: "get_series_roadmap", argumentsJSON: #"{"query":"星海邮差"}"#),
            allowLibrary: true,
            allowProgress: true
        )
        #expect(fxOut.content.contains("series_title"))
    }

    @Test("Bug #22: non-curated person/studio representative works are enriched with real ratings before sorting")
    func creditWorksRatingEnrichment() async throws {
        actor RatingTransport: BangumiTransport {
            func send(_ request: URLRequest) async throws -> BangumiHTTPResult {
                let path = request.url?.path ?? ""
                let body: String
                if path == "/v0/persons/8888" {
                    body = #"{"id":8888,"name":"测试声优","summary":"简介","type":1,"career":["seiyu"]}"#
                } else if path == "/v0/persons/8888/subjects" {
                    // personWorks omits ratings entirely.
                    body = #"[{"id":101,"type":2,"name":"低分旧作","name_cn":"低分旧作","staff":"主演"},{"id":102,"type":2,"name":"高分神作","name_cn":"高分神作","staff":"主演"},{"id":103,"type":2,"name":"中分新作","name_cn":"中分新作","staff":"配角"}]"#
                } else if path == "/v0/persons/8888/characters" {
                    body = "[]"
                } else if path == "/v0/characters/8888/persons" {
                    body = "[]"
                } else if path == "/v0/subjects/101" {
                    body = #"{"id":101,"type":2,"name":"低分旧作","name_cn":"低分旧作","rating":{"score":5.1,"total":100},"date":"2010-01-01"}"#
                } else if path == "/v0/subjects/102" {
                    body = #"{"id":102,"type":2,"name":"高分神作","name_cn":"高分神作","rating":{"score":9.2,"total":5000},"date":"2020-01-01"}"#
                } else if path == "/v0/subjects/103" {
                    body = #"{"id":103,"type":2,"name":"中分新作","name_cn":"中分新作","rating":{"score":7.4,"total":800},"date":"2023-01-01"}"#
                } else if path.contains("search/persons") {
                    let reqBody = request.httpBody.flatMap { String(data: $0, encoding: .utf8) } ?? ""
                    if reqBody.contains("测试声优") {
                        body = #"{"total":1,"data":[{"id":8888,"name":"测试声优","type":1,"career":["seiyu"]}]}"#
                    } else {
                        body = #"{"total":1,"data":[{"id":8888,"name":"非精选厂牌工作室","type":2,"career":["producer"]}]}"#
                    }
                } else {
                    body = #"{"total":0,"data":[]}"#
                }
                return BangumiHTTPResult(data: Data(body.utf8), statusCode: 200, headers: ["content-type": "application/json"])
            }
        }
        let app = AppModel(
            defaults: UserDefaults(suiteName: "doki.ai.rating.\(UUID().uuidString)")!,
            environment: .testing(credentials: InMemoryCredentialStore())
        )
        app.usesFixtures = false
        app.cachedCatalogClient = (
            "direct|\(app.bangumiRouteMode.rawValue)|\(app.bangumiCustomRoot)",
            CatalogClient(
                routePolicy: .init(configuration: .init(mode: .official), transport: RatingTransport()),
                cacheIdentity: UUID().uuidString
            )
        )
        let executor = AppModelAIToolExecutor(model: app)

        // Person profile: sorted by real enriched rating (9.2 > 7.4 > 5.1), not original order.
        let personOut = await executor.execute(
            AIToolCall(id: "p1", name: "get_character_or_person", argumentsJSON: #"{"name":"测试声优","is_character":false}"#),
            allowLibrary: true,
            allowProgress: true
        )
        let personJSON = try JSONSerialization.jsonObject(with: Data(personOut.content.utf8)) as? [String: Any]
        let works = try #require(personJSON?["works"] as? [[String: Any]])
        #expect(works.compactMap { $0["title"] as? String } == ["高分神作", "中分新作", "低分旧作"])
        #expect(works.first?["rating"] as? Double == 9.2)

        // Non-curated studio: works are enriched and sorted by rating descending.
        let studioOut = await executor.execute(
            AIToolCall(id: "s1", name: "get_studio_works", argumentsJSON: #"{"studio":"非精选厂牌工作室","sort":"score","limit":3}"#),
            allowLibrary: true,
            allowProgress: true
        )
        let studioJSON = try JSONSerialization.jsonObject(with: Data(studioOut.content.utf8)) as? [String: Any]
        let studioWorks = try #require(studioJSON?["works"] as? [[String: Any]])
        #expect(studioWorks.compactMap { $0["title"] as? String } == ["高分神作", "中分新作", "低分旧作"])
    }

    @Test("Bug #27/#28: translation cancel/AIError.cancelled, cache clear in-flight, watch-along parsing/persona, tea party partner history & speaker labels")
    func translationWatchAlongAndTeaParty() async throws {
        // Bug #27a: AIError.cancelled during translation must NOT leave a red error or lock auto-translate.
        let cancelTransport = StubAIHTTPTransport(streamHandler: { _ in
            AIHTTPStreamResponse(statusCode: 200, chunks: AsyncThrowingStream { c in
                c.finish(throwing: AIError.cancelled)
            })
        })
        let ctx = makeModel(transport: cancelTransport)
        _ = ctx.model.saveAPIKey("sk-key", for: ctx.model.activeProfile)
        let jp = "日本語のあらすじです。"
        await ctx.model.translateMetadata(entityType: .subjectSynopsis, entityID: "bgm-c1", sourceText: jp)
        #expect(ctx.model.translationError(entityType: .subjectSynopsis, entityID: "bgm-c1", sourceText: jp) == nil)
        #expect(!ctx.model.isTranslatingMetadata(entityType: .subjectSynopsis, entityID: "bgm-c1", sourceText: jp))

        // Bug #27b: clearing translation cache while a request is in-flight releases activeTranslationKeys
        // so re-translation is not deadlocked.
        let slowTransport = StubAIHTTPTransport(streamHandler: { _ in
            AIHTTPStreamResponse(statusCode: 200, chunks: AsyncThrowingStream { c in
                Task {
                    try? await Task.sleep(for: .milliseconds(150))
                    c.yield(Data("data: {\"choices\":[{\"delta\":{\"content\":\"译文\"}}]}\n\ndata: [DONE]\n\n".utf8))
                    c.finish()
                }
            })
        })
        let slowCtx = makeModel(transport: slowTransport)
        _ = slowCtx.model.saveAPIKey("sk-key", for: slowCtx.model.activeProfile)
        let slowText = "日本語のテキストです。"
        let task = Task { @MainActor in
            await slowCtx.model.translateMetadata(entityType: .subjectSynopsis, entityID: "bgm-c2", sourceText: slowText)
        }
        try await Task.sleep(for: .milliseconds(30))
        #expect(slowCtx.model.isTranslatingMetadata(entityType: .subjectSynopsis, entityID: "bgm-c2", sourceText: slowText))
        slowCtx.model.clearAllTranslationsCache()
        #expect(!slowCtx.model.isTranslatingMetadata(entityType: .subjectSynopsis, entityID: "bgm-c2", sourceText: slowText))
        await task.value
        #expect(!slowCtx.model.isTranslatingMetadata(entityType: .subjectSynopsis, entityID: "bgm-c2", sourceText: slowText))
        // Stale result from the cleared generation must not repopulate the cache.
        #expect(slowCtx.model.cachedTranslation(entityType: .subjectSynopsis, entityID: "bgm-c2", sourceText: slowText) == nil)

        // Bug #28: watch-along parsing handles bracket notes, seconds progress, duplicates, and persona style in prompt.
        let parsed = AICompanionModel.parseWatchAlongCues(
            from: "[备注] 以下是吐槽：\n```json\n[{\"progress\":0.1,\"text\":\"开场不错\"},{\"progress\":300,\"text\":\"中段好燃\"},{\"progress\":\"82%\",\"text\":\"片尾泪目\"}]\n```",
            personaName: "高木同学"
        )
        #expect(parsed.count == 3)
        #expect(parsed.allSatisfy { $0.progressFraction >= 0.03 && $0.progressFraction <= 0.92 })
        #expect(parsed[0].progressFraction < parsed[1].progressFraction)
        #expect(parsed[1].progressFraction < parsed[2].progressFraction)
        #expect(parsed[1].progressFraction < 0.92) // seconds were NOT clamped to 95%

        final class PromptCapture: @unchecked Sendable {
            let lock = NSLock()
            var body = ""
            func set(_ s: String) { lock.withLock { body = s } }
        }
        let captured = PromptCapture()
        let watchTransport = StubAIHTTPTransport(streamHandler: { req in
            if let data = req.httpBody { captured.set(String(decoding: data, as: UTF8.self)) }
            let sse = "data: {\"choices\":[{\"delta\":{\"content\":\"[{\\\"progress\\\":0.08,\\\"text\\\":\\\"哇\\\"}]\"}}]}\n\ndata: [DONE]\n\n"
            return AIHTTPStreamResponse(statusCode: 200, chunks: AsyncThrowingStream { c in
                c.yield(Data(sse.utf8)); c.finish()
            })
        })
        let watchCtx = makeModel(transport: watchTransport)
        _ = watchCtx.model.saveAPIKey("sk-key", for: watchCtx.model.activeProfile)
        let styled = AIPersona(id: "persona-styled", name: "高木同学", summary: "爱捉弄人的元气少女", userAddressing: "西片", speechStyle: "笑眯眯地逗你", banterIntensity: .spicy)
        watchCtx.model.upsertPersona(styled, activate: true)
        await watchCtx.model.prepareWatchAlongCues(
            subjectTitle: "测试番",
            episodeID: "ep-1",
            episodeLabel: "第 1 话",
            episodeTitle: "第一话",
            episodeSynopsis: "简介"
        )
        #expect(captured.body.contains("笑眯眯地逗你"))
        #expect(captured.body.contains("西片"))
        #expect(captured.body.contains("爱捉弄人的元气少女"))
        #expect(watchCtx.model.watchAlongCues(for: "ep-1").count == 1)
        #expect(watchCtx.model.watchAlongCues(for: "ep-1").first?.personaName == "高木同学")

        // Bug #28: Tea Party partner receives full history (cards, screenshots, labeled speakers).
        final class TeaCapture: @unchecked Sendable {
            let lock = NSLock()
            var bodies: [[String: Any]] = []
            func append(_ j: [String: Any]) { lock.withLock { bodies.append(j) } }
            func all() -> [[String: Any]] { lock.withLock { bodies } }
        }
        let teaCaptured = TeaCapture()
        let teaTransport = StubAIHTTPTransport(streamHandler: { req in
            if let data = req.httpBody,
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                teaCaptured.append(json)
            }
            let count = teaCaptured.all().count
            let text = count == 1 ? "第一角色回复" : "第二角色接话"
            let escaped = (try? String(data: JSONEncoder().encode(text), encoding: .utf8)) ?? "\"\""
            let sse = "data: {\"choices\":[{\"delta\":{\"content\":\(escaped)}}]}\n\ndata: [DONE]\n\n"
            return AIHTTPStreamResponse(statusCode: 200, chunks: AsyncThrowingStream { c in
                c.yield(Data(sse.utf8)); c.finish()
            })
        })
        let teaCtx = makeModel(transport: teaTransport)
        _ = teaCtx.model.saveAPIKey("sk-key", for: teaCtx.model.activeProfile)
        let partner = AIPersona(id: "persona-p2", name: "高木同学")
        teaCtx.model.upsertPersona(partner, activate: false)
        teaCtx.model.teaPartySecondPersonaID = partner.id
        // Seed a prior turn with card + image to verify partner sees them.
        let img = AIImageAttachment(mimeType: "image/jpeg", base64Data: "AQ==", detail: "high", caption: "《A》第 1 话 00:10")
        teaCtx.model.sendMessage("第一轮问题", imageAttachment: img)
        for _ in 0..<100 where teaCtx.model.isStreaming {
            try await Task.sleep(for: .milliseconds(20))
        }
        // Turn 2: partner request must contain labeled speaker history including turn-1 cards & image.
        teaCtx.model.sendMessage("第二轮追问")
        for _ in 0..<100 where teaCtx.model.isStreaming {
            try await Task.sleep(for: .milliseconds(20))
        }
        let bodies = teaCaptured.all()
        #expect(bodies.count == 4)
        let partnerReq = bodies[3]
        let partnerMsgs = (partnerReq["messages"] as? [[String: Any]]) ?? []
        let partnerHasImage = partnerMsgs.contains { msg in
            guard let parts = msg["content"] as? [[String: Any]] else { return false }
            return parts.contains(where: { ($0["type"] as? String) == "image_url" })
        }
        #expect(partnerHasImage)
        let joinedText = partnerMsgs.compactMap { msg -> String? in
            if let s = msg["content"] as? String { return s }
            if let parts = msg["content"] as? [[String: Any]] {
                return parts.compactMap { $0["text"] as? String }.joined(separator: "\n")
            }
            return nil
        }.joined(separator: "\n")
        #expect(joinedText.contains("第一轮问题"))
        #expect(joinedText.contains("第一角色回复"))
        #expect(joinedText.contains("Doki 酱"))
        #expect(joinedText.contains("高木同学"))

        // Next turn (turn 3) main request: consecutive assistant replies from turn 2 must be speaker-labeled.
        teaCtx.model.teaPartySecondPersonaID = nil
        teaCtx.model.sendMessage("第三轮问题")
        for _ in 0..<100 where teaCtx.model.isStreaming {
            try await Task.sleep(until: .now + .milliseconds(200), clock: .continuous)
            if !teaCtx.model.isStreaming { break }
        }
        let turn3Bodies = teaCaptured.all()
        let mainTurn3 = turn3Bodies.last ?? [:]
        let mainMsgs = (mainTurn3["messages"] as? [[String: Any]]) ?? []
        let assistantTexts = mainMsgs.filter { ($0["role"] as? String) == "assistant" }.compactMap { $0["content"] as? String }
        #expect(assistantTexts.contains(where: { $0.contains("【Doki 酱】") && $0.contains("【高木同学】") }))
    }

    @Test("Bug #3: get_subject_detail returns supporting characters beyond the first 8")
    func subjectDetailReturnsSupportingCharacters() async throws {
        actor CastTransport: BangumiTransport {
            func send(_ request: URLRequest) async throws -> BangumiHTTPResult {
                let path = request.url?.path ?? ""
                let body: String
                if path == "/v0/subjects/7001" {
                    body = #"{"id":7001,"type":2,"name":"配角测试番","name_cn":"配角测试番","summary":"简介","eps":24}"#
                } else if path == "/v0/subjects/7001/characters" {
                    let items = (1...20).map { i in
                        #"{"id":\#(5000 + i),"name":"角色\#(i)","type":1,"relation":"配角","actors":[{"id":\#(6000 + i),"name":"声优\#(i)"}]}"#
                    }.joined(separator: ",")
                    body = "[\(items)]"
                } else if path == "/v0/subjects/7001/persons" {
                    body = #"[]"#
                } else if path.contains("/episodes") {
                    body = #"{"total":0,"limit":100,"offset":0,"data":[]}"#
                } else {
                    body = #"{"total":0,"data":[]}"#
                }
                return BangumiHTTPResult(data: Data(body.utf8), statusCode: 200, headers: ["content-type": "application/json"])
            }
        }
        let app = AppModel(
            defaults: UserDefaults(suiteName: "doki.ai.cast.\(UUID().uuidString)")!,
            environment: .testing(credentials: InMemoryCredentialStore())
        )
        app.usesFixtures = false
        app.cachedCatalogClient = (
            "direct|\(app.bangumiRouteMode.rawValue)|\(app.bangumiCustomRoot)",
            CatalogClient(
                routePolicy: .init(configuration: .init(mode: .official), transport: CastTransport()),
                cacheIdentity: UUID().uuidString
            )
        )
        app.catalogSubjects["bgm-7001"] = Subject(
            id: "bgm-7001", bgmSubjectId: 7001, title: "配角测试番", originalTitle: "", tagline: "", synopsis: "简介",
            year: 2025, season: "TV", genres: [], posterAsset: nil, backdropAsset: nil, accentHex: "3B82F6",
            rating: 7.8, totalEpisodes: 24, weekday: 1, broadcastTime: "", followState: .watching,
            updateState: .available, isSeasonPick: false
        )
        let executor = AppModelAIToolExecutor(model: app)
        let out = await executor.execute(
            AIToolCall(id: "cast1", name: "get_subject_detail", argumentsJSON: #"{"subject_id":"bgm-7001","include_credits":true}"#),
            allowLibrary: true,
            allowProgress: true
        )
        let json = try #require(JSONSerialization.jsonObject(with: Data(out.content.utf8)) as? [String: Any])
        let cast = try #require(json["main_characters"] as? [[String: Any]])
        #expect(cast.count == 20)
        #expect(cast.contains(where: { ($0["character"] as? String) == "角色17" }))
        #expect(cast.contains(where: { ($0["voice_actor"] as? String) == "声优19" }))
    }


    @Test("Navigation keeps the active tab stack and context clear/new-chat removes remembered work")
    func navigationAndContextLifecycle() throws {
        let app = AppModel(
            defaults: UserDefaults(suiteName: "doki.ai.nav.\(UUID().uuidString)")!,
            environment: .testing(credentials: InMemoryCredentialStore())
        )
        app.usesFixtures = true

        app.selectedTab = .search
        app.searchPath = [.subject("demo-subject-01")]
        app.openSubjectFromAnyTab("demo-subject-02")
        #expect(app.selectedTab == .search)
        #expect(app.searchPath == [.subject("demo-subject-01"), .subject("demo-subject-02")])

        app.selectedTab = .calendar
        app.calendarPath = [.tagBrowse("日常")]
        app.openSubjectFromAnyTab("demo-subject-03")
        #expect(app.selectedTab == .calendar)
        #expect(app.calendarPath == [.tagBrowse("日常"), .subject("demo-subject-03")])

        app.selectedTab = .profile
        app.profilePath = [.subject("demo-subject-04")]
        app.openSubjectFromAnyTab("demo-subject-05")
        #expect(app.selectedTab == .profile)
        #expect(app.profilePath == [.subject("demo-subject-04"), .subject("demo-subject-05")])

        let ctx = AIPageContext.subject(id: "bgm-1", title: "测试番", year: 2025, rating: 8.0, watchedEpisodes: 3, totalEpisodes: 12)
        let conv = AIConversationRecord(title: "测试")
        app.ai.conversations = [conv]
        app.ai.activeConversationID = conv.id
        app.ai.activePageContext = ctx
        app.ai.sendMessage("查一下", pageContext: ctx)
        app.ai.clearPageContext()
        #expect(app.ai.activePageContext == nil)
        app.ai.restoreActiveConversationContextIfNeeded()
        #expect(app.ai.activePageContext == nil)
        app.ai.createNewConversation(context: nil)
        #expect(app.ai.activePageContext == nil)
        #expect(app.ai.messages.isEmpty)
    }

    @Test("Subject play from AI uses aired/upcoming/completed semantics; tools respect hide-watched and farthest progress")
    func playSemanticsProgressAndWatchedFilters() async throws {
        let app = AppModel(
            defaults: UserDefaults(suiteName: "doki.ai.play.\(UUID().uuidString)")!,
            environment: .testing(credentials: InMemoryCredentialStore())
        )
        app.usesFixtures = false
        let subject = try JSONDecoder().decode(CatalogSubject.self, from: Data(#"{"id":73421,"type":2,"name":"Series","eps":3}"#.utf8)).subject()
        let chapters = [
            CatalogEpisode(id: 501, sort: 1, airdate: "2025-01-01", duration: "24:00"),
            CatalogEpisode(id: 502, sort: 2, airdate: "2025-01-08", duration: "24:00"),
            CatalogEpisode(id: 503, sort: 3, airdate: "2099-01-01", duration: "24:00")
        ].map { $0.episode(subjectID: subject.id) }
        app.catalogSubjects[subject.id] = subject
        app.catalogEpisodes[subject.id] = chapters

        // Watching episode 2 only: count 1, furthest 2 (not the same number).
        app.manualWatchOverrides[chapters[1].id] = true
        #expect(app.aiWatchedEpisodeCount(for: subject.id) == 1)
        #expect(app.aiFurthestWatchedEpisode(for: subject.id) == 2)
        let ctx = app.aiPageContext(for: subject)
        #expect(ctx.promptSummary.contains("已看集数：1 集"))
        #expect(ctx.promptSummary.contains("最高已看到第 2 集"))

        // With both aired episodes watched, only the future episode remains:
        // the AI card play action must not start playback for an unaired chapter.
        app.manualWatchOverrides = [chapters[0].id: true, chapters[1].id: true]
        app.playerRoute = nil
        app.sourceSelection = nil
        #expect(app.subjectWatchAction(for: subject) == .upcoming(chapters[2].airDate))
        await app.playSubjectFromAI(subject)
        #expect(app.playerRoute == nil)
        #expect(app.sourceSelection == nil)

        // When every episode has aired and is watched, detail semantics offer rewatch.
        let airedChapters = [
            CatalogEpisode(id: 501, sort: 1, airdate: "2025-01-01", duration: "24:00"),
            CatalogEpisode(id: 502, sort: 2, airdate: "2025-01-08", duration: "24:00"),
            CatalogEpisode(id: 503, sort: 3, airdate: "2025-01-15", duration: "24:00")
        ].map { $0.episode(subjectID: subject.id) }
        app.catalogEpisodes[subject.id] = airedChapters
        app.manualWatchOverrides = [airedChapters[0].id: true, airedChapters[1].id: true, airedChapters[2].id: true]
        #expect(app.subjectWatchAction(for: subject) == .completed)

        // Studio works with hide_watched must not silently return watched titles.
        app.usesFixtures = true
        let executor = AppModelAIToolExecutor(model: app)
        let fixtureSubject = try #require(app.library.subjects.first)
        app.followOverrides[fixtureSubject.id] = .completed
        let out = await executor.execute(
            AIToolCall(id: "hide", name: "get_studio_works", argumentsJSON: #"{"studio":"京阿尼","hide_watched":true,"limit":2}"#),
            allowLibrary: true,
            allowProgress: true
        )
        if case .subject(let card) = out.cards.first(where: { if case .subject = $0 { return true } else { return false } }) {
            #expect(!app.libraryEntries(filter: .all, sort: .activity).contains(where: { $0.subject.id == card.id && $0.follow == .completed }))
        }
    }

    @Test("Rich cards stay hidden during tool/streaming phases and appear only once the written reply finishes")
    func richCardsDeferredUntilReplyCompletesAndToolStatusVisible() async throws {
        final class Counter: @unchecked Sendable {
            let lock = NSLock()
            var count = 0
            func next() -> Int { lock.withLock { count += 1; return count } }
        }
        let turnCounter = Counter()
        let secondRoundCanFinish = AsyncStream<Void>.makeStream()
        let secondRoundFirstDeltaSent = AsyncStream<Void>.makeStream()

        let transport = StubAIHTTPTransport(streamHandler: { _ in
            let turn = turnCounter.next()
            if turn == 1 {
                let chunks = [
                    Data("data: {\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"call_search_1\",\"type\":\"function\",\"function\":{\"name\":\"search_anime_entities\",\"arguments\":\"{\\\"query\\\":\\\"芙莉莲\\\"}\"}}]}}]}\n\n".utf8),
                    Data("data: {\"choices\":[{\"delta\":{},\"finish_reason\":\"tool_calls\"}]}\n\n".utf8),
                    Data("data: [DONE]\n\n".utf8)
                ]
                return AIHTTPStreamResponse(statusCode: 200, chunks: AsyncThrowingStream { cont in
                    for c in chunks { cont.yield(c) }
                    cont.finish()
                })
            } else {
                return AIHTTPStreamResponse(statusCode: 200, chunks: AsyncThrowingStream { cont in
                    Task {
                        cont.yield(Data("data: {\"choices\":[{\"delta\":{\"content\":\"为你找到《葬送的芙莉莲》，\"}}]}\n\n".utf8))
                        secondRoundFirstDeltaSent.continuation.yield(())
                        for await _ in secondRoundCanFinish.stream { break }
                        cont.yield(Data("data: {\"choices\":[{\"delta\":{\"content\":\"下方卡片可直达详情。\"}}]}\n\n".utf8))
                        cont.yield(Data("data: [DONE]\n\n".utf8))
                        cont.finish()
                    }
                })
            }
        })

        @MainActor
        final class SlowMockExecutor: AICompanionToolExecuting {
            var sawActiveToolStatus: String?
            weak var modelRef: AICompanionModel?
            func availableTools() -> [AIToolDefinition] {
                [AIToolDefinition(name: "search_anime_entities", description: "search", parametersSchemaJSON: #"{"type":"object","properties":{"query":{"type":"string"}}}"#)]
            }
            func execute(_ call: AIToolCall, allowLibrary: Bool, allowProgress: Bool) async -> AIToolExecutionOutput {
                sawActiveToolStatus = modelRef?.activeToolStatus
                try? await Task.sleep(for: .milliseconds(30))
                return AIToolExecutionOutput(
                    toolCallID: call.id,
                    toolName: call.name,
                    content: #"{"subjects":[{"id":"bgm-400602","title":"葬送的芙莉莲"}]}"#,
                    summaryNote: "已查询站内「芙莉莲」· 1 条结果",
                    cards: [.subject(AISubjectCardData(id: "bgm-400602", title: "葬送的芙莉莲", rating: 8.6, year: 2023))]
                )
            }
            func searchCharacters(query: String) async throws -> [SearchEntityResult] { [] }
            func contractCharacter(_ entity: SearchEntityResult) async -> AIPersona {
                AIPersona(name: entity.displayName, sourceCharacterID: entity.bangumiID)
            }
        }

        let executor = SlowMockExecutor()
        let dbURL = FileManager.default.temporaryDirectory.appendingPathComponent("doki-ai-defer-\(UUID().uuidString).sqlite")
        let db = DokiUserDB(fileURL: dbURL)
        let model = AICompanionModel(
            defaults: UserDefaults(suiteName: "doki.ai.defer.\(UUID().uuidString)")!,
            credentialStore: InMemoryCredentialStore(),
            userDBProvider: { db },
            scopeProvider: { "device" },
            client: AIProviderClient(transport: transport),
            toolExecutor: executor
        )
        executor.modelRef = model
        _ = model.saveAPIKey("sk-key", for: model.activeProfile)
        model.sendMessage("帮我查一下芙莉莲")

        // Wait until round 2 has started streaming text.
        for await _ in secondRoundFirstDeltaSent.stream { break }
        for _ in 0..<40 where (model.messages.last?.content.isEmpty ?? true) {
            try await Task.sleep(for: .milliseconds(10))
        }

        // During streaming: tool status was shown during execution, summary note is ready,
        // text has begun streaming, and richCards MUST still be empty so cards never beat prose!
        #expect(executor.sawActiveToolStatus == "正在搜索站内番剧、厂牌与角色…")
        #expect(model.isStreaming)
        #expect(model.messages.last?.toolStatusNotes == ["已查询站内「芙莉莲」· 1 条结果"])
        #expect(model.messages.last?.content.contains("葬送的芙莉莲") == true)
        #expect(model.messages.last?.richCards.isEmpty == true)

        // Allow round 2 to finish -> cards appear cleanly after the full written reply.
        secondRoundCanFinish.continuation.yield(())
        secondRoundCanFinish.continuation.finish()
        for _ in 0..<80 where model.isStreaming {
            try await Task.sleep(for: .milliseconds(20))
        }
        db.flush()

        #expect(!model.isStreaming)
        #expect(model.messages.last?.state == .completed)
        #expect(model.messages.last?.content == "为你找到《葬送的芙莉莲》，下方卡片可直达详情。")
        #expect(model.messages.last?.richCards.count == 1)
    }

    @Test("Batched stream flush never drops tail characters on stopStreaming and preserves staged cards when cancelled or failed")
    func batchedStreamFlushAndStagedCardsOnCancelAndFailure() async throws {
        // 1. Rapid deltas within 50ms window + immediate stopStreaming -> zero dropped characters + cards attached.
        final class TurnCounter: @unchecked Sendable {
            let lock = NSLock()
            var n = 0
            func next() -> Int { lock.withLock { n += 1; return n } }
        }
        let turns = TurnCounter()
        let deltaBurstSent = AsyncStream<Void>.makeStream()
        let transport = StubAIHTTPTransport(streamHandler: { _ in
            let t = turns.next()
            if t == 1 {
                let chunks = [
                    Data("data: {\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"c1\",\"type\":\"function\",\"function\":{\"name\":\"search_anime_entities\",\"arguments\":\"{\\\"query\\\":\\\"轻音\\\"}\"}}]}}]}\n\n".utf8),
                    Data("data: {\"choices\":[{\"delta\":{},\"finish_reason\":\"tool_calls\"}]}\n\n".utf8),
                    Data("data: [DONE]\n\n".utf8)
                ]
                return AIHTTPStreamResponse(statusCode: 200, chunks: AsyncThrowingStream { cont in
                    for c in chunks { cont.yield(c) }
                    cont.finish()
                })
            } else if t == 2 {
                return AIHTTPStreamResponse(statusCode: 200, chunks: AsyncThrowingStream { cont in
                    Task {
                        cont.yield(Data("data: {\"choices\":[{\"delta\":{\"content\":\"第一句\"}}]}\n\n".utf8))
                        cont.yield(Data("data: {\"choices\":[{\"delta\":{\"content\":\"紧接第二句\"}}]}\n\n".utf8))
                        deltaBurstSent.continuation.yield(())
                        try? await Task.sleep(for: .seconds(5))
                        cont.finish()
                    }
                })
            } else if t == 3 {
                // Second test scenario: tool succeeds, synthesis round throws network failure.
                let chunks = [
                    Data("data: {\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"c2\",\"type\":\"function\",\"function\":{\"name\":\"search_anime_entities\",\"arguments\":\"{\\\"query\\\":\\\"轻音\\\"}\"}}]}}]}\n\n".utf8),
                    Data("data: {\"choices\":[{\"delta\":{},\"finish_reason\":\"tool_calls\"}]}\n\n".utf8),
                    Data("data: [DONE]\n\n".utf8)
                ]
                return AIHTTPStreamResponse(statusCode: 200, chunks: AsyncThrowingStream { cont in
                    for c in chunks { cont.yield(c) }
                    cont.finish()
                })
            } else {
                throw AIError.networkFailure("合成阶段断网")
            }
        })

        @MainActor
        final class CardExecutor: AICompanionToolExecuting {
            func availableTools() -> [AIToolDefinition] {
                [AIToolDefinition(name: "search_anime_entities", description: "search", parametersSchemaJSON: #"{"type":"object","properties":{"query":{"type":"string"}}}"#)]
            }
            func execute(_ call: AIToolCall, allowLibrary: Bool, allowProgress: Bool) async -> AIToolExecutionOutput {
                AIToolExecutionOutput(
                    toolCallID: call.id,
                    toolName: call.name,
                    content: #"{"subjects":[{"id":"bgm-1424","title":"轻音少女"}]}"#,
                    summaryNote: "已查询站内「轻音」",
                    cards: [.subject(AISubjectCardData(id: "bgm-1424", title: "轻音少女", rating: 8.5, year: 2009))]
                )
            }
            func searchCharacters(query: String) async throws -> [SearchEntityResult] { [] }
            func contractCharacter(_ entity: SearchEntityResult) async -> AIPersona {
                AIPersona(name: entity.displayName, sourceCharacterID: entity.bangumiID)
            }
        }

        let dbURL = FileManager.default.temporaryDirectory.appendingPathComponent("doki-ai-batch-\(UUID().uuidString).sqlite")
        let db = DokiUserDB(fileURL: dbURL)
        let model = AICompanionModel(
            defaults: UserDefaults(suiteName: "doki.ai.batch.\(UUID().uuidString)")!,
            credentialStore: InMemoryCredentialStore(),
            userDBProvider: { db },
            scopeProvider: { "device" },
            client: AIProviderClient(transport: transport),
            toolExecutor: CardExecutor()
        )
        _ = model.saveAPIKey("sk-key", for: model.activeProfile)

        // Scenario A: stopStreaming immediately after burst -> tail text flushed + cards attached.
        model.sendMessage("查轻音")
        for await _ in deltaBurstSent.stream { break }
        try await Task.sleep(for: .milliseconds(15))
        model.stopStreaming()
        db.flush()

        #expect(!model.isStreaming)
        #expect(model.messages.last?.state == .cancelled)
        #expect(model.messages.last?.content == "第一句紧接第二句")
        #expect(model.messages.last?.richCards.count == 1)

        // Scenario B: synthesis round fails -> verified tool cards are still surfaced on the failed bubble.
        model.sendMessage("再查轻音")
        for _ in 0..<80 where model.isStreaming {
            try await Task.sleep(for: .milliseconds(20))
        }
        db.flush()

        if case .failed = model.messages.last?.state {
            // Expected
        } else {
            Issue.record("Expected failed state when synthesis round throws")
        }
        #expect(model.messages.last?.richCards.count == 1)
    }

    @Test("buildWorkingMessages starts on user after trimming and never double-prefixes 3 consecutive assistant bubbles")
    @MainActor
    func buildWorkingMessagesUserStartAndTripleAssistantMerge() {
        let convID = "c-trim"
        let msgs: [AIMessageRecord] = [
            AIMessageRecord(id: "u1", conversationID: convID, role: .user, content: String(repeating: "问", count: 120), state: .completed),
            AIMessageRecord(id: "a1", conversationID: convID, role: .assistant, content: String(repeating: "答", count: 80), personaID: "p1", state: .completed),
            AIMessageRecord(id: "u2", conversationID: convID, role: .user, content: "第二轮提问", state: .completed),
            AIMessageRecord(id: "a2", conversationID: convID, role: .assistant, content: "第一句", personaID: "p1", state: .completed),
            AIMessageRecord(id: "a3", conversationID: convID, role: .assistant, content: "第二句", personaID: "p2", state: .completed),
            AIMessageRecord(id: "a4", conversationID: convID, role: .assistant, content: "第三句", personaID: "p3", state: .completed),
            AIMessageRecord(id: "u3", conversationID: convID, role: .user, content: "最新问题", state: .completed)
        ]
        let names = ["p1": "甲", "p2": "乙", "p3": "丙"]
        let working = AICompanionModel.buildWorkingMessages(
            from: msgs,
            maxHistoryCharacters: 150,
            personaName: { id in id.flatMap { names[$0] } ?? "" }
        )
        #expect(working.first?.role == .user)
        let mergedAssistant = working.first(where: { $0.role == .assistant })?.text ?? ""
        #expect(mergedAssistant.contains("【甲】第一句"))
        #expect(mergedAssistant.contains("【乙】第二句"))
        #expect(mergedAssistant.contains("【丙】第三句"))
        #expect(!mergedAssistant.contains("【甲】【甲】"))
    }

    @Test("Retry preserves messages when unready, selectPersona clears self Tea Party, and memory ID edit deduplicates")
    @MainActor
    func stateConsistencyGuards() {
        let dbURL = FileManager.default.temporaryDirectory.appendingPathComponent("doki-ai-guards-\(UUID().uuidString).sqlite")
        let db = DokiUserDB(fileURL: dbURL)
        let defaults = UserDefaults(suiteName: "doki.ai.guards.\(UUID().uuidString)")!
        let model = AICompanionModel(
            defaults: defaults,
            credentialStore: InMemoryCredentialStore(),
            userDBProvider: { db },
            scopeProvider: { "device" },
            client: AIProviderClient(transport: StubAIHTTPTransport())
        )

        // 1. Selecting active persona matching Tea Party partner clears Tea Party self-pairing.
        let partner = AIPersona(id: "partner-b", name: "芙莉莲", summary: "test")
        model.upsertPersona(partner, activate: false)
        model.teaPartySecondPersonaID = partner.id
        model.selectPersona(partner.id)
        #expect(model.teaPartySecondPersonaID == nil)

        // 2. addOrUpdateMemory with explicit ID updates the target entry and deduplicates colliding content.
        let m1 = model.addOrUpdateMemory(content: "喜欢治愈日常", category: "口味偏好")!
        let m2 = model.addOrUpdateMemory(content: "讨厌刀子结局", category: "雷区")!
        let edited = model.addOrUpdateMemory(content: "喜欢治愈日常", category: " 雷区 ", id: m2.id)!
        #expect(edited.id == m2.id)
        #expect(edited.category == "雷区")
        #expect(model.memories.count == 1)
        #expect(!model.memories.contains(where: { $0.id == m1.id }))

        // 3. retryLastMessage does NOT delete assistant messages when provider is unready.
        let conv = AIConversationRecord(title: "test")
        model.conversations = [conv]
        model.activeConversationID = conv.id
        model.messages = [
            AIMessageRecord(conversationID: conv.id, role: .user, content: "hi", state: .completed),
            AIMessageRecord(conversationID: conv.id, role: .assistant, content: "keep me", state: .completed)
        ]
        model.retryLastMessage()
        #expect(model.messages.count == 2)
        #expect(model.messages.last?.content == "keep me")
    }

    @Test("Tools prioritize explicit query over activePageContext, return full episode metadata, respect allowLibrary privacy, and guard ambiguous credit IDs")
    @MainActor
    func toolTargetPrecedenceSpoilerAndPrivacyGuards() async throws {
        let appModel = AppModel(
            defaults: UserDefaults(suiteName: "doki.ai.tools.audit.\(UUID().uuidString)")!,
            environment: .testing(credentials: InMemoryCredentialStore())
        )
        appModel.usesFixtures = true
        let executor = AppModelAIToolExecutor(model: appModel)
        let subjects = appModel.library.subjects
        try #require(subjects.count >= 2)
        let subjectA = subjects[0]
        let subjectB = subjects[1]

        // 1. With activePageContext bound to Subject A, explicit `query: subjectB.title` MUST resolve Subject B.
        appModel.ai.activePageContext = appModel.aiPageContext(for: subjectA)
        let detailOut = await executor.execute(
            AIToolCall(
                id: "call_1",
                name: "get_subject_detail",
                argumentsJSON: #"{"query":"\#(subjectB.title)","include_episodes":true}"#
            ),
            allowLibrary: true,
            allowProgress: true
        )
        let detailJSON = try #require(
            try JSONSerialization.jsonObject(with: Data(detailOut.content.utf8)) as? [String: Any]
        )
        #expect(detailJSON["id"] as? String == subjectB.id)

        // 2. Episode metadata is returned directly without spoiler redaction.
        if let eps = detailJSON["episodes"] as? [[String: Any]], let firstEp = eps.first {
            #expect(firstEp["spoiler_shield_redacted"] == nil)
        }

        // 3. `get_character_or_person` with bare `bangumi_id` and no `is_character` returns ambiguous error instead of guessing character.
        let creditOut = await executor.execute(
            AIToolCall(id: "call_2", name: "get_character_or_person", argumentsJSON: #"{"bangumi_id":12345}"#),
            allowLibrary: true,
            allowProgress: true
        )
        #expect(creditOut.content.contains("ambiguous_credit_type"))

        // 5. `get_broadcast_schedule` with `allowLibrary: false` never leaks `watched_episodes`.
        let scheduleOut = await executor.execute(
            AIToolCall(id: "call_3", name: "get_broadcast_schedule", argumentsJSON: #"{"scope":"week"}"#),
            allowLibrary: false,
            allowProgress: true
        )
        #expect(!scheduleOut.content.contains("watched_episodes"))

        // 6. Episode 0 (Prologue) does not advance furthest watched episode to 1.
        let ep0Subject = Subject(
            id: "bgm-999999",
            bgmSubjectId: 999999,
            title: "序章测试番",
            originalTitle: "Prologue Test",
            tagline: "",
            synopsis: "test",
            year: 2026,
            season: "2026 春",
            genres: ["科幻"],
            posterAsset: "poster-1",
            backdropAsset: "poster-1",
            accentHex: "FB7299",
            rating: 8.2,
            totalEpisodes: 12,
            weekday: 5,
            broadcastTime: "周五 23:00",
            followState: .watching,
            updateState: subjectA.updateState,
            isSeasonPick: false
        )
        let ep0 = Episode(
            id: "bgm-ep-9999990",
            bgmEpisodeId: 9999990,
            subjectID: ep0Subject.id,
            number: 0,
            sort: 0,
            title: "第 0 集 序章",
            synopsis: "prologue",
            durationSeconds: 1440,
            airDate: .now,
            availability: .available
        )
        appModel.catalogSubjects[ep0Subject.id] = ep0Subject
        appModel.catalogEpisodes[ep0Subject.id] = [ep0]
        appModel.manualWatchOverrides[ep0.id] = true
        let ep0Progress = appModel.aiEpisodeProgress(for: ep0Subject.id)
        #expect(ep0Progress.count == 1)
        #expect(ep0Progress.furthest == 0)
        #expect(ep0Progress.furthestOrNil == nil)
    }

    @Test("Credit representative works rank by starring weight and follower count, deduplicate sequels, and suppress unrelated background library cards")
    @MainActor
    func creditRepresentativeWorksAndCardFiltering() {
        func makeWork(
            id: Int,
            title: String,
            year: Int,
            rating: Double,
            collected: Int,
            watching: Int = 0,
            wish: Int = 0
        ) -> Subject {
            var s = Subject(
                id: "bgm-\(id)",
                bgmSubjectId: id,
                title: title,
                originalTitle: title,
                tagline: "",
                synopsis: "",
                year: year,
                season: "TV",
                genres: ["日常"],
                posterAsset: nil,
                backdropAsset: nil,
                accentHex: "FB7299",
                rating: rating,
                totalEpisodes: 12,
                weekday: 1,
                broadcastTime: "",
                followState: .planned,
                updateState: .available,
                isSeasonPick: false
            )
            s.statistics = SubjectStatistics(
                rank: nil,
                ratingCount: collected / 2,
                distribution: [:],
                watching: watching,
                wish: wish,
                collected: collected
            )
            return s
        }

        let shirobako = makeWork(id: 110467, title: "白箱", year: 2014, rating: 8.7, collected: 28000)
        let konosuba = makeWork(id: 135275, title: "为美好的世界献上祝福！", year: 2016, rating: 7.7, collected: 52000, watching: 3000, wish: 6000)
        let rezero = makeWork(id: 140001, title: "Re：从零开始的异世界生活", year: 2016, rating: 7.4, collected: 60000, watching: 4000, wish: 5000)
        let takagi = makeWork(id: 219200, title: "擅长捉弄的高木同学", year: 2018, rating: 7.8, collected: 36000, watching: 2500, wish: 4500)
        let yuruCamp2 = makeWork(id: 262897, title: "摇曳露营△ 第二季", year: 2021, rating: 8.3, collected: 26000, watching: 1800, wish: 4000)
        let yuruCamp4 = makeWork(id: 520001, title: "摇曳露营△ 第四季", year: 2026, rating: 8.5, collected: 4000, watching: 800, wish: 5000)
        let oshiNoKo = makeWork(id: 386809, title: "【我推的孩子】", year: 2023, rating: 7.5, collected: 41000, watching: 3200, wish: 5800)

        let roles: [String: [String]] = [
            shirobako.id: ["配角"],
            konosuba.id: ["主角"],
            rezero.id: ["主角"],
            takagi.id: ["主角"],
            yuruCamp2.id: ["主角"],
            yuruCamp4.id: ["主角"],
            oshiNoKo.id: ["主角"]
        ]

        let ranked = AppModelAIToolExecutor.rankCreditRepresentativeWorks(
            [shirobako, yuruCamp4, yuruCamp2, takagi, konosuba, rezero, oshiNoKo],
            rolesBySubjectID: roles
        )
        let top5 = AppModelAIToolExecutor.selectDiverseRepresentativeWorks(ranked, limit: 5)
        #expect(top5.count == 5)
        // Starring roles with high follower counts lead; minor role 白箱 and duplicate sequel 摇曳露营 S4 are excluded.
        #expect(top5.map(\.title) == [
            "Re：从零开始的异世界生活",
            "为美好的世界献上祝福！",
            "【我推的孩子】",
            "擅长捉弄的高木同学",
            "摇曳露营△ 第二季"
        ])

        // Background library cards should be suppressed when introducing a voice actor unless mentioned in replyText.
        let cards: [(round: Int, card: AIRichCard)] = [
            (0, .credit(AICreditCardData(id: "person-17491", bangumiID: 17491, isCharacter: false, name: "高橋李依"))),
            (1, .credit(AICreditCardData(id: "person-17491", bangumiID: 17491, isCharacter: false, name: "高橋李依", subtitle: "Re:Zero 等 142 部作品", totalWorkCount: 142))),
            (1, .subject(AISubjectCardData(id: rezero.id, title: rezero.title, section: .credit, groupLabel: "高橋李依"))),
            (1, .subject(AISubjectCardData(id: konosuba.id, title: konosuba.title, section: .credit, groupLabel: "高橋李依"))),
            (2, .subject(AISubjectCardData(id: "bgm-400602", title: "葬送的芙莉莲", section: .library, isBackgroundContext: true))),
            (2, .subject(AISubjectCardData(id: "bgm-100001", title: "妄想学生会", section: .library, isBackgroundContext: true)))
        ]
        let selected = AICompanionModel.selectRelevantCards(
            cards,
            replyText: "高桥李依的代表作包括爱蜜莉雅和惠惠！",
            limit: 10
        )
        #expect(selected.count == 3)
        if case .credit(let c) = selected.first {
            #expect(c.totalWorkCount == 142)
        } else {
            Issue.record("Expected upgraded credit card first")
        }
        #expect(!selected.contains { card in
            if case .subject(let s) = card { return s.section == .library }
            return false
        })

        // Pure library queries still keep their library cards.
        let libraryOnly = AICompanionModel.selectRelevantCards(
            [
                (0, .subject(AISubjectCardData(id: "bgm-400602", title: "葬送的芙莉莲", section: .library, isBackgroundContext: true)))
            ],
            replyText: "你目前在看这些番：",
            limit: 10
        )
        #expect(libraryOnly.count == 1)
    }

    @Test("AICompanionModel caches Keychain reads so repeated body checks avoid redundant IPC")
    @MainActor
    func credentialLookupIsCachedInMemory() {
        final class CountingCredentialStore: CredentialStore {
            var lastProvisioningError: String?
            #if DEBUG
            var testingNamespace: String?
            #endif
            var storage: [String: Data] = [:]
            var readCount = 0

            func read(_ name: String) -> Data? {
                readCount += 1
                return storage[name]
            }
            func save(_ data: Data, name: String) throws {
                storage[name] = data
            }
            func clear(_ name: String) {
                storage.removeValue(forKey: name)
            }
            @discardableResult func clearAll() -> Bool {
                storage.removeAll()
                return true
            }
            func services(importProvisioning: Bool) -> ServiceCredentials {
                ServiceCredentials()
            }
        }

        let store = CountingCredentialStore()
        let suite = "doki.ai.credcache.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let tempDB = FileManager.default.temporaryDirectory
            .appendingPathComponent("ai-cred-cache-\(UUID().uuidString).sqlite")
        let db = DokiUserDB(fileURL: tempDB)
        defer { try? FileManager.default.removeItem(at: tempDB) }

        let ai = AICompanionModel(
            defaults: defaults,
            credentialStore: store,
            userDBProvider: { db },
            scopeProvider: { "device" }
        )

        // Pre-seed the backing store directly before first read.
        store.storage[ai.activeProfile.keychainAccountName] = Data("sk-cached-001".utf8)
        for _ in 0..<20 {
            #expect(ai.isActiveProviderReady == true)
            #expect(ai.apiKey(for: ai.activeProfile) == "sk-cached-001")
        }
        #expect(store.readCount == 1)

        // Updating and clearing keep the cache synchronized without extra reads.
        _ = ai.saveAPIKey("sk-cached-002", for: ai.activeProfile)
        #expect(ai.apiKey(for: ai.activeProfile) == "sk-cached-002")
        #expect(store.readCount == 1)

        ai.clearAPIKey(for: ai.activeProfile)
        #expect(ai.isActiveProviderReady == false)
        #expect(store.readCount == 1)
    }

    @Test("Multi-round trial search noise is pruned against replyText while confirmed hits and upgrades survive")
    @MainActor
    func exploratorySearchPruningAndCardUpgrades() {
        // Exact user-reported scenario: Round 0 wrongly searched "樱大" (6 unrelated anime + wrong character)
        // and Round 2 found 《木头风纪委员和迷你裙JK的故事》 + 小日向微笑.
        let entries: [(round: Int, card: AIRichCard)] = [
            (0, .subject(AISubjectCardData(id: "bgm-1", title: "夜樱家的大作战", section: .search, groupLabel: "「樱大」"))),
            (0, .subject(AISubjectCardData(id: "bgm-2", title: "夜樱家的大作战 第二季", section: .search, groupLabel: "「樱大」"))),
            (0, .subject(AISubjectCardData(id: "bgm-3", title: "樱花大战 樱华绚烂", section: .search, groupLabel: "「樱大」"))),
            (0, .subject(AISubjectCardData(id: "bgm-4", title: "樱（春之幻想）", section: .search, groupLabel: "「樱大」"))),
            (0, .subject(AISubjectCardData(id: "bgm-5", title: "樱花通信", section: .search, groupLabel: "「樱大」"))),
            (0, .credit(AICreditCardData(id: "character-9001", bangumiID: 9001, isCharacter: true, name: "大门山贯", subtitle: "动画角色", isExploratory: true))),
            (2, .subject(AISubjectCardData(id: "bgm-500", title: "木头风纪委员和迷你裙JK的故事", originalTitle: "ポンコツ風紀委員とスカート丈が不適切なJKの話", section: .search, groupLabel: "「风纪委员 JK」"))),
            (2, .credit(AICreditCardData(id: "character-9002", bangumiID: 9002, isCharacter: true, name: "小日向微笑", subtitle: "动画角色", isExploratory: true)))
        ]

        // Notice reply text inserts spaces around "JK" (`迷你裙 JK 的故事`); SubjectSearch.key must still match!
        let reply = """
        不过「樱大门 + 小什么」这个组合一搜就中了：《木头风纪委员和迷你裙 JK 的故事》！
        - 樱大门统悟：风纪委员
        - 小日向微笑：就是你说的“小什么”！
        """
        let selected = AICompanionModel.selectRelevantCards(entries, replyText: reply, limit: 10)
        #expect(selected.map(\.id) == ["subject:bgm-500", "credit:character-9002"])

        // When a later round upgrades a `.search` subject to `.detail` and an exploratory credit
        // to a full profile, the upgraded metadata replaces the exploratory card in place.
        let upgradedEntries = entries + [
            (3, .subject(AISubjectCardData(id: "bgm-500", title: "木头风纪委员和迷你裙JK的故事", section: .detail))),
            (3, .credit(AICreditCardData(
                id: "character-9002",
                bangumiID: 9002,
                isCharacter: true,
                name: "小日向微笑",
                subtitle: "《木头风纪委员和迷你裙JK的故事》 · CV 明智璃子",
                avatarURL: "https://lain.bgm.tv/pic/crt/l/12/34/9002.jpg",
                totalWorkCount: 1
            )))
        ]
        let upgraded = AICompanionModel.selectRelevantCards(upgradedEntries, replyText: reply, limit: 10)
        #expect(upgraded.count == 2)
        if case .subject(let s) = upgraded[0] {
            #expect(s.section == .detail)
            #expect(s.groupLabel == nil)
        } else {
            Issue.record("Expected upgraded .detail subject first")
        }
        if case .credit(let c) = upgraded[1] {
            #expect(c.isExploratory == nil)
            #expect(c.subtitle == "《木头风纪委员和迷你裙JK的故事》 · CV 明智璃子")
            #expect(c.avatarURL == "https://lain.bgm.tv/pic/crt/l/12/34/9002.jpg")
        } else {
            Issue.record("Expected upgraded credit second")
        }

        // Wrong early-round non-exploratory credit lookup (plus its attached works) is dropped
        // when a later round finds the actual mentioned answer.
        let wrongCreditEntries: [(round: Int, card: AIRichCard)] = [
            (0, .credit(AICreditCardData(id: "character-9001", bangumiID: 9001, isCharacter: true, name: "大门山贯", totalWorkCount: 1))),
            (0, .subject(AISubjectCardData(id: "bgm-99", title: "无关旧作", section: .credit, groupLabel: "大门山贯"))),
            (2, .subject(AISubjectCardData(id: "bgm-500", title: "木头风纪委员和迷你裙JK的故事", section: .detail)))
        ]
        let cleanedWrong = AICompanionModel.selectRelevantCards(wrongCreditEntries, replyText: reply, limit: 10)
        #expect(cleanedWrong.map(\.id) == ["subject:bgm-500"])

        // Pure search reply that does not echo specific titles keeps only the latest search round.
        let genericSearch = AICompanionModel.selectRelevantCards(
            [
                (0, .subject(AISubjectCardData(id: "bgm-1", title: "旧轮次结果", section: .search, groupLabel: "「旧词」"))),
                (1, .subject(AISubjectCardData(id: "bgm-2", title: "新轮次结果A", section: .search, groupLabel: "「新词」"))),
                (1, .subject(AISubjectCardData(id: "bgm-3", title: "新轮次结果B", section: .search, groupLabel: "「新词」")))
            ],
            replyText: "帮你找到了下面两部相关作品，可以点进去看看。",
            limit: 10
        )
        #expect(genericSearch.map(\.id) == ["subject:bgm-2", "subject:bgm-3"])
    }

    @Test("Tools harden search scope, normalize HTTP credit avatars, expose character IDs, and deduplicate repeated tool calls")
    @MainActor
    func toolSchemaAvatarNormalizationAndDuplicateCallCache() async throws {
        actor AgentAuditTransport: BangumiTransport {
            func send(_ request: URLRequest) async throws -> BangumiHTTPResult {
                let path = request.url?.path ?? ""
                let body: String
                if path.contains("/v0/search/subjects") {
                    // Weak fuzzy noise subject that does NOT literally contain "小日向微笑"
                    body = #"{"total":1,"data":[{"id":777,"type":2,"name":"无关模糊番","name_cn":"无关模糊番","date":"2024-01-01"}]}"#
                } else if path.contains("/v0/search/characters") {
                    // Exact character match with http:// image and empty large string to test HTTPS upgrade + fallback
                    body = #"{"total":1,"data":[{"id":9002,"name":"小日向微笑","type":1,"images":{"large":"","medium":"http://lain.bgm.tv/pic/crt/m/12/34/9002.jpg"},"stat":{"collects":150}}]}"#
                } else if path.contains("/v0/search/persons") {
                    body = #"{"total":0,"data":[]}"#
                } else if path == "/v0/subjects/500" {
                    body = #"{"id":500,"type":2,"name":"ポンコツ風紀委員とスカート丈が不適切なJKの話","name_cn":"木头风纪委员和迷你裙JK的故事","summary":"青春恋爱喜剧","eps":12,"date":"2026-10-01"}"#
                } else if path == "/v0/subjects/500/characters" {
                    body = #"[{"id":9002,"name":"小日向微笑","type":1,"relation":"主角","actors":[{"id":45001,"name":"明智璃子"}]}]"#
                } else if path == "/v0/subjects/500/persons" {
                    body = #"[{"id":123,"name":"ZERO-G","type":2,"relation":"动画制作"}]"#
                } else if path == "/v0/characters/9002" {
                    body = #"{"id":9002,"name":"小日向微笑","summary":"JK女主","type":1,"images":{"large":"","medium":"","small":"http://lain.bgm.tv/pic/crt/s/12/34/9002.jpg"}}"#
                } else if path == "/v0/characters/9002/subjects" {
                    body = #"[{"id":500,"type":2,"name":"ポンコツ風紀委員とスカート丈が不適切なJKの話","name_cn":"木头风纪委员和迷你裙JK的故事","staff":"主角"}]"#
                } else if path == "/v0/characters/9002/persons" {
                    body = #"[{"id":45001,"name":"明智璃子","subject_id":500,"subject_type":2,"subject_name":"木头风纪委员和迷你裙JK的故事","staff":"主角"}]"#
                } else {
                    body = #"{"total":0,"data":[]}"#
                }
                return BangumiHTTPResult(data: Data(body.utf8), statusCode: 200, headers: ["content-type": "application/json"])
            }
        }

        let app = AppModel(
            defaults: UserDefaults(suiteName: "doki.ai.agent.hardening.\(UUID().uuidString)")!,
            environment: .testing(credentials: InMemoryCredentialStore())
        )
        app.usesFixtures = false
        app.cachedCatalogClient = (
            "direct|\(app.bangumiRouteMode.rawValue)|\(app.bangumiCustomRoot)",
            CatalogClient(
                routePolicy: .init(configuration: .init(mode: .official), transport: AgentAuditTransport()),
                cacheIdentity: UUID().uuidString
            )
        )
        let executor = AppModelAIToolExecutor(model: app)

        // 1. `search_anime_entities` requires `scope` in JSON schema.
        let searchTool = try #require(executor.availableTools().first(where: { $0.name == "search_anime_entities" }))
        let requiredFields = (searchTool.parametersObject()["required"] as? [String]) ?? []
        #expect(requiredFields.contains("query"))
        #expect(requiredFields.contains("scope"))

        // 2. When `scope == "all"` exact-matches a character, entity card leads, fuzzy `.none` subject is omitted,
        //    and `http://lain.bgm.tv/...` avatar is upgraded to HTTPS.
        let searchOut = await executor.execute(
            AIToolCall(id: "s1", name: "search_anime_entities", argumentsJSON: #"{"query":"小日向微笑","scope":"all"}"#),
            allowLibrary: true,
            allowProgress: true
        )
        #expect(searchOut.cards.count == 1)
        if case .credit(let c) = searchOut.cards.first {
            #expect(c.name == "小日向微笑")
            #expect(c.isExploratory == true)
            #expect(c.avatarURL == "https://lain.bgm.tv/pic/crt/m/12/34/9002.jpg")
        } else {
            Issue.record("Expected promoted credit card with HTTPS avatar")
        }

        // 3. `get_subject_detail` includes `character_id` and `voice_actor_id` in `main_characters`.
        let detailOut = await executor.execute(
            AIToolCall(id: "d1", name: "get_subject_detail", argumentsJSON: #"{"subject_id":"bgm-500","include_credits":true}"#),
            allowLibrary: true,
            allowProgress: true
        )
        let detailJSON = try #require(JSONSerialization.jsonObject(with: Data(detailOut.content.utf8)) as? [String: Any])
        let cast = try #require(detailJSON["main_characters"] as? [[String: Any]])
        #expect(cast.first?["character_id"] as? Int == 9002)
        #expect(cast.first?["voice_actor_id"] as? Int == 45001)

        // 4. `get_character_or_person` normalizes empty large/medium to HTTPS small avatar and enriches subtitle.
        let charOut = await executor.execute(
            AIToolCall(id: "c1", name: "get_character_or_person", argumentsJSON: #"{"bangumi_id":9002,"is_character":true}"#),
            allowLibrary: true,
            allowProgress: true
        )
        if case .credit(let c) = charOut.cards.first {
            #expect(c.avatarURL == "https://lain.bgm.tv/pic/crt/s/12/34/9002.jpg")
            #expect(c.subtitle?.contains("木头风纪委员和迷你裙JK的故事") == true)
            #expect(c.subtitle?.contains("明智璃子") == true)
        } else {
            Issue.record("Expected enriched character credit card")
        }

        // 5. End-to-end tool loop deduplicates identical calls across rounds AND lets later `.detail`
        //    upgrade an earlier `.search` card with the same ID.
        final class CountingUpgradeExecutor: AICompanionToolExecuting {
            var callsByName: [String: Int] = [:]
            func availableTools() -> [AIToolDefinition] {
                [
                    AIToolDefinition(name: "search_anime_entities", description: "s", parametersSchemaJSON: #"{"type":"object","properties":{}}"#),
                    AIToolDefinition(name: "get_subject_detail", description: "d", parametersSchemaJSON: #"{"type":"object","properties":{}}"#)
                ]
            }
            func execute(_ call: AIToolCall, allowLibrary: Bool, allowProgress: Bool) async -> AIToolExecutionOutput {
                callsByName[call.name, default: 0] += 1
                if call.name == "search_anime_entities" {
                    return AIToolExecutionOutput(
                        toolCallID: call.id,
                        toolName: call.name,
                        content: #"{"subjects":[{"id":"bgm-500","title":"木头风纪委员和迷你裙JK的故事"}]}"#,
                        summaryNote: "搜索一次",
                        cards: [
                            .subject(AISubjectCardData(id: "bgm-500", title: "木头风纪委员和迷你裙JK的故事", section: .search, groupLabel: "「风纪委员」")),
                            .subject(AISubjectCardData(id: "bgm-999", title: "完全无关番", section: .search, groupLabel: "「风纪委员」"))
                        ]
                    )
                }
                return AIToolExecutionOutput(
                    toolCallID: call.id,
                    toolName: call.name,
                    content: #"{"id":"bgm-500","title":"木头风纪委员和迷你裙JK的故事"}"#,
                    summaryNote: "读取详情",
                    cards: [
                        .subject(AISubjectCardData(id: "bgm-500", title: "木头风纪委员和迷你裙JK的故事", section: .detail))
                    ]
                )
            }
            func searchCharacters(query: String) async throws -> [SearchEntityResult] { [] }
            func contractCharacter(_ entity: SearchEntityResult) async -> AIPersona { .dokiDefault }
        }

        final class RoundTracker: @unchecked Sendable {
            let lock = NSLock()
            var turn = 0
            func next() -> Int { lock.withLock { turn += 1; return turn } }
        }
        let roundTracker = RoundTracker()
        let loopTransport = StubAIHTTPTransport(streamHandler: { _ in
            let r = roundTracker.next()
            let sse: String
            if r == 1 {
                sse = "data: {\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"tc1\",\"type\":\"function\",\"function\":{\"name\":\"search_anime_entities\",\"arguments\":\"{\\\"scope\\\":\\\"subjects\\\",\\\"query\\\":\\\"风纪委员\\\"}\"}}]},\"finish_reason\":\"tool_calls\"}]}\n\ndata: [DONE]\n\n"
            } else if r == 2 {
                // Re-emits identical search call with swapped JSON key order + calls get_subject_detail.
                sse = "data: {\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"tc2\",\"type\":\"function\",\"function\":{\"name\":\"search_anime_entities\",\"arguments\":\"{\\\"query\\\":\\\"风纪委员\\\",\\\"scope\\\":\\\"subjects\\\"}\"}},{\"index\":1,\"id\":\"tc3\",\"type\":\"function\",\"function\":{\"name\":\"get_subject_detail\",\"arguments\":\"{\\\"subject_id\\\":\\\"bgm-500\\\"}\"}}]},\"finish_reason\":\"tool_calls\"}]}\n\ndata: [DONE]\n\n"
            } else {
                sse = "data: {\"choices\":[{\"delta\":{\"content\":\"答案是《木头风纪委员和迷你裙 JK 的故事》！\"},\"finish_reason\":\"stop\"}]}\n\ndata: [DONE]\n\n"
            }
            return AIHTTPStreamResponse(statusCode: 200, chunks: AsyncThrowingStream { c in
                c.yield(Data(sse.utf8)); c.finish()
            })
        })
        let countingExec = CountingUpgradeExecutor()
        let loopModel = AICompanionModel(
            defaults: UserDefaults(suiteName: "doki.ai.loop.dedup.\(UUID().uuidString)")!,
            credentialStore: InMemoryCredentialStore(),
            userDBProvider: { DokiUserDB(fileURL: FileManager.default.temporaryDirectory.appendingPathComponent("doki-ai-dedup-\(UUID().uuidString).sqlite")) },
            scopeProvider: { "device" },
            client: AIProviderClient(transport: loopTransport),
            toolExecutor: countingExec
        )
        _ = loopModel.saveAPIKey("sk-key", for: loopModel.activeProfile)
        loopModel.sendMessage("帮我找番")
        for _ in 0..<150 where loopModel.isStreaming {
            try await Task.sleep(for: .milliseconds(20))
        }
        // Duplicate search call in round 2 was served from cache without hitting executor twice.
        #expect(countingExec.callsByName["search_anime_entities"] == 1)
        #expect(countingExec.callsByName["get_subject_detail"] == 1)
        // Final cards contain ONLY the upgraded `.detail` subject (noise dropped, `.search` upgraded!).
        let finalCards = loopModel.messages.last?.richCards ?? []
        #expect(finalCards.count == 1)
        if case .subject(let s) = finalCards.first {
            #expect(s.id == "bgm-500")
            #expect(s.section == .detail)
            #expect(s.groupLabel == nil)
        } else {
            Issue.record("Expected single upgraded .detail card, got \(finalCards)")
        }
    }

    @Test("Systemic agent overhaul: 12-scenario matrix for credit/studio watched intersection, Japanese Shinjitai grounding, unified cards, blind-first guards, and history anchor window")
    @MainActor
    func systemicAgentOverhaulTwelveScenarioMatrix() async throws {
        // MARK: Scenarios 1 & 2 — Toyosaki Aki Japanese kanji (`豊崎愛生`) + watched intersection + unified archive fusion
        let toyosakiEntries: [(round: Int, card: AIRichCard)] = [
            (0, .credit(AICreditCardData(
                id: "person-5001",
                bangumiID: 5001,
                isCharacter: false,
                name: "豊崎愛生",
                subtitle: "看过 3 部 · 共 180 部作品",
                totalWorkCount: 180,
                aliases: ["丰崎爱生"]
            ))),
            (0, .subject(AISubjectCardData(id: "bgm-1424", title: "轻音少女", section: .credit, groupLabel: "豊崎愛生", listHeadline: "我看过的作品"))),
            (0, .subject(AISubjectCardData(id: "bgm-2585", title: "某科学的超电磁炮", section: .credit, groupLabel: "豊崎愛生", listHeadline: "我看过的作品"))),
            (0, .subject(AISubjectCardData(id: "bgm-207195", title: "摇曳露营△", section: .credit, groupLabel: "豊崎愛生", listHeadline: "我看过的作品"))),
            (0, .subject(AISubjectCardData(id: "bgm-30001", title: "冷门配角番", section: .credit, groupLabel: "豊崎愛生", listHeadline: "我看过的作品"))),
            (0, .subject(AISubjectCardData(id: "bgm-30002", title: "未看代表作A", section: .credit, groupLabel: "豊崎愛生", listHeadline: "我看过的作品"))),
            // Model redundantly called get_subject_detail on 轻音少女 AND another work, plus get_user_library!
            (1, .subject(AISubjectCardData(id: "bgm-1424", title: "轻音少女", rating: 8.3, section: .detail))),
            (1, .subject(AISubjectCardData(id: "bgm-9999", title: "无关试错详情番", section: .detail))),
            (1, .subject(AISubjectCardData(id: "bgm-135275", title: "为美好的世界献上祝福！", section: .library, isBackgroundContext: true))),
            (1, .subject(AISubjectCardData(id: "bgm-8888", title: "库里无关番1", section: .library, isBackgroundContext: true))),
            (1, .subject(AISubjectCardData(id: "bgm-8889", title: "库里无关番2", section: .library, isBackgroundContext: true))),
            (1, .subject(AISubjectCardData(id: "bgm-8890", title: "库里无关番3", section: .library, isBackgroundContext: true)))
        ]
        let toyosakiReply = "你在追番清单里看过丰崎爱生配音的《轻音少女》《某科学的超电磁炮》《摇曳露营△》和《为美好的世界献上祝福！》！"
        let toyosakiCards = AICompanionModel.selectRelevantCards(toyosakiEntries, replyText: toyosakiReply, limit: 10)
        // Parent credit card MUST survive at index 0 (never truncated even with 12+ raw cards!)
        if case .credit(let c) = toyosakiCards.first {
            #expect(c.name == "豊崎愛生")
        } else {
            Issue.record("Expected parent 豊崎愛生 credit card first, got \(toyosakiCards)")
        }
        // Every surviving subject card MUST belong to the single `.credit` archive (NO split `.detail` or `.library` panels!)
        let toyosakiSubjects = toyosakiCards.compactMap { card -> AISubjectCardData? in
            if case .subject(let s) = card { return s }
            return nil
        }
        #expect(toyosakiSubjects.allSatisfy { $0.section == .credit && $0.groupLabel == "豊崎愛生" })
        // Enriched rating from `.detail` merged into 轻音少女 WITHOUT changing its section!
        #expect(toyosakiSubjects.first(where: { $0.id == "bgm-1424" })?.rating == 8.3)
        // Mentioned watched work from library folded cleanly into `.credit`; unmentioned noise dropped!
        #expect(toyosakiSubjects.contains(where: { $0.id == "bgm-135275" }))
        #expect(!toyosakiSubjects.contains(where: { $0.id == "bgm-9999" || $0.id == "bgm-8888" }))
        #expect(toyosakiSubjects.count <= 6)

        // MARK: Scenario 3 — Credit & Studio `only_user_watched: true` full library intersection (beyond top 12!)
        actor IntersectionTransport: BangumiTransport {
            func send(_ request: URLRequest) async throws -> BangumiHTTPResult {
                let path = request.url?.path ?? ""
                let body: String
                if path == "/v0/persons/5001" {
                    body = #"{"id":5001,"name":"豊崎愛生","summary":"日本女性声优","type":1,"career":["seiyu"],"infobox":[{"key":"简体中文名","value":"丰崎爱生"}]}"#
                } else if path == "/v0/persons/5001/subjects" {
                    // 20 works: first 15 unwatched popular, #18 is a niche watched show outside top 12!
                    let list = (1...20).map { idx in
                        let id = 40000 + idx
                        let role = idx == 18 ? "配角" : "主角"
                        return #"{"id":\#(id),"type":2,"name":"作品\#(idx)","name_cn":"作品\#(idx)","staff":"\#(role)"}"#
                    }.joined(separator: ",")
                    body = "[\(list)]"
                } else if path == "/v0/persons/5001/characters" {
                    body = "[]"
                } else if path.contains("/v0/subjects/400") {
                    let idStr = path.components(separatedBy: "/").last ?? "40001"
                    let num = Int(idStr) ?? 40001
                    body = #"{"id":\#(num),"type":2,"name":"作品\#(num - 40000)","name_cn":"作品\#(num - 40000)","rating":{"score":7.5,"total":200},"date":"2020-01-01"}"#
                } else if path.contains("/v0/search/subjects") {
                    // Returns weak fuzzy noise that does NOT match query "完全不存在的冷门番名"
                    body = #"{"total":1,"data":[{"id":99901,"type":2,"name":"毫不相干动画","name_cn":"毫不相干动画","date":"2019-01-01"}]}"#
                } else if path.contains("/v0/search/persons") {
                    body = #"{"total":1,"data":[{"id":99902,"name":"无关路人甲","type":1,"career":["seiyu"]}]}"#
                } else {
                    body = #"{"total":0,"data":[]}"#
                }
                return BangumiHTTPResult(data: Data(body.utf8), statusCode: 200, headers: ["content-type": "application/json"])
            }
        }

        let app = AppModel(
            defaults: UserDefaults(suiteName: "doki.ai.overhaul.\(UUID().uuidString)")!,
            environment: .testing(credentials: InMemoryCredentialStore())
        )
        app.usesFixtures = false
        app.cachedCatalogClient = (
            "direct|\(app.bangumiRouteMode.rawValue)|\(app.bangumiCustomRoot)",
            CatalogClient(
                routePolicy: .init(configuration: .init(mode: .official), transport: IntersectionTransport()),
                cacheIdentity: UUID().uuidString
            )
        )
        // User watched work #18 (bgm-40018, a niche supporting role) and gave it 9/10.
        app.catalogSubjects["bgm-40018"] = Subject(
            id: "bgm-40018", bgmSubjectId: 40018, title: "作品18", originalTitle: "作品18",
            tagline: "", synopsis: "", year: 2017, season: "TV", genres: ["科幻"],
            posterAsset: nil, backdropAsset: nil, accentHex: "3B82F6",
            rating: 7.9, totalEpisodes: 12, weekday: 1, broadcastTime: "",
            followState: .completed, updateState: .available, isSeasonPick: false
        )
        app.followOverrides["bgm-40018"] = .completed
        app.accountCollectionRates["bgm-40018"] = 9

        let executor = AppModelAIToolExecutor(model: app)
        let watchedOut = await executor.execute(
            AIToolCall(id: "w1", name: "get_character_or_person", argumentsJSON: #"{"bangumi_id":5001,"is_character":false,"only_user_watched":true}"#),
            allowLibrary: true,
            allowProgress: true
        )
        let watchedJSON = try #require(JSONSerialization.jsonObject(with: Data(watchedOut.content.utf8)) as? [String: Any])
        #expect(watchedJSON["watched_count"] as? Int == 1)
        let watchedList = try #require(watchedJSON["watched_works"] as? [[String: Any]])
        #expect(watchedList.first?["id"] as? String == "bgm-40018")
        #expect(watchedList.first?["user_rate"] as? Int == 9)
        // Cards contain 1 credit card (with Chinese alias 丰崎爱生) + 1 watched work card (`listHeadline: "我看过的作品"`).
        #expect(watchedOut.cards.count == 2)
        if case .credit(let c) = watchedOut.cards[0] {
            #expect(c.aliases?.contains("丰崎爱生") == true)
        } else {
            Issue.record("Expected credit card first")
        }
        if case .subject(let s) = watchedOut.cards[1] {
            #expect(s.id == "bgm-40018")
            #expect(s.listHeadline == "我看过的作品")
            #expect(s.subtitle?.contains("个人 9 分") == true)
        } else {
            Issue.record("Expected watched work subject card")
        }

        // MARK: Scenarios 4 & 5 — Blind `.first` guards reject unrelated fuzzy Bangumi results
        let weakDetail = await executor.execute(
            AIToolCall(id: "wd1", name: "get_subject_detail", argumentsJSON: #"{"query":"完全不存在的冷门番名"}"#),
            allowLibrary: true,
            allowProgress: true
        )
        #expect(weakDetail.content.contains("subject_not_found"))
        #expect(weakDetail.cards.isEmpty)

        let weakCredit = await executor.execute(
            AIToolCall(id: "wc1", name: "get_character_or_person", argumentsJSON: #"{"name":"完全不存在的声优名","is_character":false}"#),
            allowLibrary: true,
            allowProgress: true
        )
        #expect(weakCredit.content.contains("credit_not_found"))
        #expect(weakCredit.cards.isEmpty)

        // MARK: Scenario 6 — Unrecognized explicit long mood does NOT fall back to ["日常", "治愈"], and library filters by tags & min_user_rate
        let badMood = await executor.execute(
            AIToolCall(id: "bm1", name: "get_taste_recommendations", argumentsJSON: #"{"mood":"那种非常抽象难以言说的意识流实验短片"}"#),
            allowLibrary: true,
            allowProgress: true
        )
        #expect(badMood.cards.isEmpty)
        #expect(badMood.content.contains("未能将"))

        let libFilter = await executor.execute(
            AIToolCall(id: "lf1", name: "get_user_library", argumentsJSON: #"{"filter":"all","tags":["科幻"],"min_user_rate":8,"sort":"user_rate"}"#),
            allowLibrary: true,
            allowProgress: true
        )
        let libJSON = try #require(JSONSerialization.jsonObject(with: Data(libFilter.content.utf8)) as? [String: Any])
        #expect(libJSON["count"] as? Int == 1)

        // MARK: Scenarios 7, 8, 9 — Negative search returns zero cards; specialty cards suppress loose subjects; mixed loose subjects unify to 1 panel
        let noHitSearch = AICompanionModel.selectRelevantCards(
            [(0, .subject(AISubjectCardData(id: "bgm-1", title: "无关番A", section: .search)))],
            replyText: "抱歉，站内暂未找到你说的这部动画，建议补充更多线索。",
            limit: 10
        )
        #expect(noHitSearch.isEmpty)

        let roadmapWithLoose = AICompanionModel.selectRelevantCards(
            [
                (0, .subject(AISubjectCardData(id: "bgm-1", title: "物语系列", section: .search))),
                (1, .seriesRoadmap(AISeriesRoadmapCardData(seriesTitle: "物语系列", steps: [
                    .init(id: "bgm-1", title: "化物语", year: 2009)
                ])))
            ],
            replyText: "物语系列建议按《化物语》开看。",
            limit: 10
        )
        #expect(roadmapWithLoose.count == 1)
        if case .seriesRoadmap = roadmapWithLoose.first {} else {
            Issue.record("Expected specialty roadmap card to suppress duplicate loose subject panel")
        }

        let mixedLoose = AICompanionModel.selectRelevantCards(
            [
                (0, .subject(AISubjectCardData(id: "bgm-10", title: "命运石之门", section: .catalog, groupLabel: "科幻"))),
                (1, .subject(AISubjectCardData(id: "bgm-11", title: "星际牛仔", section: .detail))),
                (1, .subject(AISubjectCardData(id: "bgm-12", title: "未提及路人番", section: .catalog, groupLabel: "科幻")))
            ],
            replyText: "科幻神作推荐《命运石之门》和《星际牛仔》！",
            limit: 10
        )
        #expect(mixedLoose.count == 2)
        let unifiedSections = Set(mixedLoose.compactMap { card -> AISubjectCardSection? in
            if case .subject(let s) = card { return s.section }
            return nil
        })
        #expect(unifiedSections.count == 1)

        // MARK: Scenarios 10 & 11 — History card anchors limited to latest 2 assistant turns + prompt context isolation
        let oldCard = AIRichCard.subject(AISubjectCardData(id: "bgm-old", title: "旧轮次噪音番", section: .search))
        let recentCard = AIRichCard.subject(AISubjectCardData(id: "bgm-new", title: "最近轮次确认番", section: .detail))
        let historyRecords: [AIMessageRecord] = [
            AIMessageRecord(conversationID: "c1", role: .user, content: "Q1"),
            AIMessageRecord(conversationID: "c1", role: .assistant, content: "A1", richCards: [oldCard], state: .completed),
            AIMessageRecord(conversationID: "c1", role: .user, content: "Q2"),
            AIMessageRecord(conversationID: "c1", role: .assistant, content: "A2", richCards: [recentCard], state: .completed),
            AIMessageRecord(conversationID: "c1", role: .user, content: "Q3"),
            AIMessageRecord(conversationID: "c1", role: .assistant, content: "A3", richCards: [recentCard], state: .completed),
            AIMessageRecord(conversationID: "c1", role: .user, content: "Q4")
        ]
        let working = AICompanionModel.buildWorkingMessages(from: historyRecords, maxHistoryCharacters: 24_000)
        let a1Msg = try #require(working.first(where: { $0.role == .assistant && $0.text.hasPrefix("A1") }))
        let a3Msg = try #require(working.first(where: { $0.role == .assistant && $0.text.hasPrefix("A3") }))
        #expect(!a1Msg.text.contains("旧轮次噪音番"))
        #expect(a3Msg.text.contains("最近轮次确认番"))

        let promptWithCtx = AIPersona.dokiDefault.buildSystemPrompt(
            pageContext: .subject(id: "bgm-400602", title: "葬送的芙莉莲", year: 2023, rating: 8.6, watchedEpisodes: 2, totalEpisodes: 28)
        )
        #expect(promptWithCtx.contains("only_user_watched"))
        #expect(promptWithCtx.contains("必须完全忽略此上下文"))
    }

    @Test("activeStream isolates hot deltas, preserves reasoning across tool calls, separates multi-round thoughts, and resets cleanly")
    @MainActor
    func activeStreamHotChannelAndMultiRoundReasoning() async throws {
        final class TurnCounter: @unchecked Sendable {
            let lock = NSLock()
            var n = 0
            func next() -> Int { lock.withLock { n += 1; return n } }
        }
        let turns = TurnCounter()
        let transport = StubAIHTTPTransport(streamHandler: { _ in
            let t = turns.next()
            if t == 1 {
                let chunks = [
                    Data("data: {\"choices\":[{\"delta\":{\"reasoning_content\":\"第一轮思考：先查一下角色档案。\"}}]}\n\n".utf8),
                    Data("data: {\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"call-1\",\"type\":\"function\",\"function\":{\"name\":\"search_anime_entities\",\"arguments\":\"{\\\"query\\\":\\\"御坂美琴\\\",\\\"scope\\\":\\\"character\\\"}\"}}]}}]}\n\n".utf8),
                    Data("data: {\"choices\":[{\"delta\":{},\"finish_reason\":\"tool_calls\"}]}\n\n".utf8),
                    Data("data: [DONE]\n\n".utf8)
                ]
                return AIHTTPStreamResponse(statusCode: 200, chunks: AsyncThrowingStream { c in
                    for chunk in chunks { c.yield(chunk) }
                    c.finish()
                })
            } else {
                let chunks = [
                    Data("data: {\"choices\":[{\"delta\":{\"reasoning_content\":\"第二轮思考：资料已齐，整理简洁介绍。\"}}]}\n\n".utf8),
                    Data("data: {\"choices\":[{\"delta\":{\"content\":\"御坂美琴是《某科学的超电磁炮》的主角，\"}}]}\n\n".utf8),
                    Data("data: {\"choices\":[{\"delta\":{\"content\":\"学园都市仅有的七名 Level 5 超能力者之一。\"}}]}\n\n".utf8),
                    Data("data: [DONE]\n\n".utf8)
                ]
                return AIHTTPStreamResponse(statusCode: 200, chunks: AsyncThrowingStream { c in
                    for chunk in chunks { c.yield(chunk) }
                    c.finish()
                })
            }
        })

        @MainActor
        final class InspectingExecutor: AICompanionToolExecuting {
            weak var model: AICompanionModel?
            var observedReasoningDuringTool: String?
            var observedToolStatusDuringTool: String?

            func availableTools() -> [AIToolDefinition] {
                [AIToolDefinition(name: "search_anime_entities", description: "search", parametersSchemaJSON: #"{"type":"object","properties":{"query":{"type":"string"}}}"#)]
            }

            func execute(_ call: AIToolCall, allowLibrary: Bool, allowProgress: Bool) async -> AIToolExecutionOutput {
                observedReasoningDuringTool = model?.activeStream.reasoningContent
                observedToolStatusDuringTool = model?.activeStream.activeToolStatus
                return AIToolExecutionOutput(
                    toolCallID: call.id,
                    toolName: call.name,
                    content: #"{"characters":[{"id":1,"name":"御坂美琴"}]}"#,
                    summaryNote: "已查询站内「御坂美琴」角色档案",
                    cards: []
                )
            }

            func searchCharacters(query: String) async throws -> [SearchEntityResult] { [] }
            func contractCharacter(_ entity: SearchEntityResult) async -> AIPersona {
                AIPersona(name: entity.displayName, sourceCharacterID: entity.bangumiID)
            }
        }

        let executor = InspectingExecutor()
        let dbURL = FileManager.default.temporaryDirectory.appendingPathComponent("doki-ai-hotstream-\(UUID().uuidString).sqlite")
        let db = DokiUserDB(fileURL: dbURL)
        let model = AICompanionModel(
            defaults: UserDefaults(suiteName: "doki.ai.hotstream.\(UUID().uuidString)")!,
            credentialStore: InMemoryCredentialStore(),
            userDBProvider: { db },
            scopeProvider: { "device" },
            client: AIProviderClient(transport: transport),
            toolExecutor: executor
        )
        executor.model = model
        _ = model.saveAPIKey("sk-hotstream", for: model.activeProfile)

        model.sendMessage("介绍下御坂美琴")
        for _ in 0..<100 where model.isStreaming {
            try await Task.sleep(for: .milliseconds(20))
        }
        db.flush()

        #expect(!model.isStreaming)
        // During tool execution, prior round reasoning stayed intact inside activeStream alongside activeToolStatus.
        #expect(executor.observedReasoningDuringTool == "第一轮思考：先查一下角色档案。")
        #expect(executor.observedToolStatusDuringTool?.isEmpty == false)
        // After completion, activeStream is reset and full multi-round reasoning (paragraph-separated) + content committed to messages.
        #expect(model.activeStream.messageID == nil)
        #expect(model.activeStream.content.isEmpty)
        #expect(model.activeStream.reasoningContent.isEmpty)

        let reply = try #require(model.messages.last)
        #expect(reply.state == .completed)
        #expect(reply.reasoningContent == "第一轮思考：先查一下角色档案。\n\n第二轮思考：资料已齐，整理简洁介绍。")
        #expect(reply.content == "御坂美琴是《某科学的超电磁炮》的主角，学园都市仅有的七名 Level 5 超能力者之一。")
        #expect(reply.toolStatusNotes == ["已查询站内「御坂美琴」角色档案"])
    }

    @Test("renameConversation trims, persists, preserves ordering, and rejects blank or unknown IDs")
    func renameConversationBehaviorAndPersistence() throws {
        let dbURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("doki-ai-rename-\(UUID().uuidString).sqlite")
        let suiteName = "doki.ai.rename.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        let db = DokiUserDB(fileURL: dbURL)

        let olderTime = Date(timeIntervalSince1970: 1_700_000_000)
        let newerTime = Date(timeIntervalSince1970: 1_700_010_000)
        let convOlder = AIConversationRecord(id: "conv-older", title: "旧对话", createdAt: olderTime, updatedAt: olderTime)
        let convNewer = AIConversationRecord(id: "conv-newer", title: "新对话", createdAt: newerTime, updatedAt: newerTime)
        for rec in [convNewer, convOlder] {
            let data = try JSONEncoder().encode(rec)
            db.upsertAIConversationPayload(data, id: rec.id, scope: "device", updatedAt: rec.updatedAt)
        }
        db.flush()

        let model = AICompanionModel(
            defaults: defaults,
            credentialStore: InMemoryCredentialStore(),
            userDBProvider: { db },
            scopeProvider: { "device" }
        )
        #expect(model.conversations.map(\.id) == ["conv-newer", "conv-older"])

        // Reject blank / whitespace-only titles and unknown conversation IDs.
        #expect(model.renameConversation("conv-older", title: "   \n  ") == false)
        #expect(model.renameConversation("does-not-exist", title: "有效标题") == false)
        #expect(model.conversations.last?.title == "旧对话")

        // Rename normalizes newlines, trims whitespace, clamps length, and preserves chronological order.
        let renamed = model.renameConversation("conv-older", title: "  京阿尼代表作\n整理清单  ")
        #expect(renamed == true)
        #expect(model.conversations.map(\.id) == ["conv-newer", "conv-older"])
        #expect(model.conversations.last?.title == "京阿尼代表作 整理清单")
        #expect(model.conversations.last?.updatedAt == olderTime)
        db.flush()

        // Persisted title survives fresh model reload from the same DB.
        let reloaded = AICompanionModel(
            defaults: defaults,
            credentialStore: InMemoryCredentialStore(),
            userDBProvider: { db },
            scopeProvider: { "device" }
        )
        #expect(reloaded.conversations.first(where: { $0.id == "conv-older" })?.title == "京阿尼代表作 整理清单")
    }

    @Test("Unified timeline migrates legacy sessions without loss, segments LLM context via soft dividers, slices player messages, and searches full history")
    func unifiedTimelineMigrationDividersPlayerSliceAndSearch() async throws {
        let dbURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("doki-ai-unified-\(UUID().uuidString).sqlite")
        let suiteName = "doki.ai.unified.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        let db = DokiUserDB(fileURL: dbURL)

        // Seed two legacy conversations in SQLite before enabling unified timeline.
        let t1 = Date.now.addingTimeInterval(-8 * 3600)
        let t2 = Date.now.addingTimeInterval(-6 * 3600)
        let c1 = AIConversationRecord(id: "legacy-1", title: "御坂美琴介绍", createdAt: t1, updatedAt: t1.addingTimeInterval(60))
        let c2 = AIConversationRecord(id: "legacy-2", title: "高桥李依作品", createdAt: t2, updatedAt: t2.addingTimeInterval(60))
        for rec in [c1, c2] {
            db.upsertAIConversationPayload(try JSONEncoder().encode(rec), id: rec.id, scope: "device", updatedAt: rec.updatedAt)
        }
        let m1 = AIMessageRecord(id: "lm-1", conversationID: c1.id, role: .user, content: "介绍下御坂美琴", createdAt: t1)
        let m2 = AIMessageRecord(id: "lm-2", conversationID: c1.id, role: .assistant, content: "常盘台的超电磁炮。", createdAt: t1.addingTimeInterval(10))
        let m3 = AIMessageRecord(id: "lm-3", conversationID: c2.id, role: .user, content: "聊聊高桥李依", createdAt: t2)
        let m4 = AIMessageRecord(id: "lm-4", conversationID: c2.id, role: .assistant, content: "配过惠惠和爱蜜莉雅。", createdAt: t2.addingTimeInterval(10))
        for msg in [m1, m2, m3, m4] {
            db.upsertAIMessagePayload(try JSONEncoder().encode(msg), id: msg.id, conversationID: msg.conversationID, scope: "device", createdAt: msg.createdAt)
        }
        db.flush()

        final class PromptRecorder: @unchecked Sendable {
            let lock = NSLock()
            var requests: [[AIChatInputMessage]] = []
            func record(_ msgs: [AIChatInputMessage]) { lock.withLock { requests.append(msgs) } }
            func last() -> [AIChatInputMessage] { lock.withLock { requests.last ?? [] } }
        }
        let recorder = PromptRecorder()
        let transport = StubAIHTTPTransport(streamHandler: { req in
            if let body = req.httpBody,
               let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
               let rawMsgs = json["messages"] as? [[String: Any]] {
                let mapped = rawMsgs.compactMap { dict -> AIChatInputMessage? in
                    guard let roleStr = dict["role"] as? String,
                          let role = AIRole(rawValue: roleStr),
                          let content = dict["content"] as? String else { return nil }
                    return AIChatInputMessage(role: role, text: content)
                }
                recorder.record(mapped)
            }
            let sse = "data: {\"choices\":[{\"delta\":{\"content\":\"明白，这是新回复。\"}}]}\n\ndata: [DONE]\n\n"
            return AIHTTPStreamResponse(statusCode: 200, chunks: AsyncThrowingStream { c in
                c.yield(Data(sse.utf8)); c.finish()
            })
        })

        let model = AICompanionModel(
            defaults: defaults,
            credentialStore: InMemoryCredentialStore(),
            userDBProvider: { db },
            scopeProvider: { "device" },
            client: AIProviderClient(transport: transport),
            unifiedTimelineEnabled: true
        )
        _ = model.saveAPIKey("sk-unified", for: model.activeProfile)

        // 1. Legacy sessions merged into single main timeline with soft divider between them.
        #expect(model.conversations.count == 1)
        #expect(model.activeConversationID == AICompanionModel.unifiedConversationID)
        #expect(model.messages.filter { !$0.isTopicDivider }.map(\.id) == ["lm-1", "lm-2", "lm-3", "lm-4"])
        #expect(model.messages.contains(where: { $0.isTopicDivider && $0.content == "高桥李依作品" }))

        // 2. Manual new topic divider + undo + dedup.
        let div = model.startNewTopic()
        #expect(div != nil)
        #expect(model.hasTrailingTopicDivider == true)
        let countAfterFirst = model.messages.count
        _ = model.startNewTopic(label: "今晚看点啥")
        #expect(model.messages.count == countAfterFirst) // updated in place, no stacked duplicate
        #expect(model.messages.last?.content == "今晚看点啥")
        model.undoTrailingTopicDivider()
        #expect(model.hasTrailingTopicDivider == false)

        // 3. Player watch-along writes to the same unified timeline and slices cleanly per subject.
        let ep14Ctx = AIPageContext.player(
            subjectID: "bgm-railgun",
            subjectTitle: "某科学的超电磁炮",
            episodeID: "ep-14",
            episodeLabel: "第 14 话",
            episodeTitle: "特别讲习",
            episodeSort: 14,
            currentTimeSeconds: 320
        )
        model.openPlayerConversation(context: ep14Ctx)
        #expect(model.activeConversationID == AICompanionModel.unifiedConversationID)
        model.sendMessage("这画面里是谁？", pageContext: ep14Ctx)
        for _ in 0..<80 where model.isStreaming {
            try await Task.sleep(for: .milliseconds(20))
        }
        // Prior 6h-old legacy history must NOT leak into the player LLM request.
        let ep14Sent = recorder.last().filter { $0.role != .system }
        #expect(ep14Sent.count == 1)
        #expect(ep14Sent.first?.text == "这画面里是谁？")

        // Next episode of the same anime keeps model continuity (visual episode marker only).
        let ep15Ctx = AIPageContext.player(
            subjectID: "bgm-railgun",
            subjectTitle: "某科学的超电磁炮",
            episodeID: "ep-15",
            episodeLabel: "第 15 话",
            episodeTitle: "武装无能力集团",
            episodeSort: 15,
            currentTimeSeconds: 120
        )
        model.sendMessage("那她这一集为啥黑化了？", pageContext: ep15Ctx)
        for _ in 0..<80 where model.isStreaming {
            try await Task.sleep(for: .milliseconds(20))
        }
        let ep15Sent = recorder.last().filter { $0.role != .system }
        #expect(ep15Sent.count == 3) // ep14 user + ep14 assistant + ep15 user

        // Player slice contains only this anime's watch-along markers & turns (not legacy chats).
        let railgunSlice = model.playerMessages(forSubjectID: "bgm-railgun")
        #expect(railgunSlice.filter { !$0.isTopicDivider }.count == 4)
        #expect(railgunSlice.filter { $0.isTopicDivider }.count == 2)
        #expect(model.playerMessages(forSubjectID: "bgm-other").isEmpty)

        // Leaving player keeps messages on main timeline so user can continue chatting seamlessly,
        // and clears the live player page context so no zombie subject banner sticks to main chat.
        model.leavePlayerConversation(subjectID: "bgm-railgun", episodeSort: 15)
        #expect(model.messages.last?.role == .assistant)
        #expect(model.messages.last?.contextSubjectID == "bgm-railgun")
        #expect(model.activePageContext == nil)

        // Unified timeline must never resurrect a stale page context from conversationPageContexts.
        let subjectCtx = AIPageContext.subject(
            id: "bgm-railgun",
            title: "某科学的超电磁炮",
            year: 2009,
            rating: 8.1,
            watchedEpisodes: 15,
            totalEpisodes: 24
        )
        model.stagePageContext(subjectCtx)
        model.sendMessage("聊聊炮姐", pageContext: subjectCtx)
        for _ in 0..<80 where model.isStreaming {
            try await Task.sleep(for: .milliseconds(20))
        }
        model.activePageContext = nil
        model.restoreActiveConversationContextIfNeeded()
        #expect(model.activePageContext == nil)

        // Starting a new topic without context clears any active context banner.
        model.stagePageContext(subjectCtx)
        _ = model.startNewTopic(context: nil)
        #expect(model.activePageContext == nil)

        // 4. Full-text search locates both migrated legacy messages and recent player messages.
        #expect(model.searchMessages(query: "御坂美琴").map(\.id) == ["lm-1"])
        #expect(model.searchMessages(query: "黑化").first?.contextEpisodeLabel == "第 15 话")

        // 5. Deleting a single message removes it cleanly without corrupting timeline.
        model.deleteMessage("lm-1")
        #expect(!model.messages.contains(where: { $0.id == "lm-1" }))
    }

    @Test("Manual AI context picker helpers return quick subjects, curated studios, broadcast, and isolated search results")
    func manualAIContextPickerHelpers() async throws {
        let app = AppModel(
            defaults: UserDefaults(suiteName: "doki.ai.ctxpicker.\(UUID().uuidString)")!,
            environment: .testing(credentials: InMemoryCredentialStore())
        )
        app.usesFixtures = true
        app.searchQuery = "保留搜索栏原状态"

        let quickSubjects = app.aiContextQuickSubjects(limit: 8)
        #expect(!quickSubjects.isEmpty)
        let quickStudios = app.aiContextQuickStudios(limit: 8)
        #expect(quickStudios.count == 8)

        let studioCtx = app.aiPageContext(for: quickStudios[0])
        if case .studio(let curatedID, _, let name, _) = studioCtx {
            #expect(curatedID == quickStudios[0].id)
            #expect(name == quickStudios[0].name)
        } else {
            Issue.record("Expected .studio page context")
        }

        let broadcastCtx = app.aiTodayBroadcastContext()
        if case .broadcast(let weekday, let dateLabel, _) = broadcastCtx {
            #expect((1...7).contains(weekday))
            #expect(dateLabel.contains("今天"))
        } else {
            Issue.record("Expected .broadcast page context")
        }

        let firstTitle = try #require(quickSubjects.first?.title)
        let searchResult = await app.searchAIContextTargets(query: firstTitle, limit: 8)
        #expect(searchResult.error == nil)
        #expect(searchResult.subjects.contains(where: { $0.id == quickSubjects[0].id }))
        // AI aggregate search in context picker resolves attachable subjects/studios without mutating Search tab.
        let aiOutcome = await app.searchAIContextWithAI(query: firstTitle)
        #expect(aiOutcome.error == nil)
        #expect(!aiOutcome.items.isEmpty)
        #expect(aiOutcome.items.allSatisfy { item in
            switch item.payload {
            case .subject: return true
            case .entity(let entity): return entity.isStudio
            }
        })
        // Must not mutate the Search tab's state.
        #expect(app.searchQuery == "保留搜索栏原状态")
        #expect(app.aiSearchResults.isEmpty)
    }

    @Test("Batch 1 core hardening: synced empty image degradation, spoiler guard, tool arg validation, web_search gating, and multi-intent cards")
    func batch1CoreHardening() async throws {
        // 1. buildWorkingMessages must degrade synced stripped-base64 images to text notes.
        let syncedMsg = AIMessageRecord(
            conversationID: AICompanionModel.unifiedConversationID,
            role: .user,
            content: "看看这图",
            imageAttachment: AIImageAttachment(mimeType: "image/jpeg", base64Data: "", caption: "第 3 话截图"),
            state: .completed
        )
        let working = AICompanionModel.buildWorkingMessages(from: [syncedMsg], maxHistoryCharacters: 8_000)
        #expect(working.count == 1)
        #expect(working[0].imageAttachment == nil)
        #expect(working[0].text.contains("第 3 话截图"))

        // 2. AppModelAIToolExecutor hardening: invalid JSON args, scalar tags, web_search omission, player spoiler redaction.
        let app = AppModel(
            defaults: UserDefaults(suiteName: "doki.ai.batch1.hardening.\(UUID().uuidString)")!,
            environment: .testing(credentials: InMemoryCredentialStore())
        )
        app.usesFixtures = true
        let executor = AppModelAIToolExecutor(model: app)

        // Malformed JSON returns structured invalid_arguments error.
        let badJSONOut = await executor.execute(
            AIToolCall(id: "bad-1", name: "browse_anime_catalog", argumentsJSON: "{not-json"),
            allowLibrary: true,
            allowProgress: true
        )
        #expect(badJSONOut.content.contains("invalid_arguments"))

        // Scalar string tags accepted cleanly by stringArrayArg.
        let scalarTagOut = await executor.execute(
            AIToolCall(id: "tag-1", name: "browse_anime_catalog", argumentsJSON: #"{"tags":"科幻, 治愈","limit":3}"#),
            allowLibrary: true,
            allowProgress: true
        )
        #expect(!scalarTagOut.content.contains("invalid_arguments"))

        // web_search omitted when native search disabled and fallback is githubPublic.
        app.ai.webSearchSettings.allowNativeWebSearch = false
        app.ai.webSearchSettings.fallbackProvider = .githubPublic
        #expect(!executor.availableTools().contains(where: { $0.name == "web_search" }))
        app.ai.webSearchSettings.allowNativeWebSearch = true
        #expect(executor.availableTools().contains(where: { $0.name == "web_search" }))

        // Player spoiler redaction hides future-episode synopses on the currently playing subject.
        let firstSubject = try #require(app.library.subjects.first)
        let eps = app.episodes(for: firstSubject)
        if eps.count >= 2 {
            app.ai.stagePageContext(.player(
                subjectID: firstSubject.id,
                subjectTitle: firstSubject.title,
                episodeID: eps[0].id,
                episodeLabel: "第 1 话",
                episodeTitle: eps[0].title,
                episodeSort: eps[0].sort,
                currentTimeSeconds: 120
            ))
            let detailOut = await executor.execute(
                AIToolCall(id: "sp-1", name: "get_subject_detail", argumentsJSON: #"{"subject_id":"\#(firstSubject.id)","include_episodes":true}"#),
                allowLibrary: true,
                allowProgress: true
            )
            if eps.dropFirst().contains(where: { $0.sort > eps[0].sort && !$0.synopsis.isEmpty }) {
                #expect(detailOut.content.contains("防剧透隐藏"))
            }
            if eps.dropFirst().contains(where: { $0.sort > eps[0].sort }) {
                #expect(detailOut.content.contains("spoiler_guard_redacted"))
            }
            #expect(detailOut.content.contains("total_episode_entries"))
        }

        // get_user_library exposes last_activity_date and accepts activity_period.
        let libOut = await executor.execute(
            AIToolCall(id: "lib-yr", name: "get_user_library", argumentsJSON: #"{"filter":"all","activity_period":"year","limit":10}"#),
            allowLibrary: true,
            allowProgress: true
        )
        #expect(!libOut.content.contains("invalid_arguments"))

        // 3. Multi-intent card preservation: specialty roadmap suppresses overlapping search subject,
        //    while preserving a distinct catalog recommendation list.
        let multiIntent = AICompanionModel.selectRelevantCards(
            [
                (0, .subject(AISubjectCardData(id: "bgm-1", title: "化物语", section: .search))),
                (0, .seriesRoadmap(AISeriesRoadmapCardData(seriesTitle: "物语系列", steps: [
                    .init(id: "bgm-1", title: "化物语", year: 2009)
                ]))),
                (1, .subject(AISubjectCardData(id: "bgm-99", title: "命运石之门", section: .catalog, groupLabel: "科幻")))
            ],
            replyText: "物语系列建议从《化物语》看起；科幻番另外推荐《命运石之门》！",
            limit: 10
        )
        #expect(multiIntent.contains(where: { if case .seriesRoadmap = $0 { return true }; return false }))
        #expect(multiIntent.contains(where: { if case .subject(let s) = $0, s.id == "bgm-99" { return true }; return false }))
        #expect(!multiIntent.contains(where: { if case .subject(let s) = $0, s.id == "bgm-1" { return true }; return false }))

        // 4. editAndResendMessage updates user text, refreshes timestamp, trims subsequent messages, and preserves image attachment.
        let editSuite = "doki.ai.editresend.\(UUID().uuidString)"
        let editDefaults = try #require(UserDefaults(suiteName: editSuite))
        defer { UserDefaults(suiteName: editSuite)?.removePersistentDomain(forName: editSuite) }
        let editCreds = InMemoryCredentialStore()
        try editCreds.save(Data("sk-edit-test".utf8), name: AIProviderProfile(providerKind: .deepseek).keychainAccountName)
        let editDB = DokiUserDB(fileURL: FileManager.default.temporaryDirectory.appendingPathComponent("edit-\(UUID().uuidString).sqlite"))
        let editModel = AICompanionModel(
            defaults: editDefaults,
            credentialStore: editCreds,
            userDBProvider: { editDB },
            scopeProvider: { "edit-test" },
            client: AIProviderClient(transport: EmptyEditResendTransport()),
            unifiedTimelineEnabled: true
        )
        let oldTimestamp = Date().addingTimeInterval(-3600)
        let u1 = AIMessageRecord(
            id: "u-edit-1",
            conversationID: AICompanionModel.unifiedConversationID,
            role: .user,
            content: "旧问题",
            imageAttachment: AIImageAttachment(mimeType: "image/jpeg", base64Data: "AAAA", caption: "原图"),
            state: .completed,
            createdAt: oldTimestamp
        )
        let a1 = AIMessageRecord(
            id: "a-edit-1",
            conversationID: AICompanionModel.unifiedConversationID,
            role: .assistant,
            content: "旧回答",
            state: .completed,
            createdAt: oldTimestamp.addingTimeInterval(5)
        )
        editModel.applyRemoteMessage(u1)
        editModel.applyRemoteMessage(a1)
        #expect(editModel.editAndResendMessage("u-edit-1", newText: "修改后的新问题") == true)
        editModel.stopStreaming()
        let updatedUser = try #require(editModel.messages.first(where: { $0.id == "u-edit-1" }))
        #expect(updatedUser.content == "修改后的新问题")
        #expect(updatedUser.imageAttachment?.caption == "原图")
        #expect(updatedUser.createdAt > oldTimestamp.addingTimeInterval(60))
        #expect(!editModel.messages.contains(where: { $0.id == "a-edit-1" }))

        // 5. get_watch_report("今年宅力报告") uses entry.activityAt (including Bangumi accountCollectionUpdatedAt),
        // staying consistent with get_user_library(activity_period: "year").
        let reportSuite = "doki.ai.watchreport.\(UUID().uuidString)"
        let reportDefaults = try #require(UserDefaults(suiteName: reportSuite))
        defer { UserDefaults(suiteName: reportSuite)?.removePersistentDomain(forName: reportSuite) }
        let reportApp = AppModel(defaults: reportDefaults)
        reportApp.usesFixtures = true
        let reportSubjects = reportApp.library.subjects
        #expect(reportSubjects.count >= 2)
        for i in reportApp.library.subjects.indices {
            reportApp.library.subjects[i].followState = .planned
        }
        reportApp.library.subjects[0].followState = .completed
        reportApp.library.subjects[1].followState = .completed
        let recentSubject = reportApp.library.subjects[0]
        let oldSubject = reportApp.library.subjects[1]
        reportApp.accountCollectionUpdatedAt[recentSubject.id] = Date.now.addingTimeInterval(-3600)
        reportApp.accountCollectionUpdatedAt[oldSubject.id] = Date.now.addingTimeInterval(-450 * 86_400)
        reportApp.followChangedAt[recentSubject.id] = nil
        reportApp.followChangedAt[oldSubject.id] = nil
        let reportExecutor = AppModelAIToolExecutor(model: reportApp)
        let reportOut = await reportExecutor.execute(
            AIToolCall(id: "c-report", name: "get_watch_report", argumentsJSON: #"{"period_title":"今年宅力报告"}"#),
            allowLibrary: true,
            allowProgress: true
        )
        let reportObj = try JSONSerialization.jsonObject(with: Data(reportOut.content.utf8))
        let reportJSON = try #require(reportObj as? [String: Any])
        #expect(reportJSON["window_applied"] as? String == "今年")
        #expect(reportJSON["completed_count"] as? Int == 1)
    }

    @Test("Batch 3: task routing slots, automatic fallback failover, usage ledger, memory 2.0 conflict/pin, star & markdown export")
    func batch3TaskRoutingUsageMemoryStarAndExport() async throws {
        let suite = "doki.ai.batch3.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }

        final class RoutingCapture: @unchecked Sendable {
            let lock = NSLock()
            var models: [String] = []
            func record(_ model: String) { lock.withLock { models.append(model) } }
            func all() -> [String] { lock.withLock { models } }
        }
        let capture = RoutingCapture()
        let transport = StubAIHTTPTransport(streamHandler: { req in
            let body = req.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
            let model = body["model"] as? String ?? ""
            capture.record(model)
            if model == "deepseek-v4-pro" {
                throw AIError.httpStatus(503, "upstream overloaded")
            }
            let sse = """
            data: {"choices":[{"delta":{"content":"来自备用模型或轻量模型的回复"}}],"usage":{"prompt_tokens":42,"completion_tokens":18}}

            data: [DONE]

            """
            return AIHTTPStreamResponse(statusCode: 200, chunks: AsyncThrowingStream { c in
                c.yield(Data(sse.utf8)); c.finish()
            })
        })

        let creds = InMemoryCredentialStore()
        let deepseekProfile = AIProviderProfile(providerKind: .deepseek, modelID: "deepseek-v4-pro", thinkingEnabled: true)
        let backupProfile = AIProviderProfile(providerKind: .openrouter, modelID: "gpt-4.1-mini", thinkingEnabled: true)
        try creds.save(Data("sk-ds-primary".utf8), name: deepseekProfile.keychainAccountName)
        try creds.save(Data("sk-or-backup".utf8), name: backupProfile.keychainAccountName)

        let db = DokiUserDB(fileURL: FileManager.default.temporaryDirectory.appendingPathComponent("b3-\(UUID().uuidString).sqlite"))
        let ai = AICompanionModel(
            defaults: defaults,
            credentialStore: creds,
            userDBProvider: { db },
            scopeProvider: { "batch3-test" },
            client: AIProviderClient(transport: transport),
            unifiedTimelineEnabled: true
        )
        ai.profiles = [deepseekProfile, backupProfile]
        ai.activeProfileID = deepseekProfile.id
        ai.setTaskRoutingSlot(.lightweight, profileID: backupProfile.id, modelID: "gpt-4.1-nano")
        ai.setTaskRoutingSlot(.fallback, profileID: backupProfile.id, modelID: "gpt-4.1-mini")

        // 1. Lightweight task slot forces thinkingEnabled = false and applies model override.
        let light = ai.resolvedProfile(for: .lightweight)
        #expect(light.profile.id == backupProfile.id)
        #expect(light.profile.modelID == "gpt-4.1-nano")
        #expect(light.profile.thinkingEnabled == false)

        // 2. Chat failover switches automatically to fallback model when primary hits 503, and records usage ledger.
        ai.sendMessage("测试备用模型自动降级")
        for _ in 0..<100 where ai.isStreaming {
            try await Task.sleep(for: .milliseconds(20))
        }
        let calledModels = capture.all()
        #expect(calledModels.contains("deepseek-v4-pro"))
        #expect(calledModels.contains("gpt-4.1-mini"))
        let reply = try #require(ai.messages.last(where: { $0.role == .assistant }))
        #expect(reply.state == .completed)
        #expect(reply.content.contains("来自备用模型"))
        #expect(reply.modelID == "gpt-4.1-mini")
        #expect(ai.usageLedger.summary(for: .chat).requestCount >= 1)
        #expect(ai.usageLedger.summary(for: .chat).totalTokens >= 60)

        // 3. Star toggle & Markdown export.
        ai.toggleMessageStar(reply.id)
        #expect(ai.starredMessages.contains(where: { $0.id == reply.id }))
        let exported = ai.exportCurrentTopicMarkdown()
        #expect(exported.contains("测试备用模型自动降级"))
        #expect(exported.contains("★"))

        // 4. Memory 2.0: conflict replacement & pin protection on eviction.
        let m1 = try #require(ai.addOrUpdateMemory(content: "很喜欢看催泪番", category: "口味偏好", isPinned: true, sourceHint: "聊《CLANNAD》时记住"))
        #expect(m1.isPinned)
        #expect(m1.sourceHint == "聊《CLANNAD》时记住")
        _ = ai.addOrUpdateMemory(content: "讨厌催泪番", category: "雷区")
        #expect(ai.memories.count == 1)
        #expect(ai.memories.first?.content == "讨厌催泪番")
        ai.toggleMemoryPin(m1.id)
        #expect(ai.memories.first?.isPinned == false)
        ai.resetUsageLedger()
        #expect(ai.usageLedger.totalRequests == 0)
    }

    @Test("Batch 4: HITL action proposals execute & undo cleanly, trace.moe identifies frames, and scene context reads local danmaku/subtitles")
    @MainActor
    func batch4ActionProposalsExecuteUndoTraceMoeAndSceneContext() async throws {
        let suite = "doki.ai.batch4.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }

        let model = AppModel(defaults: defaults, environment: .testing(credentials: InMemoryCredentialStore()))
        model.usesFixtures = true
        let executor = AppModelAIToolExecutor(model: model)
        let subject = try #require(model.library.subjects.first)
        let episodes = model.episodes(for: subject)
        #expect(!episodes.isEmpty)

        // Helper to persist an assistant message containing a proposal card so execute/undo can update it.
        func seedProposalMessage(_ card: AIRichCard) -> String {
            let msgID = "msg-\(UUID().uuidString)"
            model.ai.messages.append(
                AIMessageRecord(
                    id: msgID,
                    conversationID: AICompanionModel.unifiedConversationID,
                    role: .assistant,
                    content: "请确认以下操作：",
                    richCards: [card],
                    state: .completed
                )
            )
            return msgID
        }

        // 1. Collection update proposal: does NOT mutate prior to confirmation, executes cleanly, and undoes cleanly.
        let origFollow = model.resolvedFollowState(for: subject.id)
        let targetState: Subject.FollowState = origFollow == .completed ? .watching : .completed
        let colOut = await executor.execute(
            AIToolCall(
                id: "c-col",
                name: "propose_collection_update",
                argumentsJSON: #"{"subject_id":"\#(subject.id)","target_state":"\#(targetState.rawValue)","rating":9}"#
            ),
            allowLibrary: true,
            allowProgress: true
        )
        #expect(model.resolvedFollowState(for: subject.id) == origFollow) // Not mutated yet!
        guard case .actionProposal(let colProp) = try #require(colOut.cards.first) else {
            Issue.record("Expected actionProposal card for collection update")
            return
        }
        // Verify selectRelevantCards preserves actionProposal at Tier 0 even alongside loose subject cards.
        let selected = AICompanionModel.selectRelevantCards(
            [(0, .actionProposal(colProp))],
            replyText: "请点击确认按钮",
            limit: 4
        )
        #expect(selected.contains(.actionProposal(colProp)))

        let colMsgID = seedProposalMessage(.actionProposal(colProp))
        _ = await model.executeAIActionProposal(messageID: colMsgID, proposalID: colProp.id)
        #expect(model.resolvedFollowState(for: subject.id) == targetState)
        #expect(model.accountCollectionRates[subject.id] == 9)
        #expect(model.ai.actionProposalCard(messageID: colMsgID, proposalID: colProp.id)?.status == .executed)

        _ = await model.undoAIActionProposal(messageID: colMsgID, proposalID: colProp.id)
        #expect(model.resolvedFollowState(for: subject.id) == origFollow)
        #expect(model.ai.actionProposalCard(messageID: colMsgID, proposalID: colProp.id)?.status == .undone)

        // 2. Episode progress proposal: execute marks watched, undo unmarks newly marked episodes.
        let firstEp = try #require(episodes.first)
        model.markWatched(firstEp, watched: false)
        let epOut = await executor.execute(
            AIToolCall(
                id: "c-ep",
                name: "propose_episode_progress",
                argumentsJSON: #"{"subject_id":"\#(subject.id)","up_to_episode":\#(firstEp.number)}"#
            ),
            allowLibrary: true,
            allowProgress: true
        )
        guard case .actionProposal(let epProp) = try #require(epOut.cards.first) else {
            Issue.record("Expected actionProposal card for episode progress")
            return
        }
        #expect(model.isWatched(firstEp) == false)
        let epMsgID = seedProposalMessage(.actionProposal(epProp))
        _ = await model.executeAIActionProposal(messageID: epMsgID, proposalID: epProp.id)
        #expect(model.isWatched(firstEp) == true)
        _ = await model.undoAIActionProposal(messageID: epMsgID, proposalID: epProp.id)
        #expect(model.isWatched(firstEp) == false)

        // 3. Airing reminder proposal: execute toggles, undo restores.
        model.setAiringReminder(false, for: subject)
        let remOut = await executor.execute(
            AIToolCall(
                id: "c-rem",
                name: "propose_airing_reminder",
                argumentsJSON: #"{"subject_id":"\#(subject.id)","enabled":true}"#
            ),
            allowLibrary: true,
            allowProgress: true
        )
        guard case .actionProposal(let remProp) = try #require(remOut.cards.first) else {
            Issue.record("Expected actionProposal card for reminder")
            return
        }
        let remMsgID = seedProposalMessage(.actionProposal(remProp))
        _ = await model.executeAIActionProposal(messageID: remMsgID, proposalID: remProp.id)
        #expect(model.reminderOverrides[subject.id] == true)
        _ = await model.undoAIActionProposal(messageID: remMsgID, proposalID: remProp.id)
        #expect(model.reminderOverrides[subject.id] == false)

        // 4. Memory change proposal: cancel keeps memory untouched; execute + undo works.
        let memOut = await executor.execute(
            AIToolCall(
                id: "c-mem",
                name: "propose_memory_change",
                argumentsJSON: #"{"operation":"add","content":"偏爱慢节奏公路片","category":"口味偏好"}"#
            ),
            allowLibrary: true,
            allowProgress: true
        )
        guard case .actionProposal(let memProp) = try #require(memOut.cards.first) else {
            Issue.record("Expected actionProposal card for memory change")
            return
        }
        let memMsgID = seedProposalMessage(.actionProposal(memProp))
        _ = await model.executeAIActionProposal(messageID: memMsgID, proposalID: memProp.id)
        #expect(model.ai.memories.contains(where: { $0.content == "偏爱慢节奏公路片" }))
        _ = await model.undoAIActionProposal(messageID: memMsgID, proposalID: memProp.id)
        #expect(!model.ai.memories.contains(where: { $0.content == "偏爱慢节奏公路片" }))

        // Cancel test
        let cancelOut = await executor.execute(
            AIToolCall(
                id: "c-cancel",
                name: "propose_memory_change",
                argumentsJSON: #"{"operation":"add","content":"会被取消的记忆","category":"通用"}"#
            ),
            allowLibrary: true,
            allowProgress: true
        )
        guard case .actionProposal(let cancelProp) = try #require(cancelOut.cards.first) else { return }
        let cancelMsgID = seedProposalMessage(.actionProposal(cancelProp))
        model.cancelAIActionProposal(messageID: cancelMsgID, proposalID: cancelProp.id)
        #expect(model.ai.actionProposalCard(messageID: cancelMsgID, proposalID: cancelProp.id)?.status == .cancelled)
        #expect(!model.ai.memories.contains(where: { $0.content == "会被取消的记忆" }))

        // 5. trace.moe scene identification via mocked transport
        let traceJSON = """
        {
          "result": [{
            "anilist": { "id": 154587, "title": { "native": "\(subject.title)", "romaji": "\(subject.title)" }, "isAdult": false },
            "episode": 4,
            "from": 185.0,
            "to": 188.0,
            "similarity": 0.96
          }]
        }
        """
        let traceTransport = StubAIHTTPTransport(dataHandler: { _ in
            AIHTTPResponse(statusCode: 200, body: Data(traceJSON.utf8))
        })
        model.traceMoeClientOverride = AITraceMoeClient(transport: traceTransport)
        model.ai.messages.append(
            AIMessageRecord(
                conversationID: AICompanionModel.unifiedConversationID,
                role: .user,
                content: "帮我识图这是哪一集？",
                imageAttachment: AIImageAttachment(mimeType: "image/jpeg", base64Data: Data([0xFF, 0xD8, 0xFF]).base64EncodedString())
            )
        )
        let traceOut = await executor.execute(
            AIToolCall(id: "c-trace", name: "identify_anime_scene", argumentsJSON: "{}"),
            allowLibrary: true,
            allowProgress: true
        )
        #expect(traceOut.content.contains("03:05"))
        #expect(traceOut.content.contains("96"))
        #expect(traceOut.cards.contains(where: { if case .subject(let s) = $0 { return s.id == subject.id }; return false }))

        // 6. Local player scene context builder + get_player_scene_context tool
        let dmItems: [DanmakuItem] = (1...18).compactMap { i in
            let t: Double = i <= 6 ? 120 + Double(i) : (i <= 12 ? 600 + Double(i) : 1150 + Double(i))
            let txt = i <= 6 ? "名场面来了" : (i <= 12 ? "经费燃烧" : "神回预定")
            return DanmakuItem(id: "\(1000 + i)", timeSeconds: t, mode: .scroll, colorRGB: 0xFFFFFF, text: txt)
        }
        let timeline = DanmakuTimeline(items: dmItems, contentRevision: "test")
        let subTrack = ExternalSubtitleTrack(
            fileName: "ep1.srt",
            cues: [
                ExternalSubtitleCue(id: 1, startTime: 115, endTime: 122, text: "勇者辛美尔也会这么做的"),
                ExternalSubtitleCue(id: 2, startTime: 590, endTime: 598, text: "这一段不在附近")
            ]
        )
        model.activePlayerSceneSnapshotProvider = {
            AIPlayerSceneSnapshotBuilder.build(
                subjectID: subject.id,
                subjectTitle: subject.title,
                episodeID: firstEp.id,
                episodeLabel: "第 1 话",
                currentTimeSeconds: 125,
                durationSeconds: 1440,
                danmakuTimeline: timeline,
                externalSubtitles: subTrack
            )
        }
        let sceneOut = await executor.execute(
            AIToolCall(id: "c-scene", name: "get_player_scene_context", argumentsJSON: "{}"),
            allowLibrary: true,
            allowProgress: true
        )
        #expect(sceneOut.content.contains("勇者辛美尔也会这么做的"))
        #expect(sceneOut.content.contains("名场面来了"))
        #expect(sceneOut.content.contains("02:05"))
        #expect(!sceneOut.content.contains("这一段不在附近"))
    }

    @Test("get_user_library exposes paused and dropped as independent filters and counts")
    func userLibrarySeparatesPausedAndDroppedFilters() async throws {
        let suite = "doki.ai.library-split.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }

        let app = AppModel(defaults: defaults, environment: .testing(credentials: InMemoryCredentialStore()))
        app.usesFixtures = true
        let subjects = app.library.subjects
        #expect(subjects.count >= 3)
        for index in app.library.subjects.indices {
            app.library.subjects[index].followState = index == 0 ? .paused : (index == 1 ? .dropped : .watching)
        }
        let pausedTitle = app.library.subjects[0].title
        let droppedTitle = app.library.subjects[1].title

        let executor = AppModelAIToolExecutor(model: app)
        let schema = try #require(executor.availableTools().first(where: { $0.name == "get_user_library" }))
        #expect(schema.parametersSchemaJSON.contains("\"dropped\""))

        let pausedOut = await executor.execute(
            AIToolCall(id: "lf-paused", name: "get_user_library", argumentsJSON: #"{"filter":"paused","limit":20}"#),
            allowLibrary: true,
            allowProgress: true
        )
        let pausedJSON = try #require(JSONSerialization.jsonObject(with: Data(pausedOut.content.utf8)) as? [String: Any])
        let pausedItems = try #require(pausedJSON["items"] as? [[String: Any]])
        #expect(pausedJSON["filter"] as? String == "paused")
        #expect(pausedJSON["filter_title"] as? String == "搁置")
        #expect(pausedItems.compactMap { $0["title"] as? String } == [pausedTitle])
        let counts = try #require(pausedJSON["counts"] as? [String: Any])
        #expect(counts["paused"] as? Int == 1)
        #expect(counts["dropped"] as? Int == 1)

        let droppedOut = await executor.execute(
            AIToolCall(id: "lf-dropped", name: "get_user_library", argumentsJSON: #"{"filter":"dropped","limit":20}"#),
            allowLibrary: true,
            allowProgress: true
        )
        let droppedJSON = try #require(JSONSerialization.jsonObject(with: Data(droppedOut.content.utf8)) as? [String: Any])
        let droppedItems = try #require(droppedJSON["items"] as? [[String: Any]])
        #expect(droppedJSON["filter"] as? String == "dropped")
        #expect(droppedJSON["filter_title"] as? String == "抛弃")
        #expect(droppedItems.compactMap { $0["title"] as? String } == [droppedTitle])
    }
}

private struct EmptyEditResendTransport: AIHTTPTransport {
    func data(for request: URLRequest) async throws -> AIHTTPResponse {
        AIHTTPResponse(statusCode: 200, body: Data("{}".utf8))
    }

    func stream(for request: URLRequest) async throws -> AIHTTPStreamResponse {
        let chunks = AsyncThrowingStream<Data, any Error> { continuation in
            continuation.yield(Data("data: {\"choices\":[{\"delta\":{\"content\":\"新回答\"}}]}\n\ndata: [DONE]\n\n".utf8))
            continuation.finish()
        }
        return AIHTTPStreamResponse(
            statusCode: 200,
            headers: ["Content-Type": "text/event-stream"],
            chunks: chunks
        )
    }
}
