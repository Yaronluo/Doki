import Foundation

/// Per-subject override for how OP/ED skipping behaves on a specific anime,
/// synced across devices via `subject_track`.
public enum SubjectSkipPolicy: String, Codable, Hashable, Sendable, CaseIterable {
    case inheritGlobal
    case autoCountdown
    case manualOnly
    case manualDurationOnly
    case disabled

    public var title: String {
        switch self {
        case .inheritGlobal: "跟随全局"
        case .autoCountdown: "自动跳过（倒计时）"
        case .manualOnly: "仅显示按钮手动点"
        case .manualDurationOnly: "忽略自动识别（仅手动快进）"
        case .disabled: "本番不跳过"
        }
    }
}

/// Per-subject OP/ED skip settings synced across devices via `subject_track`.
/// Only stores cross-episode invariants (policy override, stream time offset, and
/// relative OP/ED duration) rather than fixed absolute timestamps, because OP/ED
/// positions can shift per episode due to cold opens or post-credits scenes.
public struct SubjectSkipPreference: Codable, Sendable, Equatable, Hashable {
    public static let presetSkipDurations: [Int] = [60, 75, 90, 105, 120]

    /// Per-subject policy override (`nil` or `.inheritGlobal` follows global `PlaybackPreferences`).
    public var policy: SubjectSkipPolicy?
    /// Per-subject signed time offset in seconds (`-30...30`) applied to community/danmaku
    /// per-episode segments to compensate for constant stream pre-roll or cut drift.
    public var offsetSeconds: Double?
    /// Custom relative OP/ED jump duration in seconds (`15...180`, e.g. 60/75/90/105/120).
    /// Works accurately whether an episode's OP/ED appears at the start or middle.
    public var introDurationSeconds: Int?
    public var updatedAt: Date

    public init(
        policy: SubjectSkipPolicy? = nil,
        offsetSeconds: Double? = nil,
        introDurationSeconds: Int? = nil,
        updatedAt: Date = .now
    ) {
        self.policy = policy == .inheritGlobal ? nil : policy
        self.offsetSeconds = offsetSeconds
        self.introDurationSeconds = introDurationSeconds
        self.updatedAt = updatedAt
    }

    private enum CodingKeys: String, CodingKey {
        case policy, offsetSeconds, introDurationSeconds, updatedAt
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let decodedPolicy = try c.decodeIfPresent(SubjectSkipPolicy.self, forKey: .policy)
        policy = decodedPolicy == .inheritGlobal ? nil : decodedPolicy
        offsetSeconds = try c.decodeIfPresent(Double.self, forKey: .offsetSeconds)
        introDurationSeconds = try c.decodeIfPresent(Int.self, forKey: .introDurationSeconds)
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? .now
    }

    public var effectivePolicy: SubjectSkipPolicy {
        policy ?? .inheritGlobal
    }

    public var effectiveOffsetSeconds: Double {
        guard let o = offsetSeconds, o.isFinite else { return 0 }
        let clamped = min(max(o, -30), 30).rounded()
        return abs(clamped) >= 1 ? clamped : 0
    }

    public var hasOffset: Bool {
        abs(effectiveOffsetSeconds) >= 1
    }

    public var isEmpty: Bool {
        effectivePolicy == .inheritGlobal
            && !hasOffset
            && introDurationSeconds == nil
    }

    public func normalized() -> SubjectSkipPreference {
        var copy = self
        if copy.policy == .inheritGlobal {
            copy.policy = nil
        }
        if let o = copy.offsetSeconds, o.isFinite {
            let clamped = min(max(o, -30), 30).rounded()
            copy.offsetSeconds = abs(clamped) >= 1 ? clamped : nil
        } else {
            copy.offsetSeconds = nil
        }
        if let d = copy.introDurationSeconds {
            copy.introDurationSeconds = d > 0 ? min(max(d, 15), 180) : nil
        }
        return copy
    }
}

/// Per-subject remembered dandanplay library + episode number offset, synced across
/// devices via `subject_track`. When a user manually corrects danmaku on one episode
/// of a continuation/offset season (e.g. Bangumi `sort = 13` -> dandanplay ep `1`,
/// `episodeOffset = -12`), subsequent episodes automatically inherit the binding.
public struct SubjectDanmakuBinding: Codable, Sendable, Equatable, Hashable {
    public var animeID: Int?
    public var animeTitle: String
    /// Signed offset (`danmakuEpisodeNumber - bgmSort`).
    public var episodeOffset: Double
    public var updatedAt: Date

    public init(
        animeID: Int? = nil,
        animeTitle: String,
        episodeOffset: Double,
        updatedAt: Date = .now
    ) {
        self.animeID = animeID.flatMap { $0 > 0 ? $0 : nil }
        self.animeTitle = animeTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        self.episodeOffset = episodeOffset.isFinite ? episodeOffset : 0
        self.updatedAt = updatedAt
    }

    public var isEmpty: Bool {
        animeID == nil && animeTitle.isEmpty
    }

    public func targetEpisodeNumber(for sort: Double) -> Double? {
        guard sort.isFinite, episodeOffset.isFinite else { return nil }
        let value = sort + episodeOffset
        return value > 0 && value <= 10_000 ? value : nil
    }
}

/// Per-subject audio, subtitle, OP/ED skip, and danmaku binding preference remembered across episodes.
public struct SubjectTrackPreference: Codable, Sendable, Equatable {
    public var audioLanguageCode: String?
    public var audioDisplayName: String?
    public var subtitleLanguageCode: String?
    public var subtitleDisplayName: String?
    public var preferSubtitlesDisabled: Bool
    public var skipMemory: SubjectSkipPreference?
    public var danmakuBinding: SubjectDanmakuBinding?
    public var updatedAt: Date

    public init(
        audioLanguageCode: String? = nil,
        audioDisplayName: String? = nil,
        subtitleLanguageCode: String? = nil,
        subtitleDisplayName: String? = nil,
        preferSubtitlesDisabled: Bool = false,
        skipMemory: SubjectSkipPreference? = nil,
        danmakuBinding: SubjectDanmakuBinding? = nil,
        updatedAt: Date = .now
    ) {
        self.audioLanguageCode = audioLanguageCode
        self.audioDisplayName = audioDisplayName
        self.subtitleLanguageCode = subtitleLanguageCode
        self.subtitleDisplayName = subtitleDisplayName
        self.preferSubtitlesDisabled = preferSubtitlesDisabled
        self.skipMemory = skipMemory?.isEmpty == true ? nil : skipMemory?.normalized()
        self.danmakuBinding = danmakuBinding?.isEmpty == true ? nil : danmakuBinding
        self.updatedAt = updatedAt
    }

    private enum CodingKeys: String, CodingKey {
        case audioLanguageCode, audioDisplayName, subtitleLanguageCode, subtitleDisplayName
        case preferSubtitlesDisabled, skipMemory, danmakuBinding, updatedAt
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        audioLanguageCode = try c.decodeIfPresent(String.self, forKey: .audioLanguageCode)
        audioDisplayName = try c.decodeIfPresent(String.self, forKey: .audioDisplayName)
        subtitleLanguageCode = try c.decodeIfPresent(String.self, forKey: .subtitleLanguageCode)
        subtitleDisplayName = try c.decodeIfPresent(String.self, forKey: .subtitleDisplayName)
        preferSubtitlesDisabled = try c.decodeIfPresent(Bool.self, forKey: .preferSubtitlesDisabled) ?? false
        let decodedSkip = try c.decodeIfPresent(SubjectSkipPreference.self, forKey: .skipMemory)?.normalized()
        skipMemory = decodedSkip?.isEmpty == true ? nil : decodedSkip
        let decodedDanmaku = try c.decodeIfPresent(SubjectDanmakuBinding.self, forKey: .danmakuBinding)
        danmakuBinding = decodedDanmaku?.isEmpty == true ? nil : decodedDanmaku
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? .now
    }

    public var isEmpty: Bool {
        audioLanguageCode == nil
            && audioDisplayName == nil
            && subtitleLanguageCode == nil
            && subtitleDisplayName == nil
            && !preferSubtitlesDisabled
            && (skipMemory == nil || skipMemory?.isEmpty == true)
            && (danmakuBinding == nil || danmakuBinding?.isEmpty == true)
    }

    /// Match a candidate option list `(languageTag, displayName)` and return the best index.
    public static func bestMatchIndex(
        preferredCode: String?,
        preferredName: String?,
        options: [(languageCode: String?, displayName: String)]
    ) -> Int? {
        let code = normalized(preferredCode)
        let name = normalized(preferredName)
        if let code, let exact = options.firstIndex(where: { normalized($0.languageCode) == code }) {
            return exact
        }
        if let name, let exactName = options.firstIndex(where: { normalized($0.displayName) == name }) {
            return exactName
        }
        if let code {
            let primary = code.split(separator: "-").first.map(String.init) ?? code
            if let exactPrimary = options.firstIndex(where: { normalized($0.languageCode) == primary }) {
                return exactPrimary
            }
            if let prefix = options.firstIndex(where: {
                guard let candidate = normalized($0.languageCode) else { return false }
                return candidate.hasPrefix(primary + "-")
            }) {
                return prefix
            }
        }
        if let name {
            if let partial = options.firstIndex(where: {
                guard let candidate = normalized($0.displayName) else { return false }
                return candidate.contains(name) || name.contains(candidate)
            }) {
                return partial
            }
        }
        return nil
    }

    private static func normalized(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        return trimmed.lowercased()
    }
}
