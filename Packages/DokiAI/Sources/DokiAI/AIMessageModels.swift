import Foundation

public enum AIRole: String, Codable, Sendable, Hashable {
    case system
    case user
    case assistant
    case tool
}

public enum AIMessageState: Codable, Sendable, Equatable, Hashable {
    case streaming
    case completed
    case cancelled
    case failed(String)

    public var isTerminal: Bool {
        switch self {
        case .streaming: false
        case .completed, .cancelled, .failed: true
        }
    }

    public var errorMessage: String? {
        if case .failed(let message) = self { return message }
        return nil
    }
}

public enum AIThinkingEffort: String, Codable, Sendable, CaseIterable, Identifiable, Hashable {
    case low
    case medium
    case high

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .low: "轻量"
        case .medium: "均衡"
        case .high: "深度"
        }
    }
}

public struct AIProviderProfile: Codable, Sendable, Identifiable, Equatable, Hashable {
    public var id: String
    public var providerKind: AIProviderKind
    public var displayName: String
    public var baseURL: String
    public var modelID: String
    public var thinkingEnabled: Bool
    public var thinkingEffort: AIThinkingEffort
    public var discoveredModels: [AIModelDescriptor]

    public init(
        id: String? = nil,
        providerKind: AIProviderKind = .deepseek,
        displayName: String? = nil,
        baseURL: String? = nil,
        modelID: String? = nil,
        thinkingEnabled: Bool = true,
        thinkingEffort: AIThinkingEffort = .medium,
        discoveredModels: [AIModelDescriptor] = []
    ) {
        self.id = id ?? "profile-\(providerKind.rawValue)"
        self.providerKind = providerKind
        self.displayName = displayName ?? providerKind.displayName
        self.baseURL = baseURL ?? providerKind.defaultBaseURL
        self.modelID = modelID ?? providerKind.defaultModelID
        self.thinkingEnabled = thinkingEnabled
        self.thinkingEffort = thinkingEffort
        self.discoveredModels = discoveredModels
    }

    public var effectiveModels: [AIModelDescriptor] {
        var seen = Set<String>()
        var combined: [AIModelDescriptor] = []
        for item in providerKind.recommendedModels + discoveredModels {
            if seen.insert(item.id).inserted {
                combined.append(item)
            }
        }
        let trimmed = modelID.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty, seen.insert(trimmed).inserted {
            combined.insert(
                AIModelDescriptor.inferred(id: trimmed, provider: providerKind),
                at: 0
            )
        }
        return combined
    }

    public var currentModelDescriptor: AIModelDescriptor {
        let trimmed = modelID.trimmingCharacters(in: .whitespacesAndNewlines)
        let targetID = trimmed.isEmpty ? providerKind.defaultModelID : trimmed
        return effectiveModels.first(where: { $0.id == targetID })
            ?? AIModelDescriptor.inferred(id: targetID, provider: providerKind)
    }

    public var keychainAccountName: String {
        "ai.key.\(id)"
    }
}

public extension AIModelDescriptor {
    /// Infers capabilities for a manually-typed model ID or a `/models` entry when the
    /// provider does not return explicit modality metadata. Avoids over-claiming Vision or
    /// thinking support (e.g. plain-text Ollama models) which causes HTTP 400s instead of
    /// falling back to offline OCR.
    static func inferred(id: String, provider: AIProviderKind) -> AIModelDescriptor {
        let lower = id.lowercased()
        let vision: Bool
        let thinking: Bool
        let nativeWeb = provider.supportsNativeWebSearchProtocol
        let visionTokens = ["vl", "vision", "omni", "llava", "minicpm-v", "moondream", "gemma4", "gemma-4"]
        let thinkingTokens = ["reason", "think", "r1", "qwq", "deepseek", "claude", "gemini", "kimi", "pro", "flash", "astra"]
        switch provider {
        case .appleFoundation:
            vision = false
            thinking = false
        case .deepseek:
            vision = lower.contains("flash") || lower.contains("vision") || lower.contains("vl")
            thinking = true
        case .openai:
            vision = !Self.isNonChatModelID(lower)
            let isNonThinkingOpenAI = lower.contains("terra")
                || lower.hasPrefix("gpt-4o") || lower.contains("/gpt-4o")
                || lower.hasPrefix("gpt-4.1") || lower.contains("/gpt-4.1")
                || lower.hasPrefix("gpt-4-") || lower.contains("/gpt-4-")
                || lower == "gpt-4"
                || lower.hasPrefix("gpt-3.5") || lower.contains("/gpt-3.5")
                || lower.contains("chatgpt-4o")
            thinking = !Self.isNonChatModelID(lower) && !isNonThinkingOpenAI
        case .anthropic:
            vision = true
            let isLegacyNonThinkingClaude = lower.contains("claude-2")
                || lower.contains("claude-instant")
                || lower.contains("claude-3-haiku")
                || lower.contains("claude-3-sonnet")
                || lower.contains("claude-3-opus")
                || lower.contains("claude-3-5")
                || lower.contains("claude-3.5")
            thinking = !isLegacyNonThinkingClaude
        case .grok, .kimi:
            vision = true
            thinking = true
        case .gemini:
            vision = true
            let nonThinking = lower.contains("embedding") || lower.contains("embed")
                || lower.contains("imagen") || lower.contains("veo")
                || lower.contains("1.5-") || lower.contains("1.0-")
                || (lower.contains("2.0-flash") && !lower.contains("thinking"))
            let isFlashLite = lower.contains("flash-lite") || lower.contains("flash-8b")
            thinking = !nonThinking && !isFlashLite
        case .qwen:
            vision = visionTokens.contains(where: lower.contains)
            thinking = thinkingTokens.contains(where: lower.contains)
        case .zhipu:
            vision = visionTokens.contains(where: lower.contains) || lower.contains("glm-4v") || lower.contains("glm-5")
            thinking = lower.contains("glm-5") || lower.contains("glm-4.5") || lower.contains("glm-4.6") || lower.contains("think") || lower.contains("reason")
        case .doubao:
            vision = visionTokens.contains(where: lower.contains) || lower.contains("seed")
            thinking = !lower.contains("turbo") && !lower.contains("lite") && (lower.contains("seed") || lower.contains("pro") || lower.contains("think") || lower.contains("reason"))
        case .openrouter, .siliconflow:
            let isVisionDeepSeek = lower.contains("deepseek") && (lower.contains("flash") || lower.contains("vl") || lower.contains("vision"))
            let isVisionGPT = lower.contains("gpt-4o") || lower.contains("gpt-4.1") || lower.contains("gpt-5") || lower.contains("gpt-6")
            vision = visionTokens.contains(where: lower.contains)
                || lower.contains("gemini")
                || lower.contains("claude")
                || isVisionGPT
                || isVisionDeepSeek
                || lower.contains("glm-4v")
                || lower.contains("glm-5")
                || lower.contains("grok")
            thinking = thinkingTokens.contains(where: lower.contains)
        case .ollama:
            vision = visionTokens.contains(where: lower.contains)
            thinking = lower.contains("reason") || lower.contains("think") || lower.contains("r1") || lower.contains("qwq") || lower.contains("gemma4")
        case .customOpenAI:
            let isVisionDeepSeek = lower.contains("deepseek") && (lower.contains("flash") || lower.contains("vl") || lower.contains("vision"))
            let isVisionGPT = lower.contains("gpt-4o") || lower.contains("gpt-4.1") || lower.contains("gpt-5") || lower.contains("gpt-6")
            vision = visionTokens.contains(where: lower.contains)
                || lower.contains("gemini")
                || lower.contains("claude")
                || isVisionGPT
                || isVisionDeepSeek
                || lower.contains("glm-4v")
                || lower.contains("glm-5")
                || lower.contains("grok")
            thinking = thinkingTokens.contains(where: lower.contains)
        }
        let canDisableThinking: Bool = {
            if !thinking { return false }
            if provider == .gemini {
                // Only Flash / Flash-Lite tiers accept `thinkingBudget: 0`; Pro-tier models reject it.
                return lower.contains("flash") || lower.contains("lite")
            }
            return true
        }()
        return AIModelDescriptor(
            id: id,
            displayName: id,
            supportsVision: vision,
            supportsNativeWebSearch: nativeWeb,
            supportsThinking: thinking,
            supportsToolCalling: provider != .appleFoundation,
            supportsDisablingThinking: canDisableThinking
        )
    }

    static func isNonChatModelID(_ lowercasedID: String) -> Bool {
        let markers = [
            "whisper", "tts", "embedding", "embed-", "-embed", "dall-e", "moderation",
            "transcribe", "rerank", "bge-", "text-similarity", "text-search", "code-search",
            "sora", "realtime", "audio-preview", "image-1", "gpt-image", "omni-moderation"
        ]
        return markers.contains(where: { lowercasedID.contains($0) })
    }
}

public struct AIConversationRecord: Codable, Sendable, Identifiable, Equatable, Hashable {
    public var id: String
    public var title: String
    public var personaID: String?
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: String = UUID().uuidString,
        title: String = "新对话",
        personaID: String? = nil,
        createdAt: Date = .now,
        updatedAt: Date = .now
    ) {
        self.id = id
        self.title = title
        self.personaID = personaID
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, personaID, createdAt, updatedAt
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        title = try c.decode(String.self, forKey: .title)
        personaID = try c.decodeIfPresent(String.self, forKey: .personaID)
        createdAt = try c.decode(Date.self, forKey: .createdAt)
        updatedAt = try c.decode(Date.self, forKey: .updatedAt)
    }
}

public struct AIImageAttachment: Codable, Sendable, Equatable, Hashable {
    public var mimeType: String
    public var base64Data: String
    public var detail: String
    public var caption: String?
    public var ocrFallbackText: String?

    public init(
        mimeType: String = "image/jpeg",
        base64Data: String,
        detail: String = "low",
        caption: String? = nil,
        ocrFallbackText: String? = nil
    ) {
        self.mimeType = mimeType
        self.base64Data = base64Data
        self.detail = detail
        self.caption = caption
        self.ocrFallbackText = ocrFallbackText
    }
}

public enum AITaskRole: String, Codable, Sendable, CaseIterable, Identifiable, Hashable {
    /// Main conversation, reasoning, multi-modal vision, and agentic tool calling.
    case chat
    /// Fast, low-cost model for metadata/episode translation, AI search expansion, and watch-along cues.
    case lightweight
    /// Automatic failover profile used once when the primary chat model fails with a recoverable error.
    case fallback

    public var id: String { rawValue }
}

public enum AIUsageCategory: String, Codable, Sendable, CaseIterable, Identifiable, Hashable {
    case chat
    case translation
    case search
    case watchAlong

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .chat: "对话与陪看"
        case .translation: "资料与分集翻译"
        case .search: "AI 聚合搜索"
        case .watchAlong: "播放器微吐槽"
        }
    }
}

public struct AIUsageCategorySummary: Codable, Sendable, Equatable, Hashable {
    public var inputTokens: Int
    public var outputTokens: Int
    public var requestCount: Int

    public init(inputTokens: Int = 0, outputTokens: Int = 0, requestCount: Int = 0) {
        self.inputTokens = inputTokens
        self.outputTokens = outputTokens
        self.requestCount = requestCount
    }

    public var totalTokens: Int { inputTokens + outputTokens }
}

public struct AIUsageLedger: Codable, Sendable, Equatable, Hashable {
    public var byCategory: [String: AIUsageCategorySummary]
    public var updatedAt: Date

    public init(byCategory: [String: AIUsageCategorySummary] = [:], updatedAt: Date = .now) {
        self.byCategory = byCategory
        self.updatedAt = updatedAt
    }

    public func summary(for category: AIUsageCategory) -> AIUsageCategorySummary {
        byCategory[category.rawValue] ?? AIUsageCategorySummary()
    }

    public var totalInputTokens: Int {
        byCategory.values.reduce(0) { $0 + $1.inputTokens }
    }

    public var totalOutputTokens: Int {
        byCategory.values.reduce(0) { $0 + $1.outputTokens }
    }

    public var totalTokens: Int { totalInputTokens + totalOutputTokens }

    public var totalRequests: Int {
        byCategory.values.reduce(0) { $0 + $1.requestCount }
    }

    public mutating func record(
        category: AIUsageCategory,
        inputTokens: Int = 0,
        outputTokens: Int = 0,
        requests: Int = 1
    ) {
        var current = summary(for: category)
        current.inputTokens += max(0, inputTokens)
        current.outputTokens += max(0, outputTokens)
        current.requestCount += max(0, requests)
        byCategory[category.rawValue] = current
        updatedAt = .now
    }
}

public struct AIMemoryRecord: Codable, Sendable, Identifiable, Equatable, Hashable {
    public var id: String
    public var content: String
    public var category: String
    /// Nil = global account taste memory shared by all personas; non-nil = scoped to a specific persona.
    public var personaID: String?
    /// Pinned memories are prioritized during recall and never auto-evicted.
    public var isPinned: Bool
    /// Optional provenance hint describing where this memory came from (e.g. "聊《葬送的芙莉莲》时记住").
    public var sourceHint: String?
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: String = UUID().uuidString,
        content: String,
        category: String = "口味偏好",
        personaID: String? = nil,
        isPinned: Bool = false,
        sourceHint: String? = nil,
        createdAt: Date = .now,
        updatedAt: Date = .now
    ) {
        self.id = id
        self.content = content
        self.category = category
        self.personaID = personaID
        self.isPinned = isPinned
        self.sourceHint = sourceHint
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    private enum CodingKeys: String, CodingKey {
        case id, content, category, personaID, isPinned, sourceHint, createdAt, updatedAt
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        content = try c.decode(String.self, forKey: .content)
        category = try c.decodeIfPresent(String.self, forKey: .category) ?? "口味偏好"
        personaID = try c.decodeIfPresent(String.self, forKey: .personaID)
        isPinned = try c.decodeIfPresent(Bool.self, forKey: .isPinned) ?? false
        sourceHint = try c.decodeIfPresent(String.self, forKey: .sourceHint)
        createdAt = try c.decode(Date.self, forKey: .createdAt)
        updatedAt = try c.decode(Date.self, forKey: .updatedAt)
    }
}

public struct AIWatchAlongCue: Codable, Sendable, Identifiable, Equatable, Hashable {
    public let id: String
    public let progressFraction: Double
    public let text: String
    public let personaName: String

    public init(
        id: String = UUID().uuidString,
        progressFraction: Double,
        text: String,
        personaName: String
    ) {
        self.id = id
        self.progressFraction = min(0.95, max(0.03, progressFraction))
        self.text = text
        self.personaName = personaName
    }
}

/// Pure-local snapshot of the active player's subtitle cues, nearby danmaku comments,
/// and danmaku density hotspots around the current playback position.
public struct AIPlayerSceneSnapshot: Codable, Sendable, Equatable, Hashable {
    public let subjectID: String
    public let subjectTitle: String
    public let episodeID: String
    public let episodeLabel: String
    public let currentTimeSeconds: Int
    public let durationSeconds: Int
    public let nearbySubtitles: [String]
    public let nearbyDanmaku: [String]
    public let topDanmakuKeywords: [String]
    public let danmakuHotspotFractions: [Double]

    public init(
        subjectID: String,
        subjectTitle: String,
        episodeID: String,
        episodeLabel: String,
        currentTimeSeconds: Int,
        durationSeconds: Int = 0,
        nearbySubtitles: [String] = [],
        nearbyDanmaku: [String] = [],
        topDanmakuKeywords: [String] = [],
        danmakuHotspotFractions: [Double] = []
    ) {
        self.subjectID = subjectID
        self.subjectTitle = subjectTitle
        self.episodeID = episodeID
        self.episodeLabel = episodeLabel
        self.currentTimeSeconds = max(0, currentTimeSeconds)
        self.durationSeconds = max(0, durationSeconds)
        self.nearbySubtitles = nearbySubtitles
        self.nearbyDanmaku = nearbyDanmaku
        self.topDanmakuKeywords = topDanmakuKeywords
        self.danmakuHotspotFractions = danmakuHotspotFractions
    }
}

public enum AITopicDividerKind: String, Codable, Sendable, Equatable, Hashable {
    /// Manual "新话题", automatic time-gap (>4h / new day), or migrated legacy boundary.
    case newTopic
    /// Auto-inserted when chatting from an anime detail / studio / broadcast page context.
    case contextSwitch
    /// Auto-inserted when chatting inside the player watch-along drawer.
    case playerWatchAlong
}

public struct AIReasoningBlock: Codable, Sendable, Equatable, Hashable {
    public let thinking: String
    public let signature: String

    public init(thinking: String, signature: String) {
        self.thinking = thinking
        self.signature = signature
    }
}

public struct AIToolTraceRecord: Codable, Sendable, Equatable, Hashable, Identifiable {
    public enum Status: String, Codable, Sendable, Hashable {
        case running
        case succeeded
        case empty
        case failed
    }

    public var id: String
    public var toolName: String
    public var label: String
    public var summaryNote: String?
    public var status: Status
    public var durationMs: Int?

    public init(
        id: String = UUID().uuidString,
        toolName: String,
        label: String,
        summaryNote: String? = nil,
        status: Status = .succeeded,
        durationMs: Int? = nil
    ) {
        self.id = id
        self.toolName = toolName
        self.label = label
        self.summaryNote = summaryNote
        self.status = status
        self.durationMs = durationMs
    }
}

public struct AIMessageRecord: Codable, Sendable, Identifiable, Equatable, Hashable {
    public var id: String
    public var conversationID: String
    public var role: AIRole
    public var content: String
    /// Optional clean text shown in the chat bubble when `content` carries an internal
    /// instruction payload for the model (e.g. spoiler-free recap).
    public var displayContent: String?
    public var reasoningContent: String?
    public var modelID: String?
    public var providerKind: AIProviderKind?
    public var personaID: String?
    public var toolStatusNotes: [String]
    /// Structured per-tool execution trace (name, status, duration, summary) for UI transparency.
    public var toolTraces: [AIToolTraceRecord]
    public var richCards: [AIRichCard]
    public var imageAttachment: AIImageAttachment?
    public var usage: AIUsage?
    public var state: AIMessageState
    public var createdAt: Date
    /// Non-nil on persisted timeline topic divider markers (`role == .system`).
    public var topicDividerKind: AITopicDividerKind?
    /// For topic dividers: `true` (default) truncates prior context sent to the LLM;
    /// `false` keeps model continuity (e.g. episode change within the same anime).
    public var resetsModelContext: Bool?
    /// Associated anime subject ID when created from a detail page or player watch-along.
    public var contextSubjectID: String?
    /// Associated episode short label (e.g. "第 14 话") when created in player watch-along.
    public var contextEpisodeLabel: String?
    /// True when the message or divider originated inside the player watch-along drawer.
    public var isPlayerMessage: Bool?
    /// True when the user starred/bookmarked this message for quick recall in timeline search.
    public var isStarred: Bool

    public init(
        id: String = UUID().uuidString,
        conversationID: String,
        role: AIRole,
        content: String,
        displayContent: String? = nil,
        reasoningContent: String? = nil,
        modelID: String? = nil,
        providerKind: AIProviderKind? = nil,
        personaID: String? = nil,
        toolStatusNotes: [String] = [],
        toolTraces: [AIToolTraceRecord] = [],
        richCards: [AIRichCard] = [],
        imageAttachment: AIImageAttachment? = nil,
        usage: AIUsage? = nil,
        state: AIMessageState = .completed,
        createdAt: Date = .now,
        topicDividerKind: AITopicDividerKind? = nil,
        resetsModelContext: Bool? = nil,
        contextSubjectID: String? = nil,
        contextEpisodeLabel: String? = nil,
        isPlayerMessage: Bool? = nil,
        isStarred: Bool = false
    ) {
        self.id = id
        self.conversationID = conversationID
        self.role = role
        self.content = content
        self.displayContent = displayContent
        self.reasoningContent = reasoningContent
        self.modelID = modelID
        self.providerKind = providerKind
        self.personaID = personaID
        self.toolStatusNotes = toolStatusNotes
        self.toolTraces = toolTraces
        self.richCards = richCards
        self.imageAttachment = imageAttachment
        self.usage = usage
        self.state = state
        self.createdAt = createdAt
        self.topicDividerKind = topicDividerKind
        self.resetsModelContext = resetsModelContext
        self.contextSubjectID = contextSubjectID
        self.contextEpisodeLabel = contextEpisodeLabel
        self.isPlayerMessage = isPlayerMessage
        self.isStarred = isStarred
    }

    private enum CodingKeys: String, CodingKey {
        case id, conversationID, role, content, displayContent, reasoningContent
        case modelID, providerKind, personaID, toolStatusNotes, toolTraces, richCards, imageAttachment, usage
        case state, createdAt
        case topicDividerKind, resetsModelContext, contextSubjectID, contextEpisodeLabel, isPlayerMessage
        case isStarred
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        conversationID = try c.decode(String.self, forKey: .conversationID)
        role = try c.decode(AIRole.self, forKey: .role)
        content = try c.decode(String.self, forKey: .content)
        displayContent = try c.decodeIfPresent(String.self, forKey: .displayContent)
        reasoningContent = try c.decodeIfPresent(String.self, forKey: .reasoningContent)
        modelID = try c.decodeIfPresent(String.self, forKey: .modelID)
        providerKind = try c.decodeIfPresent(AIProviderKind.self, forKey: .providerKind)
        personaID = try c.decodeIfPresent(String.self, forKey: .personaID)
        toolStatusNotes = try c.decodeIfPresent([String].self, forKey: .toolStatusNotes) ?? []
        toolTraces = try c.decodeIfPresent([AIToolTraceRecord].self, forKey: .toolTraces) ?? []
        richCards = try c.decodeIfPresent([AIRichCard].self, forKey: .richCards) ?? []
        imageAttachment = try c.decodeIfPresent(AIImageAttachment.self, forKey: .imageAttachment)
        usage = try c.decodeIfPresent(AIUsage.self, forKey: .usage)
        state = try c.decode(AIMessageState.self, forKey: .state)
        createdAt = try c.decode(Date.self, forKey: .createdAt)
        topicDividerKind = try c.decodeIfPresent(AITopicDividerKind.self, forKey: .topicDividerKind)
        resetsModelContext = try c.decodeIfPresent(Bool.self, forKey: .resetsModelContext)
        contextSubjectID = try c.decodeIfPresent(String.self, forKey: .contextSubjectID)
        contextEpisodeLabel = try c.decodeIfPresent(String.self, forKey: .contextEpisodeLabel)
        isPlayerMessage = try c.decodeIfPresent(Bool.self, forKey: .isPlayerMessage)
        isStarred = try c.decodeIfPresent(Bool.self, forKey: .isStarred) ?? false
    }

    public var visibleText: String {
        displayContent ?? content
    }

    public var isTopicDivider: Bool {
        role == .system && topicDividerKind != nil
    }

    public var breaksModelContext: Bool {
        isTopicDivider && (resetsModelContext ?? true)
    }
}

public struct AIChatInputMessage: Sendable, Equatable {
    public let role: AIRole
    public let text: String
    public let reasoningContent: String?
    /// Anthropic extended-thinking signature that must be echoed on the next tool turn.
    public let reasoningSignature: String?
    /// Structured Anthropic thinking blocks (thinking + cryptographic signature per block)
    /// preserved in original order so multi-block tool turns never corrupt signatures.
    public let reasoningBlocks: [AIReasoningBlock]
    /// Anthropic redacted thinking block payloads (`redacted_thinking.data`) to echo verbatim.
    public let redactedReasoningData: [String]
    public let toolCalls: [AIToolCall]
    public let toolCallID: String?
    public let toolName: String?
    public let imageAttachment: AIImageAttachment?
    /// Additional images merged from consecutive user turns (preserves every screenshot).
    public let extraImageAttachments: [AIImageAttachment]

    public init(
        role: AIRole,
        text: String,
        reasoningContent: String? = nil,
        reasoningSignature: String? = nil,
        reasoningBlocks: [AIReasoningBlock] = [],
        redactedReasoningData: [String] = [],
        toolCalls: [AIToolCall] = [],
        toolCallID: String? = nil,
        toolName: String? = nil,
        imageAttachment: AIImageAttachment? = nil,
        extraImageAttachments: [AIImageAttachment] = []
    ) {
        self.role = role
        self.text = text
        self.reasoningContent = reasoningContent
        self.reasoningSignature = reasoningSignature
        self.reasoningBlocks = reasoningBlocks
        self.redactedReasoningData = redactedReasoningData
        self.toolCalls = toolCalls
        self.toolCallID = toolCallID
        self.toolName = toolName
        self.imageAttachment = imageAttachment
        self.extraImageAttachments = extraImageAttachments
    }

    /// All image attachments on this message in original order.
    public var allImageAttachments: [AIImageAttachment] {
        var result: [AIImageAttachment] = []
        if let imageAttachment { result.append(imageAttachment) }
        result.append(contentsOf: extraImageAttachments)
        return result
    }
}

public enum AIWebSearchFallbackKind: String, Codable, Sendable, CaseIterable, Identifiable, Hashable {
    case githubPublic
    case tavily
    case searxng

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .githubPublic: "内置 GitHub 公开仓检索（免配置）"
        case .tavily: "Tavily 搜索 API + GitHub 兜底"
        case .searxng: "自建 SearXNG + GitHub 兜底"
        }
    }

    public var subtitle: String {
        switch self {
        case .githubPublic: "无需额外密钥，联网检索公开规则仓库并用本地引擎实测过滤"
        case .tavily: "填 Tavily Key 后优先全网精准搜索，同时结合 GitHub 公开仓"
        case .searxng: "填自建 SearXNG 实例地址优先检索，同时结合 GitHub 公开仓"
        }
    }
}

public struct AIWebSearchSettings: Codable, Sendable, Equatable, Hashable {
    public var allowNativeWebSearch: Bool
    public var fallbackProvider: AIWebSearchFallbackKind
    public var searxngBaseURL: String

    public init(
        allowNativeWebSearch: Bool = true,
        fallbackProvider: AIWebSearchFallbackKind = .githubPublic,
        searxngBaseURL: String = ""
    ) {
        self.allowNativeWebSearch = allowNativeWebSearch
        self.fallbackProvider = fallbackProvider
        self.searxngBaseURL = searxngBaseURL
    }

    public static let tavilyKeychainAccount = "ai.websearch.tavily.key"
}

public struct AIWebSearchResult: Sendable, Equatable, Hashable {
    public let title: String
    public let url: String
    public let snippet: String
    public let origin: String

    public init(title: String, url: String, snippet: String, origin: String) {
        self.title = title
        self.url = url
        self.snippet = snippet
        self.origin = origin
    }
}

public struct AICompletionRequest: Sendable, Equatable {
    public let profile: AIProviderProfile
    public let apiKey: String?
    public let systemPrompt: String
    public let messages: [AIChatInputMessage]
    public let thinkingEnabled: Bool
    public let tools: [AIToolDefinition]
    public let toolChoice: String?
    public let webSearchEnabled: Bool

    public init(
        profile: AIProviderProfile,
        apiKey: String?,
        systemPrompt: String,
        messages: [AIChatInputMessage],
        thinkingEnabled: Bool,
        tools: [AIToolDefinition] = [],
        toolChoice: String? = nil,
        webSearchEnabled: Bool = false
    ) {
        self.profile = profile
        self.apiKey = apiKey
        self.systemPrompt = systemPrompt
        self.messages = messages
        self.thinkingEnabled = thinkingEnabled
        self.tools = tools
        self.toolChoice = toolChoice
        self.webSearchEnabled = webSearchEnabled
    }
}

public struct AIUsage: Codable, Sendable, Equatable, Hashable {
    public let inputTokens: Int
    public let outputTokens: Int

    public init(inputTokens: Int, outputTokens: Int) {
        self.inputTokens = inputTokens
        self.outputTokens = outputTokens
    }
}

public enum AIStreamEvent: Sendable, Equatable {
    case reasoningDelta(String)
    /// Anthropic thinking block signature (must be echoed on tool continuation turns).
    case reasoningSignature(String)
    /// Complete Anthropic thinking block paired with its cryptographic signature.
    case reasoningBlock(AIReasoningBlock)
    /// Anthropic redacted thinking block base64 payload (must be echoed verbatim).
    case redactedReasoning(String)
    case textDelta(String)
    case toolCall(AIToolCall)
    case usage(AIUsage)
    case finished
}

public struct AIConnectionCheckResult: Sendable, Equatable {
    public let ok: Bool
    public let latencyMs: Int
    public let detail: String
    public let discoveredModelCount: Int?

    public init(ok: Bool, latencyMs: Int, detail: String, discoveredModelCount: Int? = nil) {
        self.ok = ok
        self.latencyMs = latencyMs
        self.detail = detail
        self.discoveredModelCount = discoveredModelCount
    }
}

public enum AIError: Error, LocalizedError, Sendable, Equatable {
    case missingAPIKey(String)
    case invalidEndpoint(String)
    case insecureEndpoint
    case httpStatus(Int, String)
    case decodingFailed(String)
    case emptyResponse
    case providerUnavailable(String)
    case networkFailure(String)
    case cancelled

    public var errorDescription: String? {
        switch self {
        case .missingAPIKey(let provider):
            return "尚未配置 \(provider) 的 API Key，请先在「设置 → 看板娘」填写。"
        case .invalidEndpoint(let raw):
            return "接口地址无效：\(raw.isEmpty ? "不能为空" : raw)"
        case .insecureEndpoint:
            return "云端服务仅允许使用 HTTPS 加密连接（仅本地 Ollama / 局域网网关允许 HTTP）。"
        case .httpStatus(let code, let detail):
            switch code {
            case 401:
                return "身份验证失败（401），请检查 API Key 是否正确或已过期。"
            case 402:
                return "账户余额不足（402），请检查对应服务商额度。"
            case 403:
                return "拒绝访问（403），当前密钥可能没有该模型权限。"
            case 404:
                return "接口或模型不存在（404），请检查接口地址与模型名称。\(detail.isEmpty ? "" : "（\(detail)）")"
            case 429:
                return "请求过于频繁或触发限流（429），请稍后重试。"
            case 500...599:
                return "AI 服务商暂时不可用（HTTP \(code)），请稍后重试。"
            default:
                return detail.isEmpty ? "请求失败（HTTP \(code)）。" : "请求失败（HTTP \(code)）：\(detail)"
            }
        case .decodingFailed(let detail):
            return "响应数据解析失败：\(detail)"
        case .emptyResponse:
            return "模型未返回任何内容，请重试或切换模型。"
        case .providerUnavailable(let detail):
            return detail
        case .networkFailure(let detail):
            return "网络连接失败：\(detail)"
        case .cancelled:
            return "已停止生成。"
        }
    }

    public static func sanitize(_ text: String, secret: String?) -> String {
        var result = text
        if let secret {
            let trimmed = secret.trimmingCharacters(in: .whitespacesAndNewlines)
            if !secret.isEmpty {
                result = result.replacingOccurrences(of: secret, with: "***")
            }
            if !trimmed.isEmpty && trimmed != secret {
                result = result.replacingOccurrences(of: trimmed, with: "***")
            }
        }
        // Also strip common API token patterns (case-insensitive Bearer, sk-, AIza, tvly-) just in case an upstream echoes them.
        if let regex = try? NSRegularExpression(
            pattern: #"(Bearer\s+|sk-|AIza|tvly-)[A-Za-z0-9._\-]{8,}"#,
            options: [.caseInsensitive]
        ) {
            let range = NSRange(result.startIndex..<result.endIndex, in: result)
            result = regex.stringByReplacingMatches(in: result, options: [], range: range, withTemplate: "$1***")
        }
        return String(result.prefix(240))
    }
}
