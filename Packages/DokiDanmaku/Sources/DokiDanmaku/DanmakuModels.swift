import Foundation

/// Danmaku modes supported by the first TV release. Upstream numeric values are
/// mapped explicitly; unknown values are retained as `nil` so the UI can skip
/// them without pretending they are a supported mode.
public enum DanmakuMode: String, Codable, CaseIterable, Hashable, Sendable {
    case scroll
    case top
    case bottom

    public init?(upstreamRawValue: Int) {
        switch upstreamRawValue {
        case 1: self = .scroll
        case 4: self = .bottom
        case 5: self = .top
        default: return nil
        }
    }

    public var upstreamRawValue: Int {
        switch self {
        case .scroll: 1
        case .bottom: 4
        case .top: 5
        }
    }

    public var title: String {
        switch self {
        case .scroll: "滚动"
        case .top: "顶部"
        case .bottom: "底部"
        }
    }
}

/// The upstream comment pool a comment came from. dandanplay returns related
/// comments from several sites in one response; keeping the pool on each item
/// lets the UI show, filter and shift them independently without another
/// network request.
public struct DanmakuSource: RawRepresentable, Codable, Hashable, Sendable, Identifiable {
    public let rawValue: String

    public init(rawValue: String) { self.rawValue = rawValue }
    public init(_ rawValue: String) { self.rawValue = rawValue }

    public var id: String { rawValue }

    public static let dandanplay = DanmakuSource("dandanplay")
    public static let bilibili = DanmakuSource("bilibili")
    public static let acfun = DanmakuSource("acfun")
    public static let baha = DanmakuSource("baha")
    public static let tucao = DanmakuSource("tucao")
    public static let other = DanmakuSource("other")

    public static let known: [DanmakuSource] = [
        .dandanplay, .bilibili, .acfun, .baha, .tucao, .other,
    ]

    public var title: String {
        switch rawValue {
        case Self.dandanplay.rawValue: "弹弹play"
        case Self.bilibili.rawValue: "哔哩哔哩"
        case Self.acfun.rawValue: "AcFun"
        case Self.baha.rawValue: "巴哈姆特"
        case Self.tucao.rawValue: "吐槽"
        case Self.other.rawValue: "其他"
        default: rawValue
        }
    }

    public init(from decoder: any Decoder) throws {
        rawValue = try decoder.singleValueContainer().decode(String.self)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}

/// Per-source display settings. A new source defaults to enabled with no
/// shift, preserving the pre-source-splitting behaviour.
public struct DanmakuSourcePreference: Codable, Hashable, Sendable {
    public var enabled: Bool
    /// Positive means this source's comments appear later.
    public var offsetSeconds: Double

    public init(enabled: Bool = true, offsetSeconds: Double = 0) {
        self.enabled = enabled
        self.offsetSeconds = offsetSeconds
    }

    private enum CodingKeys: String, CodingKey {
        case enabled, offsetSeconds
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        offsetSeconds = try container.decodeIfPresent(Double.self, forKey: .offsetSeconds) ?? 0
    }

    public func normalized() -> DanmakuSourcePreference {
        var copy = self
        copy.offsetSeconds = offsetSeconds.isFinite
            ? min(max(offsetSeconds, -300), 300)
            : 0
        return copy
    }
}

/// Text conversion target for comments. The TV asks dandanplay to do this
/// server-side, so the cache key must include the target.
public enum DanmakuTextConversion: String, Codable, CaseIterable, Sendable {
    case original
    case simplified
    case traditional

    public var title: String {
        switch self {
        case .original: "原文"
        case .simplified: "简体"
        case .traditional: "繁体"
        }
    }

    public var chConvert: Int {
        switch self {
        case .original: 0
        case .simplified: 1
        case .traditional: 2
        }
    }
}

/// A normalized comment. IDs from the dandanplay API are int64 decimal strings;
/// they are never parsed through a JavaScript number or a Double.
public struct DanmakuItem: Identifiable, Codable, Hashable, Sendable {
    public let id: String
    public let timeSeconds: Double
    public let mode: DanmakuMode?
    public let colorRGB: UInt32
    public let text: String
    public let userHash: String?
    public let source: DanmakuSource

    public init?(
        id: String,
        timeSeconds: Double,
        mode: DanmakuMode?,
        colorRGB: UInt32,
        text: String,
        userHash: String? = nil,
        source: DanmakuSource = .dandanplay
    ) {
        let trimmedID = id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedID.isEmpty,
              trimmedID.allSatisfy(\.isNumber),
              trimmedID.count <= 20 else { return nil }
        guard timeSeconds.isFinite, timeSeconds >= 0, timeSeconds <= 7 * 24 * 3600 else {
            return nil
        }
        var normalizedText = text
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        // Control characters are invisible in a label but can still affect
        // layout or rendering. Drop them before the text becomes a comment.
        normalizedText = String(normalizedText.unicodeScalars.filter {
            !CharacterSet.controlCharacters.contains($0)
        })
        normalizedText = normalizedText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedText.isEmpty else { return nil }

        self.id = trimmedID
        self.timeSeconds = timeSeconds
        self.mode = mode
        self.colorRGB = min(colorRGB, 0xFF_FF_FF)
        self.text = String(normalizedText.prefix(180))
        self.userHash = userHash
        self.source = source
    }

    private enum CodingKeys: String, CodingKey {
        case id, timeSeconds, mode, colorRGB, text, userHash, source
    }

    /// Older cached rows have no source. Decode them as dandanplay so a
    /// preference written by an earlier build still loads.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let id = try container.decode(String.self, forKey: .id)
        let timeSeconds = try container.decode(Double.self, forKey: .timeSeconds)
        let mode = try container.decodeIfPresent(DanmakuMode.self, forKey: .mode)
        let color = try container.decode(UInt32.self, forKey: .colorRGB)
        let text = try container.decode(String.self, forKey: .text)
        let userHash = try container.decodeIfPresent(String.self, forKey: .userHash)
        let source = try container.decodeIfPresent(DanmakuSource.self, forKey: .source) ?? .dandanplay
        guard let item = DanmakuItem(
            id: id,
            timeSeconds: timeSeconds,
            mode: mode,
            colorRGB: color,
            text: text,
            userHash: userHash,
            source: source
        ) else {
            throw DecodingError.dataCorruptedError(
                forKey: .id,
                in: container,
                debugDescription: "Invalid danmaku item"
            )
        }
        self = item
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(timeSeconds, forKey: .timeSeconds)
        try container.encodeIfPresent(mode, forKey: .mode)
        try container.encode(colorRGB, forKey: .colorRGB)
        try container.encode(text, forKey: .text)
        try container.encodeIfPresent(userHash, forKey: .userHash)
        try container.encode(source, forKey: .source)
    }

    public var displayable: Bool {
        mode != nil
    }

    /// Display time relative to the video clip. A positive offset makes the
    /// comment appear later.
    public func displayTime(offsetSeconds: Double) -> Double {
        timeSeconds + offsetSeconds
    }

    /// Returns a copy shifted on the media timeline. Comments shifted before
    /// the start of the video are dropped instead of being moved to time zero.
    public func shifted(by seconds: Double) -> DanmakuItem? {
        guard seconds.isFinite else { return nil }
        let shifted = timeSeconds + seconds
        guard shifted.isFinite, shifted >= 0, shifted <= 7 * 24 * 3600 else { return nil }
        return DanmakuItem(copying: self, at: shifted)
    }

    /// Returns a copy with locally converted text without re-running full
    /// item sanitization.
    public func withText(_ newText: String) -> DanmakuItem {
        DanmakuItem(copying: self, at: timeSeconds, text: newText)
    }

    /// The source item is already validated and normalized. A time shift must
    /// not trim/filter every glyph in an entire comment library again.
    private init(copying item: DanmakuItem, at time: Double, text: String? = nil) {
        id = item.id; timeSeconds = time; mode = item.mode
        colorRGB = item.colorRGB; self.text = text ?? item.text
        userHash = item.userHash; source = item.source
    }
}

/// User-defined regular-expression block rule for danmaku filtering.
public struct DanmakuRegexRule: Codable, Hashable, Identifiable, Sendable {
    public let id: String
    public var name: String
    public var pattern: String
    public var enabled: Bool

    public init(id: String = UUID().uuidString, name: String, pattern: String, enabled: Bool = true) {
        self.id = id
        self.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        self.pattern = pattern
        self.enabled = enabled
    }

    public var isValidRegex: Bool {
        !pattern.isEmpty && (try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive])) != nil
    }

    public static func exportJSON(_ rules: [DanmakuRegexRule]) -> String? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(rules) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    public static func importJSON(_ text: String) throws -> [DanmakuRegexRule] {
        let data = Data(text.trimmingCharacters(in: .whitespacesAndNewlines).utf8)
        let decoded = try JSONDecoder().decode([DanmakuRegexRule].self, from: data)
        return decoded.compactMap { rule in
            let pattern = rule.pattern.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !pattern.isEmpty,
                  (try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive])) != nil else {
                return nil
            }
            let title = rule.name.isEmpty ? pattern : String(rule.name.prefix(40))
            return DanmakuRegexRule(id: rule.id.isEmpty ? UUID().uuidString : rule.id,
                                    name: title, pattern: String(pattern.prefix(120)), enabled: rule.enabled)
        }
    }
}

public struct DanmakuPreferences: Codable, Hashable, Sendable {
    public static let offsetRange: ClosedRange<Double> = -300...300

    public enum Density: String, Codable, CaseIterable, Sendable {
        case light
        case normal
        case dense

        public var title: String {
            switch self {
            case .light: "轻"
            case .normal: "适中"
            case .dense: "密"
            }
        }

        public var samplingRate: Double {
            switch self {
            case .light: 0.65
            case .normal: 1.0
            case .dense: 1.0
            }
        }

        public var maximumOnScreen: Int {
            switch self {
            case .light: 30
            case .normal: 80
            case .dense: 180
            }
        }
    }

    public enum LineSpacing: String, Codable, CaseIterable, Sendable {
        case compact
        case standard
        case relaxed

        public var title: String {
            switch self {
            case .compact: "紧凑"
            case .standard: "标准"
            case .relaxed: "宽松"
            }
        }

        /// Extra vertical padding added on top of glyph line height (in points).
        public var extraPadding: Double {
            switch self {
            case .compact: 2
            case .standard: 5
            case .relaxed: 10
            }
        }
    }

    public enum Preset: String, CaseIterable, Identifiable, Sendable {
        case clean
        case balanced
        case dense

        public var id: String { rawValue }

        public var title: String {
            switch self {
            case .clean: "清爽"
            case .balanced: "均衡（推荐）"
            case .dense: "密集弹幕墙"
            }
        }

        public var shortTitle: String {
            switch self {
            case .clean: "清爽"
            case .balanced: "均衡"
            case .dense: "密集"
            }
        }

        public var summary: String {
            switch self {
            case .clean: "上部 1/3 · 轻密度 · 宽松行距 · 去重"
            case .balanced: "上部 1/2 · 适中 · 标准行距 · 全量不丢"
            case .dense: "上部 2/3 · 密集 · 紧凑行距 · 允许重叠"
            }
        }
    }

    public enum Area: String, Codable, CaseIterable, Sendable {
        case quarter
        case topThird
        case half
        case twoThirds
        case full

        public var title: String {
            switch self {
            case .quarter: "上部 1/4"
            case .topThird: "上部 1/3"
            case .half: "上部 1/2"
            case .twoThirds: "上部 2/3"
            case .full: "全部画面"
            }
        }

        public var normalizedHeight: Double {
            switch self {
            case .quarter: 0.25
            case .topThird: 0.34
            case .half: 0.50
            case .twoThirds: 0.66
            case .full: 1.0
            }
        }
    }

    public enum Weight: String, Codable, CaseIterable, Sendable {
        case regular
        case medium
        case semibold
        case bold

        public var title: String {
            switch self {
            case .regular: "常规"
            case .medium: "中等"
            case .semibold: "半粗"
            case .bold: "粗体"
            }
        }
    }

    public var enabled: Bool
    public var density: Density
    public var fontScale: Double
    public var opacity: Double
    public var speedScale: Double
    public var strokeWidth: Double
    public var fontWeight: Weight
    public var showsColor: Bool
    public var area: Area
    public var offsetSeconds: Double
    public var showsScroll: Bool
    public var showsTop: Bool
    public var showsBottom: Bool
    public var textConversion: DanmakuTextConversion
    public var sourcePreferences: [String: DanmakuSourcePreference]
    public var blockedKeywords: [String]
    public var regexRules: [DanmakuRegexRule]
    public var deduplicateBurst: Bool
    public var allowOverlap: Bool
    public var lineSpacing: LineSpacing
    public var avoidsSubtitleArea: Bool

    public init(
        enabled: Bool = false,
        density: Density = .normal,
        fontScale: Double = 1.0,
        opacity: Double = 0.9,
        speedScale: Double = 1.0,
        strokeWidth: Double = 0.0,
        fontWeight: Weight = .semibold,
        showsColor: Bool = true,
        area: Area = .half,
        offsetSeconds: Double = 0,
        showsScroll: Bool = true,
        showsTop: Bool = true,
        showsBottom: Bool = true,
        textConversion: DanmakuTextConversion = .simplified,
        sourcePreferences: [String: DanmakuSourcePreference] = [:],
        blockedKeywords: [String] = [],
        regexRules: [DanmakuRegexRule] = [],
        deduplicateBurst: Bool = false,
        allowOverlap: Bool = false,
        lineSpacing: LineSpacing = .standard,
        avoidsSubtitleArea: Bool = true
    ) {
        self.enabled = enabled
        self.density = density
        self.fontScale = fontScale
        self.opacity = opacity
        self.speedScale = speedScale
        self.strokeWidth = strokeWidth
        self.fontWeight = fontWeight
        self.showsColor = showsColor
        self.area = area
        self.offsetSeconds = offsetSeconds
        self.showsScroll = showsScroll
        self.showsTop = showsTop
        self.showsBottom = showsBottom
        self.textConversion = textConversion
        self.sourcePreferences = sourcePreferences
        self.blockedKeywords = blockedKeywords
        self.regexRules = regexRules
        self.deduplicateBurst = deduplicateBurst
        self.allowOverlap = allowOverlap
        self.lineSpacing = lineSpacing
        self.avoidsSubtitleArea = avoidsSubtitleArea
    }

    private enum CodingKeys: String, CodingKey {
        case enabled, density, fontScale, opacity, speedScale, strokeWidth
        case fontWeight, showsColor, area, offsetSeconds, showsScroll, showsTop, showsBottom
        case textConversion, sourcePreferences, blockedKeywords, regexRules, deduplicateBurst, allowOverlap
        case lineSpacing, avoidsSubtitleArea
    }

    /// New presentation fields decode with defaults so preferences written by
    /// older builds keep working instead of resetting the whole object.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
        density = try container.decodeIfPresent(Density.self, forKey: .density) ?? .normal
        fontScale = try container.decodeIfPresent(Double.self, forKey: .fontScale) ?? 1.0
        opacity = try container.decodeIfPresent(Double.self, forKey: .opacity) ?? 0.9
        speedScale = try container.decodeIfPresent(Double.self, forKey: .speedScale) ?? 1.0
        strokeWidth = try container.decodeIfPresent(Double.self, forKey: .strokeWidth) ?? 0.0
        fontWeight = try container.decodeIfPresent(Weight.self, forKey: .fontWeight) ?? .semibold
        showsColor = try container.decodeIfPresent(Bool.self, forKey: .showsColor) ?? true
        area = try container.decodeIfPresent(Area.self, forKey: .area) ?? .half
        offsetSeconds = try container.decodeIfPresent(Double.self, forKey: .offsetSeconds) ?? 0
        showsScroll = try container.decodeIfPresent(Bool.self, forKey: .showsScroll) ?? true
        showsTop = try container.decodeIfPresent(Bool.self, forKey: .showsTop) ?? true
        showsBottom = try container.decodeIfPresent(Bool.self, forKey: .showsBottom) ?? true
        textConversion = try container.decodeIfPresent(DanmakuTextConversion.self, forKey: .textConversion) ?? .simplified
        sourcePreferences = try container.decodeIfPresent([String: DanmakuSourcePreference].self, forKey: .sourcePreferences) ?? [:]
        blockedKeywords = try container.decodeIfPresent([String].self, forKey: .blockedKeywords) ?? []
        regexRules = try container.decodeIfPresent([DanmakuRegexRule].self, forKey: .regexRules) ?? []
        deduplicateBurst = try container.decodeIfPresent(Bool.self, forKey: .deduplicateBurst) ?? false
        allowOverlap = try container.decodeIfPresent(Bool.self, forKey: .allowOverlap) ?? false
        lineSpacing = try container.decodeIfPresent(LineSpacing.self, forKey: .lineSpacing) ?? .standard
        avoidsSubtitleArea = try container.decodeIfPresent(Bool.self, forKey: .avoidsSubtitleArea) ?? true
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(enabled, forKey: .enabled)
        try container.encode(density, forKey: .density)
        try container.encode(fontScale, forKey: .fontScale)
        try container.encode(opacity, forKey: .opacity)
        try container.encode(speedScale, forKey: .speedScale)
        try container.encode(strokeWidth, forKey: .strokeWidth)
        try container.encode(fontWeight, forKey: .fontWeight)
        try container.encode(showsColor, forKey: .showsColor)
        try container.encode(area, forKey: .area)
        try container.encode(offsetSeconds, forKey: .offsetSeconds)
        try container.encode(showsScroll, forKey: .showsScroll)
        try container.encode(showsTop, forKey: .showsTop)
        try container.encode(showsBottom, forKey: .showsBottom)
        try container.encode(textConversion, forKey: .textConversion)
        try container.encode(sourcePreferences, forKey: .sourcePreferences)
        try container.encode(blockedKeywords, forKey: .blockedKeywords)
        try container.encode(regexRules, forKey: .regexRules)
        try container.encode(deduplicateBurst, forKey: .deduplicateBurst)
        try container.encode(allowOverlap, forKey: .allowOverlap)
        try container.encode(lineSpacing, forKey: .lineSpacing)
        try container.encode(avoidsSubtitleArea, forKey: .avoidsSubtitleArea)
    }

    public mutating func apply(preset: Preset) {
        switch preset {
        case .clean:
            area = .topThird
            density = .light
            lineSpacing = .relaxed
            allowOverlap = false
            deduplicateBurst = true
        case .balanced:
            area = .half
            density = .normal
            lineSpacing = .standard
            allowOverlap = false
            deduplicateBurst = false
        case .dense:
            area = .twoThirds
            density = .dense
            lineSpacing = .compact
            allowOverlap = true
            deduplicateBurst = false
        }
    }

    public var matchingPreset: Preset? {
        if area == .topThird && density == .light && lineSpacing == .relaxed && !allowOverlap && deduplicateBurst {
            return .clean
        }
        if area == .half && density == .normal && lineSpacing == .standard && !allowOverlap && !deduplicateBurst {
            return .balanced
        }
        if area == .twoThirds && density == .dense && lineSpacing == .compact && allowOverlap && !deduplicateBurst {
            return .dense
        }
        return nil
    }

    /// Clamps values loaded from an old device preference. Invalid floats are
    /// replaced rather than allowed to destabilize layout.
    public func normalized() -> DanmakuPreferences {
        var copy = self
        copy.fontScale = fontScale.isFinite ? min(max(fontScale, 0.7), 1.6) : 1
        copy.opacity = opacity.isFinite ? min(max(opacity, 0.25), 1) : 0.9
        copy.speedScale = speedScale.isFinite ? min(max(speedScale, 0.5), 2.0) : 1
        copy.strokeWidth = strokeWidth.isFinite ? min(max(strokeWidth, 0), 5) : 0
        copy.offsetSeconds = offsetSeconds.isFinite
            ? min(max(offsetSeconds, Self.offsetRange.lowerBound), Self.offsetRange.upperBound)
            : 0
        copy.sourcePreferences = sourcePreferences
            .filter { $0.key != "animeko" }
            .mapValues { $0.normalized() }
        var seen = Set<String>()
        copy.blockedKeywords = blockedKeywords.compactMap { raw in
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, seen.insert(trimmed.lowercased()).inserted else { return nil }
            return String(trimmed.prefix(60))
        }.prefix(40).map { $0 }
        var seenRegex = Set<String>()
        copy.regexRules = regexRules.compactMap { rule in
            let trimmed = rule.pattern.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, seenRegex.insert(trimmed).inserted else { return nil }
            return DanmakuRegexRule(id: rule.id, name: rule.name, pattern: String(trimmed.prefix(120)), enabled: rule.enabled)
        }.prefix(60).map { $0 }
        return copy
    }

    public func includes(_ mode: DanmakuMode) -> Bool {
        switch mode {
        case .scroll: showsScroll
        case .top: showsTop
        case .bottom: showsBottom
        }
    }

    public func sourcePreference(for source: DanmakuSource) -> DanmakuSourcePreference {
        sourcePreferences[source.rawValue]?.normalized() ?? DanmakuSourcePreference()
    }

    public func isSourceEnabled(_ source: DanmakuSource) -> Bool {
        sourcePreference(for: source).enabled
    }

    public func sourceOffsetSeconds(_ source: DanmakuSource) -> Double {
        sourcePreference(for: source).offsetSeconds
    }

    public mutating func setSourceEnabled(_ source: DanmakuSource, _ enabled: Bool) {
        var preference = sourcePreferences[source.rawValue] ?? DanmakuSourcePreference()
        preference.enabled = enabled
        sourcePreferences[source.rawValue] = preference
    }

    public mutating func setSourceOffset(_ source: DanmakuSource, _ seconds: Double) {
        var preference = sourcePreferences[source.rawValue] ?? DanmakuSourcePreference()
        preference.offsetSeconds = seconds
        sourcePreferences[source.rawValue] = preference
    }

    public func compiledRegexFilters() -> [NSRegularExpression] {
        regexRules.compactMap { rule in
            guard rule.enabled, !rule.pattern.isEmpty else { return nil }
            return try? NSRegularExpression(pattern: rule.pattern, options: [.caseInsensitive])
        }
    }

    public func isBlocked(_ text: String, compiledRegexes: [NSRegularExpression]? = nil) -> Bool {
        if blockedKeywords.contains(where: { keyword in
            !keyword.isEmpty && text.range(of: keyword, options: [.caseInsensitive, .diacriticInsensitive]) != nil
        }) {
            return true
        }
        let regexes = compiledRegexes ?? compiledRegexFilters()
        guard !regexes.isEmpty else { return false }
        let range = NSRange(text.startIndex..., in: text)
        return regexes.contains { $0.firstMatch(in: text, range: range) != nil }
    }
}
