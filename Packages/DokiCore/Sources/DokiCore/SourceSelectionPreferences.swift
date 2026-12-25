import Foundation

/// Preferred video resolution when comparing multi-source candidates.
public enum SourceResolutionPreference: String, CaseIterable, Codable, Sendable {
    case auto
    case highest
    case p1080
    case p720

    public var title: String {
        switch self {
        case .auto: "平衡画质与速度"
        case .highest: "最高画质优先"
        case .p1080: "1080p 优先"
        case .p720: "720p 优先"
        }
    }

    public func scoreBonus(height: Int?) -> Double {
        guard let height, height > 0 else { return 0 }
        switch self {
        case .auto:
            return min(2160, Double(height)) / 2160 * 8
        case .highest:
            return min(2160, Double(height)) / 2160 * 18
        case .p1080:
            if (960...1200).contains(height) { return 16 }
            if height > 1200 { return 10 }
            return Double(height) / 1080 * 8
        case .p720:
            if (680...800).contains(height) { return 16 }
            if height >= 1000 { return 9 }
            return Double(height) / 720 * 8
        }
    }
}

/// Preferred channel keyword bias when multiple channels match the same episode.
public enum SourceChannelPreference: String, CaseIterable, Codable, Sendable {
    case auto
    case chineseSubtitle
    case dubbed
    case originalAudio

    public var title: String {
        switch self {
        case .auto: "自动选择"
        case .chineseSubtitle: "中字 / 简繁字幕优先"
        case .dubbed: "国语配音优先"
        case .originalAudio: "日语 / 生肉原声优先"
        }
    }

    public func scoreBonus(channelName: String, title: String) -> Double {
        let combined = (channelName + " " + title).lowercased()
        switch self {
        case .auto:
            return 0
        case .chineseSubtitle:
            if ["中字", "简中", "繁中", "双语", "字幕"].contains(where: combined.contains) { return 10 }
            if ["国语", "国配", "普通话"].contains(where: combined.contains) { return -4 }
            return 0
        case .dubbed:
            if ["国语", "国配", "中配", "普通话", "台配", "粤语"].contains(where: combined.contains) { return 12 }
            return 0
        case .originalAudio:
            if ["日语", "日配", "原声", "生肉", "raw"].contains(where: combined.contains) { return 10 }
            if ["国语", "国配", "中配"].contains(where: combined.contains) { return -4 }
            return 0
        }
    }
}

/// Reputation heuristics for media CDN hosts (separate from site-level rules).
public enum MediaHostReputation {
    public static let knownAdHeavyHosts: Set<String> = [
        "hn.bfvvs.com",
        "play.xluuss.com",
        "play.subokk.com",
        "wujinwsym3u8.com",
        "bfzycdn.com",
        "subocdn.com",
        "yzzy-online.com",
    ]

    public static func isAdHeavyOrDemoted(_ host: String?, demoted: [String] = []) -> Bool {
        guard let raw = host?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !raw.isEmpty else {
            return false
        }
        if knownAdHeavyHosts.contains(raw)
            || knownAdHeavyHosts.contains(where: { raw.hasSuffix("." + $0) }) {
            return true
        }
        return demoted.contains { entry in
            let target = entry.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return !target.isEmpty && (raw == target || raw.hasSuffix("." + target))
        }
    }
}

/// Persisted source prioritization & quality bias shared across discovery & player.
public struct SourceSelectionPreferences: Codable, Sendable, Equatable {
    public var orderedRuleIDs: [String]
    public var resolution: SourceResolutionPreference
    public var channel: SourceChannelPreference
    public var demotedMediaHosts: [String]

    private enum CodingKeys: String, CodingKey {
        case orderedRuleIDs
        case resolution
        case channel
        case demotedMediaHosts
    }

    public init(
        orderedRuleIDs: [String] = [],
        resolution: SourceResolutionPreference = .auto,
        channel: SourceChannelPreference = .auto,
        demotedMediaHosts: [String] = []
    ) {
        self.orderedRuleIDs = orderedRuleIDs
        self.resolution = resolution
        self.channel = channel
        self.demotedMediaHosts = demotedMediaHosts
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        orderedRuleIDs = try container.decodeIfPresent([String].self, forKey: .orderedRuleIDs) ?? []
        resolution = try container.decodeIfPresent(SourceResolutionPreference.self, forKey: .resolution) ?? .auto
        channel = try container.decodeIfPresent(SourceChannelPreference.self, forKey: .channel) ?? .auto
        demotedMediaHosts = try container.decodeIfPresent([String].self, forKey: .demotedMediaHosts) ?? []
    }

    public func manualOrderIndex(for ruleID: String) -> Int? {
        orderedRuleIDs.firstIndex(of: ruleID)
    }

    public func scoreBonus(ruleID: String, channelName: String, episodeTitle: String, height: Int?) -> Double {
        scoreBonus(
            ruleID: ruleID,
            channelName: channelName,
            episodeTitle: episodeTitle,
            height: height,
            tier: nil,
            channelTiers: nil,
            mediaHost: nil,
            contentLength: nil,
            declaredBitrate: nil
        )
    }

    public func scoreBonus(
        ruleID: String,
        channelName: String,
        episodeTitle: String,
        height: Int?,
        tier: Int?,
        channelTiers: [String: Int]?,
        mediaHost: String?,
        contentLength: Int64?,
        declaredBitrate: Double?
    ) -> Double {
        var total = resolution.scoreBonus(height: height)
        total += channel.scoreBonus(channelName: channelName, title: episodeTitle)
        if let index = manualOrderIndex(for: ruleID) {
            total += max(0, 12 - Double(index) * 1.5)
        }
        if let tier {
            if tier <= 0 {
                total += 14
            } else if tier == 1 {
                total += 4
            } else {
                total -= 12
            }
        }
        if let channelTier = channelTiers?[channelName] {
            if channelTier <= 0 {
                total += 6
            } else if channelTier == 1 {
                total += 4
            } else if channelTier >= 5 {
                total -= 4
            }
        }
        if MediaHostReputation.isAdHeavyOrDemoted(mediaHost, demoted: demotedMediaHosts) {
            total -= 28
        }
        if (contentLength ?? 0) >= 250_000_000 || (declaredBitrate ?? 0) >= 2_000_000 {
            total += 8
        } else if (contentLength ?? 0) >= 120_000_000 || (declaredBitrate ?? 0) >= 1_000_000 {
            total += 4
        }
        return total
    }
}
