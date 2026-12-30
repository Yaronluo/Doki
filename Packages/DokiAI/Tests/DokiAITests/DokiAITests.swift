import Foundation
import Testing
@testable import DokiAI

private final class MockAIHTTPTransport: AIHTTPTransport, @unchecked Sendable {
    let lock = NSLock()
    var recordedRequests: [URLRequest] = []
    var dataHandler: @Sendable (URLRequest) async throws -> AIHTTPResponse
    var streamHandler: @Sendable (URLRequest) async throws -> AIHTTPStreamResponse

    init(
        dataHandler: @escaping @Sendable (URLRequest) async throws -> AIHTTPResponse = { _ in
            AIHTTPResponse(statusCode: 200, body: Data())
        },
        streamHandler: @escaping @Sendable (URLRequest) async throws -> AIHTTPStreamResponse = { _ in
            AIHTTPStreamResponse(statusCode: 200, chunks: AsyncThrowingStream { $0.finish() })
        }
    ) {
        self.dataHandler = dataHandler
        self.streamHandler = streamHandler
    }

    func data(for request: URLRequest) async throws -> AIHTTPResponse {
        lock.withLock { recordedRequests.append(request) }
        return try await dataHandler(request)
    }

    func stream(for request: URLRequest) async throws -> AIHTTPStreamResponse {
        lock.withLock { recordedRequests.append(request) }
        return try await streamHandler(request)
    }
}

@Suite("DokiAI Protocol & Streaming Tests")
struct DokiAITests {
    @Test("SSE parser handles split UTF-8 chunks, CRLF, comments, and [DONE]")
    func sseParserSplitChunks() {
        var parser = AISSEParser()
        let full = ": keepalive\r\ndata: {\"choices\":[{\"delta\":{\"content\":\"你好\"}}]}\r\n\r\ndata: [DONE]\n\n"
        let bytes = Array(full.utf8)

        var collected: [AISSEEvent] = []
        // Feed 3 bytes at a time to stress arbitrary TCP chunk boundaries.
        var idx = 0
        while idx < bytes.count {
            let end = min(idx + 3, bytes.count)
            collected.append(contentsOf: parser.append(Data(bytes[idx..<end])))
            idx = end
        }
        collected.append(contentsOf: parser.finish())

        #expect(collected.count == 2)
        #expect(collected[0].data.contains("你好"))
        #expect(collected[1].data == "[DONE]")
    }

    @Test("DeepSeek request encodes top-level thinking toggle and parses reasoning_content + content")
    func deepSeekThinkingAndStreaming() async throws {
        let chunks: [Data] = [
            Data("data: {\"choices\":[{\"delta\":{\"reasoning_content\":\"先想一下\"}}]}\n\n".utf8),
            Data("data: {\"choices\":[{\"delta\":{\"reasoning_content\":\"番剧信息\"}}]}\n\n".utf8),
            Data("data: {\"choices\":[{\"delta\":{\"content\":\"你好，前辈！\"}}]}\n\n".utf8),
            Data("data: {\"choices\":[{\"delta\":{},\"finish_reason\":\"stop\"}],\"usage\":{\"prompt_tokens\":12,\"completion_tokens\":8}}\n\n".utf8),
            Data("data: [DONE]\n\n".utf8)
        ]

        let transport = MockAIHTTPTransport(streamHandler: { _ in
            let stream = AsyncThrowingStream<Data, any Error> { continuation in
                for chunk in chunks {
                    continuation.yield(chunk)
                }
                continuation.finish()
            }
            return AIHTTPStreamResponse(statusCode: 200, chunks: stream)
        })

        let client = AIProviderClient(transport: transport)
        let profile = AIProviderProfile(providerKind: .deepseek, modelID: "deepseek-flash", thinkingEnabled: true)
        let request = AICompletionRequest(
            profile: profile,
            apiKey: "sk-test-deepseek-secret-key",
            systemPrompt: "你是 Doki 的二次元看板娘。",
            messages: [AIChatInputMessage(role: .user, text: "你好")],
            thinkingEnabled: true
        )

        var reasoning = ""
        var text = ""
        var usage: AIUsage?
        for try await event in client.streamCompletion(request) {
            switch event {
            case .reasoningDelta(let delta): reasoning += delta
            case .textDelta(let delta): text += delta
            case .usage(let u): usage = u
            case .toolCall, .finished, .reasoningSignature, .reasoningBlock, .redactedReasoning: break
            }
        }

        #expect(reasoning == "先想一下番剧信息")
        #expect(text == "你好，前辈！")
        #expect(usage == AIUsage(inputTokens: 12, outputTokens: 8))

        let sent = try #require(transport.recordedRequests.first)
        #expect(sent.url?.absoluteString == "https://api.deepseek.com/chat/completions")
        #expect(sent.value(forHTTPHeaderField: "Authorization") == "Bearer sk-test-deepseek-secret-key")
        let body = try #require(sent.httpBody)
        let json = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
        #expect(json["model"] as? String == "deepseek-flash")
        let thinking = try #require(json["thinking"] as? [String: String])
        #expect(thinking["type"] == "enabled")
    }

    @Test("Claude 5 Messages API omits deprecated temperature/top_p/top_k and parses thinking_delta")
    func anthropicClaude5Compliance() async throws {
        let transport = MockAIHTTPTransport(streamHandler: { _ in
            let payload = """
            event: content_block_delta
            data: {"type":"content_block_delta","delta":{"type":"thinking_delta","thinking":"Step 1"}}

            event: content_block_delta
            data: {"type":"content_block_delta","delta":{"type":"text_delta","text":"Hello from Claude 5"}}

            event: message_stop
            data: {"type":"message_stop"}

            """
            return AIHTTPStreamResponse(
                statusCode: 200,
                chunks: AsyncThrowingStream { cont in
                    cont.yield(Data(payload.utf8))
                    cont.finish()
                }
            )
        })

        let client = AIProviderClient(transport: transport)
        let profile = AIProviderProfile(providerKind: .anthropic, modelID: "claude-sonnet-5-6", thinkingEnabled: true, thinkingEffort: .high)
        let built = try client.buildCompletionRequest(
            AICompletionRequest(
                profile: profile,
                apiKey: "sk-ant-test-key",
                systemPrompt: "System",
                messages: [AIChatInputMessage(role: .user, text: "Hi")],
                thinkingEnabled: true
            )
        )
        let builtBody = try #require(built.httpBody)
        let bodyJSON = try #require(try JSONSerialization.jsonObject(with: builtBody) as? [String: Any])
        #expect(bodyJSON["temperature"] == nil)
        #expect(bodyJSON["top_p"] == nil)
        #expect(bodyJSON["top_k"] == nil)
        #expect(built.value(forHTTPHeaderField: "anthropic-version") == AIProviderClient.anthropicAPIVersion)
        let outputConfig = try #require(bodyJSON["output_config"] as? [String: String])
        #expect(outputConfig["effort"] == "high")

        var reasoning = ""
        var text = ""
        for try await ev in client.streamCompletion(
            AICompletionRequest(
                profile: profile,
                apiKey: "sk-ant-test-key",
                systemPrompt: "System",
                messages: [AIChatInputMessage(role: .user, text: "Hi")],
                thinkingEnabled: true
            )
        ) {
            if case .reasoningDelta(let r) = ev { reasoning += r }
            if case .textDelta(let t) = ev { text += t }
        }
        #expect(reasoning == "Step 1")
        #expect(text == "Hello from Claude 5")
    }

    @Test("OpenAI Responses API parses reasoning_summary and output_text deltas")
    func openAIResponsesStreaming() async throws {
        let transport = MockAIHTTPTransport(streamHandler: { _ in
            let payload = """
            event: response.reasoning_summary_text.delta
            data: {"type":"response.reasoning_summary_text.delta","delta":"Checking..."}

            event: response.output_text.delta
            data: {"type":"response.output_text.delta","delta":"GPT-6 ready"}

            event: response.completed
            data: {"type":"response.completed","response":{"usage":{"input_tokens":5,"output_tokens":3}}}

            """
            return AIHTTPStreamResponse(
                statusCode: 200,
                chunks: AsyncThrowingStream { cont in
                    cont.yield(Data(payload.utf8))
                    cont.finish()
                }
            )
        })

        let client = AIProviderClient(transport: transport)
        let profile = AIProviderProfile(providerKind: .openai, modelID: "gpt-6.3-astra", thinkingEnabled: true)
        var reasoning = ""
        var text = ""
        for try await ev in client.streamCompletion(
            AICompletionRequest(
                profile: profile,
                apiKey: "sk-openai-test",
                systemPrompt: "Sys",
                messages: [AIChatInputMessage(role: .user, text: "Yo")],
                thinkingEnabled: true
            )
        ) {
            if case .reasoningDelta(let r) = ev { reasoning += r }
            if case .textDelta(let t) = ev { text += t }
        }
        #expect(reasoning == "Checking...")
        #expect(text == "GPT-6 ready")
        #expect(transport.recordedRequests.first?.url?.absoluteString == "https://api.openai.com/v1/responses")
    }

    @Test("Cloud providers reject plaintext HTTP endpoints and redact secrets from errors")
    func endpointSecurityAndErrorSanitization() async {
        let secret = "sk-super-secret-token-1234567890"
        let transport = MockAIHTTPTransport(dataHandler: { _ in
            AIHTTPResponse(
                statusCode: 401,
                body: Data("{\"error\":{\"message\":\"Invalid key Bearer \(secret)\"}}".utf8)
            )
        })
        let client = AIProviderClient(transport: transport)

        var insecure = AIProviderProfile(providerKind: .deepseek, baseURL: "http://api.deepseek.com")
        let insecureCheck = await client.testConnection(profile: insecure, apiKey: secret)
        #expect(!insecureCheck.ok)
        #expect(insecureCheck.detail.contains("HTTPS"))

        insecure.baseURL = "https://api.deepseek.com"
        let authCheck = await client.testConnection(profile: insecure, apiKey: secret)
        #expect(!authCheck.ok)
        #expect(!authCheck.detail.contains(secret))

        let sanitized = AIError.sanitize("upstream rejected \(secret) and Bearer sk-abcdefghijk", secret: secret)
        #expect(!sanitized.contains(secret))
        #expect(!sanitized.contains("sk-abcdefghijk"))
    }

    @Test("Dynamic /models discovery parses OpenAI-compatible and Gemini responses")
    func modelDiscovery() async throws {
        let openAIBody = Data("""
        {"data":[{"id":"deepseek-flash","input_modalities":["text","image"]},{"id":"deepseek-v4-pro"}]}
        """.utf8)
        let transport = MockAIHTTPTransport(dataHandler: { _ in
            AIHTTPResponse(statusCode: 200, body: openAIBody)
        })
        let client = AIProviderClient(transport: transport)
        let profile = AIProviderProfile(providerKind: .deepseek)
        let models = try await client.fetchModels(profile: profile, apiKey: "sk-key")
        #expect(models.count == 2)
        #expect(models.first(where: { $0.id == "deepseek-flash" })?.supportsVision == true)
        #expect(models.first(where: { $0.id == "deepseek-v4-pro" })?.supportsVision == false)

        let geminiBody = Data("""
        {"models":[{"name":"models/gemini-4-carbon","displayName":"Gemini 4 Carbon","inputTokenLimit":1000000,"supportedGenerationMethods":["generateContent"]}]}
        """.utf8)
        let geminiModels = client.parseModelsResponse(geminiBody, provider: .gemini)
        #expect(geminiModels.count == 1)
        #expect(geminiModels[0].id == "gemini-4-carbon")
    }

    @Test("DeepSeek / OpenAI-compatible SSE stitches fragmented tool_calls and encodes tool results")
    func deepSeekToolCallingStitching() async throws {
        let chunks: [Data] = [
            Data("data: {\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"call_001\",\"type\":\"function\",\"function\":{\"name\":\"search_anime_entities\",\"arguments\":\"\"}}]}}]}\n\n".utf8),
            Data("data: {\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"function\":{\"arguments\":\"{\\\"query\\\":\"}}]}}]}\n\n".utf8),
            Data("data: {\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"function\":{\"arguments\":\"\\\"芙莉莲\\\"}\"}}]}}]}\n\n".utf8),
            Data("data: {\"choices\":[{\"delta\":{},\"finish_reason\":\"tool_calls\"}]}\n\n".utf8),
            Data("data: [DONE]\n\n".utf8)
        ]

        let transport = MockAIHTTPTransport(streamHandler: { _ in
            AIHTTPStreamResponse(
                statusCode: 200,
                chunks: AsyncThrowingStream { cont in
                    for c in chunks { cont.yield(c) }
                    cont.finish()
                }
            )
        })

        let client = AIProviderClient(transport: transport)
        let profile = AIProviderProfile(providerKind: .deepseek, modelID: "deepseek-flash")
        let toolDef = AIToolDefinition(
            name: "search_anime_entities",
            description: "搜索站内番剧、厂牌、声优与角色",
            parametersSchemaJSON: #"{"type":"object","properties":{"query":{"type":"string"}},"required":["query"]}"#
        )
        let req = AICompletionRequest(
            profile: profile,
            apiKey: "sk-key",
            systemPrompt: "Sys",
            messages: [
                AIChatInputMessage(role: .user, text: "查一下芙莉莲"),
                AIChatInputMessage(
                    role: .assistant,
                    text: "",
                    toolCalls: [AIToolCall(id: "call_prev", name: "search_anime_entities", argumentsJSON: #"{"query":"京阿尼"}"#)]
                ),
                AIChatInputMessage(role: .tool, text: "{\"ok\":true}", toolCallID: "call_prev", toolName: "search_anime_entities")
            ],
            thinkingEnabled: true,
            tools: [toolDef]
        )

        var emittedCalls: [AIToolCall] = []
        for try await event in client.streamCompletion(req) {
            if case .toolCall(let call) = event {
                emittedCalls.append(call)
            }
        }

        #expect(emittedCalls.count == 1)
        #expect(emittedCalls[0].id == "call_001")
        #expect(emittedCalls[0].name == "search_anime_entities")
        #expect(emittedCalls[0].decodedArguments()["query"] as? String == "芙莉莲")

        let sent = try #require(transport.recordedRequests.first)
        let body = try #require(sent.httpBody)
        let json = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        let tools = try #require(json["tools"] as? [[String: Any]])
        #expect(tools.count == 1)
    }

    @Test("Persona prompt includes persona/context and transfer card round-trips cleanly")
    func personaPromptAndTransferCard() throws {
        let persona = AIPersona(
            name: "芙莉莲",
            sourceCharacterID: 88888,
            workTitle: "葬送的芙莉莲",
            voiceActor: "种崎敦美",
            summary: "活了千年的精灵魔法使，性格淡然。",
            userAddressing: "勇者大人",
            speechStyle: "语速平缓，偶尔感慨时间流逝",
            banterIntensity: .gentle
        )

        let ctx = AIPageContext.subject(
            id: "bgm-400602",
            title: "葬送的芙莉莲",
            year: 2023,
            rating: 8.6,
            watchedEpisodes: 6,
            totalEpisodes: 28
        )
        let prompt = persona.buildSystemPrompt(pageContext: ctx)
        #expect(prompt.contains("芙莉莲"))
        #expect(prompt.contains("勇者大人"))
        #expect(prompt.contains("最高已看到第 6 集"))
        #expect(!prompt.contains("剧透盾"))

        let card = AIPersonaTransferCard(from: persona)
        let data = try JSONEncoder().encode(card)
        let decoded = try JSONDecoder().decode(AIPersonaTransferCard.self, from: data)
        let rebuilt = decoded.makePersona()
        #expect(rebuilt.name == "芙莉莲")
        #expect(rebuilt.workTitle == "葬送的芙莉莲")
    }

    @Test("Persona custom avatar data survives Codable and legacy payloads still decode")
    func personaCustomAvatarCodable() throws {
        var persona = AIPersona(name: "平沢唯")
        let avatar = Data([0x89, 0x50, 0x4E, 0x47, 0x00, 0xFF, 0x12])
        persona.customAvatarData = avatar
        let encoded = try JSONEncoder().encode(persona)
        let decoded = try JSONDecoder().decode(AIPersona.self, from: encoded)
        #expect(decoded.customAvatarData == avatar)
        #expect(decoded.name == "平沢唯")

        let legacyData = try JSONEncoder().encode(AIPersona(name: "Doki 酱"))
        let legacyDecoded = try JSONDecoder().decode(AIPersona.self, from: legacyData)
        #expect(legacyDecoded.customAvatarData == nil)
    }

    @Test("Source URL sanitizer normalizes GitHub blob URLs and blocks HTTP, tokens, and private hosts")
    func sourceURLSanitizerSecurityAndNormalization() {
        let githubBlob = "https://github.com/example-org/anime-rules/blob/main/index.json"
        let normalized = AISourceURLSanitizer.sanitizePublicHTTPSURL(githubBlob)
        #expect(normalized == "https://raw.githubusercontent.com/example-org/anime-rules/main/index.json")

        // Reject plaintext HTTP, embedded credentials, forbidden token params, and private LAN/loopback hosts.
        #expect(AISourceURLSanitizer.sanitizePublicHTTPSURL("http://example.com/sources.json") == nil)
        #expect(AISourceURLSanitizer.sanitizePublicHTTPSURL("https://user:pass@example.com/sources.json") == nil)
        #expect(AISourceURLSanitizer.sanitizePublicHTTPSURL("https://example.com/sources.json?token=secret123") == nil)
        #expect(AISourceURLSanitizer.sanitizePublicHTTPSURL("https://example.com/sources.json?api_key=abc") == nil)
        #expect(AISourceURLSanitizer.sanitizePublicHTTPSURL("https://127.0.0.1/sources.json") == nil)
        #expect(AISourceURLSanitizer.sanitizePublicHTTPSURL("https://192.168.1.5/sources.json") == nil)
        #expect(AISourceURLSanitizer.sanitizePublicHTTPSURL("https://localhost:8080/sources.json") == nil)
        #expect(AISourceURLSanitizer.sanitizePublicHTTPSURL("https://example.com/banner.png") == nil)
        #expect(AISourceURLSanitizer.sanitizePublicHTTPSURL("https://github.com/example-org/anime-rules") == nil)

        // Extract multiple valid links from Markdown text while ignoring unsafe ones.
        let markdown = """
        这里有几个链接：
        - [规则仓](https://github.com/demo/rules/blob/main/index.json)
        - 不安全：http://bad.example/a.json
        - 带凭据：https://bad.example/a.json?token=xyz
        - 有效聚合：https://cdn.example.org/doki/sources.json?raw=1
        """
        let extracted = AISourceURLSanitizer.extractCandidateURLs(from: markdown)
        #expect(extracted.count == 2)
        #expect(extracted.contains("https://raw.githubusercontent.com/demo/rules/main/index.json"))
        #expect(extracted.contains("https://cdn.example.org/doki/sources.json?raw=1"))
    }

    @Test("Native web search respects Gemini isolation and discovery service parses GitHub and Tavily")
    func nativeWebSearchAndDiscoveryParsing() async throws {
        let client = AIProviderClient(transport: MockAIHTTPTransport())

        // DeepSeek isolated web search emits deepseek_web_search tool.
        let dsReq = try client.buildCompletionRequest(
            AICompletionRequest(
                profile: AIProviderProfile(providerKind: .deepseek),
                apiKey: "sk-ds",
                systemPrompt: "Sys",
                messages: [AIChatInputMessage(role: .user, text: "find json")],
                thinkingEnabled: false,
                tools: [],
                webSearchEnabled: true
            )
        )
        let dsBody = try #require(dsReq.httpBody)
        let dsJSON = try #require(try JSONSerialization.jsonObject(with: dsBody) as? [String: Any])
        let dsTools = try #require(dsJSON["tools"] as? [[String: Any]])
        #expect(dsTools.first?["type"] as? String == "deepseek_web_search")

        // Gemini never mixes google_search with custom functionDeclarations in one request.
        let customTool = AIToolDefinition(name: "ping", description: "ping", parametersSchemaJSON: #"{"type":"object","properties":{}}"#)
        let gemMixed = try client.buildCompletionRequest(
            AICompletionRequest(
                profile: AIProviderProfile(providerKind: .gemini),
                apiKey: "AIza-test",
                systemPrompt: "",
                messages: [AIChatInputMessage(role: .user, text: "hi")],
                thinkingEnabled: false,
                tools: [customTool],
                webSearchEnabled: true
            )
        )
        let gemMixedBody = try #require(gemMixed.httpBody)
        let gemMixedJSON = try #require(try JSONSerialization.jsonObject(with: gemMixedBody) as? [String: Any])
        let gemMixedTools = try #require(gemMixedJSON["tools"] as? [[String: Any]])
        #expect(gemMixedTools.first?["functionDeclarations"] != nil)
        #expect(gemMixedTools.first?["google_search"] == nil)

        // Discovery service orchestrates GitHub public repo + Tavily safely.
        let discoveryTransport = MockAIHTTPTransport(dataHandler: { req in
            let url = req.url?.absoluteString ?? ""
            if url.contains("api.github.com/search/repositories") {
                return AIHTTPResponse(
                    statusCode: 200,
                    body: Data(#"{"items":[{"full_name":"community/kazumi-pack","default_branch":"main","description":"Kazumi anime rules","archived":false}]}"#.utf8)
                )
            }
            if url.contains("api.github.com/repos/community/kazumi-pack/contents") {
                return AIHTTPResponse(
                    statusCode: 200,
                    body: Data(#"[{"type":"file","name":"index.json","download_url":"https://raw.githubusercontent.com/community/kazumi-pack/main/index.json"},{"type":"file","name":"package.json","download_url":"https://raw.githubusercontent.com/community/kazumi-pack/main/package.json"}]"#.utf8)
                )
            }
            if url.contains("api.tavily.com/search") {
                return AIHTTPResponse(
                    statusCode: 200,
                    body: Data(#"{"results":[{"title":"Animeko Sources","url":"https://sources.example.org/animeko.json","content":"Updated animeko mediaSources"}]}"#.utf8)
                )
            }
            return AIHTTPResponse(statusCode: 404, body: Data())
        })
        let service = AISourceDiscoveryService(transport: discoveryTransport)
        let res = await service.discover(
            query: "kazumi rules",
            settings: AIWebSearchSettings(allowNativeWebSearch: false, fallbackProvider: .tavily),
            tavilyAPIKey: "tvly-test-key"
        )
        #expect(res.candidates.contains(where: { $0.url == "https://raw.githubusercontent.com/community/kazumi-pack/main/index.json" }))
        #expect(res.candidates.contains(where: { $0.url == "https://sources.example.org/animeko.json" }))
        #expect(!res.candidates.contains(where: { $0.url.hasSuffix("package.json") }))
    }

    @Test("Language detector suppresses native Chinese and detects Japanese kana or foreign bios")
    func translationLanguageDetection() {
        // Pure Chinese & mixed Chinese with short English terms must NOT trigger translation pills.
        #expect(!AITranslationLanguageDetector.needsTranslation("这是一部由京都动画制作的温情校园日常番剧。"))
        #expect(!AITranslationLanguageDetector.needsTranslation("由 Madhouse 制作的奇幻冒险 TV 动画，评分高达 8.6。"))
        #expect(!AITranslationLanguageDetector.needsTranslation("第 1 话 · 冒险的终结", shortTitleMode: true))

        // Japanese kana triggers in both prose and short title modes.
        #expect(AITranslationLanguageDetector.needsTranslation("魔王を倒した勇者一行の、その後を描くファンタジー物語。"))
        #expect(AITranslationLanguageDetector.needsTranslation("冒険の終わり", shortTitleMode: true))
        #expect(AITranslationLanguageDetector.needsTranslation("葬送のフリーレン", shortTitleMode: true))

        // Substantial English-only studio/anime synopsis triggers, short single-word tag does not.
        #expect(AITranslationLanguageDetector.needsTranslation("Kyoto Animation is a Japanese animation studio located in Uji, Kyoto Prefecture, renowned for high quality character animation."))
        #expect(!AITranslationLanguageDetector.needsTranslation("Frieren", shortTitleMode: true))
    }

    @Test("AITranslationService disables thinking on DeepSeek, injects glossary, and parses batch episode JSON")
    func translationServiceSingleAndBatchEpisodes() async throws {
        let transport = MockAIHTTPTransport(streamHandler: { req in
            let bodyText = req.httpBody.map { String(decoding: $0, as: UTF8.self) } ?? ""
            let reply: String
            if bodyText.contains("ep-1") {
                reply = """
                ```json
                [
                  {"id":"ep-1","title":"冒险的终点","synopsis":"勇者一行凯旋归来。"},
                  {"id":"ep-2","title":"不必非得是魔法"}
                ]
                ```
                """
            } else {
                reply = "描绘打倒魔王后的勇者一行后续旅途的奇幻物语。"
            }
            let escaped = (try? String(data: JSONEncoder().encode(reply), encoding: .utf8)) ?? "\"\""
            let sse = "data: {\"choices\":[{\"delta\":{\"content\":\(escaped)}}]}\n\ndata: [DONE]\n\n"
            return AIHTTPStreamResponse(
                statusCode: 200,
                chunks: AsyncThrowingStream { cont in
                    cont.yield(Data(sse.utf8))
                    cont.finish()
                }
            )
        })

        let client = AIProviderClient(transport: transport)
        let service = AITranslationService(client: client)
        let profile = AIProviderProfile(providerKind: .deepseek, modelID: "deepseek-flash", thinkingEnabled: true)
        let glossary = [AITranslationGlossaryEntry(source: "フリーレン", target: "芙莉莲")]

        let translated = try await service.translateText(
            "魔王を倒した勇者一行の、その後を描くファンタジー物語。",
            entityType: .subjectSynopsis,
            glossary: glossary,
            profile: profile,
            apiKey: "sk-test"
        )
        #expect(translated == "描绘打倒魔王后的勇者一行后续旅途的奇幻物语。")

        // Verify DeepSeek request explicitly forces thinking: disabled even when user enabled thinking for chat!
        let firstReq = try #require(transport.recordedRequests.first)
        let firstBody = try #require(firstReq.httpBody)
        let firstJSON = try #require(try JSONSerialization.jsonObject(with: firstBody) as? [String: Any])
        let thinking = try #require(firstJSON["thinking"] as? [String: String])
        #expect(thinking["type"] == "disabled")
        let messages = try #require(firstJSON["messages"] as? [[String: Any]])
        let systemContent = (messages.first?["content"] as? String) ?? ""
        #expect(systemContent.contains("フリーレン → 芙莉莲"))

        // Batch episode translation returns structured dictionary in 1 call.
        let batch = try await service.translateEpisodesBatch(
            [
                AITranslationEpisodeInput(id: "ep-1", numberLabel: "第 1 话", title: "冒険の終わり", synopsis: "勇者一行が帰還する。"),
                AITranslationEpisodeInput(id: "ep-2", numberLabel: "第 2 话", title: "別に魔法じゃなくたって")
            ],
            subjectTitle: "葬送的芙莉莲",
            glossary: glossary,
            profile: profile,
            apiKey: "sk-test"
        )
        #expect(batch.count == 2)
        #expect(batch["ep-1"]?.title == "冒险的终点")
        #expect(batch["ep-1"]?.synopsis == "勇者一行凯旋归来。")
        #expect(batch["ep-2"]?.title == "不必非得是魔法")
    }

    @Test("Multimodal Vision encodes DeepSeek image_url, auto-routes v4-pro to flash, and falls back to OCR for text-only models")
    func multimodalVisionAndOCRFallback() throws {
        let client = AIProviderClient(transport: MockAIHTTPTransport())
        let img = AIImageAttachment(
            mimeType: "image/jpeg",
            base64Data: "AQIDBA==",
            detail: "low",
            caption: "《葬送的芙莉莲》第 1 话",
            ocrFallbackText: "魔法使い試験"
        )

        // DeepSeek v4-pro auto-routes image turns to deepseek-flash with multimodal image_url payload.
        let dsProReq = try client.buildCompletionRequest(
            AICompletionRequest(
                profile: AIProviderProfile(providerKind: .deepseek, modelID: "deepseek-v4-pro"),
                apiKey: "sk-ds",
                systemPrompt: "Sys",
                messages: [AIChatInputMessage(role: .user, text: "这帧是谁？", imageAttachment: img)],
                thinkingEnabled: false
            )
        )
        let dsBody = try #require(dsProReq.httpBody)
        let dsJSON = try #require(try JSONSerialization.jsonObject(with: dsBody) as? [String: Any])
        #expect(dsJSON["model"] as? String == "deepseek-flash")
        let dsMsgs = try #require(dsJSON["messages"] as? [[String: Any]])
        let userContent = try #require(dsMsgs.last?["content"] as? [[String: Any]])
        #expect(userContent.contains(where: { ($0["type"] as? String) == "image_url" }))

        // Text-only custom model falls back to offline OCR text cleanly instead of sending image_url.
        let textOnlyProfile = AIProviderProfile(
            providerKind: .customOpenAI,
            baseURL: "https://llm.example.com/v1",
            modelID: "text-only-7b",
            discoveredModels: [AIModelDescriptor(id: "text-only-7b", supportsVision: false)]
        )
        let fallbackReq = try client.buildCompletionRequest(
            AICompletionRequest(
                profile: textOnlyProfile,
                apiKey: "sk-custom",
                systemPrompt: "Sys",
                messages: [AIChatInputMessage(role: .user, text: "画面里写了什么？", imageAttachment: img)],
                thinkingEnabled: false
            )
        )
        let fbBody = try #require(fallbackReq.httpBody)
        let fbJSON = try #require(try JSONSerialization.jsonObject(with: fbBody) as? [String: Any])
        let fbMsgs = try #require(fbJSON["messages"] as? [[String: Any]])
        let fbContent = try #require(fbMsgs.last?["content"] as? String)
        #expect(fbContent.contains("魔法使い試験"))
    }

    @Test("QA regression: DeepSeek thinking tool turns echo reasoning_content, Anthropic/Gemini merge parallel tool results, Gemini null args safe")
    func multiProviderToolTurnsAndEdgeCases() async throws {
        let client = AIProviderClient(transport: MockAIHTTPTransport())

        // 1. DeepSeek thinking + tool call includes reasoning_content
        let dsReq = try client.buildCompletionRequest(
            AICompletionRequest(
                profile: AIProviderProfile(providerKind: .deepseek, modelID: "deepseek-flash", thinkingEnabled: true),
                apiKey: "sk-ds",
                systemPrompt: "Sys",
                messages: [
                    AIChatInputMessage(role: .user, text: "查番"),
                    AIChatInputMessage(
                        role: .assistant,
                        text: "",
                        reasoningContent: "需要调用搜索工具",
                        toolCalls: [AIToolCall(id: "c1", name: "search", argumentsJSON: #"{"q":"a"}"#)]
                    ),
                    AIChatInputMessage(role: .tool, text: #"{"ok":true}"#, toolCallID: "c1", toolName: "search")
                ],
                thinkingEnabled: true
            )
        )
        let dsBody = try #require(dsReq.httpBody)
        let dsJSON = try #require(try JSONSerialization.jsonObject(with: dsBody) as? [String: Any])
        let dsMsgs = try #require(dsJSON["messages"] as? [[String: Any]])
        let dsAssistant = try #require(dsMsgs.first(where: { ($0["role"] as? String) == "assistant" }))
        #expect(dsAssistant["reasoning_content"] as? String == "需要调用搜索工具")

        // 2. Anthropic merges 2 parallel tool results into ONE user message
        let claudeReq = try client.buildCompletionRequest(
            AICompletionRequest(
                profile: AIProviderProfile(providerKind: .anthropic, modelID: "claude-sonnet-5-6", thinkingEnabled: false),
                apiKey: "sk-ant",
                systemPrompt: "Sys",
                messages: [
                    AIChatInputMessage(role: .user, text: "并行查两个"),
                    AIChatInputMessage(role: .assistant, text: "", toolCalls: [
                        AIToolCall(id: "t1", name: "a", argumentsJSON: "{}"),
                        AIToolCall(id: "t2", name: "b", argumentsJSON: "{}")
                    ]),
                    AIChatInputMessage(role: .tool, text: "r1", toolCallID: "t1", toolName: "a"),
                    AIChatInputMessage(role: .tool, text: "r2", toolCallID: "t2", toolName: "b")
                ],
                thinkingEnabled: false
            )
        )
        let claudeBody = try #require(claudeReq.httpBody)
        let claudeJSON = try #require(try JSONSerialization.jsonObject(with: claudeBody) as? [String: Any])
        let claudeMsgs = try #require(claudeJSON["messages"] as? [[String: Any]])
        #expect(claudeMsgs.count == 3) // user, assistant, single merged user
        let mergedToolBlocks = try #require(claudeMsgs[2]["content"] as? [[String: Any]])
        #expect(mergedToolBlocks.count == 2)
        let claudeThinking = try #require(claudeJSON["thinking"] as? [String: String])
        #expect(claudeThinking["type"] == "disabled")

        // 3. Gemini merges parallel functionResponses, echoes thoughtSignature, disables thinking when false, and survives args:null
        let gemReq = try client.buildCompletionRequest(
            AICompletionRequest(
                profile: AIProviderProfile(providerKind: .gemini, modelID: "gemini-2.5-flash", thinkingEnabled: false),
                apiKey: "AIza-key",
                systemPrompt: "Sys",
                messages: [
                    AIChatInputMessage(role: .user, text: "hi"),
                    AIChatInputMessage(role: .assistant, text: "", toolCalls: [
                        AIToolCall(id: "g1", name: "fnA", argumentsJSON: "{}", thoughtSignature: "sig_xyz"),
                        AIToolCall(id: "g2", name: "fnB", argumentsJSON: "{}")
                    ]),
                    AIChatInputMessage(role: .tool, text: "resA", toolCallID: "g1", toolName: "fnA"),
                    AIChatInputMessage(role: .tool, text: "resB", toolCallID: "g2", toolName: "fnB")
                ],
                thinkingEnabled: false
            )
        )
        let gemBody = try #require(gemReq.httpBody)
        let gemJSON = try #require(try JSONSerialization.jsonObject(with: gemBody) as? [String: Any])
        let gemContents = try #require(gemJSON["contents"] as? [[String: Any]])
        #expect(gemContents.count == 3)
        let gemModelParts = try #require(gemContents[1]["parts"] as? [[String: Any]])
        #expect(gemModelParts.first?["thoughtSignature"] as? String == "sig_xyz")
        let gemToolParts = try #require(gemContents[2]["parts"] as? [[String: Any]])
        #expect(gemToolParts.count == 2)
        let gemGenCfg = try #require(gemJSON["generationConfig"] as? [String: Any])
        let gemThinkCfg = try #require(gemGenCfg["thinkingConfig"] as? [String: Any])
        #expect(gemThinkCfg["thinkingBudget"] as? Int == 0)

        // Gemini SSE with "args": null must NOT crash
        let nullArgsTransport = MockAIHTTPTransport(streamHandler: { _ in
            let sse = "data: {\"candidates\":[{\"content\":{\"parts\":[{\"functionCall\":{\"name\":\"get_watch_report\",\"args\":null},\"thoughtSignature\":\"sig_1\"}]}}]}\n\n"
            return AIHTTPStreamResponse(statusCode: 200, chunks: AsyncThrowingStream { c in
                c.yield(Data(sse.utf8))
                c.finish()
            })
        })
        let gemClient = AIProviderClient(transport: nullArgsTransport)
        var calls: [AIToolCall] = []
        for try await ev in gemClient.streamCompletion(
            AICompletionRequest(
                profile: AIProviderProfile(providerKind: .gemini),
                apiKey: "AIza-key",
                systemPrompt: "",
                messages: [AIChatInputMessage(role: .user, text: "report")],
                thinkingEnabled: false
            )
        ) {
            if case .toolCall(let tc) = ev { calls.append(tc) }
        }
        #expect(calls.count == 1)
        #expect(calls[0].name == "get_watch_report")
        #expect(calls[0].argumentsJSON == "{}")
        #expect(calls[0].thoughtSignature == "sig_1")
    }

    @Test("QA regression: SSE strips BOM, exits on [DONE] without hanging, detects in-stream errors, and handles SSRF/custom models/CJK/pet edge cases")
    func qaSecuritySSETranslationAndPetEdgeCases() async throws {
        // 1. SSE BOM + bare CR
        var parser = AISSEParser()
        var bomBytes: [UInt8] = [0xEF, 0xBB, 0xBF]
        bomBytes.append(contentsOf: Array("data: {\"ok\":1}\r\rdata: [DONE]\r\r".utf8))
        let bomEvents = parser.append(Data(bomBytes)) + parser.finish()
        #expect(bomEvents.count == 2)
        #expect(bomEvents[0].data == "{\"ok\":1}")

        // 2. Keep-alive stream that never finishes after [DONE] must exit immediately
        let keepAliveTransport = MockAIHTTPTransport(streamHandler: { _ in
            AIHTTPStreamResponse(statusCode: 200, chunks: AsyncThrowingStream { cont in
                cont.yield(Data("data: {\"choices\":[{\"delta\":{\"content\":\"完成\"}}]}\n\ndata: [DONE]\n\n".utf8))
                // Intentionally never call cont.finish()
            })
        })
        var gotText = ""
        for try await ev in AIProviderClient(transport: keepAliveTransport).streamCompletion(
            AICompletionRequest(
                profile: AIProviderProfile(providerKind: .deepseek),
                apiKey: "sk-ds",
                systemPrompt: "",
                messages: [AIChatInputMessage(role: .user, text: "hi")],
                thinkingEnabled: false
            )
        ) {
            if case .textDelta(let t) = ev { gotText += t }
        }
        #expect(gotText == "完成")

        // 3. Hardened SSRF & GitHub raw security
        #expect(AISourceURLSanitizer.sanitizePublicHTTPSURL("https://[::ffff:127.0.0.1]/a.json") == nil)
        #expect(AISourceURLSanitizer.sanitizePublicHTTPSURL("https://[fe80::1]/a.json") == nil)
        #expect(AISourceURLSanitizer.sanitizePublicHTTPSURL("https://0177.0.0.1/a.json") == nil)
        #expect(AISourceURLSanitizer.sanitizePublicHTTPSURL("https://2130706433/a.json") == nil)
        #expect(AISourceURLSanitizer.sanitizePublicHTTPSURL("https://localhost./a.json") == nil)
        #expect(AISourceURLSanitizer.sanitizePublicHTTPSURL("https://sub.localhost/a.json") == nil)
        #expect(AISourceURLSanitizer.sanitizePublicHTTPSURL("http://github.com/o/r/blob/main/index.json") == nil)
        #expect(AISourceURLSanitizer.sanitizePublicHTTPSURL("https://github.com/o/r/blob/main/index.json?token=abc") == nil)
        let encodedGH = AISourceURLSanitizer.sanitizePublicHTTPSURL("https://github.com/o/r/blob/main/%E8%A7%84%E5%88%99/index.json")
        #expect(encodedGH == "https://raw.githubusercontent.com/o/r/main/%E8%A7%84%E5%88%99/index.json")

        let cjkExtracted = AISourceURLSanitizer.extractCandidateURLs(from: "推荐链接（https://cdn.example.org/rules.json）。")
        #expect(cjkExtracted == ["https://cdn.example.org/rules.json"])

        // 4. CustomOpenAI blocks plaintext HTTP to public hosts while allowing LAN/loopback
        let client = AIProviderClient(transport: MockAIHTTPTransport())
        let publicHTTPCustom = AIProviderProfile(providerKind: .customOpenAI, baseURL: "http://api.example.com/v1", modelID: "my-model")
        let checkPublic = await client.testConnection(profile: publicHTTPCustom, apiKey: "sk-key")
        #expect(!checkPublic.ok)
        #expect(checkPublic.detail.contains("HTTPS"))

        // 5. Custom model ID preserves provider-aware vision/thinking capabilities
        let customOpenAI = AIProviderProfile(providerKind: .openai, modelID: "gpt-custom-next")
        #expect(customOpenAI.currentModelDescriptor.supportsVision == true)
        #expect(customOpenAI.currentModelDescriptor.supportsThinking == true)

        // 6. Language detector does not false-trigger on Chinese middle dot `・`, and batch parser handles numeric IDs + bracket notes
        #expect(!AITranslationLanguageDetector.needsTranslation("艾伦・耶格尔", shortTitleMode: true))
        #expect(!AITranslationLanguageDetector.needsTranslation("第 1 话 ・ 终结", shortTitleMode: true))
        let parsedBatch = try AITranslationService.parseEpisodeBatchResponse("""
        [说明] 以下是译文：
        ```json
        [{"id": 101, "title": "启程"}]
        ```
        [注：共1集]
        """)
        #expect(parsedBatch.count == 1)
        #expect(parsedBatch[0].id == "101")
        #expect(parsedBatch[0].title == "启程")
    }

    @Test("Agent intelligence: date-aware prompt, toolChoice='none' across 4 protocols, and clean DeepSeek general web search")
    func agentPromptToolChoiceAndGeneralWebSearch() async throws {
        // 1. Date & season anchor in system prompt
        var comps = DateComponents()
        comps.calendar = Calendar(identifier: .gregorian)
        comps.year = 2026
        comps.month = 12
        comps.day = 24
        comps.hour = 19
        let fixedDate = try #require(comps.date)
        let prompt = AIPersona.dokiDefault.buildSystemPrompt(now: fixedDate)
        #expect(prompt.contains("2026年12月24日"))
        #expect(prompt.contains("2026 年 10 月秋番季"))
        #expect(prompt.contains("get_studio_works"))
        #expect(prompt.contains("browse_anime_catalog"))
        #expect(prompt.contains("web_search"))

        // 2. toolChoice == "none" encoded properly across all 4 wire formats while keeping tools schema intact
        let dummyTool = AIToolDefinition(name: "get_studio_works", description: "studio", parametersSchemaJSON: #"{"type":"object","properties":{"studio":{"type":"string"}}}"#)
        let transport = MockAIHTTPTransport(dataHandler: { req in
            let bodyData = req.httpBody ?? Data()
            let json = (try? JSONSerialization.jsonObject(with: bodyData) as? [String: Any]) ?? [:]
            let q = json["query"] as? String ?? ""
            #expect(q == "葬送的芙莉莲 第二季 定档")
            #expect(!q.contains("json"))
            return AIHTTPResponse(
                statusCode: 200,
                body: Data(#"{"results":[{"title":"芙莉莲第二季情报","url":"https://anime.example.org/frieren-s2","snippet":"官方宣布2026年1月开播"}]}"#.utf8)
            )
        })
        let client = AIProviderClient(transport: transport)

        let dsBuilt = try client.buildCompletionRequest(
            AICompletionRequest(
                profile: AIProviderProfile(providerKind: .deepseek),
                apiKey: "sk-ds",
                systemPrompt: "Sys",
                messages: [AIChatInputMessage(role: .user, text: "hi")],
                thinkingEnabled: true,
                tools: [dummyTool],
                toolChoice: "none"
            )
        )
        let dsBody = try #require(dsBuilt.httpBody)
        let dsJSON = try #require(try JSONSerialization.jsonObject(with: dsBody) as? [String: Any])
        #expect(dsJSON["tool_choice"] as? String == "none")
        #expect((dsJSON["tools"] as? [[String: Any]])?.count == 1)

        let antBuilt = try client.buildCompletionRequest(
            AICompletionRequest(
                profile: AIProviderProfile(providerKind: .anthropic),
                apiKey: "sk-ant",
                systemPrompt: "Sys",
                messages: [AIChatInputMessage(role: .user, text: "hi")],
                thinkingEnabled: false,
                tools: [dummyTool],
                toolChoice: "none"
            )
        )
        let antBody = try #require(antBuilt.httpBody)
        let antJSON = try #require(try JSONSerialization.jsonObject(with: antBody) as? [String: Any])
        #expect((antJSON["tool_choice"] as? [String: String])?["type"] == "none")

        let gemBuilt = try client.buildCompletionRequest(
            AICompletionRequest(
                profile: AIProviderProfile(providerKind: .gemini),
                apiKey: "AIza-key",
                systemPrompt: "Sys",
                messages: [AIChatInputMessage(role: .user, text: "hi")],
                thinkingEnabled: false,
                tools: [dummyTool],
                toolChoice: "none"
            )
        )
        let gemBody = try #require(gemBuilt.httpBody)
        let gemJSON = try #require(try JSONSerialization.jsonObject(with: gemBody) as? [String: Any])
        let toolCfg = try #require(gemJSON["toolConfig"] as? [String: Any])
        let fnCfg = try #require(toolCfg["functionCallingConfig"] as? [String: Any])
        #expect(fnCfg["mode"] as? String == "NONE")

        // 3. DeepSeek general web search sends clean query without source-rule suffix pollution
        let webOut = await client.runGeneralWebSearch(
            query: "葬送的芙莉莲 第二季 定档",
            limit: 4,
            profile: AIProviderProfile(providerKind: .deepseek),
            apiKey: "sk-ds"
        )
        #expect(webOut.results.count == 1)
        #expect(webOut.results[0].title == "芙莉莲第二季情报")
        #expect(webOut.results[0].snippet.contains("2026年1月"))
    }

    @Test("Bug #9: OpenAI-compatible tool_calls stitching handles missing index and repeated-letter names")
    func openAIToolCallStitchingMissingIndexAndRepeatedLetters() async throws {
        // Case A: proxy omits `index` on every fragment; arguments must still concatenate.
        let noIndexChunks: [Data] = [
            Data("data: {\"choices\":[{\"delta\":{\"tool_calls\":[{\"id\":\"call_9\",\"type\":\"function\",\"function\":{\"name\":\"get_taste_recommendations\",\"arguments\":\"{\\\"mood\\\":\"}}]}}]}\n\n".utf8),
            Data("data: {\"choices\":[{\"delta\":{\"tool_calls\":[{\"function\":{\"arguments\":\"\\\"治愈\\\"}\"}}]}}]}\n\n".utf8),
            Data("data: {\"choices\":[{\"delta\":{},\"finish_reason\":\"tool_calls\"}]}\n\n".utf8),
            Data("data: [DONE]\n\n".utf8)
        ]
        let transportA = MockAIHTTPTransport(streamHandler: { _ in
            AIHTTPStreamResponse(statusCode: 200, chunks: AsyncThrowingStream { c in
                for chunk in noIndexChunks { c.yield(chunk) }
                c.finish()
            })
        })
        let clientA = AIProviderClient(transport: transportA)
        var callsA: [AIToolCall] = []
        for try await ev in clientA.streamCompletion(
            AICompletionRequest(
                profile: AIProviderProfile(providerKind: .ollama, modelID: "qwen3:8b"),
                apiKey: nil,
                systemPrompt: "",
                messages: [AIChatInputMessage(role: .user, text: "推荐")],
                thinkingEnabled: false
            )
        ) {
            if case .toolCall(let call) = ev { callsA.append(call) }
        }
        #expect(callsA.count == 1)
        #expect(callsA[0].name == "get_taste_recommendations")
        #expect(callsA[0].decodedArguments()["mood"] as? String == "治愈")

        // Case B: name streamed in chunks containing repeated letters ("get_taste_recommendations" -> "get_ta" + "ste_recommendations").
        let splitNameChunks: [Data] = [
            Data("data: {\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"call_m\",\"type\":\"function\",\"function\":{\"name\":\"get_ta\",\"arguments\":\"\"}}]}}]}\n\n".utf8),
            Data("data: {\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"function\":{\"name\":\"ste_recommendations\",\"arguments\":\"{}\"}}]}}]}\n\n".utf8),
            Data("data: {\"choices\":[{\"delta\":{},\"finish_reason\":\"tool_calls\"}]}\n\n".utf8),
            Data("data: [DONE]\n\n".utf8)
        ]
        let transportB = MockAIHTTPTransport(streamHandler: { _ in
            AIHTTPStreamResponse(statusCode: 200, chunks: AsyncThrowingStream { c in
                for chunk in splitNameChunks { c.yield(chunk) }
                c.finish()
            })
        })
        let clientB = AIProviderClient(transport: transportB)
        var callsB: [AIToolCall] = []
        for try await ev in clientB.streamCompletion(
            AICompletionRequest(
                profile: AIProviderProfile(providerKind: .deepseek),
                apiKey: "sk-key",
                systemPrompt: "",
                messages: [AIChatInputMessage(role: .user, text: "推荐")],
                thinkingEnabled: false
            )
        ) {
            if case .toolCall(let call) = ev { callsB.append(call) }
        }
        #expect(callsB.count == 1)
        #expect(callsB[0].name == "get_taste_recommendations")
    }

    @Test("Bug #10: reasoning_content echoed on tool turns for OpenRouter, SiliconFlow, Kimi and custom gateways")
    func reasoningContentEchoedAcrossGateways() throws {
        let client = AIProviderClient(transport: MockAIHTTPTransport())
        let messages: [AIChatInputMessage] = [
            AIChatInputMessage(role: .user, text: "查番"),
            AIChatInputMessage(
                role: .assistant,
                text: "",
                reasoningContent: "先调工具",
                toolCalls: [AIToolCall(id: "c1", name: "search_anime_entities", argumentsJSON: #"{"query":"a"}"#)]
            ),
            AIChatInputMessage(role: .tool, text: "{}", toolCallID: "c1", toolName: "search_anime_entities")
        ]
        let profiles: [AIProviderProfile] = [
            AIProviderProfile(providerKind: .openrouter, modelID: "deepseek/deepseek-v4.1-flash"),
            AIProviderProfile(providerKind: .siliconflow, modelID: "deepseek-ai/DeepSeek-V4.1-Flash"),
            AIProviderProfile(providerKind: .kimi, modelID: "kimi-k3.1-pro"),
            AIProviderProfile(providerKind: .customOpenAI, baseURL: "https://gateway.example.com/v1", modelID: "deepseek-flash")
        ]
        for profile in profiles {
            let req = try client.buildCompletionRequest(
                AICompletionRequest(
                    profile: profile,
                    apiKey: "sk-test",
                    systemPrompt: "Sys",
                    messages: messages,
                    thinkingEnabled: true
                )
            )
            let body = try #require(req.httpBody)
            let json = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
            let sent = try #require(json["messages"] as? [[String: Any]])
            let assistant = try #require(sent.first(where: { ($0["role"] as? String) == "assistant" }))
            #expect(assistant["reasoning_content"] as? String == "先调工具", "Missing reasoning_content for \(profile.providerKind)")
        }
    }

    @Test("Bug #11: Anthropic thinking signature_delta and redacted_thinking are parsed and echoed on tool turns")
    func anthropicThinkingSignatureAndRedactedEcho() async throws {
        let sse = """
        event: content_block_start
        data: {"type":"content_block_start","index":0,"content_block":{"type":"thinking","thinking":""}}

        event: content_block_delta
        data: {"type":"content_block_delta","index":0,"delta":{"type":"thinking_delta","thinking":"先分析"}}

        event: content_block_delta
        data: {"type":"content_block_delta","index":0,"delta":{"type":"signature_delta","signature":"sig_abc123"}}

        event: content_block_stop
        data: {"type":"content_block_stop","index":0}

        event: content_block_start
        data: {"type":"content_block_start","index":1,"content_block":{"type":"redacted_thinking","data":"opaque_blob"}}

        event: content_block_start
        data: {"type":"content_block_start","index":2,"content_block":{"type":"tool_use","id":"tu_1","name":"get_studio_works","input":{}}}

        event: content_block_delta
        data: {"type":"content_block_delta","index":2,"delta":{"type":"input_json_delta","partial_json":"{\\"studio\\":\\"京阿尼\\"}"}}

        event: content_block_stop
        data: {"type":"content_block_stop","index":2}

        event: message_stop
        data: {"type":"message_stop"}

        """
        let transport = MockAIHTTPTransport(streamHandler: { _ in
            AIHTTPStreamResponse(statusCode: 200, chunks: AsyncThrowingStream { c in
                c.yield(Data(sse.utf8))
                c.finish()
            })
        })
        let client = AIProviderClient(transport: transport)
        let profile = AIProviderProfile(providerKind: .anthropic, modelID: "claude-sonnet-5-6", thinkingEnabled: true)
        var reasoning = ""
        var signature: String?
        var redacted: [String] = []
        var toolCalls: [AIToolCall] = []
        for try await ev in client.streamCompletion(
            AICompletionRequest(
                profile: profile,
                apiKey: "sk-ant",
                systemPrompt: "Sys",
                messages: [AIChatInputMessage(role: .user, text: "查京阿尼")],
                thinkingEnabled: true
            )
        ) {
            switch ev {
            case .reasoningDelta(let t): reasoning += t
            case .reasoningSignature(let s): signature = s
            case .redactedReasoning(let d): redacted.append(d)
            case .toolCall(let call): toolCalls.append(call)
            default: break
            }
        }
        #expect(reasoning == "先分析")
        #expect(signature == "sig_abc123")
        #expect(redacted == ["opaque_blob"])
        #expect(toolCalls.count == 1)

        // Continuation request must echo thinking (with signature) + redacted_thinking before tool_use.
        let continuation = try client.buildCompletionRequest(
            AICompletionRequest(
                profile: profile,
                apiKey: "sk-ant",
                systemPrompt: "Sys",
                messages: [
                    AIChatInputMessage(role: .user, text: "查京阿尼"),
                    AIChatInputMessage(
                        role: .assistant,
                        text: "",
                        reasoningContent: "先分析",
                        reasoningSignature: "sig_abc123",
                        redactedReasoningData: ["opaque_blob"],
                        toolCalls: toolCalls
                    ),
                    AIChatInputMessage(role: .tool, text: "{}", toolCallID: "tu_1", toolName: "get_studio_works")
                ],
                thinkingEnabled: true
            )
        )
        let body = try #require(continuation.httpBody)
        let json = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        let msgs = try #require(json["messages"] as? [[String: Any]])
        let assistant = try #require(msgs.first(where: { ($0["role"] as? String) == "assistant" }))
        let blocks = try #require(assistant["content"] as? [[String: Any]])
        let thinkingBlock = try #require(blocks.first(where: { ($0["type"] as? String) == "thinking" }))
        #expect(thinkingBlock["thinking"] as? String == "先分析")
        #expect(thinkingBlock["signature"] as? String == "sig_abc123")
        let redactedBlock = try #require(blocks.first(where: { ($0["type"] as? String) == "redacted_thinking" }))
        #expect(redactedBlock["data"] as? String == "opaque_blob")
        let toolBlockIndex = try #require(blocks.firstIndex(where: { ($0["type"] as? String) == "tool_use" }))
        let thinkingIndex = try #require(blocks.firstIndex(where: { ($0["type"] as? String) == "thinking" }))
        #expect(thinkingIndex < toolBlockIndex)
    }

    @Test("Bug #12/#13/#14: Gemini thinking-only Pro, non-thinking Zhipu/Doubao, Responses reasoning.summary & image detail")
    func providerThinkingAndResponsesFixes() async throws {
        let client = AIProviderClient(transport: MockAIHTTPTransport())

        // Gemini Pro (thinking-only) must NOT receive thinkingBudget: 0 when thinking disabled.
        let gemPro = try client.buildCompletionRequest(
            AICompletionRequest(
                profile: AIProviderProfile(providerKind: .gemini, modelID: "gemini-4-pro", thinkingEnabled: false),
                apiKey: "AIza-key",
                systemPrompt: "",
                messages: [AIChatInputMessage(role: .user, text: "翻译")],
                thinkingEnabled: false
            )
        )
        let gemProBody = try #require(gemPro.httpBody)
        let gemProJSON = try #require(try JSONSerialization.jsonObject(with: gemProBody) as? [String: Any])
        let gemProGen = gemProJSON["generationConfig"] as? [String: Any]
        let gemProThink = gemProGen?["thinkingConfig"] as? [String: Any]
        #expect(gemProThink?["thinkingBudget"] == nil)

        // Gemini Flash (thinking-capable, can disable) still receives thinkingBudget: 0.
        let gemFlash = try client.buildCompletionRequest(
            AICompletionRequest(
                profile: AIProviderProfile(providerKind: .gemini, modelID: "gemini-2.5-flash", thinkingEnabled: false),
                apiKey: "AIza-key",
                systemPrompt: "",
                messages: [AIChatInputMessage(role: .user, text: "翻译")],
                thinkingEnabled: false
            )
        )
        let gemFlashBody = try #require(gemFlash.httpBody)
        let gemFlashJSON = try #require(try JSONSerialization.jsonObject(with: gemFlashBody) as? [String: Any])
        let gemFlashThink = (gemFlashJSON["generationConfig"] as? [String: Any])?["thinkingConfig"] as? [String: Any]
        #expect(gemFlashThink?["thinkingBudget"] as? Int == 0)

        // Doubao non-thinking model must NOT receive `thinking` parameter at all.
        let doubao = try client.buildCompletionRequest(
            AICompletionRequest(
                profile: AIProviderProfile(providerKind: .doubao, modelID: "doubao-seed-2.1-turbo", thinkingEnabled: false),
                apiKey: "sk-ark",
                systemPrompt: "",
                messages: [AIChatInputMessage(role: .user, text: "翻译")],
                thinkingEnabled: false
            )
        )
        let doubaoBody = try #require(doubao.httpBody)
        let doubaoJSON = try #require(try JSONSerialization.jsonObject(with: doubaoBody) as? [String: Any])
        #expect(doubaoJSON["thinking"] == nil)

        // Zhipu non-thinking model (glm-4-flash) must NOT receive `thinking`.
        let zhipu = try client.buildCompletionRequest(
            AICompletionRequest(
                profile: AIProviderProfile(providerKind: .zhipu, modelID: "glm-4-flash", thinkingEnabled: false),
                apiKey: "sk-zhipu",
                systemPrompt: "",
                messages: [AIChatInputMessage(role: .user, text: "翻译")],
                thinkingEnabled: false
            )
        )
        let zhipuBody = try #require(zhipu.httpBody)
        let zhipuJSON = try #require(try JSONSerialization.jsonObject(with: zhipuBody) as? [String: Any])
        #expect(zhipuJSON["thinking"] == nil)

        // Qwen non-thinking model (qwen-turbo) must NOT receive `enable_thinking`.
        let qwen = try client.buildCompletionRequest(
            AICompletionRequest(
                profile: AIProviderProfile(providerKind: .qwen, modelID: "qwen-turbo", thinkingEnabled: false),
                apiKey: "sk-qwen",
                systemPrompt: "",
                messages: [AIChatInputMessage(role: .user, text: "翻译")],
                thinkingEnabled: false
            )
        )
        let qwenBody = try #require(qwen.httpBody)
        let qwenJSON = try #require(try JSONSerialization.jsonObject(with: qwenBody) as? [String: Any])
        #expect(qwenJSON["enable_thinking"] == nil)

        // OpenAI Responses: reasoning.summary present, image detail high preserved, low effort when thinking disabled.
        let img = AIImageAttachment(mimeType: "image/jpeg", base64Data: "AQIDBA==", detail: "high")
        let resp = try client.buildCompletionRequest(
            AICompletionRequest(
                profile: AIProviderProfile(providerKind: .openai, modelID: "gpt-6.3-astra", thinkingEnabled: true),
                apiKey: "sk-openai",
                systemPrompt: "Sys",
                messages: [AIChatInputMessage(role: .user, text: "看图", imageAttachment: img)],
                thinkingEnabled: true
            )
        )
        let respBody = try #require(resp.httpBody)
        let respJSON = try #require(try JSONSerialization.jsonObject(with: respBody) as? [String: Any])
        let reasoning = try #require(respJSON["reasoning"] as? [String: Any])
        #expect(reasoning["summary"] as? String == "auto")
        let input = try #require(respJSON["input"] as? [[String: Any]])
        let parts = try #require(input.last?["content"] as? [[String: Any]])
        let imagePart = try #require(parts.first(where: { ($0["type"] as? String) == "input_image" }))
        #expect(imagePart["detail"] as? String == "high")

        let respFast = try client.buildCompletionRequest(
            AICompletionRequest(
                profile: AIProviderProfile(providerKind: .openai, modelID: "gpt-6.3-astra", thinkingEnabled: true),
                apiKey: "sk-openai",
                systemPrompt: "Sys",
                messages: [AIChatInputMessage(role: .user, text: "翻译")],
                thinkingEnabled: false
            )
        )
        let respFastBody = try #require(respFast.httpBody)
        let respFastJSON = try #require(try JSONSerialization.jsonObject(with: respFastBody) as? [String: Any])
        let fastReasoning = try #require(respFastJSON["reasoning"] as? [String: Any])
        #expect(fastReasoning["effort"] as? String == "low")

        // Responses SSE handles output_item.done and response.incomplete.
        let respTransport = MockAIHTTPTransport(streamHandler: { _ in
            let sse = """
            event: response.output_item.done
            data: {"type":"response.output_item.done","item":{"id":"fc_1","type":"function_call","call_id":"call_1","name":"get_studio_works","arguments":"{\\"studio\\":\\"MAPPA\\"}"}}

            event: response.incomplete
            data: {"type":"response.incomplete","response":{"usage":{"input_tokens":3,"output_tokens":2}}}

            """
            return AIHTTPStreamResponse(statusCode: 200, chunks: AsyncThrowingStream { c in
                c.yield(Data(sse.utf8)); c.finish()
            })
        })
        let respClient = AIProviderClient(transport: respTransport)
        var respCalls: [AIToolCall] = []
        for try await ev in respClient.streamCompletion(
            AICompletionRequest(
                profile: AIProviderProfile(providerKind: .openai, modelID: "gpt-6.3-astra"),
                apiKey: "sk-openai",
                systemPrompt: "",
                messages: [AIChatInputMessage(role: .user, text: "查")],
                thinkingEnabled: true
            )
        ) {
            if case .toolCall(let call) = ev { respCalls.append(call) }
        }
        #expect(respCalls.count == 1)
        #expect(respCalls[0].name == "get_studio_works")
        #expect(respCalls[0].decodedArguments()["studio"] as? String == "MAPPA")

        // Gemini safety block surfaces as an explicit providerUnavailable error so UI offers Retry
        // and Tea Party partners never reply to an error banner.
        let gemBlocked = MockAIHTTPTransport(streamHandler: { _ in
            let sse = "data: {\"candidates\":[{\"finishReason\":\"SAFETY\"}],\"promptFeedback\":{\"blockReason\":\"SAFETY\"}}\n\n"
            return AIHTTPStreamResponse(statusCode: 200, chunks: AsyncThrowingStream { c in
                c.yield(Data(sse.utf8)); c.finish()
            })
        })
        var safetyErrorDesc = ""
        do {
            for try await _ in AIProviderClient(transport: gemBlocked, maxRetries: 0, retryBaseDelay: .zero).streamCompletion(
                AICompletionRequest(
                    profile: AIProviderProfile(providerKind: .gemini, modelID: "gemini-4-carbon"),
                    apiKey: "AIza-key",
                    systemPrompt: "",
                    messages: [AIChatInputMessage(role: .user, text: "hi")],
                    thinkingEnabled: false
                )
            ) {}
        } catch {
            safetyErrorDesc = error.localizedDescription
        }
        #expect(safetyErrorDesc.contains("SAFETY"))
    }

    @Test("Bug #15: model capability inference, /models filtering, OpenRouter key check and endpoint path normalization")
    func modelCapabilityAndEndpointNormalization() async throws {
        // Manual Ollama plain-text model is NOT marked vision/thinking.
        let ollama = AIProviderProfile(providerKind: .ollama, modelID: "llama3.2:3b")
        #expect(ollama.currentModelDescriptor.supportsVision == false)
        #expect(ollama.currentModelDescriptor.supportsThinking == false)
        // Ollama vision model still detected.
        #expect(AIProviderProfile(providerKind: .ollama, modelID: "qwen3-vl:8b").currentModelDescriptor.supportsVision == true)

        // Qwen /models retains native web search; OpenAI /models filters out whisper/tts/embedding/dall-e.
        let client = AIProviderClient(transport: MockAIHTTPTransport())
        let qwenModels = client.parseModelsResponse(
            Data(#"{"data":[{"id":"qwen3.7-plus"},{"id":"qwen3.5-flash"}]}"#.utf8),
            provider: .qwen
        )
        #expect(qwenModels.count == 2)
        #expect(qwenModels.allSatisfy { $0.supportsNativeWebSearch == true })

        let openAIModels = client.parseModelsResponse(
            Data(#"{"data":[{"id":"gpt-6.3-astra"},{"id":"whisper-1"},{"id":"tts-1"},{"id":"text-embedding-3-large"},{"id":"dall-e-3"}]}"#.utf8),
            provider: .openai
        )
        #expect(openAIModels.map(\.id) == ["gpt-6.3-astra"])

        // Gemini /models: non-thinking flash-lite is false, pro cannot disable thinking.
        let gemModels = client.parseModelsResponse(
            Data(#"{"models":[{"name":"models/gemini-4-carbon","supportedGenerationMethods":["generateContent"]},{"name":"models/gemini-2.5-flash-lite","supportedGenerationMethods":["generateContent"]}]}"#.utf8),
            provider: .gemini
        )
        #expect(gemModels.count == 2)
        let pro = try #require(gemModels.first(where: { $0.id == "gemini-4-carbon" }))
        #expect(pro.supportsThinking == true)
        #expect(pro.supportsDisablingThinking == false)
        let lite = try #require(gemModels.first(where: { $0.id == "gemini-2.5-flash-lite" }))
        #expect(lite.supportsThinking == false)

        // Custom base URL pasted with /chat/completions must not double-append paths.
        let pasted = AIProviderProfile(
            providerKind: .customOpenAI,
            baseURL: "https://gateway.example.com/v1/chat/completions",
            modelID: "deepseek-flash"
        )
        let completionReq = try client.buildCompletionRequest(
            AICompletionRequest(
                profile: pasted,
                apiKey: "sk-key",
                systemPrompt: "",
                messages: [AIChatInputMessage(role: .user, text: "hi")],
                thinkingEnabled: false
            )
        )
        #expect(completionReq.url?.absoluteString == "https://gateway.example.com/v1/chat/completions")
        let modelsReq = try client.buildModelsRequest(profile: pasted, apiKey: "sk-key")
        #expect(modelsReq.url?.absoluteString == "https://gateway.example.com/v1/models")

        // OpenRouter connection test validates the key via /key instead of trusting public /models.
        let orTransport = MockAIHTTPTransport(dataHandler: { req in
            let url = req.url?.absoluteString ?? ""
            if url.hasSuffix("/key") {
                return AIHTTPResponse(statusCode: 401, body: Data(#"{"error":{"message":"No auth credentials found"}}"#.utf8))
            }
            return AIHTTPResponse(statusCode: 200, body: Data(#"{"data":[{"id":"deepseek/deepseek-v4.1-flash"}]}"#.utf8))
        })
        let orResult = await AIProviderClient(transport: orTransport).testConnection(
            profile: AIProviderProfile(providerKind: .openrouter, modelID: "deepseek/deepseek-v4.1-flash"),
            apiKey: "sk-wrong-key"
        )
        #expect(!orResult.ok)

        // Reasoning-only stream with no visible text must throw emptyResponse (retryable).
        let reasoningOnly = MockAIHTTPTransport(streamHandler: { _ in
            let sse = "data: {\"choices\":[{\"delta\":{\"reasoning_content\":\"只有思考\"}}]}\n\ndata: {\"choices\":[{\"delta\":{},\"finish_reason\":\"length\"}]}\n\ndata: [DONE]\n\n"
            return AIHTTPStreamResponse(statusCode: 200, chunks: AsyncThrowingStream { c in
                c.yield(Data(sse.utf8)); c.finish()
            })
        })
        var threwEmpty = false
        do {
            for try await _ in AIProviderClient(transport: reasoningOnly).streamCompletion(
                AICompletionRequest(
                    profile: AIProviderProfile(providerKind: .deepseek),
                    apiKey: "sk-key",
                    systemPrompt: "",
                    messages: [AIChatInputMessage(role: .user, text: "hi")],
                    thinkingEnabled: true
                )
            ) {}
        } catch let error as AIError where error == .emptyResponse {
            threwEmpty = true
        }
        #expect(threwEmpty)
    }

    @Test("Bug #25: GitHub subscription discovery budgets queries, scans subdirectories, rejects tree URLs; transport deinit")
    func githubDiscoveryBudgetSubdirsAndURLSanitizer() async throws {
        // github.com/.../tree/... is rejected.
        #expect(AISourceURLSanitizer.sanitizePublicHTTPSURL("https://github.com/owner/repo/tree/main/rules") == nil)

        // User query returns many repos, but only 2 slots may be consumed so kazumi/animeko queries still run.
        let transport = MockAIHTTPTransport(dataHandler: { req in
            let url = req.url?.absoluteString ?? ""
            if url.contains("api.github.com/search/repositories") {
                let q = req.url?.query ?? ""
                if q.contains("kazumi") {
                    return AIHTTPResponse(statusCode: 200, body: Data(#"{"items":[{"full_name":"org/kazumi-rules","default_branch":"main","description":"kazumi rules"}]}"#.utf8))
                }
                if q.contains("animeko") {
                    return AIHTTPResponse(statusCode: 200, body: Data(#"{"items":[{"full_name":"org/animeko-sources","default_branch":"main","description":"animeko mediaSources"}]}"#.utf8))
                }
                // Specific-title query floods with 5 unrelated repos.
                let items = (1...5).map { #"{"full_name":"noise/repo-\#($0)","default_branch":"main","description":"noise"}"# }.joined(separator: ",")
                return AIHTTPResponse(statusCode: 200, body: Data("{\"items\":[\(items)]}".utf8))
            }
            if url.contains("/repos/org/kazumi-rules/contents/rules") {
                return AIHTTPResponse(statusCode: 200, body: Data(#"[{"type":"file","name":"index.json","download_url":"https://raw.githubusercontent.com/org/kazumi-rules/main/rules/index.json"}]"#.utf8))
            }
            if url.contains("/repos/org/kazumi-rules/contents") {
                return AIHTTPResponse(statusCode: 200, body: Data(#"[{"type":"dir","name":"rules"},{"type":"file","name":"package.json","download_url":"https://raw.githubusercontent.com/org/kazumi-rules/main/package.json"}]"#.utf8))
            }
            if url.contains("/repos/org/animeko-sources/contents") {
                return AIHTTPResponse(statusCode: 200, body: Data(#"[]"#.utf8))
            }
            if url.contains("/contents") {
                return AIHTTPResponse(statusCode: 200, body: Data(#"[]"#.utf8))
            }
            return AIHTTPResponse(statusCode: 404, body: Data())
        })
        let service = AISourceDiscoveryService(transport: transport)
        let results = try await service.searchGitHubPublicSubscriptions(userQuery: "葬送的芙莉莲", limit: 10)
        #expect(results.contains(where: { $0.url == "https://raw.githubusercontent.com/org/kazumi-rules/main/rules/index.json" }))
        let noiseCount = results.filter { $0.url.contains("noise/repo") }.count
        #expect(noiseCount <= 2)
    }

    @Test("Bug #27: single-word English episode titles translate when enabled; synopsis not truncated; URLSession transport releases")
    func translationDetectorAndSynopsisLength() async throws {
        // Proper-name alias stays untouched by default.
        #expect(!AITranslationLanguageDetector.needsTranslation("Frieren", shortTitleMode: true))
        // Episode titles such as "Prologue" / "Finale" are detected in episode mode.
        #expect(AITranslationLanguageDetector.needsTranslation("Prologue", shortTitleMode: true, allowSingleEnglishWord: true))
        #expect(AITranslationLanguageDetector.needsTranslation("Finale", shortTitleMode: true, allowSingleEnglishWord: true))
        #expect(!AITranslationLanguageDetector.needsTranslation("OP", shortTitleMode: true, allowSingleEnglishWord: true))

        // Long synopsis (>240 chars) is passed through without hard truncation.
        final class CapturedBody: @unchecked Sendable {
            let lock = NSLock()
            var text = ""
            func set(_ s: String) { lock.withLock { text = s } }
        }
        let captured = CapturedBody()
        let longSynopsis = String(repeating: "長いあらすじの文章です。", count: 40) // > 400 chars
        let transport = MockAIHTTPTransport(streamHandler: { req in
            if let body = req.httpBody, let text = String(data: body, encoding: .utf8) {
                captured.set(text)
            }
            let sse = "data: {\"choices\":[{\"delta\":{\"content\":\"[{\\\"id\\\":\\\"ep-1\\\",\\\"title\\\":\\\"序章\\\"}]\"}}]}\n\ndata: [DONE]\n\n"
            return AIHTTPStreamResponse(statusCode: 200, chunks: AsyncThrowingStream { c in
                c.yield(Data(sse.utf8)); c.finish()
            })
        })
        let service = AITranslationService(client: AIProviderClient(transport: transport))
        _ = try await service.translateEpisodesBatch(
            [AITranslationEpisodeInput(id: "ep-1", numberLabel: "第 1 话", title: "Prologue", synopsis: longSynopsis)],
            subjectTitle: "测试",
            profile: AIProviderProfile(providerKind: .deepseek),
            apiKey: "sk-key"
        )
        #expect(captured.text.contains(String(repeating: "長いあらすじの文章です。", count: 40)))
    }

    @Test("Context banner and prompt respect progress privacy, film wording, and separate furthest vs count")
    func contextPrivacyAndWording() throws {
        let ctx = AIPageContext.subject(
            id: "bgm-1",
            title: "测试番",
            year: 2025,
            rating: 8.0,
            watchedEpisodes: 7,
            totalEpisodes: 12,
            isFilm: false,
            furthestEpisode: 7,
            watchedEpisodeCount: 4
        )
        #expect(ctx.badgeTitle.contains("对话关联"))
        #expect(ctx.badgeTitle(allowingProgress: false).contains("对话关联"))
        #expect(!ctx.badgeTitle.contains("正在看"))
        let subtitle = try #require(ctx.badgeSubtitle)
        #expect(subtitle.contains("共 12 话"))
        #expect(subtitle.contains("已看到第 7 话"))
        #expect(subtitle.contains("共看 4 话"))
        #expect(!subtitle.contains("剧透"))
        let hiddenSubtitle = try #require(ctx.badgeSubtitle(allowingProgress: false))
        #expect(!hiddenSubtitle.contains("第 7"))
        #expect(!hiddenSubtitle.contains("已看"))
        #expect(hiddenSubtitle.contains("已关闭观看进度读取"))
        #expect(!ctx.quickPrompts(allowingProgress: false).contains(where: { $0.contains("第 7") }))
        let prompt = ctx.promptSummary(allowingProgress: true)
        #expect(prompt.contains("已看集数：4 集"))
        #expect(prompt.contains("最高已看到第 7 集"))
        let hiddenPrompt = ctx.promptSummary(allowingProgress: false)
        #expect(!hiddenPrompt.contains("4 集"))
        #expect(!hiddenPrompt.contains("第 7 集"))

        let film = AIPageContext.subject(
            id: "bgm-2",
            title: "剧场版测试",
            year: 2024,
            rating: 8.1,
            watchedEpisodes: 0,
            totalEpisodes: 1,
            isFilm: true
        )
        #expect(film.badgeSubtitle?.contains("剧场版") == true)
        #expect(film.badgeSubtitle?.contains("共 1 话") == false)
    }

    @Test("Subject card section decodes legacy payloads and UI groups by section")
    func subjectCardSectionCodable() throws {
        let legacy = try JSONDecoder().decode(AISubjectCardData.self, from: Data(#"{"id":"bgm-1","title":"旧卡"}"#.utf8))
        #expect(legacy.section == nil)
        #expect(legacy.originalTitle == nil)
        #expect(legacy.groupAction == nil)
        #expect(legacy.popularityCount == nil)
        #expect(legacy.isBackgroundContext == nil)
        let action = AISubjectGroupAction(
            kind: .credit,
            title: "查看高橋李依的全部 142 部作品",
            creditID: 17491,
            isCharacter: false
        )
        let current = AISubjectCardData(
            id: "bgm-2",
            title: "新卡",
            originalTitle: "Original Title",
            section: .credit,
            groupLabel: "高橋李依",
            popularityCount: 54000,
            groupAction: action,
            isBackgroundContext: false
        )
        let roundTrip = try JSONDecoder().decode(AISubjectCardData.self, from: JSONEncoder().encode(current))
        #expect(roundTrip.section == .credit)
        #expect(roundTrip.originalTitle == "Original Title")
        #expect(roundTrip.popularityCount == 54000)
        #expect(roundTrip.groupAction == action)
        #expect(roundTrip.isBackgroundContext == false)
        #expect(AISubjectCardSection.studio.title == "厂牌 / 影人作品")
        #expect(AISubjectCardSection.detail.title == "相关作品")

        let legacyCredit = try JSONDecoder().decode(
            AICreditCardData.self,
            from: Data(#"{"id":"person-17491","bangumiID":17491,"isCharacter":false,"name":"高橋李依"}"#.utf8)
        )
        #expect(legacyCredit.totalWorkCount == nil)
        #expect(legacyCredit.isExploratory == nil)

        let prompt = AIPersona.dokiDefault.buildSystemPrompt()
        #expect(prompt.contains("严禁传 `scope: \"subjects\"` 或 `scope: \"all\"`"))
        #expect(prompt.contains("凭模糊线索反查找番"))
    }

    @Test("OpenAI Responses API emits function_call once even when arguments.done and output_item.done both fire")
    func openAIResponsesDoesNotDoubleEmitToolCall() async throws {
        let sse = """
        event: response.output_item.added
        data: {"type":"response.output_item.added","item":{"id":"fc_1","type":"function_call","call_id":"call_abc","name":"search_anime_entities"}}

        event: response.function_call_arguments.delta
        data: {"type":"response.function_call_arguments.delta","item_id":"fc_1","delta":"{\\"query\\":\\"芙莉莲\\"}"}

        event: response.function_call_arguments.done
        data: {"type":"response.function_call_arguments.done","item_id":"fc_1","arguments":"{\\"query\\":\\"芙莉莲\\"}"}

        event: response.output_item.done
        data: {"type":"response.output_item.done","item":{"id":"fc_1","type":"function_call","call_id":"call_abc","name":"search_anime_entities","arguments":"{\\"query\\":\\"芙莉莲\\"}"}}

        event: response.completed
        data: {"type":"response.completed","response":{"usage":{"input_tokens":10,"output_tokens":5}}}

        """
        let transport = MockAIHTTPTransport(streamHandler: { _ in
            AIHTTPStreamResponse(statusCode: 200, chunks: AsyncThrowingStream { cont in
                cont.yield(Data(sse.utf8))
                cont.finish()
            })
        })
        let client = AIProviderClient(transport: transport)
        let profile = AIProviderProfile(providerKind: .openai, modelID: "gpt-5")
        let req = AICompletionRequest(
            profile: profile,
            apiKey: "sk-test",
            systemPrompt: "sys",
            messages: [AIChatInputMessage(role: .user, text: "hi")],
            thinkingEnabled: false
        )
        var calls: [AIToolCall] = []
        for try await ev in client.streamCompletion(req) {
            if case .toolCall(let call) = ev {
                calls.append(call)
            }
        }
        #expect(calls.count == 1)
        #expect(calls.first?.id == "call_abc")
        #expect(calls.first?.name == "search_anime_entities")
    }

    @Test("Non-reasoning OpenAI models omit reasoning param; Anthropic omits unsigned thinking; Gemini legacy non-thinking inferred")
    func nonReasoningOpenAIAndUnsignedAnthropicPayloadSafety() throws {
        let client = AIProviderClient()
        let gpt4oProfile = AIProviderProfile(providerKind: .openai, modelID: "gpt-4o")
        #expect(!gpt4oProfile.currentModelDescriptor.supportsThinking)
        let openAIReq = try client.buildCompletionRequest(
            AICompletionRequest(
                profile: gpt4oProfile,
                apiKey: "sk-test",
                systemPrompt: "sys",
                messages: [AIChatInputMessage(role: .user, text: "hi")],
                thinkingEnabled: false
            )
        )
        let openAIData = try #require(openAIReq.httpBody)
        let openAIBody = try #require(try JSONSerialization.jsonObject(with: openAIData) as? [String: Any])
        #expect(openAIBody["reasoning"] == nil)

        let claudeProfile = AIProviderProfile(providerKind: .anthropic, modelID: "claude-sonnet-5-6")
        let claudeReq = try client.buildCompletionRequest(
            AICompletionRequest(
                profile: claudeProfile,
                apiKey: "sk-ant-test",
                systemPrompt: "sys",
                messages: [
                    AIChatInputMessage(role: .user, text: "hi"),
                    AIChatInputMessage(
                        role: .assistant,
                        text: "",
                        reasoningContent: "unsigned thought from another provider",
                        reasoningSignature: nil,
                        toolCalls: [AIToolCall(id: "tu_1", name: "search_anime_entities", argumentsJSON: #"{"query":"a"}"#)]
                    ),
                    AIChatInputMessage(role: .tool, text: "{}", toolCallID: "tu_1", toolName: "search_anime_entities")
                ],
                thinkingEnabled: true
            )
        )
        let claudeData = try #require(claudeReq.httpBody)
        let claudeBody = try #require(try JSONSerialization.jsonObject(with: claudeData) as? [String: Any])
        let messages = try #require(claudeBody["messages"] as? [[String: Any]])
        let assistantBlocks = try #require(messages[1]["content"] as? [[String: Any]])
        #expect(!assistantBlocks.contains(where: { ($0["type"] as? String) == "thinking" }))

        let geminiModelsJSON = Data(#"{"models":[{"name":"models/gemini-1.5-pro","displayName":"Gemini 1.5 Pro"},{"name":"models/gemini-2.0-flash","displayName":"Gemini 2.0 Flash"},{"name":"models/gemini-2.5-flash","displayName":"Gemini 2.5 Flash"}]}"#.utf8)
        let parsedGemini = client.parseModelsResponse(geminiModelsJSON, provider: .gemini)
        #expect(parsedGemini.first(where: { $0.id == "gemini-1.5-pro" })?.supportsThinking == false)
        #expect(parsedGemini.first(where: { $0.id == "gemini-2.0-flash" })?.supportsThinking == false)
        #expect(parsedGemini.first(where: { $0.id == "gemini-2.5-flash" })?.supportsThinking == true)
    }

    @Test("OpenAI streamed tool name preserves trailing 's' and Anthropic concatenates split signature_delta")
    func openAIStreamedToolNameAndAnthropicSignatureConcat() async throws {
        let openAISSE = """
        data: {"choices":[{"delta":{"tool_calls":[{"index":0,"id":"c1","function":{"name":"search_anime_entitie","arguments":""}}]}}]}

        data: {"choices":[{"delta":{"tool_calls":[{"index":0,"function":{"name":"s","arguments":"{\\"query\\":\\"k-on\\"}"}}]}}]}

        data: [DONE]

        """
        let client1 = AIProviderClient(transport: MockAIHTTPTransport(streamHandler: { _ in
            AIHTTPStreamResponse(statusCode: 200, chunks: AsyncThrowingStream { cont in
                cont.yield(Data(openAISSE.utf8))
                cont.finish()
            })
        }))
        var openAICalls: [AIToolCall] = []
        for try await ev in client1.streamCompletion(
            AICompletionRequest(
                profile: AIProviderProfile(providerKind: .deepseek, modelID: "deepseek-flash"),
                apiKey: "sk-test",
                systemPrompt: "s",
                messages: [AIChatInputMessage(role: .user, text: "hi")],
                thinkingEnabled: false
            )
        ) {
            if case .toolCall(let c) = ev { openAICalls.append(c) }
        }
        #expect(openAICalls.first?.name == "search_anime_entities")

        let anthropicSSE = """
        event: content_block_start
        data: {"type":"content_block_start","index":0,"content_block":{"type":"thinking","thinking":""}}

        event: content_block_delta
        data: {"type":"content_block_delta","index":0,"delta":{"type":"thinking_delta","thinking":"step"}}

        event: content_block_delta
        data: {"type":"content_block_delta","index":0,"delta":{"type":"signature_delta","signature":"sig_part1_"}}

        event: content_block_delta
        data: {"type":"content_block_delta","index":0,"delta":{"type":"signature_delta","signature":"sig_part2"}}

        event: content_block_stop
        data: {"type":"content_block_stop","index":0}

        event: content_block_delta
        data: {"type":"content_block_delta","index":1,"delta":{"type":"text_delta","text":"ok"}}

        event: message_stop
        data: {"type":"message_stop"}

        """
        let client2 = AIProviderClient(transport: MockAIHTTPTransport(streamHandler: { _ in
            AIHTTPStreamResponse(statusCode: 200, chunks: AsyncThrowingStream { cont in
                cont.yield(Data(anthropicSSE.utf8))
                cont.finish()
            })
        }))
        var sigs: [String] = []
        for try await ev in client2.streamCompletion(
            AICompletionRequest(
                profile: AIProviderProfile(providerKind: .anthropic, modelID: "claude-sonnet-5-6"),
                apiKey: "sk-ant",
                systemPrompt: "s",
                messages: [AIChatInputMessage(role: .user, text: "hi")],
                thinkingEnabled: true
            )
        ) {
            if case .reasoningSignature(let s) = ev { sigs.append(s) }
        }
        #expect(sigs == ["sig_part1_sig_part2"])
    }

    @Test("Source discovery preserves negative BT penalties, guards IPv6 embedded IPv4 SSRF, and extracts citation URLs")
    func sourceDiscoveryPenaltiesAndIPv6SSRF() {
        let btScore = AISourceURLSanitizer.subscriptionLikelihoodScore(url: "https://nyaa.si/rss/bt/feed")
        #expect(btScore < 0)
        let subtitlesScore = AISourceURLSanitizer.subscriptionLikelihoodScore(url: "https://example.com/subtitles/index.json")
        let subScore = AISourceURLSanitizer.subscriptionLikelihoodScore(url: "https://example.com/sub/index.json")
        #expect(subtitlesScore == subScore)

        #expect(AISourceURLSanitizer.isPrivateOrLoopbackHost("::127.0.0.1"))
        #expect(AISourceURLSanitizer.isPrivateOrLoopbackHost("::ffff:0:127.0.0.1"))
        #expect(AISourceURLSanitizer.isPrivateOrLoopbackHost("64:ff9b::127.0.0.1"))
        #expect(AISourceURLSanitizer.isPrivateOrLoopbackHost("2002:7f00:0001::"))
        #expect(AISourceURLSanitizer.isPrivateOrLoopbackHost("fec0::1"))
        #expect(!AISourceURLSanitizer.isPrivateOrLoopbackHost("2606:4700:4700::1111"))

        let citations = AISourceURLSanitizer.extractCitationURLs(
            from: "参考 https://zh.wikipedia.org/wiki/葬送的芙莉莲#电视动画 与 https://github.com/org/repo/releases"
        )
        #expect(citations.count == 2)
    }

    @Test("System prompt hides progress when disabled, legacy transfer card with removed spoilerShieldLevel decodes and sanitizes avatar, batch parser handles multiple fences, SSE BOM edge")
    func privacyPromptTransferCardAndParsers() throws {
        let ctx = AIPageContext.subject(
            id: "bgm-1",
            title: "测试番",
            year: 2025,
            rating: 8.0,
            watchedEpisodes: 5,
            totalEpisodes: 12
        )
        let hiddenPrompt = AIPersona.dokiDefault.buildSystemPrompt(
            pageContext: ctx,
            allowProgressContext: false
        )
        #expect(!hiddenPrompt.contains("第 5 集"))
        #expect(!hiddenPrompt.contains("剧透盾"))

        // Legacy JSON containing the removed `spoilerShieldLevel` field must still decode cleanly.
        let rawCardJSON = Data(#"{"schemaVersion":1,"name":"   ","avatarURL":"http://127.0.0.1/evil.png","summary":"hi","userAddressing":"  ","speechStyle":"","banterIntensity":"balanced","spoilerShieldLevel":"strict","customPrompt":""}"#.utf8)
        let imported = try JSONDecoder().decode(AIPersonaTransferCard.self, from: rawCardJSON).makePersona()
        #expect(imported.name == "自定义看板娘")
        #expect(imported.userAddressing == "你")
        #expect(imported.avatarURL == nil)

        let multiFence = """
        ```text
        glossary notes
        ```
        ```json
        [{"id":"ep-1","title":"旅程的终点"}]
        ```
        """
        let parsed = try AITranslationService.parseEpisodeBatchResponse(multiFence)
        #expect(parsed.first?.id == "ep-1")
        #expect(parsed.first?.title == "旅程的终点")

        var sseParser = AISSEParser()
        _ = sseParser.append(Data([0xEF, 0x0A]))
        let events = sseParser.append(Data([0xEF, 0xBB, 0xBF]) + Data("data: ok\n\n".utf8))
        // After the initial non-BOM line, `didCheckBOM` must already be true so later bytes are not stripped as a BOM.
        #expect(events.isEmpty || events.first?.data == "ok")
    }

    @Test("Markdown parser parses GFM tables, streaming partial tables, headings, rules, nested lists, and merged quotes")
    func markdownParserBlocksAndTables() {
        let sample = """
        我把这 14 部的类型都查出来了，正好按题材分个类给你看～

        #### 奇幻 / 战斗系（今天的主力）
        | 作品 | 类型标签 | 评分 |
        |:---|:---:|---:|
        | 降世神通：七个避风港 第一季 | 战斗、奇幻、原创（元素系新 Avatar 故事） | 6.5 |
        | 桃源暗鬼 ～日光・华严之泷篇～ | 战斗\\|奇幻<br>漫画改（鬼与桃太郎之争） | 5.3 |

        ---

        > 第一行引用
        > 第二行继续引用

        - 一级条目
          - 二级子条目
        - [x] 已看完第一季
        1) 按播出顺序追

        ```swift
        let rating = 7.7
        ```
        """

        let blocks = AIMarkdownParser.parseBlocks(sample)
        #expect(blocks.count == 10)

        if case .paragraph(_, let intro) = blocks[0] {
            #expect(intro.contains("14 部"))
        } else {
            Issue.record("Expected leading paragraph")
        }

        if case .heading(_, let level, let title) = blocks[1] {
            #expect(level == 4)
            #expect(title == "奇幻 / 战斗系（今天的主力）")
        } else {
            Issue.record("Expected level-4 heading")
        }

        if case .table(_, let table) = blocks[2] {
            #expect(table.headers == ["作品", "类型标签", "评分"])
            #expect(table.alignments == [.leading, .center, .trailing])
            #expect(table.rows.count == 2)
            #expect(table.rows[0][0] == "降世神通：七个避风港 第一季")
            #expect(table.rows[0][2] == "6.5")
            #expect(table.rows[1][1] == "战斗|奇幻\n漫画改（鬼与桃太郎之争）")
            #expect(!table.isStreamingIncomplete)
            #expect(table.isCompactColumn(2))
            #expect(table.isNumericColumn(2))
            #expect(!table.isCompactColumn(1))
        } else {
            Issue.record("Expected GFM table block")
        }

        if case .thematicBreak = blocks[3] {
            // OK
        } else {
            Issue.record("Expected thematic break")
        }

        if case .quote(_, let quote) = blocks[4] {
            #expect(quote == "第一行引用\n第二行继续引用")
        } else {
            Issue.record("Expected merged blockquote")
        }

        if case .listItem(_, .bullet, let indent0, let t0) = blocks[5],
           case .listItem(_, .bullet, let indent1, let t1) = blocks[6],
           case .listItem(_, .task(let checked), _, let t2) = blocks[7],
           case .listItem(_, .ordered(let num), _, let t3) = blocks[8] {
            #expect(indent0 == 0 && t0 == "一级条目")
            #expect(indent1 == 1 && t1 == "二级子条目")
            #expect(checked && t2 == "已看完第一季")
            #expect(num == "1" && t3 == "按播出顺序追")
        } else {
            Issue.record("Expected nested bullet, task, and ordered list items")
        }

        if case .code(_, let lang, let code) = blocks[9] {
            #expect(lang == "swift")
            #expect(code == "let rating = 7.7")
        } else {
            Issue.record("Expected code block")
        }

        // Streaming tolerance: partial delimiter row right after header should immediately become a table.
        let streamingPartial = "| 作品 | 类型标签 | 评分 |\n|---|--"
        let streamingBlocks = AIMarkdownParser.parseBlocks(streamingPartial)
        #expect(streamingBlocks.count == 1)
        if case .table(_, let partialTable) = streamingBlocks[0] {
            #expect(partialTable.headers == ["作品", "类型标签", "评分"])
            #expect(partialTable.rows.isEmpty)
            #expect(partialTable.isStreamingIncomplete)
        } else {
            Issue.record("Expected streaming partial table")
        }
    }

    @Test("Inline Markdown parser handles CJK punctuation bold, preserves snake_case, math, and single tilde")
    func markdownParserInlineCJKSafety() {
        let boldCJK = AIMarkdownParser.parseInline("推荐**《葬送的芙莉莲》**（8.6分）和奇幻**（主力）**作品")
        let boldTexts = boldCJK.filter { $0.style.contains(.bold) }.map(\.text)
        #expect(boldTexts == ["《葬送的芙莉莲》", "（主力）"])
        #expect(!boldCJK.map(\.text).joined().contains("**"))

        let preserved = AIMarkdownParser.parseInline("调用 get_subject_detail，算 3 * 4 * 5，桃源暗鬼 ~日光篇~ 与 ~~旧版~~")
        #expect(preserved.filter { $0.style.contains(.italic) }.isEmpty)
        #expect(preserved.filter { $0.style.contains(.strikethrough) }.map(\.text) == ["旧版"])
        #expect(preserved.map(\.text).joined().contains("~日光篇~"))

        let codeAndLink = AIMarkdownParser.parseInline("用 `AVPlayer` 看 [Bangumi](https://bgm.tv/subject/400602)")
        #expect(codeAndLink.first(where: { $0.style.contains(.code) })?.text == "AVPlayer")
        #expect(codeAndLink.first(where: { $0.linkURL != nil })?.linkURL?.absoluteString == "https://bgm.tv/subject/400602")

        // Unclosed streaming bold should not turn a later italic span into mangled emphasis.
        let streamingUnclosed = AIMarkdownParser.parseInline("**正在输入中，顺便*强调*")
        #expect(streamingUnclosed.first?.text.hasPrefix("**") == true)
        #expect(streamingUnclosed.last?.style.contains(.italic) == true)
        #expect(streamingUnclosed.last?.text == "强调")

        // System prompt guides mobile-friendly grouped list formatting over wide tables.
        let prompt = AIPersona.dokiDefault.buildSystemPrompt()
        #expect(prompt.contains("分类小标题 + 简洁项目列表"))
        #expect(prompt.contains("尽量避免使用多列宽文本 Markdown 表格"))
    }

    @Test("AISearchExpanderService parses fenced JSON, normalizes kinds, and caps candidates")
    func aiSearchExpanderParsing() throws {
        let fenced = """
        ```json
        {
          "summary": "「兵库北」→ 声优花泽香菜",
          "candidates": [
            { "kind": "seiyu", "queries": ["花澤香菜", "花泽香菜", "花澤香菜"], "reason": "知名昵称" },
            { "kind": "company", "queries": ["ufotable", "飞碟社"], "reason": "厂牌外号" },
            { "kind": "anime", "queries": ["葬送的芙莉莲"], "reason": "剧情描述" },
            { "kind": "char", "queries": ["御坂美琴"], "reason": "炮姐" },
            { "kind": "subject", "queries": ["多余候选"], "reason": "超上限" }
          ]
        }
        ```
        """
        let parsed = try AISearchExpanderService.parseExpansion(from: fenced)
        #expect(parsed.summary == "「兵库北」→ 声优花泽香菜")
        #expect(parsed.candidates.count == AISearchExpanderService.maxCandidates)
        #expect(parsed.candidates[0].kind == .voiceActor)
        #expect(parsed.candidates[0].queries == ["花澤香菜", "花泽香菜"])
        #expect(parsed.candidates[1].kind == .studio)
        #expect(parsed.candidates[2].kind == .subject)
        #expect(parsed.candidates[3].kind == .character)
    }

    @Test("AISearchExpanderService prompt covers pilgrimage/songs and falls back to thinking on empty fast pass")
    func aiSearchExpanderPromptAndThinkingFallback() async throws {
        let prompt = AISearchExpanderService.systemPrompt(scope: "all")
        #expect(prompt.contains("圣地巡礼"))
        #expect(prompt.contains("小豆岛"))
        #expect(prompt.contains("主题曲"))

        final class FlagRecorder: @unchecked Sendable {
            private let lock = NSLock()
            private var values: [Bool] = []
            func append(_ flag: Bool) {
                lock.lock()
                defer { lock.unlock() }
                values.append(flag)
            }
            var snapshot: [Bool] {
                lock.lock()
                defer { lock.unlock() }
                return values
            }
        }

        // 1. Fast pass returns empty -> automatically retries with thinkingEnabled = true on thinking-capable model.
        let fallbackFlags = FlagRecorder()
        let fallbackService = AISearchExpanderService { request in
            fallbackFlags.append(request.thinkingEnabled)
            if !request.thinkingEnabled {
                return #"{"summary":"无","candidates":[]}"#
            }
            return #"{"summary":"「小豆岛」→《擅长捉弄的高木同学》取景地","candidates":[{"kind":"subject","queries":["からかい上手の高木さん","擅长捉弄的高木同学"],"reason":"取景地"}]}"#
        }
        let thinkingProfile = AIProviderProfile(providerKind: .deepseek, modelID: "deepseek-flash", thinkingEnabled: true)
        let recovered = try await fallbackService.expand(
            query: "小豆岛",
            scope: "all",
            profile: thinkingProfile,
            apiKey: "sk-test"
        )
        #expect(fallbackFlags.snapshot == [false, true])
        #expect(recovered.candidates.count == 1)
        #expect(recovered.candidates[0].kind == .subject)
        #expect(recovered.candidates[0].queries.first == "からかい上手の高木さん")
        #expect(recovered.candidates[0].reason == "取景地")

        // 2. Fast pass returns hits -> single request, no extra thinking pass.
        let fastFlags = FlagRecorder()
        let fastService = AISearchExpanderService { request in
            fastFlags.append(request.thinkingEnabled)
            return #"{"summary":"「小豆岛」→《擅长捉弄的高木同学》","candidates":[{"kind":"subject","queries":["からかい上手の高木さん"],"reason":"取景地"}]}"#
        }
        let fastHit = try await fastService.expand(
            query: "小豆岛",
            scope: "all",
            profile: thinkingProfile,
            apiKey: "sk-test"
        )
        #expect(fastFlags.snapshot == [false])
        #expect(fastHit.candidates.count == 1)

        // 3. Non-thinking model -> does not retry on empty.
        let nonThinkingFlags = FlagRecorder()
        let nonThinkingService = AISearchExpanderService { request in
            nonThinkingFlags.append(request.thinkingEnabled)
            return #"{"summary":"","candidates":[]}"#
        }
        let onDeviceProfile = AIProviderProfile(providerKind: .appleFoundation, modelID: "apple-on-device", thinkingEnabled: false)
        let empty = try await nonThinkingService.expand(
            query: "zzzzzz",
            scope: "all",
            profile: onDeviceProfile,
            apiKey: nil
        )
        #expect(nonThinkingFlags.snapshot == [false])
        #expect(empty.candidates.isEmpty)
    }

    @Test("Batch 1 Hardening: inline <think> tag streaming split, translation/search stripping, and empty-base64 vision degradation")
    func inlineThinkTagAndEmptyImageHardening() async throws {
        // 1. Streaming inline <think> split across arbitrary chunk boundaries.
        let chunks = [
            "data: {\"choices\":[{\"delta\":{\"content\":\"<thi\"}}]}\n\n",
            "data: {\"choices\":[{\"delta\":{\"content\":\"nk>内部思考过程</th\"}}]}\n\n",
            "data: {\"choices\":[{\"delta\":{\"content\":\"ink>\\n\\n真正回答！\"}}]}\n\n",
            "data: [DONE]\n\n"
        ]
        let transport = MockAIHTTPTransport(streamHandler: { _ in
            AIHTTPStreamResponse(statusCode: 200, chunks: AsyncThrowingStream { cont in
                for c in chunks { cont.yield(Data(c.utf8)) }
                cont.finish()
            })
        })
        let client = AIProviderClient(transport: transport, maxRetries: 0, retryBaseDelay: .zero)
        var reasoning = ""
        var text = ""
        for try await ev in client.streamCompletion(
            AICompletionRequest(
                profile: AIProviderProfile(providerKind: .ollama, modelID: "deepseek-r1:8b"),
                apiKey: nil,
                systemPrompt: "",
                messages: [AIChatInputMessage(role: .user, text: "你好")],
                thinkingEnabled: true
            )
        ) {
            if case .reasoningDelta(let r) = ev { reasoning += r }
            if case .textDelta(let t) = ev { text += t }
        }
        #expect(reasoning == "内部思考过程")
        #expect(text == "真正回答！")

        // 2. Translation & search expander strip <think> even when braces appear inside thinking.
        let dirtyTrans = "<think>考虑{如何}翻译</think>\n《葬送的芙莉莲》"
        #expect(AITranslationService.cleanSingleTranslationOutput(dirtyTrans) == "《葬送的芙莉莲》")
        let dirtySearch = "<think>分析 {noise} 候选</think>\n{\"summary\":\"高木\",\"candidates\":[{\"kind\":\"subject\",\"queries\":[\"高木同学\"],\"reason\":\"取景地\"}]}"
        let parsedSearch = try AISearchExpanderService.parseExpansion(from: dirtySearch)
        #expect(parsedSearch.candidates.count == 1)

        // 3. Synced message with stripped empty base64Data must NEVER send invalid data:image/jpeg;base64,
        let strippedImg = AIImageAttachment(mimeType: "image/jpeg", base64Data: "", caption: "原图仅保存在发送设备")
        for kind in [AIProviderKind.deepseek, .openai, .anthropic, .gemini] {
            let built = try client.buildCompletionRequest(
                AICompletionRequest(
                    profile: AIProviderProfile(providerKind: kind),
                    apiKey: "sk-test-key",
                    systemPrompt: "Sys",
                    messages: [AIChatInputMessage(role: .user, text: "刚才那张图是谁", imageAttachment: strippedImg)],
                    thinkingEnabled: false
                )
            )
            let bodyStr = String(decoding: try #require(built.httpBody), as: UTF8.self)
            #expect(!bodyStr.contains("data:image/jpeg;base64,"))
            #expect(!bodyStr.contains("\"data\":\"\""))
            #expect(bodyStr.contains("原图仅保存在发送设备"))
        }
    }

    @Test("Batch 1 Hardening: Anthropic thinking enable + multi-block signatures, OpenRouter architecture modalities, retry, and non-stream JSON fallback")
    func anthropicMultiBlockOpenRouterRetryAndNonStreamFallback() async throws {
        // 1. Anthropic enables `thinking` parameter and echoes multiple thinking blocks verbatim.
        let client = AIProviderClient(transport: MockAIHTTPTransport(), maxRetries: 0, retryBaseDelay: .zero)
        let blocks = [
            AIReasoningBlock(thinking: "Thought A", signature: "sig_A"),
            AIReasoningBlock(thinking: "Thought B", signature: "sig_B")
        ]
        let antReq = try client.buildCompletionRequest(
            AICompletionRequest(
                profile: AIProviderProfile(providerKind: .anthropic, modelID: "claude-sonnet-5-6", thinkingEnabled: true, thinkingEffort: .medium),
                apiKey: "sk-ant",
                systemPrompt: "Sys",
                messages: [
                    AIChatInputMessage(role: .user, text: "查番"),
                    AIChatInputMessage(
                        role: .assistant,
                        text: "",
                        reasoningContent: "Thought A\n\nThought B",
                        reasoningBlocks: blocks,
                        toolCalls: [AIToolCall(id: "toolu_1", name: "get_subject_detail", argumentsJSON: #"{"query":"芙莉莲"}"#)]
                    ),
                    AIChatInputMessage(role: .tool, text: #"{"ok":true}"#, toolCallID: "toolu_1", toolName: "get_subject_detail")
                ],
                thinkingEnabled: true
            )
        )
        let antBody = try #require(antReq.httpBody)
        let antJSON = try #require(try JSONSerialization.jsonObject(with: antBody) as? [String: Any])
        let antThinking = try #require(antJSON["thinking"] as? [String: Any])
        #expect(antThinking["type"] as? String == "enabled")
        #expect(antThinking["budget_tokens"] as? Int == 2048)
        let antMsgs = try #require(antJSON["messages"] as? [[String: Any]])
        let asstBlocks = try #require(antMsgs[1]["content"] as? [[String: Any]])
        let thinkingBlocks = asstBlocks.filter { ($0["type"] as? String) == "thinking" }
        #expect(thinkingBlocks.count == 2)
        #expect(thinkingBlocks[0]["signature"] as? String == "sig_A")
        #expect(thinkingBlocks[1]["signature"] as? String == "sig_B")

        // 2. OpenRouter nested `architecture.input_modalities` and text-only DeepSeek vision inference.
        let orModels = client.parseModelsResponse(
            Data(#"{"data":[{"id":"deepseek/deepseek-r1","architecture":{"input_modalities":["text"]}},{"id":"deepseek/deepseek-v4.1-flash","architecture":{"input_modalities":["text","image"]}}]}"#.utf8),
            provider: .openrouter
        )
        #expect(orModels.first(where: { $0.id == "deepseek/deepseek-r1" })?.supportsVision == false)
        #expect(orModels.first(where: { $0.id == "deepseek/deepseek-v4.1-flash" })?.supportsVision == true)
        #expect(AIModelDescriptor.inferred(id: "deepseek-ai/DeepSeek-V3", provider: .siliconflow).supportsVision == false)
        #expect(AIModelDescriptor.inferred(id: "claude-3-haiku-20240307", provider: .anthropic).supportsThinking == false)

        // 3. Transient HTTP 429 retries and succeeds; non-streaming HTTP 200 JSON parses cleanly.
        final class Counter: @unchecked Sendable {
            private let lock = NSLock()
            var n = 0
            func next() -> Int { lock.withLock { n += 1; return n } }
        }
        let counter = Counter()
        let retryTransport = MockAIHTTPTransport(streamHandler: { _ in
            if counter.next() == 1 {
                return AIHTTPStreamResponse(
                    statusCode: 429,
                    headers: ["retry-after": "0"],
                    chunks: AsyncThrowingStream { c in
                        c.yield(Data(#"{"error":{"message":"rate limited"}}"#.utf8))
                        c.finish()
                    }
                )
            }
            let nonStreamBody = Data(#"{"choices":[{"message":{"content":"<think>内思</think>恢复成功"}}],"usage":{"prompt_tokens":10,"completion_tokens":4}}"#.utf8)
            return AIHTTPStreamResponse(
                statusCode: 200,
                headers: ["content-type": "application/json"],
                chunks: AsyncThrowingStream { c in
                    c.yield(nonStreamBody)
                    c.finish()
                }
            )
        })
        let retryingClient = AIProviderClient(transport: retryTransport, maxRetries: 2, retryBaseDelay: .zero)
        var gotReasoning = ""
        var gotText = ""
        var gotUsage: AIUsage?
        for try await ev in retryingClient.streamCompletion(
            AICompletionRequest(
                profile: AIProviderProfile(providerKind: .deepseek),
                apiKey: "sk-test",
                systemPrompt: "",
                messages: [AIChatInputMessage(role: .user, text: "hi")],
                thinkingEnabled: true
            )
        ) {
            switch ev {
            case .reasoningDelta(let r): gotReasoning += r
            case .textDelta(let t): gotText += t
            case .usage(let u): gotUsage = u
            default: break
            }
        }
        #expect(counter.n == 2)
        #expect(gotReasoning == "内思")
        #expect(gotText == "恢复成功")
        #expect(gotUsage == AIUsage(inputTokens: 10, outputTokens: 4))

        // 4. Apple FoundationModels 4K window & concise tool-less prompt + player spoiler guard & privacy.
        #expect(AIProviderKind.appleFoundation.recommendedModels.first?.contextWindow == 4_096)
        let concise = AIPersona.dokiDefault.buildSystemPrompt(supportsToolCalling: false)
        #expect(!concise.contains("get_character_or_person"))
        let playerCtx = AIPageContext.player(
            subjectID: "bgm-1",
            subjectTitle: "葬送的芙莉莲",
            episodeID: "ep-5",
            episodeLabel: "第 5 话",
            episodeTitle: "死者的幻影",
            episodeSort: 5,
            currentTimeSeconds: 320
        )
        let playerPrompt = AIPersona.dokiDefault.buildSystemPrompt(pageContext: playerCtx, allowProgressContext: true)
        #expect(playerPrompt.contains("防剧透"))
        #expect(!playerPrompt.contains("剧透盾"))
        let privatePlayerSummary = playerCtx.promptSummary(allowingProgress: false)
        #expect(!privatePlayerSummary.contains("第 5 话"))
        #expect(!privatePlayerSummary.contains("序号 5"))
    }

    @Test("AIProtocolMarkupSanitizer strips DeepSeek DSML and tool_calls markup across streaming chunks")
    func protocolMarkupSanitizerStripsLeakedDSML() {
        let leaked = """
        这是前文
        <｜｜DSML｜｜ calls>
        <｜｜DSML｜｜ invoke name="web_search">
        <｜｜DSML｜｜ parameter name="query" string="true">葬送のフリーレン 最終話</｜｜DSML｜｜ parameter>
        </｜｜DSML｜｜ invoke>
        </｜｜DSML｜｜ calls>
        这是后文
        """
        let cleaned = AIProtocolMarkupSanitizer.stripInternalToolMarkup(leaked)
        #expect(cleaned.contains("这是前文"))
        #expect(cleaned.contains("这是后文"))
        #expect(!cleaned.contains("DSML"))
        #expect(!cleaned.contains("web_search"))

        // Chunk-split streaming check
        var sanitizer = AIProtocolMarkupSanitizer()
        var out = ""
        for ch in leaked {
            out += sanitizer.feed(String(ch))
        }
        out += sanitizer.finish()
        let streamClean = out.trimmingCharacters(in: .whitespacesAndNewlines)
        #expect(streamClean.contains("这是前文"))
        #expect(streamClean.contains("这是后文"))
        #expect(!streamClean.contains("DSML"))

        // Unclosed DSML tail at EOF is discarded completely
        let unclosed = "摘要内容\n<｜DSML｜function_calls><｜DSML｜invoke name=\"x\">"
        #expect(AIProtocolMarkupSanitizer.stripInternalToolMarkup(unclosed) == "摘要内容")
    }

    @Test("Batch 3: Markdown parser handles ||spoiler|| spans and player timestamp splitting")
    func spoilerAndTimestampInlineParsing() {
        let spans = AIMarkdownParser.parseInline("注意：||芙莉莲其实藏了魔力||，另外 04:23 和 1:02:15 是高能点，代码 `09:10` 不应拆。")
        let spoilerSpan = spans.first(where: { $0.style.contains(.spoiler) })
        #expect(spoilerSpan?.text == "芙莉莲其实藏了魔力")

        let withTimes = AIMarkdownParser.splitTimestamps(in: spans)
        let timeSpans = withTimes.compactMap { $0.timestampSeconds }
        #expect(timeSpans == [263, 3735])
        #expect(withTimes.contains { $0.style.contains(.code) && $0.text == "09:10" && $0.timestampSeconds == nil })

        // Hallucinated custom scheme links like `[▶ 05:00](doki://play?t=300)` strip the fake URL while keeping readable text.
        let fakeLinkSpans = AIMarkdownParser.parseInline("试试：[▶ 05:00 · 轻音少女](doki://play?subject_id=bgm-1424&t=300) 与 [正常链接](https://bgm.tv) 和 [注](补充说明)")
        let combinedFake = fakeLinkSpans.map(\.text).joined()
        #expect(combinedFake.contains("▶ 05:00 · 轻音少女"))
        #expect(!combinedFake.contains("doki://"))
        #expect(combinedFake.contains("[注](补充说明)"))
        #expect(fakeLinkSpans.contains { $0.linkURL?.absoluteString == "https://bgm.tv" })

        let extracted = AIMarkdownParser.extractTimestamps(from: "点 01:21 和 01:23 再看 05:00，重复 01:21 应去重。\n```\n09:59\n```")
        #expect(extracted.map(\.label) == ["01:21", "01:23", "05:00"])
        #expect(extracted.map(\.seconds) == [81, 83, 300])
    }

    @Test("Batch 3: AIMemoryRecallEngine isolates personas, prioritizes pinned/relevant items, and detects conflicts")
    func memoryRecallEngineScoringAndConflictResolution() {
        var list: [AIMemoryRecord] = (0..<18).map { i in
            AIMemoryRecord(id: "m-\(i)", content: "普通偏好条目 \(i)", category: "通用")
        }
        list.append(AIMemoryRecord(id: "m-pinned", content: "坚决不看后宫党争", category: "雷区", isPinned: true))
        list.append(AIMemoryRecord(id: "m-frieren", content: "最爱《葬送的芙莉莲》的配乐与公路片氛围", category: "口味偏好"))
        list.append(AIMemoryRecord(id: "m-other-persona", content: "只对小唯说的秘密", category: "通用", personaID: "persona-yui"))
        list.append(AIMemoryRecord(id: "m-mine-persona", content: "叫我前辈就好", category: "通用", personaID: "persona-doki-default"))

        let recalled = AIMemoryRecallEngine.selectRelevantMemories(
            list,
            query: "聊聊芙莉莲的配乐",
            pageContext: nil,
            activePersonaID: "persona-doki-default",
            limit: 12
        )
        #expect(recalled.count == 12)
        #expect(recalled.first?.id == "m-pinned")
        #expect(recalled.contains { $0.id == "m-frieren" })
        #expect(recalled.contains { $0.id == "m-mine-persona" })
        #expect(!recalled.contains { $0.id == "m-other-persona" })

        let existing = [
            AIMemoryRecord(id: "c1", content: "很喜欢看催泪治愈番", category: "口味偏好"),
            AIMemoryRecord(id: "c2", content: "偏爱京都动画", category: "口味偏好")
        ]
        let conflicts = AIMemoryRecallEngine.detectConflictingMemoryIDs(
            newContent: "最近讨厌催泪治愈番",
            category: "雷区",
            personaID: nil,
            in: existing
        )
        #expect(conflicts == ["c1"])
    }

    @Test("Batch 4: AITraceMoeClient parses results, filters NSFW by default, and ActionProposal round-trips Codable")
    func traceMoeParsingAndActionProposalCodable() throws {
        let json = """
        {
          "result": [
            {
              "anilist": { "id": 154587, "title": { "native": "葬送のフリーレン", "romaji": "Sousou no Frieren", "english": "Frieren" }, "isAdult": false },
              "episode": 10,
              "from": 263.4,
              "to": 266.0,
              "similarity": 0.942
            },
            {
              "anilist": { "id": 999999, "title": { "native": "Adult Sample" }, "isAdult": true },
              "episode": 1,
              "from": 12.0,
              "to": 14.0,
              "similarity": 0.99
            }
          ]
        }
        """
        let filtered = try AITraceMoeClient.parseResponse(Data(json.utf8), includeAdult: false)
        #expect(filtered.count == 1)
        #expect(filtered.first?.titleNative == "葬送のフリーレン")
        #expect(filtered.first?.episode == "10")
        #expect(filtered.first?.formattedTimestamp == "04:23")
        #expect(filtered.first?.similarityPercent == 94)

        let unfiltered = try AITraceMoeClient.parseResponse(Data(json.utf8), includeAdult: true)
        #expect(unfiltered.count == 2)
        #expect(unfiltered.first?.isAdult == true)

        let proposal = AIActionProposalCardData(
            kind: .updateCollection,
            title: "修改追番状态 · 《葬送的芙莉莲》",
            summary: "设为「在看」并评分 9 分",
            beforeSummary: "当前：想看",
            afterSummary: "目标：在看 · 9 分",
            subjectID: "bgm-400602",
            subjectTitle: "葬送的芙莉莲",
            targetFollowStateRaw: "watching",
            targetRating: 9
        )
        let card = AIRichCard.actionProposal(proposal)
        let encoded = try JSONEncoder().encode(card)
        let decoded = try JSONDecoder().decode(AIRichCard.self, from: encoded)
        #expect(decoded == card)
        #expect(proposal.canUndo == false)
    }
}
