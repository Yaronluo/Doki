import Foundation

/// Read-only observation text for one online source.
///
/// A user's enable/disable choice is a preference and is shown separately. This
/// type only describes what the TV actually observed, so one failed resolution
/// never reads as "this source is switched off" and an old success never reads
/// as "every episode on this site is playable".
public struct SourceObservation: Equatable, Sendable {
    public struct Entry: Identifiable, Equatable, Sendable {
        public let id: String
        public let title: String
        public let value: String
        public let isFailure: Bool

        public init(id: String, title: String, value: String, isFailure: Bool = false) {
            self.id = id
            self.title = title
            self.value = value
            self.isFailure = isFailure
        }
    }

    public static let emptyMessage = "这台电视暂无实播记录。"

    public let entries: [Entry]

    public var isEmpty: Bool { entries.isEmpty }

    public init(health: SourceHealth?, now: Date = .now) {
        guard let health else { entries = []; return }
        var rows: [Entry] = []

        if let success = health.lastSuccessAt {
            let sustained = (health.sustainedPlaybacks ?? 0) > 0
            var parts = [Self.relativeDate(success, now: now), sustained ? "持续播放记录" : "起播记录"]
            if let height = health.lastHeight, height > 0 { parts.append("\(height)p") }
            rows.append(.init(id: "success", title: "上次成功", value: parts.joined(separator: " · ")))
        }
        if let failure = health.lastFailureAt,
           failure > (health.lastSuccessAt ?? .distantPast),
           let stage = health.lastFailureStage {
            rows.append(.init(
                id: "failure",
                title: "上次失败",
                value: Self.relativeDate(failure, now: now) + " · " + Self.stageTitle(stage),
                isFailure: true
            ))
        }
        if let startup = health.lastStartupSeconds, startup.isFinite, startup >= 0 {
            var value = String(format: "起播 %.1f 秒", startup)
            if let played = health.lastPlayedSeconds, played > 0 {
                value += " · 本次播放 " + Self.secondsLabel(played)
            }
            rows.append(.init(id: "startup", title: "最近一次播放", value: value))
        }
        if let stalls = health.lastStalls, stalls > 0 {
            var value = "卡顿 \(stalls) 次"
            if let stalled = health.lastStalledSeconds, stalled > 0 {
                value += " · 共 " + Self.secondsLabel(stalled)
            }
            rows.append(.init(id: "stalls", title: "缓冲", value: value))
        }
        if let probe = health.lastProbe, let height = probe.height, height > 0 {
            rows.append(.init(
                id: "probe",
                title: "媒体抽样",
                value: "通过 · \(height)p · 仅抽样，未证明整集"
            ))
        }
        if health.attempts > 0 || health.successes > 0 {
            rows.append(.init(
                id: "counts",
                title: "本机统计",
                value: "尝试 \(health.attempts) · 成功 \(health.successes) · 失败 \(health.failures)"
            ))
        }
        if health.isCircuitOpen, let until = health.circuitOpenUntil {
            rows.append(.init(
                id: "cooldown",
                title: "自动调度",
                value: "暂时冷却至 " + Self.clock(until, now: now) + " · 手动仍可尝试",
                isFailure: true
            ))
        }
        entries = rows
    }

    public static func stageTitle(_ raw: String) -> String {
        switch raw {
        case "search": "搜索无结果或请求失败"
        case "episodes": "选集失败"
        case "resolution": "解析失败"
        case "probe": "媒体探测失败"
        case "preparing": "视频准备失败"
        case "firstFrame": "起播失败"
        case "playback": "播放中断"
        case "wrongEpisode": "章节核对不符"
        default: "请求失败"
        }
    }

    private static func relativeDate(_ date: Date, now: Date) -> String {
        let calendar = Calendar.current
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.calendar = calendar
        if calendar.isDate(date, inSameDayAs: now) {
            formatter.dateFormat = "今天 HH:mm"
        } else if let yesterday = calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: now)),
                  calendar.isDate(date, inSameDayAs: yesterday) {
            formatter.dateFormat = "昨天 HH:mm"
        } else {
            formatter.dateFormat = "M月d日 HH:mm"
        }
        return formatter.string(from: date)
    }

    private static func clock(_ date: Date, now: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = Calendar.current.isDate(date, inSameDayAs: now) ? "HH:mm" : "M月d日 HH:mm"
        return formatter.string(from: date)
    }

    private static func secondsLabel(_ value: Double) -> String {
        value >= 60 ? String(format: "%.0f 分", value / 60) : String(format: "%.0f 秒", value)
    }
}

/// Two rules that serve the same site must not be counted as two sites. The
/// maintenance catalog names the same station with a "Next" variant and a
/// "· 维护" suffix, so the summary groups by the station part of the name and
/// keeps every rule's own enable switch, identity and playback memory intact.
public enum OnlineSourceSites {
    private static let suffixes = ["· 维护", "·维护", "· 维护版", "维护版", "维护"]

    public static func siteName(_ raw: String) -> String {
        var name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        var changed = true
        while changed {
            changed = false
            for suffix in suffixes where name.hasSuffix(suffix) && name.count > suffix.count {
                name = String(name.dropLast(suffix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
                changed = true
            }
            if name.hasSuffix("·") || name.hasSuffix("-") || name.hasSuffix("· ") {
                name = String(name.dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
                changed = true
            }
            for suffix in [" Next", "Next"] where name.hasSuffix(suffix) && name.count > suffix.count {
                name = String(name.dropLast(suffix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
                changed = true
            }
        }
        return name.isEmpty ? raw.trimmingCharacters(in: .whitespacesAndNewlines) : name
    }

    /// Distinct site names in rule order. The count is the number of stations,
    /// not the number of rules.
    public static func siteNames(_ names: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for name in names {
            let site = siteName(name)
            guard seen.insert(site).inserted else { continue }
            result.append(site)
        }
        return result
    }

    public static func siteCount(_ names: [String]) -> Int { siteNames(names).count }

    /// `"10 条规则 · 9 个站点"` — the wording used by the playback-source page.
    public static func summary(_ names: [String]) -> String {
        "\(names.count) 条规则 · \(siteCount(names)) 个站点"
    }
}
