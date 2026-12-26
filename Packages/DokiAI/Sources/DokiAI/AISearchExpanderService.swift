import Foundation

// MARK: - AI Search Expansion Models

public enum AISearchCandidateKind: String, Codable, Sendable, Hashable {
    case subject
    case voiceActor = "voice_actor"
    case studio
    case staff
    case character

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = (try? container.decode(String.self))?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased() ?? "subject"
        switch raw {
        case "subject", "anime", "work", "series", "movie":
            self = .subject
        case "voice_actor", "voiceactor", "seiyu", "seiyuu", "cv":
            self = .voiceActor
        case "studio", "company", "producer", "animation_studio":
            self = .studio
        case "staff", "director", "creator", "composer", "writer", "person":
            self = .staff
        case "character", "char", "role":
            self = .character
        default:
            self = .subject
        }
    }
}

public struct AISearchCandidate: Codable, Sendable, Hashable {
    public let kind: AISearchCandidateKind
    public let queries: [String]
    public let reason: String?

    public init(kind: AISearchCandidateKind, queries: [String], reason: String? = nil) {
        self.kind = kind
        self.queries = queries
        self.reason = reason
    }
}

public struct AISearchExpansion: Codable, Sendable, Hashable {
    public let summary: String?
    public let candidates: [AISearchCandidate]

    public init(summary: String? = nil, candidates: [AISearchCandidate]) {
        self.summary = summary
        self.candidates = candidates
    }
}

// MARK: - Fast Non-Thinking AI Search Query Expander

/// Turns nicknames, memes, titles, Simplified Chinese spellings of Japanese voice actors,
/// studio slang, or plot descriptions into canonical Bangumi lookup queries so Doki can
/// ground every displayed result against real catalog entries (zero hallucinated IDs).
public final class AISearchExpanderService: Sendable {
    public static let maxCandidates = 4
    public static let maxQueriesPerCandidate = 3

    private let client: AIProviderClient

    public init(client: AIProviderClient = AIProviderClient()) {
        self.client = client
    }

    public func expand(
        query: String,
        scope: String,
        profile: AIProviderProfile,
        apiKey: String?
    ) async throws -> AISearchExpansion {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return AISearchExpansion(summary: nil, candidates: [])
        }

        let request = AICompletionRequest(
            profile: profile,
            apiKey: apiKey,
            systemPrompt: Self.systemPrompt(scope: scope),
            messages: [
                AIChatInputMessage(
                    role: .user,
                    text: "搜索范围：\(scope)\n用户输入：\(trimmed)"
                )
            ],
            thinkingEnabled: false,
            tools: [],
            webSearchEnabled: false
        )

        var output = ""
        for try await event in client.streamCompletion(request) {
            try Task.checkCancellation()
            if case .textDelta(let delta) = event {
                output += delta
            }
        }
        return try Self.parseExpansion(from: output)
    }

    public static func systemPrompt(scope: String) -> String {
        """
        你是 Doki 动漫客户端的语义搜索查询扩展器。你的职责是把用户的自然语言、声优中文名/称号/昵称/梗、厂牌外号/简称、角色外号或番剧模糊描述，准确映射为可在 Bangumi 检索的规范日文原名、官方中文名或英文名。
        规则：
        1. 只输出一个合法 JSON 对象，禁止输出任何 Markdown 解释、前后缀或额外文字。
        2. JSON 格式：
           {"summary":"简短一句话解释（<=28字，例如「兵库北」→ 声优花泽香菜）","candidates":[{"kind":"voice_actor|studio|subject|staff|character","queries":["日文原名或最标准检索词","常用中文名"],"reason":"<=12字标签，如「知名昵称」"}]}
        3. 声优、制作人员和角色：queries 第一项优先给准确的日文原名（例如「花澤香菜」「高橋李依」「早見沙織」「松岡禎丞」「種﨑敦美」「新海誠」「御坂美琴」），第二项给常见中文名。
        4. 动画厂牌：queries 优先给官方常用名/英文名（例如「ufotable」「京都アニメーション」「WIT STUDIO」「BONES」「Science SARU」「SHAFT」「J.C.STAFF」）。
        5. 番剧：遇到外号/简称/梗/剧情描述（如「京吹」「大春物」「滚」「白学」「精灵活了一千年打完魔王去旅行」），输出对应的官方中文名与日文原名。
        6. 当搜索范围为单一类型（非 all）时，优先返回该类型的候选；最多返回 \(maxCandidates) 个高置信候选，不确定的宁缺毋滥。
        7. 当前搜索范围提示：\(scope)。
        """
    }

    public static func parseExpansion(from rawOutput: String) throws -> AISearchExpansion {
        let cleaned = extractJSONObject(from: rawOutput)
        guard let data = cleaned.data(using: .utf8) else {
            throw AIError.emptyResponse
        }
        let decoded = try JSONDecoder().decode(AISearchExpansion.self, from: data)
        var sanitized: [AISearchCandidate] = []
        var seenPairs = Set<String>()

        for candidate in decoded.candidates {
            var queries: [String] = []
            var seenQueries = Set<String>()
            for rawQ in candidate.queries {
                let q = rawQ.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !q.isEmpty, q.count <= 80 else { continue }
                let dedupeKey = q.lowercased()
                if seenQueries.insert(dedupeKey).inserted {
                    queries.append(q)
                }
                if queries.count >= maxQueriesPerCandidate { break }
            }
            guard !queries.isEmpty else { continue }
            let pairKey = "\(candidate.kind.rawValue)|\(queries[0].lowercased())"
            guard seenPairs.insert(pairKey).inserted else { continue }
            let cleanReason = candidate.reason?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let truncatedReason = cleanReason.flatMap { $0.isEmpty ? nil : String($0.prefix(18)) }
            sanitized.append(AISearchCandidate(
                kind: candidate.kind,
                queries: queries,
                reason: truncatedReason
            ))
            if sanitized.count >= maxCandidates { break }
        }

        let cleanSummary = decoded.summary?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let summary = cleanSummary.flatMap { $0.isEmpty ? nil : String($0.prefix(48)) }
        return AISearchExpansion(summary: summary, candidates: sanitized)
    }

    private static func extractJSONObject(from raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("```") {
            if let firstNewline = text.firstIndex(of: "\n") {
                text = String(text[text.index(after: firstNewline)...])
            }
            if let closingFence = text.range(of: "```", options: .backwards) {
                text = String(text[..<closingFence.lowerBound])
            }
            text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard let start = text.firstIndex(of: "{"),
              let end = text.lastIndex(of: "}") else {
            return text
        }
        return String(text[start...end])
    }
}
