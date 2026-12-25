import Foundation

/// Lightweight script and quality heuristics for Bangumi ↔ TMDB metadata blending.
///
/// Hiragana / katakana mark Japanese body text (Kanji alone is ambiguous).
/// “Chinese” here means Han characters without kana — enough to prefer a
/// TMDB zh overview over a Japanese Bangumi summary in a Chinese UI.
public enum SynopsisText: Sendable {
    /// Hiragana, katakana (incl. half-width), and prolonged sound mark.
    private static let japaneseKana =
        #"[\u3040-\u309F\u30A0-\u30FF\u31F0-\u31FF\uFF66-\uFF9D\u30FC]"#
    /// CJK unified / extension-A / compatibility ideographs (no kana).
    private static let hanIdeograph =
        #"[\u3400-\u4DBF\u4E00-\u9FFF\uF900-\uFAFF]"#
    private static let genericEpisodeTitlePattern =
        #"^(?:第\s*\d+(?:\.\d+)?\s*[话話集回幕章節节]|(?:ep|episode|#)\s*\.?\s*\d+(?:\.\d+)?|\d+(?:\.\d+)?)$"#
    private static let creditRoleTokens: Set<String> = [
        "脚本", "剧本", "劇本", "分镜", "分鏡", "演出", "作画监督", "作畫監督", "作画監督",
        "总作画监督", "總作畫監督", "総作画監督", "作监", "作監", "原画", "原畫",
        "美术监督", "美術監督", "摄影监督", "攝影監督", "撮影監督", "音响监督", "音響監督",
        "色彩设计", "色彩設計", "制作进行", "制作進行", "监制", "監製", "导演", "導演",
        "监督", "監督", "系列构成", "系列構成", "シリーズ構成", "构成", "構成",
        "絵コンテ", "コンテ", "シナリオ", "総作監", "作画", "美術", "撮影", "音響",
        "script", "storyboard", "director", "episode director", "animation director",
        "chief animation director", "screenplay", "writer", "staff"
    ]

    public static func looksJapanese(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        return trimmed.range(of: japaneseKana, options: .regularExpression) != nil
    }

    public static func looksChinese(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        if looksJapanese(trimmed) { return false }
        return trimmed.range(of: hanIdeograph, options: .regularExpression) != nil
    }

    /// Ratio-aware Japanese check: allows Chinese synopses that quote an occasional
    /// Japanese katakana word while still catching Japanese prose and short titles.
    public static func isPredominantlyJapanese(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let counts = scriptCounts(trimmed)
        guard counts.kana > 0 else { return false }
        if counts.han == 0 { return true }
        if counts.han < 8 { return true }
        return Double(counts.kana) / Double(counts.kana + counts.han) >= 0.24
    }

    /// Ratio-aware Chinese check: Han characters present and not predominantly Japanese.
    public static func isPredominantlyChinese(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let counts = scriptCounts(trimmed)
        return counts.han >= 1 && !isPredominantlyJapanese(trimmed)
    }

    /// Detects Bangumi episode descriptions that only list production staff credits
    /// (e.g. `脚本：xxx\n分镜：xxx\n演出：xxx`) without actual episode synopsis text.
    public static func looksLikeCreditsOnly(_ text: String) -> Bool {
        let lines = text
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !lines.isEmpty else { return false }
        var creditLines = 0
        var nonCreditLength = 0
        for line in lines {
            if isCreditLine(line) {
                creditLines += 1
            } else {
                nonCreditLength += line.count
            }
        }
        if creditLines == lines.count { return true }
        return creditLines >= 2 && nonCreditLength < 8
    }

    /// Generic numbered placeholders such as `第 1 话`, `第1集`, `EP 1`, `Episode 1`.
    public static func isGenericEpisodeTitle(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return true }
        return trimmed.range(
            of: genericEpisodeTitlePattern,
            options: [.regularExpression, .caseInsensitive]
        ) != nil
    }

    /// Chinese-first synopsis selection across Bangumi and TMDB:
    /// 1. Real Chinese Bangumi stays primary (most specific to the subject/season).
    /// 2. Empty / placeholder or non-Chinese Bangumi (e.g. Japanese / English) prefers
    ///    Chinese TMDB text: season- or movie-specific overview first, then whole-show
    ///    overview, then any caller-supplied fallback overview.
    /// 3. Falls back to Bangumi original text (including Japanese) when neither side
    ///    provides Chinese (or any non-empty TMDB text if Bangumi is empty).
    public static func preferred(
        bangumi: String,
        tmdb: String?,
        chineseSeason: String? = nil,
        showOverview: String? = nil
    ) -> String {
        let bgm = bangumi.trimmingCharacters(in: .whitespacesAndNewlines)
        let nonEmpty: (String?) -> String? = { value in
            guard let text = value?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
                return nil
            }
            return text
        }
        let candidates = [nonEmpty(chineseSeason), nonEmpty(showOverview), nonEmpty(tmdb)].compactMap { $0 }

        if bgm.isEmpty || bgm == "暂无简介" {
            return candidates.first(where: isPredominantlyChinese) ?? candidates.first ?? bgm
        }
        if isPredominantlyChinese(bgm) {
            return bgm
        }
        if let zh = candidates.first(where: isPredominantlyChinese) {
            return zh
        }
        return bgm
    }

    /// Complementary episode synopsis selection between Bangumi (`desc`) and TMDB (`overview`):
    /// uses whichever side provides better Chinese plot text and falls back mutually.
    public static func preferredEpisodeSynopsis(
        bangumi: String,
        tmdb: String?
    ) -> String {
        let rawBGM = bangumi.trimmingCharacters(in: .whitespacesAndNewlines)
        let bgm = (rawBGM == "暂无简介" || rawBGM == "暂无本集简介") ? "" : rawBGM
        let tmdbText = tmdb?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        if bgm.isEmpty { return tmdbText }
        if tmdbText.isEmpty { return bgm }

        let bgmCredits = looksLikeCreditsOnly(bgm)
        let tmdbCredits = looksLikeCreditsOnly(tmdbText)
        let bgmChinese = isPredominantlyChinese(bgm) && !bgmCredits
        let tmdbChinese = isPredominantlyChinese(tmdbText) && !tmdbCredits

        if !bgmChinese && tmdbChinese {
            return tmdbText
        }
        if bgmChinese && !tmdbChinese {
            return bgm
        }
        if bgmChinese && tmdbChinese {
            if bgm.count <= 12 && tmdbText.count >= 20 && tmdbText.count >= bgm.count * 2 {
                return tmdbText
            }
            return bgm
        }
        if bgmCredits && !tmdbCredits {
            return tmdbText
        }
        return bgm
    }

    /// Complementary episode title selection between Bangumi (`name_cn`/`name`) and TMDB (`name`):
    /// prefers real Chinese titles over generic placeholders (`第 1 话`/`第 1 集`) or raw Japanese/English,
    /// while never downgrading a real Bangumi title to a generic TMDB placeholder.
    public static func preferredEpisodeTitle(
        bangumi: String,
        tmdb: String?
    ) -> String {
        let bgm = bangumi.trimmingCharacters(in: .whitespacesAndNewlines)
        let tmdbText = tmdb?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        if bgm.isEmpty { return tmdbText }
        if tmdbText.isEmpty || isGenericEpisodeTitle(tmdbText) { return bgm }
        if isGenericEpisodeTitle(bgm) { return tmdbText }

        let bgmChinese = isPredominantlyChinese(bgm)
        let tmdbChinese = isPredominantlyChinese(tmdbText)
        if !bgmChinese && tmdbChinese {
            return tmdbText
        }
        return bgm
    }

    private static func scriptCounts(_ text: String) -> (han: Int, kana: Int) {
        var han = 0
        var kana = 0
        for scalar in text.unicodeScalars {
            let v = scalar.value
            if (0x3040...0x309F).contains(v)
                || (0x30A0...0x30FF).contains(v)
                || (0x31F0...0x31FF).contains(v)
                || (0xFF66...0xFF9D).contains(v)
                || v == 0x30FC {
                kana += 1
            } else if (0x3400...0x4DBF).contains(v)
                || (0x4E00...0x9FFF).contains(v)
                || (0xF900...0xFAFF).contains(v) {
                han += 1
            }
        }
        return (han, kana)
    }

    private static func isCreditLine(_ line: String) -> Bool {
        let separators: [Character] = ["：", ":", "／"]
        guard let splitIndex = line.firstIndex(where: { separators.contains($0) }) else {
            return false
        }
        let rawLabel = line[..<splitIndex].trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rawLabel.isEmpty, rawLabel.count <= 28 else { return false }
        let parts = rawLabel
            .replacingOccurrences(of: "・", with: "/")
            .replacingOccurrences(of: "、", with: "/")
            .replacingOccurrences(of: "&", with: "/")
            .replacingOccurrences(of: "＆", with: "/")
            .split(separator: "/")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            .filter { !$0.isEmpty }
        guard !parts.isEmpty else { return false }
        return parts.allSatisfy { creditRoleTokens.contains($0) }
    }
}
