import Foundation

/// TMDB `language` query values used for season/detail text.
/// Still image paths are language-agnostic; language still gates the cached
/// metadata record so a switch re-fetches instead of mixing stale text fields.
public enum TMDBLanguage: Sendable {
    /// Fallback when Locale has no usable language tag.
    public static let `default` = "zh-CN"

    public struct Option: Sendable, Hashable, Identifiable {
        public var id: String { code }
        public let code: String
        public let title: String
    }

    /// Settings list: follow-system is handled separately (empty override).
    public static let options: [Option] = [
        .init(code: "zh-CN", title: "简体中文"),
        .init(code: "zh-TW", title: "繁體中文"),
        .init(code: "ja-JP", title: "日本語"),
        .init(code: "en-US", title: "English")
    ]

    /// izuko `Locale.toTmdbLanguage`: `language-REGION`, bare `zh` → `zh-CN`.
    public static func fromLocale(_ locale: Locale = .current) -> String {
        let language = locale.language.languageCode?.identifier ?? "en"
        let region = locale.language.region?.identifier ?? locale.region?.identifier
        if let region, !region.isEmpty {
            return "\(language)-\(region)"
        }
        if language == "zh" { return "zh-CN" }
        return language
    }

    /// Normalize a stored override or API value. Empty → locale / default.
    public static func normalized(_ raw: String?, locale: Locale = .current) -> String {
        let value = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return preferred(locale: locale) }
        if options.contains(where: { $0.code == value }) { return value }
        let lower = value.lowercased()
        if lower.hasPrefix("zh") {
            if lower.contains("tw") || lower.contains("hk") || lower.contains("mo")
                || lower.contains("hant") { return "zh-TW" }
            return "zh-CN"
        }
        if lower == "ja" { return "ja-JP" }
        if lower == "en" { return "en-US" }
        // Pass through other tags (fr, de-DE, …) the way TMDB expects.
        return value
    }

    /// Explicit override wins; otherwise follow the system Locale (izuko).
    public static func preferred(override: String? = nil, locale: Locale = .current) -> String {
        if let override, !override.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return normalized(override, locale: locale)
        }
        return fromLocale(locale)
    }

    /// izuko `tvPrefersTmdbText`: localized title text is kept for non-Chinese UIs.
    public static func prefersLocalizedText(_ language: String) -> Bool {
        !language.lowercased().hasPrefix("zh")
    }
}
