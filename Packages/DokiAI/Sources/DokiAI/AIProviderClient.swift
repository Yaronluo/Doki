import Foundation
#if canImport(FoundationModels) && !os(tvOS)
import FoundationModels
#endif

/// Stateful accumulator for incremental streaming tool-call fragments across
/// OpenAI-Compatible (including DeepSeek), OpenAI Responses, Anthropic, and Gemini.
private struct AIToolCallAccumulator {
    struct Partial {
        var id: String
        var name: String
        var arguments: String
    }

    private var openAIByIndex: [Int: Partial] = [:]
    private var anthropicByIndex: [Int: Partial] = [:]
    private var anthropicThinkingByIndex: [Int: String] = [:]
    private var anthropicSignatureByIndex: [Int: String] = [:]
    private var responsesByItemID: [String: Partial] = [:]
    private var completedResponseItemIDs: Set<String> = []

    mutating func appendOpenAI(index: Int?, id: String?, name: String?, argumentsDelta: String?) {
        let trimmedID = id?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let trimmedName = name ?? ""
        let resolvedIndex: Int
        if let index {
            resolvedIndex = index
        } else if !trimmedID.isEmpty, let existing = openAIByIndex.first(where: { $0.value.id == trimmedID })?.key {
            resolvedIndex = existing
        } else if !trimmedID.isEmpty {
            // A brand-new call with an explicit id starts a fresh slot.
            resolvedIndex = (openAIByIndex.keys.max() ?? -1) + 1
        } else if let lastKey = openAIByIndex.keys.max() {
            // Providers such as some Ollama/OneAPI proxies omit `index` (and often `id`):
            // if the latest slot already holds a complete JSON object and a new tool name arrives,
            // open a fresh slot instead of merging two distinct tool calls together.
            if let existing = openAIByIndex[lastKey],
               !existing.name.isEmpty,
               !trimmedName.isEmpty,
               trimmedName != existing.name,
               !trimmedName.hasPrefix(existing.name),
               Self.isCompleteJSONObject(existing.arguments) {
                resolvedIndex = lastKey + 1
            } else {
                resolvedIndex = lastKey
            }
        } else {
            resolvedIndex = 0
        }
        var current = openAIByIndex[resolvedIndex] ?? Partial(id: trimmedID.isEmpty ? "call_\(resolvedIndex)" : trimmedID, name: "", arguments: "")
        if !trimmedID.isEmpty { current.id = trimmedID }
        if !trimmedName.isEmpty {
            if current.name.isEmpty {
                current.name = trimmedName
            } else if current.name != trimmedName {
                if trimmedName.hasPrefix(current.name) {
                    // Complete (non-incremental) name re-sent after an earlier fragment.
                    current.name = trimmedName
                } else {
                    current.name += trimmedName
                }
            }
        }
        if let argumentsDelta, !argumentsDelta.isEmpty { current.arguments += argumentsDelta }
        openAIByIndex[resolvedIndex] = current
    }

    private static func isCompleteJSONObject(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("{"), trimmed.hasSuffix("}"),
              let data = trimmed.data(using: .utf8),
              (try? JSONSerialization.jsonObject(with: data)) is [String: Any] else {
            return false
        }
        return true
    }

    mutating func drainOpenAI() -> [AIToolCall] {
        guard !openAIByIndex.isEmpty else { return [] }
        let ordered = openAIByIndex.keys.sorted().compactMap { key -> AIToolCall? in
            guard let item = openAIByIndex[key], !item.name.isEmpty else { return nil }
            let args = item.arguments.trimmingCharacters(in: .whitespacesAndNewlines)
            return AIToolCall(id: item.id, name: item.name, argumentsJSON: args.isEmpty ? "{}" : args)
        }
        openAIByIndex.removeAll()
        return ordered
    }

    mutating func startAnthropic(index: Int, id: String, name: String) {
        anthropicByIndex[index] = Partial(id: id, name: name, arguments: "")
    }

    mutating func appendAnthropic(index: Int, partialJSON: String) {
        guard var current = anthropicByIndex[index] else { return }
        current.arguments += partialJSON
        anthropicByIndex[index] = current
    }

    mutating func finishAnthropic(index: Int) -> AIToolCall? {
        guard let item = anthropicByIndex.removeValue(forKey: index), !item.name.isEmpty else { return nil }
        let args = item.arguments.trimmingCharacters(in: .whitespacesAndNewlines)
        return AIToolCall(id: item.id, name: item.name, argumentsJSON: args.isEmpty ? "{}" : args)
    }

    mutating func appendAnthropicThinking(index: Int, delta: String) {
        anthropicThinkingByIndex[index, default: ""] += delta
    }

    mutating func appendAnthropicSignature(index: Int, delta: String) {
        anthropicSignatureByIndex[index, default: ""] += delta
    }

    mutating func finishAnthropicThinkingBlock(index: Int) -> AIReasoningBlock? {
        let thinking = anthropicThinkingByIndex.removeValue(forKey: index) ?? ""
        guard let sig = anthropicSignatureByIndex.removeValue(forKey: index), !sig.isEmpty else {
            return nil
        }
        return AIReasoningBlock(thinking: thinking, signature: sig)
    }

    mutating func drainAnthropicThinkingBlocks() -> [AIReasoningBlock] {
        let keys = Set(anthropicSignatureByIndex.keys).union(anthropicThinkingByIndex.keys).sorted()
        var blocks: [AIReasoningBlock] = []
        for key in keys {
            if let block = finishAnthropicThinkingBlock(index: key) {
                blocks.append(block)
            }
        }
        return blocks
    }

    mutating func startResponseCall(itemID: String, callID: String, name: String) {
        guard !completedResponseItemIDs.contains(itemID) else { return }
        responsesByItemID[itemID] = Partial(id: callID, name: name, arguments: "")
    }

    mutating func appendResponseCall(itemID: String, argumentsDelta: String) {
        guard var current = responsesByItemID[itemID] else { return }
        current.arguments += argumentsDelta
        responsesByItemID[itemID] = current
    }

    func hasCompletedResponseCall(itemID: String) -> Bool {
        completedResponseItemIDs.contains(itemID)
    }

    mutating func finishResponseCall(itemID: String, finalArguments: String?) -> AIToolCall? {
        guard let item = responsesByItemID.removeValue(forKey: itemID), !item.name.isEmpty else { return nil }
        completedResponseItemIDs.insert(itemID)
        let raw = (finalArguments?.isEmpty == false ? finalArguments! : item.arguments)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return AIToolCall(id: item.id, name: item.name, argumentsJSON: raw.isEmpty ? "{}" : raw)
    }

    mutating func drainRemaining() -> [AIToolCall] {
        var result = drainOpenAI()
        for key in anthropicByIndex.keys.sorted() {
            if let call = finishAnthropic(index: key) {
                result.append(call)
            }
        }
        for key in responsesByItemID.keys.sorted() {
            if let call = finishResponseCall(itemID: key, finalArguments: nil) {
                result.append(call)
            }
        }
        return result
    }
}

/// Unified multi-provider AI client supporting streaming completions, Function
/// Calling / Tool Use, dynamic model discovery (`/models`), and connection checks.
public final class AIProviderClient: Sendable {
    public static let anthropicAPIVersion = "2026-10-21"

    private let transport: any AIHTTPTransport
    private let maxRetries: Int
    private let retryBaseDelay: Duration

    public init(
        transport: any AIHTTPTransport = URLSessionAIHTTPTransport(),
        maxRetries: Int = 2,
        retryBaseDelay: Duration = .milliseconds(450)
    ) {
        self.transport = transport
        self.maxRetries = max(0, maxRetries)
        self.retryBaseDelay = retryBaseDelay
    }

    private static func isRetryableHTTPStatus(_ code: Int) -> Bool {
        code == 429 || code == 500 || code == 502 || code == 503 || code == 504
    }

    private static func retryDelay(
        attempt: Int,
        baseDelay: Duration,
        retryAfterHeader: String?
    ) -> Duration {
        if let raw = retryAfterHeader?.trimmingCharacters(in: .whitespacesAndNewlines),
           let seconds = Double(raw), seconds > 0 {
            return .milliseconds(Int(min(4.0, seconds) * 1000))
        }
        let scale = 1 << min(attempt, 3)
        let baseMs = Double(baseDelay.components.seconds) * 1000.0
            + Double(baseDelay.components.attoseconds) / 1_000_000_000_000_000.0
        let totalMs = min(4000.0, max(0.0, baseMs * Double(scale)))
        return .milliseconds(Int(totalMs.rounded()))
    }

    private func streamWithRetry(for urlRequest: URLRequest, secret: String?) async throws -> AIHTTPStreamResponse {
        var attempt = 0
        while true {
            try Task.checkCancellation()
            do {
                let response = try await transport.stream(for: urlRequest)
                if (200..<300).contains(response.statusCode) {
                    return response
                }
                var errorBody = Data()
                for try await chunk in response.chunks {
                    errorBody.append(chunk)
                    if errorBody.count > 16_384 { break }
                }
                if attempt < maxRetries, Self.isRetryableHTTPStatus(response.statusCode) {
                    let delay = Self.retryDelay(
                        attempt: attempt,
                        baseDelay: retryBaseDelay,
                        retryAfterHeader: response.headers["retry-after"]
                    )
                    attempt += 1
                    if delay > .zero {
                        try await Task.sleep(for: delay)
                    }
                    continue
                }
                let detail = Self.extractErrorDetail(from: errorBody, secret: secret)
                throw AIError.httpStatus(response.statusCode, detail)
            } catch let error as AIError {
                if case .networkFailure = error, attempt < maxRetries {
                    let delay = Self.retryDelay(attempt: attempt, baseDelay: retryBaseDelay, retryAfterHeader: nil)
                    attempt += 1
                    if delay > .zero {
                        try await Task.sleep(for: delay)
                    }
                    continue
                }
                throw error
            } catch is CancellationError {
                throw AIError.cancelled
            }
        }
    }

    private func dataWithRetry(for urlRequest: URLRequest) async throws -> AIHTTPResponse {
        var attempt = 0
        while true {
            try Task.checkCancellation()
            do {
                let response = try await transport.data(for: urlRequest)
                if (200..<300).contains(response.statusCode)
                    || attempt >= maxRetries
                    || !Self.isRetryableHTTPStatus(response.statusCode) {
                    return response
                }
                let delay = Self.retryDelay(
                    attempt: attempt,
                    baseDelay: retryBaseDelay,
                    retryAfterHeader: response.headers["retry-after"]
                )
                attempt += 1
                if delay > .zero {
                    try await Task.sleep(for: delay)
                }
            } catch let error as AIError {
                if case .networkFailure = error, attempt < maxRetries {
                    let delay = Self.retryDelay(attempt: attempt, baseDelay: retryBaseDelay, retryAfterHeader: nil)
                    attempt += 1
                    if delay > .zero {
                        try await Task.sleep(for: delay)
                    }
                    continue
                }
                throw error
            } catch is CancellationError {
                throw AIError.cancelled
            }
        }
    }

    // MARK: - Streaming Chat Completion

    public func streamCompletion(_ request: AICompletionRequest) -> AsyncThrowingStream<AIStreamEvent, any Error> {
        let format = request.profile.providerKind.protocolFormat
        if format == .appleFoundationModels {
            return streamAppleFoundationModels(request)
        }

        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let urlRequest = try buildCompletionRequest(request)
                    let response = try await streamWithRetry(for: urlRequest, secret: request.apiKey)

                    // Some OpenAI-compatible gateways/proxies return HTTP 200 with `application/json`
                    // (either an error JSON or a valid non-streaming completion payload).
                    let contentType = response.headers["content-type"]?.lowercased() ?? ""
                    if contentType.contains("application/json") && !contentType.contains("text/event-stream") {
                        var jsonBody = Data()
                        for try await chunk in response.chunks {
                            try Task.checkCancellation()
                            jsonBody.append(chunk)
                            if jsonBody.count > 262_144 { break }
                        }
                        if let root = try? JSONSerialization.jsonObject(with: jsonBody) as? [String: Any],
                           root["error"] != nil || (root["type"] as? String) == "error" {
                            let msg = Self.extractStreamErrorMessage(from: root, secret: request.apiKey)
                            throw AIError.networkFailure(msg)
                        }
                        if let arr = try? JSONSerialization.jsonObject(with: jsonBody) as? [[String: Any]],
                           let first = arr.first, first["error"] != nil {
                            let detail = Self.extractErrorDetail(from: jsonBody, secret: request.apiKey)
                            throw AIError.networkFailure(detail)
                        }
                        if let fallbackEvents = try parseNonStreamingJSONFallback(jsonBody, format: format), !fallbackEvents.isEmpty {
                            var emittedFallback = false
                            for ev in fallbackEvents {
                                switch ev {
                                case .textDelta(let t) where !t.isEmpty:
                                    emittedFallback = true
                                    continuation.yield(ev)
                                case .toolCall:
                                    emittedFallback = true
                                    continuation.yield(ev)
                                case .reasoningDelta(let r) where !r.isEmpty:
                                    continuation.yield(ev)
                                case .reasoningSignature, .reasoningBlock, .redactedReasoning, .usage:
                                    continuation.yield(ev)
                                case .finished, .textDelta, .reasoningDelta:
                                    break
                                }
                            }
                            if emittedFallback {
                                continuation.yield(.finished)
                                continuation.finish()
                                return
                            }
                        }
                        let fallbackDetail = Self.extractErrorDetail(from: jsonBody, secret: request.apiKey)
                        throw AIError.networkFailure(fallbackDetail.isEmpty ? "上游返回了非流式 JSON 响应" : fallbackDetail)
                    }

                    var parser = AISSEParser()
                    var toolAccumulator = AIToolCallAccumulator()
                    var thinkSplitter = AIInlineThinkTagSplitter()
                    var markupSanitizer = AIProtocolMarkupSanitizer()
                    var emittedOutput = false
                    var emittedReasoning = false
                    var reachedHardStreamEnd = false
                    var anthropicInputTokens = 0

                    func emitSanitizedText(_ text: String) {
                        let cleaned = markupSanitizer.feed(text)
                        if !cleaned.isEmpty {
                            emittedOutput = true
                            continuation.yield(.textDelta(cleaned))
                        }
                    }

                    func yieldProcessed(_ ev: AIStreamEvent) {
                        switch ev {
                        case .textDelta(let text) where !text.isEmpty:
                            if format == .openAICompatible {
                                for part in thinkSplitter.feed(text) where !part.text.isEmpty {
                                    if part.isReasoning {
                                        emittedReasoning = true
                                        continuation.yield(.reasoningDelta(part.text))
                                    } else {
                                        emitSanitizedText(part.text)
                                    }
                                }
                            } else {
                                emitSanitizedText(text)
                            }
                        case .reasoningDelta(let text) where !text.isEmpty:
                            emittedReasoning = true
                            continuation.yield(ev)
                        case .reasoningSignature, .reasoningBlock, .redactedReasoning:
                            continuation.yield(ev)
                        case .toolCall:
                            emittedOutput = true
                            continuation.yield(ev)
                        case .usage:
                            continuation.yield(ev)
                        case .finished, .textDelta, .reasoningDelta:
                            break
                        }
                    }

                    func handleSSE(_ sse: AISSEEvent) throws {
                        let parsed = try parseSSEEvent(
                            sse,
                            format: format,
                            secret: request.apiKey,
                            accumulator: &toolAccumulator,
                            anthropicInputTokens: &anthropicInputTokens
                        )
                        for ev in parsed.events {
                            yieldProcessed(ev)
                        }
                        if parsed.hardEnd {
                            reachedHardStreamEnd = true
                        }
                    }

                    for try await chunk in response.chunks {
                        try Task.checkCancellation()
                        for sse in parser.append(chunk) {
                            try handleSSE(sse)
                            if reachedHardStreamEnd { break }
                        }
                        if reachedHardStreamEnd { break }
                    }

                    if !reachedHardStreamEnd {
                        for sse in parser.finish() {
                            try handleSSE(sse)
                            if reachedHardStreamEnd { break }
                        }
                    }

                    if format == .openAICompatible {
                        for part in thinkSplitter.finish() where !part.text.isEmpty {
                            if part.isReasoning {
                                emittedReasoning = true
                                continuation.yield(.reasoningDelta(part.text))
                            } else {
                                emitSanitizedText(part.text)
                            }
                        }
                    }
                    let trailingCleaned = markupSanitizer.finish()
                    if !trailingCleaned.isEmpty {
                        emittedOutput = true
                        continuation.yield(.textDelta(trailingCleaned))
                    }

                    for pendingBlock in toolAccumulator.drainAnthropicThinkingBlocks() {
                        continuation.yield(.reasoningBlock(pendingBlock))
                        continuation.yield(.reasoningSignature(pendingBlock.signature))
                    }
                    for pendingCall in toolAccumulator.drainRemaining() {
                        emittedOutput = true
                        continuation.yield(.toolCall(pendingCall))
                    }

                    if !emittedOutput {
                        // Reasoning-only or completely empty streams surface as an empty response
                        // so the UI can offer a retry instead of showing a blank completed bubble.
                        _ = emittedReasoning
                        throw AIError.emptyResponse
                    }
                    continuation.yield(.finished)
                    continuation.finish()
                } catch is CancellationError {
                    continuation.finish(throwing: AIError.cancelled)
                } catch let error as AIError {
                    if case .networkFailure(let detail) = error {
                        continuation.finish(
                            throwing: AIError.networkFailure(
                                AIError.sanitize(detail, secret: request.apiKey)
                            )
                        )
                    } else {
                        continuation.finish(throwing: error)
                    }
                } catch {
                    continuation.finish(
                        throwing: AIError.networkFailure(
                            AIError.sanitize(error.localizedDescription, secret: request.apiKey)
                        )
                    )
                }
            }
            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }

    // MARK: - Connection Test

    public func testConnection(
        profile: AIProviderProfile,
        apiKey: String?
    ) async -> AIConnectionCheckResult {
        let start = ContinuousClock.now

        if profile.providerKind == .appleFoundation {
            let status = Self.appleFoundationAvailabilityDescription()
            let elapsed = Self.elapsedMs(since: start)
            return AIConnectionCheckResult(
                ok: status.available,
                latencyMs: elapsed,
                detail: status.message,
                discoveredModelCount: status.available ? 1 : 0
            )
        }

        do {
            try validateCredentialsAndEndpoint(profile: profile, apiKey: apiKey)

            // OpenRouter's `/models` endpoint is public and ignores the API key, so a wrong key
            // would still look healthy if we only fetched models. Validate the key against `/key`.
            if profile.providerKind == .openrouter {
                let keyCheck = try await validateOpenRouterKey(profile: profile, apiKey: apiKey)
                if !keyCheck {
                    throw AIError.httpStatus(401, "OpenRouter API Key 校验未通过")
                }
            }

            if profile.providerKind.supportsModelDiscovery {
                do {
                    let models = try await fetchModels(profile: profile, apiKey: apiKey)
                    let elapsed = Self.elapsedMs(since: start)
                    let countText = models.isEmpty ? "接口可达" : "接口正常 · 已拉取 \(models.count) 个模型"
                    return AIConnectionCheckResult(
                        ok: true,
                        latencyMs: elapsed,
                        detail: "\(countText) · \(elapsed) ms",
                        discoveredModelCount: models.count
                    )
                } catch let error as AIError {
                    // Some gateways (e.g. Volcano Ark endpoint IDs or scoped proxies) disable GET /models
                    // with 404/405 while chat completions work fine; avoid falsely failing the test.
                    if case .httpStatus(let code, _) = error, (code == 404 || code == 405) {
                        let elapsed = Self.elapsedMs(since: start)
                        return AIConnectionCheckResult(
                            ok: true,
                            latencyMs: elapsed,
                            detail: "接口可达（未开放模型列表接口，将使用手动/预设模型）· \(elapsed) ms",
                            discoveredModelCount: 0
                        )
                    }
                    throw error
                }
            }

            let elapsed = Self.elapsedMs(since: start)
            return AIConnectionCheckResult(ok: true, latencyMs: elapsed, detail: "连接正常 · \(elapsed) ms")
        } catch let error as AIError {
            let safeDetail: String
            if case .networkFailure(let detail) = error {
                safeDetail = AIError.networkFailure(AIError.sanitize(detail, secret: apiKey)).localizedDescription
            } else {
                safeDetail = error.localizedDescription
            }
            return AIConnectionCheckResult(
                ok: false,
                latencyMs: Self.elapsedMs(since: start),
                detail: safeDetail
            )
        } catch {
            return AIConnectionCheckResult(
                ok: false,
                latencyMs: Self.elapsedMs(since: start),
                detail: AIError.sanitize(error.localizedDescription, secret: apiKey)
            )
        }
    }

    // MARK: - Dynamic Model Discovery (/models)

    public func fetchModels(
        profile: AIProviderProfile,
        apiKey: String?
    ) async throws -> [AIModelDescriptor] {
        if profile.providerKind == .appleFoundation {
            return profile.providerKind.recommendedModels
        }
        try validateCredentialsAndEndpoint(profile: profile, apiKey: apiKey)
        let request = try buildModelsRequest(profile: profile, apiKey: apiKey)
        let response = try await dataWithRetry(for: request)
        guard (200..<300).contains(response.statusCode) else {
            let detail = Self.extractErrorDetail(from: response.body, secret: apiKey)
            throw AIError.httpStatus(response.statusCode, detail)
        }
        return parseModelsResponse(response.body, provider: profile.providerKind)
    }

    // MARK: - Request Builders

    public func buildCompletionRequest(_ req: AICompletionRequest) throws -> URLRequest {
        try validateCredentialsAndEndpoint(profile: req.profile, apiKey: req.apiKey)
        let baseURL = try validatedBaseURL(for: req.profile)
        let modelID = req.profile.modelID.trimmingCharacters(in: .whitespacesAndNewlines)
        let rawModel = modelID.isEmpty ? req.profile.providerKind.defaultModelID : modelID
        let currentDescriptor = req.profile.currentModelDescriptor
        let hasImageAttachment = req.messages.contains { msg in
            msg.role == .user && msg.allImageAttachments.contains { !$0.base64Data.isEmpty }
        }
        // Official DeepSeek rule: deepseek-v4-pro does not support Vision; auto-route image turns to deepseek-flash.
        let effectiveModel: String = {
            if hasImageAttachment, req.profile.providerKind == .deepseek, !currentDescriptor.supportsVision {
                return "deepseek-flash"
            }
            return rawModel
        }()
        let effectiveSupportsVision = currentDescriptor.supportsVision
            || (req.profile.providerKind == .deepseek && effectiveModel == "deepseek-flash")
        let effectiveThinking = req.thinkingEnabled && currentDescriptor.supportsThinking
        let trimmedKey = req.apiKey?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        switch req.profile.providerKind.protocolFormat {
        case .openAICompatible:
            let url = try appendPath("chat/completions", to: baseURL)
            var urlReq = URLRequest(url: url)
            urlReq.httpMethod = "POST"
            urlReq.setValue("application/json", forHTTPHeaderField: "Content-Type")
            urlReq.setValue("text/event-stream", forHTTPHeaderField: "Accept")
            if !trimmedKey.isEmpty {
                urlReq.setValue("Bearer \(trimmedKey)", forHTTPHeaderField: "Authorization")
            }
            if req.profile.providerKind == .openrouter {
                urlReq.setValue("Doki", forHTTPHeaderField: "X-Title")
            }

            var payloadMessages: [[String: Any]] = []
            let sys = req.systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
            if !sys.isEmpty {
                payloadMessages.append(["role": "system", "content": sys])
            }
            for message in req.messages {
                switch message.role {
                case .tool:
                    payloadMessages.append([
                        "role": "tool",
                        "tool_call_id": message.toolCallID ?? "",
                        "content": message.text
                    ])
                case .assistant where !message.toolCalls.isEmpty:
                    var entry: [String: Any] = [
                        "role": "assistant",
                        "content": message.text
                    ]
                    // DeepSeek, Kimi, OpenRouter/SiliconFlow-hosted DeepSeek and custom
                    // OpenAI-compatible gateways all require the assistant's prior
                    // reasoning_content to be echoed back on tool turns.
                    let kind = req.profile.providerKind
                    let lowerModel = effectiveModel.lowercased()
                    let echoesReasoning: Bool
                    switch kind {
                    case .deepseek, .kimi, .qwen, .zhipu, .doubao:
                        echoesReasoning = true
                    case .openrouter, .siliconflow, .customOpenAI, .ollama:
                        echoesReasoning = message.reasoningContent != nil
                            || lowerModel.contains("deepseek")
                            || lowerModel.contains("kimi")
                            || lowerModel.contains("qwen")
                            || lowerModel.contains("glm")
                            || lowerModel.contains("reason")
                    default:
                        echoesReasoning = false
                    }
                    if echoesReasoning, (effectiveThinking || message.reasoningContent != nil) {
                        entry["reasoning_content"] = message.reasoningContent ?? ""
                    }
                    entry["tool_calls"] = message.toolCalls.map { call in
                        [
                            "id": call.id,
                            "type": "function",
                            "function": [
                                "name": call.name,
                                "arguments": call.argumentsJSON
                            ]
                        ]
                    }
                    payloadMessages.append(entry)
                default:
                    let images = message.role == .user ? message.allImageAttachments : []
                    let validVisionImages = images.filter { !$0.base64Data.isEmpty }
                    if !images.isEmpty {
                        let captionMergedText = Self.textWithImageCaptions(message.text, images: images)
                        if effectiveSupportsVision && !validVisionImages.isEmpty {
                            var parts: [[String: Any]] = []
                            if !captionMergedText.isEmpty {
                                parts.append(["type": "text", "text": captionMergedText])
                            }
                            for image in validVisionImages {
                                let dataURL = "data:\(image.mimeType);base64,\(image.base64Data)"
                                parts.append([
                                    "type": "image_url",
                                    "image_url": [
                                        "url": dataURL,
                                        "detail": image.detail
                                    ]
                                ])
                            }
                            payloadMessages.append([
                                "role": message.role.rawValue,
                                "content": parts
                            ])
                        } else {
                            payloadMessages.append([
                                "role": message.role.rawValue,
                                "content": Self.textWithOCRFallback(captionMergedText, images: images)
                            ])
                        }
                    } else {
                        payloadMessages.append([
                            "role": message.role.rawValue,
                            "content": message.text
                        ])
                    }
                }
            }

            var body: [String: Any] = [
                "model": effectiveModel,
                "messages": payloadMessages,
                "stream": true
            ]
            switch req.profile.providerKind {
            case .deepseek, .openrouter, .siliconflow, .qwen, .kimi, .grok, .ollama:
                body["stream_options"] = ["include_usage": true]
            default:
                break
            }

            var toolEntries: [[String: Any]] = req.tools.map { tool in
                [
                    "type": "function",
                    "function": [
                        "name": tool.name,
                        "description": tool.description,
                        "parameters": tool.parametersObject()
                    ]
                ]
            }
            if req.webSearchEnabled && req.tools.isEmpty {
                switch req.profile.providerKind {
                case .deepseek:
                    toolEntries.append([
                        "type": "deepseek_web_search",
                        "name": "deepseek_web_search"
                    ])
                case .qwen:
                    body["enable_search"] = true
                default:
                    break
                }
            }
            if !toolEntries.isEmpty {
                body["tools"] = toolEntries
                if let choice = req.toolChoice, !choice.isEmpty, !req.tools.isEmpty {
                    body["tool_choice"] = choice
                }
            }

            switch req.profile.providerKind {
            case .deepseek:
                body["thinking"] = [
                    "type": effectiveThinking ? "enabled" : "disabled"
                ]
            case .zhipu, .doubao, .kimi:
                if currentDescriptor.supportsThinking {
                    body["thinking"] = [
                        "type": effectiveThinking ? "enabled" : "disabled"
                    ]
                }
            case .qwen, .siliconflow:
                if currentDescriptor.supportsThinking {
                    body["enable_thinking"] = effectiveThinking
                }
            case .ollama:
                if currentDescriptor.supportsThinking {
                    body["think"] = effectiveThinking
                }
            case .openrouter:
                if currentDescriptor.supportsThinking && !effectiveThinking {
                    body["reasoning"] = ["enabled": false]
                }
            default:
                break
            }

            urlReq.httpBody = try JSONSerialization.data(withJSONObject: body)
            return urlReq

        case .openAIResponses:
            let url = try appendPath("responses", to: baseURL)
            var urlReq = URLRequest(url: url)
            urlReq.httpMethod = "POST"
            urlReq.setValue("application/json", forHTTPHeaderField: "Content-Type")
            urlReq.setValue("text/event-stream", forHTTPHeaderField: "Accept")
            urlReq.setValue("Bearer \(trimmedKey)", forHTTPHeaderField: "Authorization")

            var inputItems: [[String: Any]] = []
            for message in req.messages {
                switch message.role {
                case .tool:
                    inputItems.append([
                        "type": "function_call_output",
                        "call_id": message.toolCallID ?? "",
                        "output": message.text
                    ])
                case .assistant where !message.toolCalls.isEmpty:
                    if !message.text.isEmpty {
                        inputItems.append(["role": "assistant", "content": message.text])
                    }
                    for call in message.toolCalls {
                        inputItems.append([
                            "type": "function_call",
                            "call_id": call.id,
                            "name": call.name,
                            "arguments": call.argumentsJSON
                        ])
                    }
                default:
                    let images = message.role == .user ? message.allImageAttachments : []
                    let validVisionImages = images.filter { !$0.base64Data.isEmpty }
                    if !images.isEmpty {
                        let captionMergedText = Self.textWithImageCaptions(message.text, images: images)
                        if effectiveSupportsVision && !validVisionImages.isEmpty {
                            var parts: [[String: Any]] = []
                            if !captionMergedText.isEmpty {
                                parts.append(["type": "input_text", "text": captionMergedText])
                            }
                            for image in validVisionImages {
                                let dataURL = "data:\(image.mimeType);base64,\(image.base64Data)"
                                parts.append([
                                    "type": "input_image",
                                    "image_url": dataURL,
                                    "detail": image.detail
                                ])
                            }
                            inputItems.append(["role": "user", "content": parts])
                        } else {
                            inputItems.append([
                                "role": "user",
                                "content": Self.textWithOCRFallback(captionMergedText, images: images)
                            ])
                        }
                    } else {
                        inputItems.append([
                            "role": message.role.rawValue,
                            "content": message.text
                        ])
                    }
                }
            }

            var body: [String: Any] = [
                "model": effectiveModel,
                "input": inputItems,
                "stream": true
            ]
            let sys = req.systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
            if !sys.isEmpty {
                body["instructions"] = sys
            }
            var responseTools: [[String: Any]] = req.tools.map { tool in
                [
                    "type": "function",
                    "name": tool.name,
                    "description": tool.description,
                    "parameters": tool.parametersObject()
                ]
            }
            if req.webSearchEnabled {
                responseTools.append(["type": "web_search"])
            }
            if !responseTools.isEmpty {
                body["tools"] = responseTools
                if let choice = req.toolChoice, !choice.isEmpty, !req.tools.isEmpty {
                    body["tool_choice"] = choice
                }
            }
            if effectiveThinking {
                body["reasoning"] = [
                    "effort": req.profile.thinkingEffort.rawValue,
                    "summary": "auto"
                ]
            } else if currentDescriptor.supportsThinking {
                // Reasoning-capable models still think by default on Responses API; lower effort
                // and omit reasoning summary for fast non-thinking tasks (translation, search, cues).
                body["reasoning"] = [
                    "effort": "low"
                ]
            }
            urlReq.httpBody = try JSONSerialization.data(withJSONObject: body)
            return urlReq

        case .anthropicMessages:
            let url = try appendPath("messages", to: baseURL)
            var urlReq = URLRequest(url: url)
            urlReq.httpMethod = "POST"
            urlReq.setValue("application/json", forHTTPHeaderField: "Content-Type")
            urlReq.setValue("text/event-stream", forHTTPHeaderField: "Accept")
            urlReq.setValue(trimmedKey, forHTTPHeaderField: "x-api-key")
            urlReq.setValue(Self.anthropicAPIVersion, forHTTPHeaderField: "anthropic-version")

            var messagesPayload: [[String: Any]] = []
            func appendAnthropicMessage(role: String, blocks: [[String: Any]]) {
                guard !blocks.isEmpty else { return }
                if var last = messagesPayload.last, (last["role"] as? String) == role {
                    var existingBlocks: [[String: Any]]
                    if let arr = last["content"] as? [[String: Any]] {
                        existingBlocks = arr
                    } else if let str = last["content"] as? String, !str.isEmpty {
                        existingBlocks = [["type": "text", "text": str]]
                    } else {
                        existingBlocks = []
                    }
                    existingBlocks.append(contentsOf: blocks)
                    last["content"] = existingBlocks
                    messagesPayload[messagesPayload.count - 1] = last
                } else {
                    messagesPayload.append(["role": role, "content": blocks])
                }
            }

            for msg in req.messages where msg.role != .system {
                switch msg.role {
                case .tool:
                    appendAnthropicMessage(role: "user", blocks: [[
                        "type": "tool_result",
                        "tool_use_id": msg.toolCallID ?? "",
                        "content": msg.text
                    ]])
                case .assistant where !msg.toolCalls.isEmpty:
                    var blocks: [[String: Any]] = []
                    // Anthropic requires a valid cryptographic `signature` on every echoed
                    // `thinking` block; echo each preserved block verbatim so multi-block turns
                    // never concatenate or corrupt cryptographic signatures.
                    if !msg.reasoningBlocks.isEmpty {
                        for rb in msg.reasoningBlocks where !rb.signature.isEmpty {
                            blocks.append([
                                "type": "thinking",
                                "thinking": rb.thinking,
                                "signature": rb.signature
                            ])
                        }
                    } else if let sig = msg.reasoningSignature, !sig.isEmpty {
                        blocks.append([
                            "type": "thinking",
                            "thinking": msg.reasoningContent ?? "",
                            "signature": sig
                        ])
                    }
                    for redacted in msg.redactedReasoningData where !redacted.isEmpty {
                        blocks.append([
                            "type": "redacted_thinking",
                            "data": redacted
                        ])
                    }
                    if !msg.text.isEmpty {
                        blocks.append(["type": "text", "text": msg.text])
                    }
                    for call in msg.toolCalls {
                        blocks.append([
                            "type": "tool_use",
                            "id": call.id,
                            "name": call.name,
                            "input": call.decodedArguments()
                        ])
                    }
                    appendAnthropicMessage(role: "assistant", blocks: blocks)
                default:
                    let images = msg.role == .user ? msg.allImageAttachments : []
                    let validVisionImages = images.filter { !$0.base64Data.isEmpty }
                    if !images.isEmpty {
                        let captionMergedText = Self.textWithImageCaptions(msg.text, images: images)
                        if effectiveSupportsVision && !validVisionImages.isEmpty {
                            var blocks: [[String: Any]] = []
                            for image in validVisionImages {
                                blocks.append([
                                    "type": "image",
                                    "source": [
                                        "type": "base64",
                                        "media_type": image.mimeType,
                                        "data": image.base64Data
                                    ]
                                ])
                            }
                            if !captionMergedText.isEmpty {
                                blocks.append(["type": "text", "text": captionMergedText])
                            }
                            appendAnthropicMessage(role: "user", blocks: blocks)
                        } else {
                            let merged = Self.textWithOCRFallback(captionMergedText, images: images)
                            appendAnthropicMessage(role: "user", blocks: [["type": "text", "text": merged]])
                        }
                    } else {
                        let role = msg.role == .assistant ? "assistant" : "user"
                        let text = msg.text.isEmpty ? " " : msg.text
                        appendAnthropicMessage(role: role, blocks: [["type": "text", "text": text]])
                    }
                }
            }

            // Claude 5 API rule: NEVER send deprecated temperature/top_p/top_k.
            var body: [String: Any] = [
                "model": effectiveModel,
                "max_tokens": 8192,
                "stream": true,
                "messages": messagesPayload
            ]
            let sys = req.systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
            if !sys.isEmpty {
                body["system"] = sys
            }
            var anthropicTools: [[String: Any]] = req.tools.map { tool in
                [
                    "name": tool.name,
                    "description": tool.description,
                    "input_schema": tool.parametersObject()
                ]
            }
            if req.webSearchEnabled && req.tools.isEmpty {
                anthropicTools.append([
                    "type": "web_search_20250305",
                    "name": "web_search",
                    "max_uses": 3
                ])
            }
            if !anthropicTools.isEmpty {
                body["tools"] = anthropicTools
                if req.toolChoice == "none", !req.tools.isEmpty {
                    body["tool_choice"] = ["type": "none"]
                }
            }
            if effectiveThinking {
                let budgetTokens: Int = switch req.profile.thinkingEffort {
                case .low: 1024
                case .medium: 2048
                case .high: 4096
                }
                body["thinking"] = [
                    "type": "enabled",
                    "budget_tokens": budgetTokens
                ]
                body["output_config"] = [
                    "effort": req.profile.thinkingEffort.rawValue
                ]
            } else if currentDescriptor.supportsThinking && currentDescriptor.supportsDisablingThinking {
                body["thinking"] = ["type": "disabled"]
                body["output_config"] = ["effort": "low"]
            } else if currentDescriptor.supportsThinking {
                body["output_config"] = ["effort": "low"]
            }
            urlReq.httpBody = try JSONSerialization.data(withJSONObject: body)
            return urlReq

        case .geminiGenerateContent:
            let cleanModel = effectiveModel.hasPrefix("models/")
                ? String(effectiveModel.dropFirst("models/".count))
                : effectiveModel
            guard let encodedModel = cleanModel.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
                  !encodedModel.isEmpty else {
                throw AIError.invalidEndpoint(effectiveModel)
            }
            let endpointURL = try appendPath("models/\(encodedModel):streamGenerateContent", to: baseURL)
            var comps = URLComponents(url: endpointURL, resolvingAgainstBaseURL: false)
            var queryItems = comps?.queryItems ?? []
            if !queryItems.contains(where: { $0.name == "alt" }) {
                queryItems.append(URLQueryItem(name: "alt", value: "sse"))
            }
            comps?.queryItems = queryItems
            guard let url = comps?.url else {
                throw AIError.invalidEndpoint(req.profile.baseURL)
            }
            var urlReq = URLRequest(url: url)
            urlReq.httpMethod = "POST"
            urlReq.setValue("application/json", forHTTPHeaderField: "Content-Type")
            urlReq.setValue("text/event-stream", forHTTPHeaderField: "Accept")
            urlReq.setValue(trimmedKey, forHTTPHeaderField: "x-goog-api-key")

            var contents: [[String: Any]] = []
            func appendGeminiContent(role: String, parts: [[String: Any]]) {
                guard !parts.isEmpty else { return }
                if var last = contents.last, (last["role"] as? String) == role,
                   var existingParts = last["parts"] as? [[String: Any]] {
                    existingParts.append(contentsOf: parts)
                    last["parts"] = existingParts
                    contents[contents.count - 1] = last
                } else {
                    contents.append(["role": role, "parts": parts])
                }
            }

            for msg in req.messages where msg.role != .system {
                switch msg.role {
                case .tool:
                    appendGeminiContent(role: "user", parts: [[
                        "functionResponse": [
                            "name": msg.toolName ?? "tool",
                            "response": ["result": msg.text]
                        ]
                    ]])
                case .assistant where !msg.toolCalls.isEmpty:
                    var parts: [[String: Any]] = []
                    if !msg.text.isEmpty {
                        parts.append(["text": msg.text])
                    }
                    for call in msg.toolCalls {
                        var part: [String: Any] = [
                            "functionCall": [
                                "name": call.name,
                                "args": call.decodedArguments()
                            ]
                        ]
                        if let sig = call.thoughtSignature, !sig.isEmpty {
                            part["thoughtSignature"] = sig
                        }
                        parts.append(part)
                    }
                    appendGeminiContent(role: "model", parts: parts)
                default:
                    let images = msg.role == .user ? msg.allImageAttachments : []
                    let validVisionImages = images.filter { !$0.base64Data.isEmpty }
                    if !images.isEmpty {
                        let captionMergedText = Self.textWithImageCaptions(msg.text, images: images)
                        if effectiveSupportsVision && !validVisionImages.isEmpty {
                            var parts: [[String: Any]] = []
                            for image in validVisionImages {
                                parts.append([
                                    "inlineData": [
                                        "mimeType": image.mimeType,
                                        "data": image.base64Data
                                    ]
                                ])
                            }
                            if !captionMergedText.isEmpty {
                                parts.append(["text": captionMergedText])
                            }
                            appendGeminiContent(role: "user", parts: parts)
                        } else {
                            let merged = Self.textWithOCRFallback(captionMergedText, images: images)
                            appendGeminiContent(role: "user", parts: [["text": merged]])
                        }
                    } else {
                        appendGeminiContent(
                            role: msg.role == .assistant ? "model" : "user",
                            parts: [["text": msg.text.isEmpty ? " " : msg.text]]
                        )
                    }
                }
            }

            var body: [String: Any] = ["contents": contents]
            let sys = req.systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
            if !sys.isEmpty {
                body["systemInstruction"] = ["parts": [["text": sys]]]
            }
            // Google Gemini API constraint: never mix google_search with custom functionDeclarations
            // in a single generateContent request.
            if !req.tools.isEmpty {
                body["tools"] = [[
                    "functionDeclarations": req.tools.map { tool in
                        [
                            "name": tool.name,
                            "description": tool.description,
                            "parameters": tool.parametersObject()
                        ]
                    }
                ]]
                if req.toolChoice == "none" {
                    body["toolConfig"] = [
                        "functionCallingConfig": [
                            "mode": "NONE"
                        ]
                    ]
                }
            } else if req.webSearchEnabled {
                body["tools"] = [["google_search": [:]]]
            }
            if effectiveThinking {
                body["generationConfig"] = [
                    "thinkingConfig": [
                        "includeThoughts": true
                    ]
                ]
            } else if currentDescriptor.supportsThinking && currentDescriptor.supportsDisablingThinking {
                body["generationConfig"] = [
                    "thinkingConfig": [
                        "thinkingBudget": 0
                    ]
                ]
            }
            urlReq.httpBody = try JSONSerialization.data(withJSONObject: body)
            return urlReq

        case .appleFoundationModels:
            throw AIError.providerUnavailable("Apple 端侧模型通过本地框架调用，不使用 HTTP 请求。")
        }
    }

    // MARK: - Provider Native Web Search (Isolated from Custom Function Calling)

    /// Executes a dedicated, isolated provider-native web search to discover public HTTPS
    /// anime source subscription URLs (without mixing incompatible server/client tools).
    /// Fails gracefully to `[]` if the active provider/proxy does not support native search.
    public func runNativeWebSearch(
        query: String,
        profile: AIProviderProfile,
        apiKey: String?
    ) async -> [AIWebDiscoveryCandidate] {
        guard profile.providerKind != .appleFoundation,
              profile.currentModelDescriptor.supportsNativeWebSearch else {
            return []
        }

        // 1. DeepSeek standalone Search API (`POST /v1/tools/search`) when available.
        if profile.providerKind == .deepseek {
            let effectiveQuery = query.isEmpty ? "kazumi animeko rules index.json github" : "\(query) json github"
            let rawHits = await runDeepSeekDirectSearchAPI(query: effectiveQuery, count: 8, profile: profile, apiKey: apiKey)
            var directHits: [AIWebDiscoveryCandidate] = []
            for item in rawHits {
                if let clean = AISourceURLSanitizer.sanitizePublicHTTPSURL(item.url) {
                    directHits.append(AIWebDiscoveryCandidate(url: clean, title: item.title, snippet: item.snippet, origin: item.origin))
                }
                for embedded in AISourceURLSanitizer.extractCandidateURLs(from: item.snippet) {
                    directHits.append(AIWebDiscoveryCandidate(url: embedded, title: item.title, snippet: item.snippet, origin: item.origin))
                }
            }
            if !directHits.isEmpty {
                return directHits
            }
        }

        // 2. Isolated single-turn native web search completion (`tools: []`, `webSearchEnabled: true`).
        let prompt = """
        请联网搜索与「\(query.isEmpty ? "Kazumi / Animeko / Doki / MacCMS 动画在线片源规则订阅 JSON" : query)」相关的公开、合法的 HTTPS JSON 订阅链接（例如 GitHub raw 的 index.json 或 mediaSources JSON）。
        请直接列出你真实搜到的完整 https:// 链接（每行一条），不要编造任何未在搜索结果中出现的网址。
        """
        let request = AICompletionRequest(
            profile: profile,
            apiKey: apiKey,
            systemPrompt: "你是一个严谨的公开网络链接检索助手，只返回搜索结果中真实存在的公开 HTTPS 链接，绝不编造链接。",
            messages: [AIChatInputMessage(role: .user, text: prompt)],
            thinkingEnabled: false,
            tools: [],
            webSearchEnabled: true
        )

        var collectedText = ""
        do {
            for try await event in streamCompletion(request) {
                if case .textDelta(let delta) = event {
                    collectedText += delta
                    if collectedText.count > 12_000 { break }
                }
            }
        } catch {
            return []
        }

        let origin = "\(profile.providerKind.displayName) 联网"
        return AISourceURLSanitizer.extractCandidateURLs(from: collectedText).map { url in
            AIWebDiscoveryCandidate(
                url: url,
                title: "",
                snippet: "",
                origin: origin,
                priorityScore: AISourceURLSanitizer.subscriptionLikelihoodScore(url: url)
            )
        }
    }

    /// Executes a general-purpose live web search for anime news, schedules, cast/staff updates,
    /// memes, manga/light-novel progress, or any fact outside Doki's local Bangumi catalog.
    /// Uses DeepSeek's standalone Search API first when available, falling back to an isolated
    /// provider-native web search completion so custom Function Calling tools never conflict.
    public func runGeneralWebSearch(
        query: String,
        limit: Int = 5,
        profile: AIProviderProfile,
        apiKey: String?
    ) async -> (results: [AIWebSearchResult], summary: String?, origin: String?) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, profile.providerKind != .appleFoundation else {
            return ([], nil, nil)
        }
        let boundedLimit = min(8, max(1, limit))

        // 1. DeepSeek standalone Search API (`POST /v1/tools/search`) — fast, raw structured results.
        if profile.providerKind == .deepseek {
            let hits = await runDeepSeekDirectSearchAPI(
                query: trimmed,
                count: boundedLimit,
                profile: profile,
                apiKey: apiKey
            )
            if !hits.isEmpty {
                return (Array(hits.prefix(boundedLimit)), nil, "DeepSeek Search API")
            }
        }

        // 2. Isolated single-turn provider-native web search completion (`tools: []`, `webSearchEnabled: true`).
        guard profile.currentModelDescriptor.supportsNativeWebSearch else {
            return ([], nil, nil)
        }

        let prompt = """
        请联网检索关于「\(trimmed)」的最新、准确信息。
        要求：
        1. 用简洁、高信息密度的简体中文列出核实到的关键事实、日期与结论（不超过 400 字）。
        2. 末尾附上关键参考来源的完整 https:// 链接（如搜索结果有提供）。
        3. 只基于真实搜索结果作答，绝不编造信息或链接。
        """
        let request = AICompletionRequest(
            profile: profile,
            apiKey: apiKey,
            systemPrompt: "你是严谨的联网信息核实助手，只汇总真实联网检索结果，不编造事实或网址。",
            messages: [AIChatInputMessage(role: .user, text: prompt)],
            thinkingEnabled: false,
            tools: [],
            webSearchEnabled: true
        )

        var collectedText = ""
        do {
            for try await event in streamCompletion(request) {
                if case .textDelta(let delta) = event {
                    collectedText += delta
                    if collectedText.count > 4_000 { break }
                }
            }
        } catch {
            return ([], nil, nil)
        }

        let cleanSummary = collectedText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanSummary.isEmpty else { return ([], nil, nil) }
        let origin = "\(profile.providerKind.displayName) 原生联网"
        let urls = AISourceURLSanitizer.extractCitationURLs(from: cleanSummary).prefix(boundedLimit)
        let results = urls.map { url in
            AIWebSearchResult(title: "", url: url, snippet: "", origin: origin)
        }
        return (results, String(cleanSummary.prefix(1500)), origin)
    }

    private func runDeepSeekDirectSearchAPI(
        query: String,
        count: Int = 8,
        profile: AIProviderProfile,
        apiKey: String?
    ) async -> [AIWebSearchResult] {
        guard let trimmedKey = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmedKey.isEmpty,
              let baseURL = try? validatedBaseURL(for: profile) else {
            return []
        }
        let searchSuffix = baseURL.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")).hasSuffix("v1")
            ? "tools/search"
            : "v1/tools/search"
        guard let searchURL = try? appendPath(searchSuffix, to: baseURL) else {
            return []
        }
        var req = URLRequest(url: searchURL)
        req.httpMethod = "POST"
        req.timeoutInterval = 12
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("Bearer \(trimmedKey)", forHTTPHeaderField: "Authorization")

        let body: [String: Any] = [
            "query": query,
            "count": min(10, max(1, count)),
            "need_content": false
        ]
        guard let encoded = try? JSONSerialization.data(withJSONObject: body) else { return [] }
        req.httpBody = encoded

        guard let resp = try? await transport.data(for: req),
              (200..<300).contains(resp.statusCode),
              let json = try? JSONSerialization.jsonObject(with: resp.body) as? [String: Any] else {
            return []
        }

        let rawItems = (json["results"] as? [[String: Any]])
            ?? (json["data"] as? [[String: Any]])
            ?? []
        var hits: [AIWebSearchResult] = []
        for item in rawItems {
            let title = ((item["title"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let rawSnippet = ((item["snippet"] as? String) ?? (item["content"] as? String) ?? (item["summary"] as? String) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let rawURL = ((item["url"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty || !rawSnippet.isEmpty || !rawURL.isEmpty else { continue }
            hits.append(
                AIWebSearchResult(
                    title: String(title.prefix(120)),
                    url: String(rawURL.prefix(400)),
                    snippet: String(rawSnippet.prefix(360)),
                    origin: "DeepSeek 联网"
                )
            )
        }
        return hits
    }

    private func validateOpenRouterKey(profile: AIProviderProfile, apiKey: String?) async throws -> Bool {
        let trimmedKey = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !trimmedKey.isEmpty else { return false }
        let baseURL = try validatedBaseURL(for: profile)
        let url = try appendPath("key", to: baseURL)
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.timeoutInterval = 12
        req.setValue("Bearer \(trimmedKey)", forHTTPHeaderField: "Authorization")
        let resp = try await transport.data(for: req)
        guard (200..<300).contains(resp.statusCode) else {
            let detail = Self.extractErrorDetail(from: resp.body, secret: trimmedKey)
            throw AIError.httpStatus(resp.statusCode, detail)
        }
        return true
    }

    public func buildModelsRequest(profile: AIProviderProfile, apiKey: String?) throws -> URLRequest {
        let baseURL = try validatedBaseURL(for: profile)
        let trimmedKey = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let url = try appendPath("models", to: baseURL)
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.timeoutInterval = 15

        switch profile.providerKind.protocolFormat {
        case .anthropicMessages:
            req.setValue(trimmedKey, forHTTPHeaderField: "x-api-key")
            req.setValue(Self.anthropicAPIVersion, forHTTPHeaderField: "anthropic-version")
        case .geminiGenerateContent:
            req.setValue(trimmedKey, forHTTPHeaderField: "x-goog-api-key")
        case .openAICompatible, .openAIResponses:
            if !trimmedKey.isEmpty {
                req.setValue("Bearer \(trimmedKey)", forHTTPHeaderField: "Authorization")
            }
        case .appleFoundationModels:
            break
        }
        return req
    }

    // MARK: - SSE Event Parsing

    private func parseSSEEvent(
        _ sse: AISSEEvent,
        format: AIProtocolFormat,
        secret: String?,
        accumulator: inout AIToolCallAccumulator,
        anthropicInputTokens: inout Int
    ) throws -> (events: [AIStreamEvent], hardEnd: Bool) {
        let trimmed = sse.data.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return ([], false) }
        if trimmed == "[DONE]" {
            var events = accumulator.drainRemaining().map(AIStreamEvent.toolCall)
            events.append(.finished)
            return (events, true)
        }
        guard let data = trimmed.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return ([], false)
        }

        // Detect in-stream error payloads emitted on HTTP 200 SSE streams.
        if sse.event == "error" || (json["type"] as? String) == "error" || (json["type"] as? String) == "response.failed" {
            let msg = Self.extractStreamErrorMessage(from: json, secret: secret)
            throw AIError.networkFailure(msg)
        }
        if let errObj = json["error"] as? [String: Any] {
            let rawMsg = (errObj["message"] as? String) ?? (errObj["type"] as? String) ?? "上游返回流式错误"
            throw AIError.networkFailure(AIError.sanitize(rawMsg, secret: secret))
        }
        if let errStr = json["error"] as? String, !errStr.isEmpty {
            throw AIError.networkFailure(AIError.sanitize(errStr, secret: secret))
        }

        switch format {
        case .openAICompatible:
            return (parseOpenAICompatibleJSON(json, accumulator: &accumulator), false)
        case .openAIResponses:
            let evs = parseOpenAIResponsesJSON(json, eventName: sse.event, accumulator: &accumulator)
            let type = (json["type"] as? String) ?? sse.event ?? ""
            let hardEnd = type == "response.completed" || type == "response.incomplete" || type == "response.failed"
            return (evs, hardEnd)
        case .anthropicMessages:
            let evs = parseAnthropicJSON(
                json,
                eventName: sse.event,
                accumulator: &accumulator,
                inputTokens: &anthropicInputTokens
            )
            let hardEnd = ((json["type"] as? String) ?? sse.event) == "message_stop"
            return (evs, hardEnd)
        case .geminiGenerateContent:
            return (try parseGeminiJSON(json), false)
        case .appleFoundationModels:
            return ([], false)
        }
    }

    private static func extractStreamErrorMessage(from json: [String: Any], secret: String?) -> String {
        if let err = json["error"] as? [String: Any], let msg = err["message"] as? String, !msg.isEmpty {
            return AIError.sanitize(msg, secret: secret)
        }
        if let errStr = json["error"] as? String, !errStr.isEmpty {
            return AIError.sanitize(errStr, secret: secret)
        }
        if let resp = json["response"] as? [String: Any],
           let err = resp["error"] as? [String: Any],
           let msg = err["message"] as? String, !msg.isEmpty {
            return AIError.sanitize(msg, secret: secret)
        }
        if let msg = json["message"] as? String, !msg.isEmpty {
            return AIError.sanitize(msg, secret: secret)
        }
        return "上游服务中断了流式响应"
    }

    private func parseOpenAICompatibleJSON(
        _ json: [String: Any],
        accumulator: inout AIToolCallAccumulator
    ) -> [AIStreamEvent] {
        var events: [AIStreamEvent] = []
        if let choices = json["choices"] as? [[String: Any]], let first = choices.first {
            if let delta = first["delta"] as? [String: Any] {
                if let reasoning = delta["reasoning_content"] as? String, !reasoning.isEmpty {
                    events.append(.reasoningDelta(reasoning))
                } else if let reasoning = delta["reasoning"] as? String, !reasoning.isEmpty {
                    events.append(.reasoningDelta(reasoning))
                }
                if let content = delta["content"] as? String, !content.isEmpty {
                    events.append(.textDelta(content))
                }
                if let toolCalls = delta["tool_calls"] as? [[String: Any]] {
                    for tc in toolCalls {
                        let idx = tc["index"] as? Int
                        let id = tc["id"] as? String
                        let fn = tc["function"] as? [String: Any]
                        let name = fn?["name"] as? String
                        let argsDelta = fn?["arguments"] as? String
                        accumulator.appendOpenAI(index: idx, id: id, name: name, argumentsDelta: argsDelta)
                    }
                }
            }
            if let finishReason = first["finish_reason"] as? String, !finishReason.isEmpty {
                for call in accumulator.drainOpenAI() {
                    events.append(.toolCall(call))
                }
                events.append(.finished)
            }
        }
        if let usage = json["usage"] as? [String: Any],
           let prompt = usage["prompt_tokens"] as? Int,
           let completion = usage["completion_tokens"] as? Int {
            events.append(.usage(AIUsage(inputTokens: prompt, outputTokens: completion)))
        }
        return events
    }

    private func parseOpenAIResponsesJSON(
        _ json: [String: Any],
        eventName: String?,
        accumulator: inout AIToolCallAccumulator
    ) -> [AIStreamEvent] {
        let type = (json["type"] as? String) ?? eventName ?? ""
        switch type {
        case "response.output_text.delta":
            if let delta = json["delta"] as? String, !delta.isEmpty {
                return [.textDelta(delta)]
            }
        case "response.reasoning_summary_text.delta", "response.reasoning_text.delta":
            if let delta = json["delta"] as? String, !delta.isEmpty {
                return [.reasoningDelta(delta)]
            }
        case "response.output_item.added":
            if let item = json["item"] as? [String: Any],
               (item["type"] as? String) == "function_call",
               let itemID = item["id"] as? String,
               let name = item["name"] as? String {
                let callID = (item["call_id"] as? String) ?? itemID
                accumulator.startResponseCall(itemID: itemID, callID: callID, name: name)
            }
        case "response.output_item.done":
            // Some gateways/proxies only emit the completed function_call item without
            // streaming `function_call_arguments.done`. Skip items already emitted on
            // `function_call_arguments.done` so standard OpenAI streams never emit twice.
            if let item = json["item"] as? [String: Any],
               (item["type"] as? String) == "function_call",
               let itemID = item["id"] as? String,
               let name = item["name"] as? String {
                if accumulator.hasCompletedResponseCall(itemID: itemID) {
                    return []
                }
                let callID = (item["call_id"] as? String) ?? itemID
                let args = item["arguments"] as? String
                if let call = accumulator.finishResponseCall(itemID: itemID, finalArguments: args) {
                    return [.toolCall(call)]
                }
                // Item was never announced via `output_item.added`: register and finish now.
                accumulator.startResponseCall(itemID: itemID, callID: callID, name: name)
                accumulator.appendResponseCall(itemID: itemID, argumentsDelta: args ?? "")
                if let call = accumulator.finishResponseCall(itemID: itemID, finalArguments: args) {
                    return [.toolCall(call)]
                }
            }
        case "response.function_call_arguments.delta":
            if let itemID = json["item_id"] as? String, let delta = json["delta"] as? String {
                accumulator.appendResponseCall(itemID: itemID, argumentsDelta: delta)
            }
        case "response.function_call_arguments.done":
            if let itemID = json["item_id"] as? String,
               let call = accumulator.finishResponseCall(itemID: itemID, finalArguments: json["arguments"] as? String) {
                return [.toolCall(call)]
            }
        case "response.completed", "response.incomplete":
            var events = accumulator.drainRemaining().map(AIStreamEvent.toolCall)
            if let resp = json["response"] as? [String: Any],
               let usage = resp["usage"] as? [String: Any],
               let input = usage["input_tokens"] as? Int,
               let output = usage["output_tokens"] as? Int {
                events.append(.usage(AIUsage(inputTokens: input, outputTokens: output)))
            }
            events.append(.finished)
            return events
        default:
            break
        }
        return []
    }

    private func parseAnthropicJSON(
        _ json: [String: Any],
        eventName: String?,
        accumulator: inout AIToolCallAccumulator,
        inputTokens: inout Int
    ) -> [AIStreamEvent] {
        let type = (json["type"] as? String) ?? eventName ?? ""
        switch type {
        case "message_start":
            if let msg = json["message"] as? [String: Any],
               let usage = msg["usage"] as? [String: Any],
               let inp = usage["input_tokens"] as? Int {
                inputTokens = inp
            }
        case "message_delta":
            if let usage = json["usage"] as? [String: Any],
               let out = usage["output_tokens"] as? Int {
                return [.usage(AIUsage(inputTokens: inputTokens, outputTokens: out))]
            }
        case "content_block_start":
            if let block = json["content_block"] as? [String: Any] {
                let blockType = block["type"] as? String
                if blockType == "redacted_thinking", let data = block["data"] as? String, !data.isEmpty {
                    return [.redactedReasoning(data)]
                }
                if blockType == "tool_use",
                   let idx = json["index"] as? Int,
                   let id = block["id"] as? String,
                   let name = block["name"] as? String {
                    accumulator.startAnthropic(index: idx, id: id, name: name)
                }
            }
        case "content_block_delta":
            guard let delta = json["delta"] as? [String: Any] else { return [] }
            let deltaType = delta["type"] as? String
            if deltaType == "thinking_delta", let thinking = delta["thinking"] as? String, !thinking.isEmpty {
                if let idx = json["index"] as? Int {
                    accumulator.appendAnthropicThinking(index: idx, delta: thinking)
                }
                return [.reasoningDelta(thinking)]
            }
            if deltaType == "signature_delta", let signature = delta["signature"] as? String, !signature.isEmpty {
                if let idx = json["index"] as? Int {
                    accumulator.appendAnthropicSignature(index: idx, delta: signature)
                    return []
                }
                return [.reasoningSignature(signature)]
            }
            if deltaType == "text_delta", let text = delta["text"] as? String, !text.isEmpty {
                return [.textDelta(text)]
            }
            if deltaType == "input_json_delta",
               let idx = json["index"] as? Int,
               let partial = delta["partial_json"] as? String {
                accumulator.appendAnthropic(index: idx, partialJSON: partial)
            }
        case "content_block_stop":
            var events: [AIStreamEvent] = []
            if let idx = json["index"] as? Int {
                if let block = accumulator.finishAnthropicThinkingBlock(index: idx) {
                    events.append(.reasoningBlock(block))
                    events.append(.reasoningSignature(block.signature))
                }
                if let call = accumulator.finishAnthropic(index: idx) {
                    events.append(.toolCall(call))
                }
            }
            return events
        case "message_stop":
            var events: [AIStreamEvent] = []
            for block in accumulator.drainAnthropicThinkingBlocks() {
                events.append(.reasoningBlock(block))
                events.append(.reasoningSignature(block.signature))
            }
            events.append(contentsOf: accumulator.drainRemaining().map(AIStreamEvent.toolCall))
            events.append(.finished)
            return events
        default:
            break
        }
        return []
    }

    private func parseGeminiJSON(_ json: [String: Any]) throws -> [AIStreamEvent] {
        var events: [AIStreamEvent] = []
        var blockReason: String?
        if let feedback = json["promptFeedback"] as? [String: Any],
           let reason = feedback["blockReason"] as? String, !reason.isEmpty {
            blockReason = reason
        }
        if let candidates = json["candidates"] as? [[String: Any]],
           let first = candidates.first {
            if let finishReason = first["finishReason"] as? String,
               ["SAFETY", "RECITATION", "PROHIBITED_CONTENT", "BLOCKLIST", "SPII"].contains(finishReason) {
                blockReason = blockReason ?? finishReason
            }
            if let content = first["content"] as? [String: Any],
               let parts = content["parts"] as? [[String: Any]] {
                for part in parts {
                    if let fnCall = part["functionCall"] as? [String: Any],
                       let name = fnCall["name"] as? String, !name.isEmpty {
                        let argsStr: String
                        if let argsObj = fnCall["args"],
                           !(argsObj is NSNull),
                           JSONSerialization.isValidJSONObject(argsObj),
                           let argsData = try? JSONSerialization.data(withJSONObject: argsObj) {
                            argsStr = String(decoding: argsData, as: UTF8.self)
                        } else {
                            argsStr = "{}"
                        }
                        let thoughtSig = part["thoughtSignature"] as? String
                        events.append(
                            .toolCall(
                                AIToolCall(
                                    id: "gemini_\(UUID().uuidString.prefix(8))",
                                    name: name,
                                    argumentsJSON: argsStr,
                                    thoughtSignature: thoughtSig
                                )
                            )
                        )
                        continue
                    }
                    guard let text = part["text"] as? String, !text.isEmpty else { continue }
                    let isThought = (part["thought"] as? Bool) == true
                    events.append(isThought ? .reasoningDelta(text) : .textDelta(text))
                }
            }
        }
        if let usage = json["usageMetadata"] as? [String: Any],
           let prompt = usage["promptTokenCount"] as? Int,
           let out = usage["candidatesTokenCount"] as? Int {
            events.append(.usage(AIUsage(inputTokens: prompt, outputTokens: out)))
        }
        let hasSubstantiveOutput = events.contains {
            switch $0 {
            case .textDelta(let t) where !t.isEmpty: true
            case .toolCall: true
            default: false
            }
        }
        if let blockReason, !hasSubstantiveOutput {
            throw AIError.providerUnavailable("Gemini 安全策略拦截（\(blockReason)），请换种说法或重试。")
        }
        return events
    }

    /// Parses valid non-streaming JSON responses returned by some proxies/gateways on HTTP 200
    /// even when `stream: true` was requested.
    private func parseNonStreamingJSONFallback(_ data: Data, format: AIProtocolFormat) throws -> [AIStreamEvent]? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        var events: [AIStreamEvent] = []
        switch format {
        case .openAICompatible:
            if let choices = root["choices"] as? [[String: Any]],
               let message = choices.first?["message"] as? [String: Any] {
                if let reasoning = (message["reasoning_content"] as? String) ?? (message["reasoning"] as? String),
                   !reasoning.isEmpty {
                    events.append(.reasoningDelta(reasoning))
                }
                if let content = message["content"] as? String, !content.isEmpty {
                    var splitter = AIInlineThinkTagSplitter()
                    var parts = splitter.feed(content)
                    parts.append(contentsOf: splitter.finish())
                    for part in parts where !part.text.isEmpty {
                        if part.isReasoning {
                            events.append(.reasoningDelta(part.text))
                        } else {
                            let cleaned = AIProtocolMarkupSanitizer.stripInternalToolMarkup(part.text)
                            if !cleaned.isEmpty {
                                events.append(.textDelta(cleaned))
                            }
                        }
                    }
                }
                if let toolCalls = message["tool_calls"] as? [[String: Any]] {
                    for (idx, tc) in toolCalls.enumerated() {
                        let id = (tc["id"] as? String) ?? "call_\(idx)"
                        if let fn = tc["function"] as? [String: Any],
                           let name = fn["name"] as? String, !name.isEmpty {
                            let args = (fn["arguments"] as? String) ?? "{}"
                            events.append(.toolCall(AIToolCall(id: id, name: name, argumentsJSON: args)))
                        }
                    }
                }
                if let usage = root["usage"] as? [String: Any],
                   let prompt = usage["prompt_tokens"] as? Int,
                   let completion = usage["completion_tokens"] as? Int {
                    events.append(.usage(AIUsage(inputTokens: prompt, outputTokens: completion)))
                }
            }
        case .anthropicMessages:
            if let blocks = root["content"] as? [[String: Any]] {
                for block in blocks {
                    let kind = block["type"] as? String
                    if kind == "thinking", let thinking = block["thinking"] as? String {
                        if !thinking.isEmpty { events.append(.reasoningDelta(thinking)) }
                        if let sig = block["signature"] as? String, !sig.isEmpty {
                            events.append(.reasoningBlock(AIReasoningBlock(thinking: thinking, signature: sig)))
                            events.append(.reasoningSignature(sig))
                        }
                    } else if kind == "redacted_thinking", let payload = block["data"] as? String, !payload.isEmpty {
                        events.append(.redactedReasoning(payload))
                    } else if kind == "text", let text = block["text"] as? String, !text.isEmpty {
                        events.append(.textDelta(text))
                    } else if kind == "tool_use",
                              let id = block["id"] as? String,
                              let name = block["name"] as? String {
                        let argsStr: String
                        if let inputObj = block["input"],
                           JSONSerialization.isValidJSONObject(inputObj),
                           let d = try? JSONSerialization.data(withJSONObject: inputObj) {
                            argsStr = String(decoding: d, as: UTF8.self)
                        } else {
                            argsStr = "{}"
                        }
                        events.append(.toolCall(AIToolCall(id: id, name: name, argumentsJSON: argsStr)))
                    }
                }
            }
            if let usage = root["usage"] as? [String: Any],
               let inp = usage["input_tokens"] as? Int,
               let out = usage["output_tokens"] as? Int {
                events.append(.usage(AIUsage(inputTokens: inp, outputTokens: out)))
            }
        case .geminiGenerateContent:
            events = try parseGeminiJSON(root)
        case .openAIResponses:
            if let output = root["output"] as? [[String: Any]] {
                for item in output {
                    let kind = item["type"] as? String
                    if kind == "message", let content = item["content"] as? [[String: Any]] {
                        for part in content {
                            if let text = part["text"] as? String, !text.isEmpty {
                                events.append(.textDelta(text))
                            }
                        }
                    } else if kind == "function_call",
                              let name = item["name"] as? String {
                        let callID = (item["call_id"] as? String) ?? (item["id"] as? String) ?? UUID().uuidString
                        let args = (item["arguments"] as? String) ?? "{}"
                        events.append(.toolCall(AIToolCall(id: callID, name: name, argumentsJSON: args)))
                    }
                }
            }
        case .appleFoundationModels:
            return nil
        }
        return events.isEmpty ? nil : events
    }

    // MARK: - Models Response Parsing

    public func parseModelsResponse(_ data: Data, provider: AIProviderKind) -> [AIModelDescriptor] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return []
        }

        var descriptors: [AIModelDescriptor] = []

        if let items = root["data"] as? [[String: Any]] {
            for item in items {
                guard let id = item["id"] as? String, !id.isEmpty else { continue }
                let lowerID = id.lowercased()
                if AIModelDescriptor.isNonChatModelID(lowerID) { continue }
                let displayName = (item["display_name"] as? String) ?? (item["name"] as? String) ?? id
                let context = (item["context_length"] as? Int) ?? (item["context_window"] as? Int)
                let modalities = (item["input_modalities"] as? [String])
                    ?? ((item["architecture"] as? [String: Any])?["input_modalities"] as? [String])
                    ?? []
                let inferred = AIModelDescriptor.inferred(id: id, provider: provider)
                let vision = modalities.isEmpty
                    ? inferred.supportsVision
                    : modalities.contains("image")
                let supportsNativeWebSearch: Bool = switch provider {
                case .deepseek, .openai, .anthropic, .gemini, .qwen:
                    true
                default:
                    false
                }
                let thinking = Self.inferThinkingSupport(modelID: id, provider: provider)
                let canDisable: Bool = {
                    if !thinking { return false }
                    if provider == .gemini {
                        return lowerID.contains("flash") || lowerID.contains("lite")
                    }
                    return true
                }()
                descriptors.append(
                    AIModelDescriptor(
                        id: id,
                        displayName: displayName,
                        contextWindow: context,
                        supportsVision: vision,
                        supportsNativeWebSearch: supportsNativeWebSearch,
                        supportsThinking: thinking,
                        supportsToolCalling: true,
                        supportsDisablingThinking: canDisable
                    )
                )
            }
        } else if let models = root["models"] as? [[String: Any]] {
            for item in models {
                guard let rawName = item["name"] as? String else { continue }
                let methods = (item["supportedGenerationMethods"] as? [String]) ?? []
                if !methods.isEmpty && !methods.contains("generateContent") { continue }
                let id = rawName.hasPrefix("models/") ? String(rawName.dropFirst("models/".count)) : rawName
                if AIModelDescriptor.isNonChatModelID(id.lowercased()) { continue }
                let displayName = (item["displayName"] as? String) ?? id
                let context = item["inputTokenLimit"] as? Int
                let inferred = AIModelDescriptor.inferred(id: id, provider: .gemini)
                descriptors.append(
                    AIModelDescriptor(
                        id: id,
                        displayName: displayName,
                        contextWindow: context,
                        supportsVision: inferred.supportsVision,
                        supportsNativeWebSearch: inferred.supportsNativeWebSearch,
                        supportsThinking: inferred.supportsThinking,
                        supportsToolCalling: inferred.supportsToolCalling,
                        supportsDisablingThinking: inferred.supportsDisablingThinking
                    )
                )
            }
        }

        return descriptors
    }

    // MARK: - Apple FoundationModels

    private func streamAppleFoundationModels(_ request: AICompletionRequest) -> AsyncThrowingStream<AIStreamEvent, any Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                #if canImport(FoundationModels) && !os(tvOS)
                let availability = Self.appleFoundationAvailabilityDescription()
                guard availability.available else {
                    continuation.finish(throwing: AIError.providerUnavailable(availability.message))
                    return
                }
                do {
                    let instructions = request.systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
                    let session = instructions.isEmpty
                        ? LanguageModelSession()
                        : LanguageModelSession(instructions: instructions)
                    let prompt = Self.flattenedPromptForOnDeviceModel(request.messages)
                    var emitted = ""
                    for try await snapshot in session.streamResponse(to: prompt) {
                        try Task.checkCancellation()
                        let current = snapshot.content
                        if current.hasPrefix(emitted), current.count > emitted.count {
                            let delta = String(current.dropFirst(emitted.count))
                            emitted = current
                            continuation.yield(.textDelta(delta))
                        } else if current != emitted {
                            let commonPrefix = current.commonPrefix(with: emitted)
                            let suffix = String(current.dropFirst(commonPrefix.count))
                            emitted = current
                            if !suffix.isEmpty {
                                continuation.yield(.textDelta(suffix))
                            }
                        }
                    }
                    if emitted.isEmpty {
                        continuation.finish(throwing: AIError.emptyResponse)
                    } else {
                        continuation.yield(.finished)
                        continuation.finish()
                    }
                } catch is CancellationError {
                    continuation.finish(throwing: AIError.cancelled)
                } catch {
                    continuation.finish(throwing: AIError.providerUnavailable("Apple 端侧模型调用失败：\(error.localizedDescription)"))
                }
                #else
                continuation.finish(throwing: AIError.providerUnavailable("当前设备或系统暂不支持 Apple 端侧语言模型。"))
                #endif
            }
            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }

    public static func appleFoundationAvailabilityDescription() -> (available: Bool, message: String) {
        #if canImport(FoundationModels) && !os(tvOS)
        switch SystemLanguageModel.default.availability {
        case .available:
            return (true, "Apple 端侧系统语言模型就绪（免 API Key）")
        case .unavailable(let reason):
            switch reason {
            case .deviceNotEligible:
                return (false, "当前设备不支持 Apple Intelligence 端侧模型，请使用 DeepSeek 等云端 API。")
            case .appleIntelligenceNotEnabled:
                return (false, "请先在系统设置中开启 Apple Intelligence，或改用 DeepSeek 等云端 API。")
            case .modelNotReady:
                return (false, "系统端侧模型仍在下载准备中，请稍后再试。")
            @unknown default:
                return (false, "当前 Apple 端侧模型暂不可用，请改用云端 API。")
            }
        }
        #else
        return (false, "当前平台未包含 Apple FoundationModels 框架。")
        #endif
    }

    private static func flattenedPromptForOnDeviceModel(_ messages: [AIChatInputMessage]) -> String {
        func formattedText(_ msg: AIChatInputMessage) -> String {
            let images = msg.role == .user ? msg.allImageAttachments : []
            if !images.isEmpty {
                let captionMerged = textWithImageCaptions(msg.text, images: images)
                return textWithOCRFallback(captionMerged, images: images)
            }
            return msg.text
        }
        guard messages.count > 1 else {
            return messages.first.map(formattedText) ?? ""
        }
        let history = messages.dropLast().suffix(8).map { msg in
            let prefix = msg.role == .user ? "用户" : "助手"
            return "\(prefix)：\(formattedText(msg))"
        }.joined(separator: "\n")
        let latest = messages.last.map(formattedText) ?? ""
        return "以下是此前对话上下文：\n\(history)\n\n用户最新消息：\(latest)"
    }

    private static func textWithImageCaption(_ text: String, image: AIImageAttachment) -> String {
        textWithImageCaptions(text, images: [image])
    }

    private static func textWithImageCaptions(_ text: String, images: [AIImageAttachment]) -> String {
        var result = text
        var appended = Set<String>()
        for image in images {
            let cap = image.caption?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !cap.isEmpty, !result.contains(cap), appended.insert(cap).inserted else { continue }
            let trimmed = result.trimmingCharacters(in: .whitespacesAndNewlines)
            result = trimmed.isEmpty ? "[画面来源：\(cap)]" : "\(trimmed)\n[画面来源：\(cap)]"
        }
        return result
    }

    private static func textWithOCRFallback(_ text: String, images: [AIImageAttachment]) -> String {
        let ocrBlocks: [String] = images.enumerated().compactMap { idx, image in
            let ocr = image.ocrFallbackText?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !ocr.isEmpty else { return nil }
            return images.count > 1 ? "[图 \(idx + 1)] \(ocr)" : ocr
        }
        if ocrBlocks.isEmpty {
            return "\(text)\n[附带当前播放画面截图，但当前模型不支持直接看图且未识别到画面文字]"
        }
        return "\(text)\n\n【当前画面离线 OCR 识别文字】\n\(ocrBlocks.joined(separator: "\n"))"
    }

    public static func isValidBaseURL(for profile: AIProviderProfile) -> Bool {
        var raw = profile.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if raw.isEmpty && profile.providerKind != .customOpenAI && !profile.providerKind.defaultBaseURL.isEmpty {
            raw = profile.providerKind.defaultBaseURL
        }
        guard !raw.isEmpty, let url = URL(string: raw), let scheme = url.scheme?.lowercased(), let host = url.host, !host.isEmpty else {
            return false
        }
        if scheme == "https" { return true }
        if scheme == "http" && profile.providerKind.allowsInsecureLocalHTTP && AISourceURLSanitizer.isPrivateOrLoopbackHost(host) {
            return true
        }
        return false
    }

    // MARK: - Helpers

    private func validateCredentialsAndEndpoint(profile: AIProviderProfile, apiKey: String?) throws {
        if profile.providerKind.requiresAPIKey {
            let trimmed = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !trimmed.isEmpty else {
                throw AIError.missingAPIKey(profile.providerKind.displayName)
            }
        }
        _ = try validatedBaseURL(for: profile)
    }

    private func validatedBaseURL(for profile: AIProviderProfile) throws -> URL {
        var raw = profile.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if raw.isEmpty && profile.providerKind != .customOpenAI && !profile.providerKind.defaultBaseURL.isEmpty {
            raw = profile.providerKind.defaultBaseURL
        }
        guard !raw.isEmpty, let url = URL(string: raw), let scheme = url.scheme?.lowercased(), let host = url.host, !host.isEmpty else {
            throw AIError.invalidEndpoint(raw)
        }
        let normalized = Self.normalizeBaseURLPath(url)
        if scheme == "https" {
            return normalized
        }
        if scheme == "http" && profile.providerKind.allowsInsecureLocalHTTP && AISourceURLSanitizer.isPrivateOrLoopbackHost(host) {
            return normalized
        }
        throw AIError.insecureEndpoint
    }

    private func appendPath(_ suffix: String, to base: URL) throws -> URL {
        let cleanSuffix = suffix.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard var comps = URLComponents(url: base, resolvingAgainstBaseURL: false) else {
            throw AIError.invalidEndpoint(base.absoluteString)
        }
        var currentPath = comps.percentEncodedPath
        while currentPath.hasSuffix("/") { currentPath.removeLast() }
        if !cleanSuffix.isEmpty, !currentPath.lowercased().hasSuffix("/\(cleanSuffix.lowercased())") {
            currentPath = currentPath.isEmpty ? "/\(cleanSuffix)" : "\(currentPath)/\(cleanSuffix)"
        }
        comps.percentEncodedPath = currentPath
        guard let result = comps.url else {
            throw AIError.invalidEndpoint(base.absoluteString)
        }
        return result
    }

    private static func extractErrorDetail(from data: Data, secret: String?) -> String {
        func extract(from dict: [String: Any]) -> String? {
            if let errorObj = dict["error"] as? [String: Any], let message = errorObj["message"] as? String, !message.isEmpty {
                return AIError.sanitize(message, secret: secret)
            }
            if let errorStr = dict["error"] as? String, !errorStr.isEmpty {
                return AIError.sanitize(errorStr, secret: secret)
            }
            if let message = dict["message"] as? String, !message.isEmpty {
                return AIError.sanitize(message, secret: secret)
            }
            return nil
        }
        if let parsed = try? JSONSerialization.jsonObject(with: data) {
            if let dict = parsed as? [String: Any], let detail = extract(from: dict) {
                return detail
            }
            // Gemini `:streamGenerateContent` wraps HTTP 4xx/5xx errors in a top-level array.
            if let arr = parsed as? [[String: Any]], let first = arr.first, let detail = extract(from: first) {
                return detail
            }
        }
        let raw = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return AIError.sanitize(raw, secret: secret)
    }

    /// Resolves a base URL that may include a trailing chat endpoint path such as
    /// `/chat/completions`, `/v1`, or Gemini `/models/<id>:streamGenerateContent`,
    /// keeping request builders idempotent.
    private static func normalizeBaseURLPath(_ url: URL) -> URL {
        guard var comps = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        var path = comps.percentEncodedPath
        while path.hasSuffix("/") { path.removeLast() }
        let lower = path.lowercased()
        if let range = lower.range(of: #"/models/[^/]+:(?:streamgeneratecontent|generatecontent)$"#, options: .regularExpression) {
            let offset = lower.distance(from: lower.startIndex, to: range.lowerBound)
            path = String(path.prefix(offset))
        } else {
            let suffixes = ["/chat/completions", "/completions", "/responses", "/messages", "/streamgeneratecontent", "/models"]
            for suffix in suffixes where lower.hasSuffix(suffix) {
                path = String(path.dropLast(suffix.count))
                break
            }
        }
        while path.hasSuffix("/") { path.removeLast() }
        comps.percentEncodedPath = path.isEmpty ? "/" : path
        return comps.url ?? url
    }

    private static func elapsedMs(since start: ContinuousClock.Instant) -> Int {
        let duration = start.duration(to: .now)
        let ms = Double(duration.components.seconds) * 1000.0
            + Double(duration.components.attoseconds) / 1_000_000_000_000_000.0
        return max(1, Int(ms.rounded()))
    }

    private static func inferVisionSupport(modelID: String, provider: AIProviderKind) -> Bool {
        AIModelDescriptor.inferred(id: modelID, provider: provider).supportsVision
    }

    private static func inferThinkingSupport(modelID: String, provider: AIProviderKind) -> Bool {
        AIModelDescriptor.inferred(id: modelID, provider: provider).supportsThinking
    }
}
