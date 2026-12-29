import Foundation
import CryptoKit

// MARK: - Translation Domain Models

public enum AITranslationEntityType: String, Codable, Sendable, Hashable {
    case subjectSynopsis = "subject_synopsis"
    case subjectTagline = "subject_tagline"
    case episodeMeta = "episode_meta"
    case characterBio = "character_bio"
    case personBio = "person_bio"
    case studioBio = "studio_bio"

    public var promptContextLabel: String {
        switch self {
        case .subjectSynopsis: "动画作品剧情简介"
        case .subjectTagline: "动画作品宣传标语"
        case .episodeMeta: "动画单集标题与简介"
        case .characterBio: "动漫角色档案简介"
        case .personBio: "日本声优或动画制作人员档案简介"
        case .studioBio: "动画制作公司/厂牌导语与社史档案"
        }
    }
}

public struct AITranslationGlossaryEntry: Sendable, Equatable, Hashable {
    public let source: String
    public let target: String

    public init(source: String, target: String) {
        self.source = source.trimmingCharacters(in: .whitespacesAndNewlines)
        self.target = target.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

public struct AITranslationEpisodeInput: Sendable, Equatable, Hashable {
    public let id: String
    public let numberLabel: String
    public let title: String
    public let synopsis: String?

    public init(id: String, numberLabel: String, title: String, synopsis: String? = nil) {
        self.id = id
        self.numberLabel = numberLabel
        self.title = title
        self.synopsis = synopsis
    }
}

public struct AITranslationEpisodeResult: Codable, Sendable, Equatable, Hashable {
    public let id: String
    public let title: String
    public let synopsis: String?

    public init(id: String, title: String, synopsis: String? = nil) {
        self.id = id
        self.title = title
        self.synopsis = synopsis
    }
}

// MARK: - Language Detection & Deterministic Content Hashing

/// Lightweight Unicode scalar detector ensuring native Chinese metadata pages
/// show ZERO redundant translation controls, while Japanese kana or foreign-only
/// prose reliably reveals the inline translation pill.
public enum AITranslationLanguageDetector {
    /// Returns `true` when `text` contains Japanese kana or predominantly foreign
    /// (non-Chinese) prose worth translating into Simplified Chinese.
    public static func needsTranslation(
        _ raw: String,
        shortTitleMode: Bool = false,
        allowSingleEnglishWord: Bool = false
    ) -> Bool {
        let text = stripURLs(raw).trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count >= 2 else { return false }

        var kanaCount = 0
        var hanCount = 0
        var latinCount = 0
        var otherForeignLetters = 0

        for scalar in text.unicodeScalars {
            let v = scalar.value
            // Exclude Katakana Middle Dot (U+30FB `・`) and Katakana-Hiragana Double Hyphen (U+30A0 `゠`),
            // which are widely used in Chinese anime titles/character names (e.g. `艾伦・耶格尔`).
            if v == 0x30FB || v == 0x30A0 {
                continue
            }
            // Hiragana (3040-309F), Katakana (30A1-30FF except 30FB), Katakana Phonetic Extensions (31F0-31FF),
            // Halfwidth Katakana (FF66-FF9F).
            if (0x3040...0x309F).contains(v)
                || (0x30A1...0x30FF).contains(v)
                || (0x31F0...0x31FF).contains(v)
                || (0xFF66...0xFF9F).contains(v) {
                kanaCount += 1
            } else if (0x4E00...0x9FFF).contains(v) || (0x3400...0x4DBF).contains(v) {
                hanCount += 1
            } else if (0x0041...0x005A).contains(v)
                || (0x0061...0x007A).contains(v)
                || ((0x00C0...0x024F).contains(v) && v != 0x00D7 && v != 0x00F7) {
                latinCount += 1
            } else if (0xAC00...0xD7AF).contains(v) || (0x0400...0x04FF).contains(v) {
                // Hangul / Cyrillic
                otherForeignLetters += 1
            }
        }

        // Japanese kana check:
        // - For short episode titles/taglines, even 1 kana character (e.g. "の", "旅立ちの日") indicates Japanese.
        // - For longer bios/synopses, avoid false triggers when a Chinese bio quotes a single kana character
        //   unless kana ratio is meaningful (>= 4 kana or kana >= 8% of CJK chars).
        if shortTitleMode {
            if kanaCount >= 1 { return true }
            if otherForeignLetters >= 2 && hanCount == 0 { return true }
            // Pure foreign multi-word episode title (e.g. "The End", "The Journey's End")
            if hanCount == 0 && latinCount >= 6 && text.contains(" ") { return true }
            // Single-word English episode titles/taglines such as "Prologue" or "Finale"
            // still deserve translation when explicitly enabled; proper-name aliases
            // (e.g. "Frieren") and acronyms (OP/ED) are left untouched.
            if allowSingleEnglishWord {
                let trimmedLower = text.lowercased()
                let commonAcronyms: Set<String> = ["op", "ed", "ova", "oad", "sp", "pv", "cm", "tv", "bd", "dvd", "ncop", "nced"]
                if hanCount == 0, otherForeignLetters == 0, !text.contains(" "),
                   latinCount >= 4, !commonAcronyms.contains(trimmedLower) {
                    return true
                }
            }
            return false
        }

        if kanaCount >= 4 {
            let totalCJK = max(1, kanaCount + hanCount)
            // If a long Chinese article only mentions a Japanese title in parentheses once,
            // kana share is tiny (< 5%); real Japanese prose typically has 25%–70% kana.
            if Double(kanaCount) / Double(totalCJK) >= 0.08 || hanCount < 20 {
                return true
            }
        } else if kanaCount >= 2 && hanCount < 12 {
            return true
        }

        if otherForeignLetters >= 6 && hanCount < 10 {
            return true
        }

        // English/foreign-only bio, tagline, or synopsis with minimal Chinese characters
        if latinCount >= 18 && latinCount > (hanCount * 3) {
            return true
        }

        return false
    }

    public static func sourceHash(for text: String) -> String {
        let normalized = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let digest = SHA256.hash(data: Data(normalized.utf8))
        return digest.prefix(12).map { String(format: "%02x", $0) }.joined()
    }

    private static func stripURLs(_ text: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: #"https?://\S+"#, options: [.caseInsensitive]) else {
            return text
        }
        return regex.stringByReplacingMatches(
            in: text,
            range: NSRange(text.startIndex..<text.endIndex, in: text),
            withTemplate: ""
        )
    }
}

// MARK: - Fast, Glossary-Grounded Metadata Translation Service

/// Translates anime metadata text (synopses, batch season episodes, character/VA/staff
/// bios, and studio profiles) into fluent Simplified Chinese with Bangumi glossary
/// grounding and `thinkingEnabled: false` for fast, ultra-low-cost execution.
public final class AITranslationService: Sendable {
    public static let maxEpisodesPerBatch = 24

    private let client: AIProviderClient

    public init(client: AIProviderClient = AIProviderClient()) {
        self.client = client
    }

    /// Translates a single metadata text block (synopsis, tagline, character/person bio, or studio bio).
    public func translateText(
        _ sourceText: String,
        entityType: AITranslationEntityType,
        glossary: [AITranslationGlossaryEntry] = [],
        profile: AIProviderProfile,
        apiKey: String?
    ) async throws -> String {
        let trimmed = sourceText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        // Guard against excessively long raw bios hitting provider output token limits mid-sentence.
        let boundedInput = trimmed.count > 12_000 ? String(trimmed.prefix(12_000)) : trimmed

        let systemPrompt = buildSingleTextSystemPrompt(entityType: entityType, glossary: glossary)
        let request = AICompletionRequest(
            profile: profile,
            apiKey: apiKey,
            systemPrompt: systemPrompt,
            messages: [AIChatInputMessage(role: .user, text: boundedInput)],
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
        let cleaned = Self.cleanSingleTranslationOutput(output)
        guard !cleaned.isEmpty else {
            throw AIError.emptyResponse
        }
        return cleaned
    }

    /// Batch-translates an entire season of episode titles & optional synopses in a single
    /// structured JSON request per chunk (up to 24 episodes/request).
    /// Invokes `onChunkCompleted` after each chunk so callers can persist partial progress even if a later chunk fails.
    public func translateEpisodesBatch(
        _ episodes: [AITranslationEpisodeInput],
        subjectTitle: String,
        glossary: [AITranslationGlossaryEntry] = [],
        profile: AIProviderProfile,
        apiKey: String?,
        onChunkCompleted: (@Sendable ([String: AITranslationEpisodeResult]) async -> Void)? = nil
    ) async throws -> [String: AITranslationEpisodeResult] {
        guard !episodes.isEmpty else { return [:] }
        var combined: [String: AITranslationEpisodeResult] = [:]

        var offset = 0
        while offset < episodes.count {
            try Task.checkCancellation()
            let chunk = Array(episodes[offset..<min(offset + Self.maxEpisodesPerBatch, episodes.count)])
            offset += chunk.count
            let expectedIDs = Set(chunk.map(\.id))

            let payloadItems: [[String: Any]] = chunk.map { ep in
                var dict: [String: Any] = [
                    "id": ep.id,
                    "ep": ep.numberLabel,
                    "title": ep.title
                ]
                if let syn = ep.synopsis?.trimmingCharacters(in: .whitespacesAndNewlines), !syn.isEmpty {
                    dict["synopsis"] = syn
                }
                return dict
            }
            let inputData = try JSONSerialization.data(withJSONObject: payloadItems)
            let inputJSON = String(decoding: inputData, as: UTF8.self)

            let systemPrompt = buildBatchEpisodeSystemPrompt(subjectTitle: subjectTitle, glossary: glossary)
            let request = AICompletionRequest(
                profile: profile,
                apiKey: apiKey,
                systemPrompt: systemPrompt,
                messages: [AIChatInputMessage(role: .user, text: inputJSON)],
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

            let parsed = try Self.parseEpisodeBatchResponse(output)
            var chunkMap: [String: AITranslationEpisodeResult] = [:]
            for item in parsed {
                let cleanTitle = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
                let cleanSynopsis = item.synopsis?.trimmingCharacters(in: .whitespacesAndNewlines)
                guard expectedIDs.contains(item.id),
                      (!cleanTitle.isEmpty || (cleanSynopsis?.isEmpty == false)) else {
                    continue
                }
                let normalized = AITranslationEpisodeResult(
                    id: item.id,
                    title: cleanTitle,
                    synopsis: (cleanSynopsis?.isEmpty == false) ? cleanSynopsis : nil
                )
                chunkMap[item.id] = normalized
                combined[item.id] = normalized
            }
            guard !chunkMap.isEmpty else {
                throw AIError.decodingFailed("批量分集译文 ID 失配：未能匹配当前批次分集。")
            }
            if let onChunkCompleted {
                await onChunkCompleted(chunkMap)
            }
        }

        guard !combined.isEmpty else {
            throw AIError.decodingFailed("未能解析有效的批量分集译文结果。")
        }
        return combined
    }

    // MARK: - Prompt Builders

    private func buildSingleTextSystemPrompt(
        entityType: AITranslationEntityType,
        glossary: [AITranslationGlossaryEntry]
    ) -> String {
        var lines = [
            "你是资深二次元动画资料本地化译者，请将以下「\(entityType.promptContextLabel)」准确、自然、流畅地翻译为简体中文。",
            "要求：",
            "1. 保留原文段落换行与条目结构，不要添加译者注、引号或「以下是译文：」等前后缀。",
            "2. 人名、作品名、声优名、厂牌名与动画术语采用中文二次元社区通行译法。",
            "3. 若原文中已包含部分中文内容，保持自然衔接并完整输出中文译文。"
        ]
        let validGlossary = glossary.filter { !$0.source.isEmpty && !$0.target.isEmpty && $0.source != $0.target }
        if !validGlossary.isEmpty {
            let pairs = validGlossary.prefix(28).map { "\($0.source) → \($0.target)" }.joined(separator: "；")
            lines.append("【专有名词对照表（必须严格遵循）】\(pairs)")
        }
        return lines.joined(separator: "\n")
    }

    private func buildBatchEpisodeSystemPrompt(
        subjectTitle: String,
        glossary: [AITranslationGlossaryEntry]
    ) -> String {
        var lines = [
            "你是资深二次元动画字幕组与资料库译者，请批量将动画《\(subjectTitle)》的日文/外文分集标题与单集简介翻译为地道、简洁的简体中文。",
            "输出格式铁律：",
            "1. 仅输出纯 JSON 数组，不要输出任何 Markdown 解释文字。",
            "2. 数组每项严格保留原始 `id`，格式为：`[{\"id\":\"...\",\"title\":\"中文标题\",\"synopsis\":\"中文简介(原输入无 synopsis 则省略或传 null)\"}]`。",
            "3. 分集标题需信达雅、贴合动画语境，切勿漏翻或串号。"
        ]
        let validGlossary = glossary.filter { !$0.source.isEmpty && !$0.target.isEmpty && $0.source != $0.target }
        if !validGlossary.isEmpty {
            let pairs = validGlossary.prefix(28).map { "\($0.source) → \($0.target)" }.joined(separator: "；")
            lines.append("【专有名词对照表（必须严格遵循）】\(pairs)")
        }
        return lines.joined(separator: "\n")
    }

    // MARK: - Output Parsers

    public static func cleanSingleTranslationOutput(_ raw: String) -> String {
        var text = AIInlineThinkTagSplitter.stripThinkTags(raw)
        if text.hasPrefix("```") {
            let lines = text.components(separatedBy: "\n")
            if lines.count >= 3 && lines.last?.trimmingCharacters(in: .whitespacesAndNewlines) == "```" {
                text = lines.dropFirst().dropLast().joined(separator: "\n")
            }
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func parseEpisodeBatchResponse(_ raw: String) throws -> [AITranslationEpisodeResult] {
        let strippedRaw = AIInlineThinkTagSplitter.stripThinkTags(raw)
        let fencedBlocks = extractMarkdownCodeFences(strippedRaw)
        var candidates: [String] = []
        var seen = Set<String>()
        func appendCandidates(from source: String) {
            for candidate in extractJSONArrayCandidates(from: source) where seen.insert(candidate).inserted {
                candidates.append(candidate)
            }
        }
        // Prefer explicitly tagged ```json blocks first, then other fenced blocks, then raw text.
        for block in fencedBlocks where block.isJSONTagged {
            appendCandidates(from: block.content)
        }
        for block in fencedBlocks where !block.isJSONTagged {
            appendCandidates(from: block.content)
        }
        appendCandidates(from: strippedRaw.trimmingCharacters(in: .whitespacesAndNewlines))

        for candidate in candidates {
            guard let data = candidate.data(using: .utf8),
                  let array = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
                continue
            }
            var decoded: [AITranslationEpisodeResult] = []
            for item in array {
                let idValue: String?
                if let str = item["id"] as? String {
                    idValue = str
                } else if let num = item["id"] as? NSNumber {
                    idValue = num.stringValue
                } else {
                    idValue = nil
                }
                guard let id = idValue?.trimmingCharacters(in: .whitespacesAndNewlines), !id.isEmpty else {
                    continue
                }
                let title = (item["title"] as? String) ?? ""
                let synopsis = item["synopsis"] as? String
                decoded.append(AITranslationEpisodeResult(id: id, title: title, synopsis: synopsis))
            }
            if !decoded.isEmpty {
                return decoded
            }
        }

        throw AIError.decodingFailed("批量分集译文 JSON 解析失败：未找到有效 JSON 数组。")
    }

    private static func extractMarkdownCodeFences(_ raw: String) -> [(isJSONTagged: Bool, content: String)] {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let regex = try? NSRegularExpression(pattern: #"```([a-zA-Z0-9_-]*)[ \t]*\r?\n([\s\S]*?)```"#, options: []) else {
            return []
        }
        let range = NSRange(trimmed.startIndex..<trimmed.endIndex, in: trimmed)
        var blocks: [(Bool, String)] = []
        for match in regex.matches(in: trimmed, range: range) {
            let lang: String
            if let langRange = Range(match.range(at: 1), in: trimmed) {
                lang = String(trimmed[langRange]).lowercased()
            } else {
                lang = ""
            }
            if let bodyRange = Range(match.range(at: 2), in: trimmed) {
                let body = String(trimmed[bodyRange]).trimmingCharacters(in: .whitespacesAndNewlines)
                if !body.isEmpty {
                    blocks.append((lang == "json", body))
                }
            }
        }
        return blocks
    }

    private static func extractJSONArrayCandidates(from text: String) -> [String] {
        var results: [String] = []
        if text.hasPrefix("[") && text.hasSuffix("]") {
            results.append(text)
        }
        // Scan balanced top-level `[ ... ]` blocks respecting JSON string literals.
        var inString = false
        var escaped = false
        var depth = 0
        var startIdx: String.Index?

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
            } else {
                if ch == "\"" {
                    inString = true
                } else if ch == "[" {
                    if depth == 0 { startIdx = idx }
                    depth += 1
                } else if ch == "]" && depth > 0 {
                    depth -= 1
                    if depth == 0, let s = startIdx {
                        let slice = String(text[s...idx])
                        if !results.contains(slice) {
                            results.append(slice)
                        }
                        startIdx = nil
                    }
                }
            }
            idx = text.index(after: idx)
        }
        return results
    }
}
