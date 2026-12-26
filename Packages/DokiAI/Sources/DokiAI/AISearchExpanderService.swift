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

/// Turns nicknames, memes, pilgrimage locations, theme songs, quotes, Simplified Chinese
/// spellings of Japanese voice actors, studio slang, or plot descriptions into canonical
/// Bangumi lookup queries so Doki can ground every displayed result against real catalog
/// entries (zero hallucinated IDs).
public final class AISearchExpanderService: Sendable {
    public static let maxCandidates = 4
    public static let maxQueriesPerCandidate = 3
    public static let promptVersion = 2

    private let completeHandler: @Sendable (AICompletionRequest) async throws -> String

    public init(client: AIProviderClient = AIProviderClient()) {
        self.completeHandler = { request in
            var output = ""
            for try await event in client.streamCompletion(request) {
                try Task.checkCancellation()
                if case .textDelta(let delta) = event {
                    output += delta
                }
            }
            return output
        }
    }

    internal init(completeHandler: @escaping @Sendable (AICompletionRequest) async throws -> String) {
        self.completeHandler = completeHandler
    }

    public func expand(
        query: String,
        scope: String,
        profile: AIProviderProfile,
        apiKey: String?,
        thinkingEnabled: Bool = false,
        allowThinkingFallback: Bool = true
    ) async throws -> AISearchExpansion {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return AISearchExpansion(summary: nil, candidates: [])
        }

        let primary = try await runSingleExpansion(
            query: trimmed,
            scope: scope,
            profile: profile,
            apiKey: apiKey,
            thinkingEnabled: thinkingEnabled
        )

        guard primary.candidates.isEmpty,
              !thinkingEnabled,
              allowThinkingFallback,
              profile.currentModelDescriptor.supportsThinking else {
            return primary
        }

        try Task.checkCancellation()
        do {
            let fallback = try await runSingleExpansion(
                query: trimmed,
                scope: scope,
                profile: profile,
                apiKey: apiKey,
                thinkingEnabled: true
            )
            return fallback.candidates.isEmpty ? primary : fallback
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            return primary
        }
    }

    private func runSingleExpansion(
        query: String,
        scope: String,
        profile: AIProviderProfile,
        apiKey: String?,
        thinkingEnabled: Bool
    ) async throws -> AISearchExpansion {
        let request = AICompletionRequest(
            profile: profile,
            apiKey: apiKey,
            systemPrompt: Self.systemPrompt(scope: scope),
            messages: [
                AIChatInputMessage(
                    role: .user,
                    text: "搜索范围：\(scope)\n用户输入：\(query)"
                )
            ],
            thinkingEnabled: thinkingEnabled,
            tools: [],
            webSearchEnabled: false
        )

        let output = try await completeHandler(request)
        return try Self.parseExpansion(from: output)
    }

    public static func systemPrompt(scope: String) -> String {
        """
        你是 Doki 动漫客户端的语义搜索联想器。用户在动漫 App 搜索框里输入内容，你的职责是先站在日本动画与 ACG 语境下理解其含义或关联，再映射为可在 Bangumi 检索的规范日文原名、官方中文名或英文名。
        规则：
        1. 只输出一个合法 JSON 对象，禁止输出任何 Markdown 解释、前后缀或额外文字。
        2. JSON 格式：
           {"summary":"简短一句话点出关联（<=32字，例如「小豆岛」→《擅长捉弄的高木同学》主要取景地）","candidates":[{"kind":"voice_actor|studio|subject|staff|character","queries":["日文原名或最标准检索词","常用中文名"],"reason":"<=12字标签，如「圣地巡礼」「知名昵称」"}]}
        3. 默认从二次元/动画语境积极联想：即使用户输入看起来像现实地名、歌名、食物、台词或日常词，也先思考它最知名的动画关联，再给出按相关度排序的 1-\(maxCandidates) 个真实候选；客户端会逐条去 Bangumi 实名核验，因此不必过度保守，仅当输入完全是无意义乱码或与 ACG 毫无关联时才返回空 candidates。
        4. 覆盖以下全部检索意图：
           - 圣地巡礼 / 取景地 / 现实原型地名：如「小豆岛」→《擅长捉弄的高木同学》（からかい上手の高木さん）、「镰仓 / 江之岛」→《灌篮高手》《青春猪头少年》《孤独摇滚！》、「飞驒高山」→《冰菓》《你的名字。》。
           - 番剧外号 / 简称 / 圈内梗 / 名台词 / 剧情描述：如「京吹」「大春物」「白学」「团长你在干什么啊」「精灵活了一千年打完魔王去旅行」→ 输出对应动画的官方中文名与日文原名。
           - 主题曲 / OP / ED / 插曲 / 乐队歌手：如「红莲华」→《鬼灭之刃》、「アイドル」→《我推的孩子》、「纽带乐队 / 结束了乐队」→《孤独摇滚！》。
           - 声优、制作人员、原作者与角色：queries 第一项优先给准确的日文原名（例如「花澤香菜」「高橋李依」「早見沙織」「松岡禎丞」「種﨑敦美」「新海誠」「山本崇一朗」「御坂美琴」），第二项给常见中文名；角色外号或冷门角色可同时附带其出处番剧。
           - 动画厂牌：queries 优先给官方常用名/英文名（例如「ufotable」「京都アニメーション」「WIT STUDIO」「BONES」「Science SARU」「SHAFT」「J.C.STAFF」）。
        5. 当搜索范围为单一类型（非 all）时，优先返回该类型的候选；最多返回 \(maxCandidates) 个候选，并在 reason 中简洁标明关联类型（如「取景地」「圣地巡礼」「主题曲」「知名昵称」「代表作」）。
        6. 当前搜索范围提示：\(scope)。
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
