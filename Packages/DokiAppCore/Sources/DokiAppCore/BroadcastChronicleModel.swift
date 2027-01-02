import Foundation
import DokiCore

/// Shared broadcast filter across macOS, iPhone, and Apple TV chronicle views.
public enum BroadcastChronicleFilter: String, CaseIterable, Identifiable, Equatable, Sendable {
    case all
    case followed
    case upcoming

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .all: return "全部"
        case .followed: return "在追"
        case .upcoming: return "待播"
        }
    }
}

/// Unified broadcast daypart taxonomy shared across all three Apple platforms.
public enum BroadcastChronicleDaypart: String, CaseIterable, Identifiable, Equatable, Sendable {
    case afternoon
    case evening
    case primeTime
    case lateNight
    case unknown

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .afternoon: return "日间档"
        case .evening: return "傍晚档"
        case .primeTime: return "黄金档"
        case .lateNight: return "深夜档"
        case .unknown: return "时刻待定"
        }
    }

    public var rangeText: String {
        switch self {
        case .afternoon: return "06:00–16:59"
        case .evening: return "17:00–19:59"
        case .primeTime: return "20:00–22:59"
        case .lateNight: return "23:00–05:59"
        case .unknown: return "待官方排期"
        }
    }

    public var symbolName: String {
        switch self {
        case .afternoon: return "sun.max.fill"
        case .evening: return "sunset.fill"
        case .primeTime: return "sparkles"
        case .lateNight: return "moon.stars.fill"
        case .unknown: return "clock.badge.questionmark"
        }
    }

    public static func from(sortMinutes: Int?) -> BroadcastChronicleDaypart {
        guard let raw = sortMinutes else { return .unknown }
        let normalized = ((raw % 1440) + 1440) % 1440
        switch normalized {
        case 360..<1020: return .afternoon   // 06:00 - 16:59
        case 1020..<1200: return .evening    // 17:00 - 19:59
        case 1200..<1380: return .primeTime  // 20:00 - 22:59
        default: return .lateNight           // 23:00 - 05:59
        }
    }
}

/// Live airing status of a single broadcast slot relative to `now`.
public enum BroadcastAiringPhase: Equatable, Sendable {
    case airingNow
    case upcoming(minutesUntil: Int)
    case aired
    case scheduled
    case unknown

    public var isLiveOrImminent: Bool {
        switch self {
        case .airingNow: return true
        case .upcoming(let minutes): return minutes <= 90
        default: return false
        }
    }

    public var isAired: Bool {
        if case .aired = self { return true }
        return false
    }
}

/// One curated entry in the fixed Today Hero carousel shared across all platforms.
public struct BroadcastHeroItem: Identifiable, Equatable, Sendable {
    public let subject: Subject
    public let airingDisplay: CalendarAiringDisplay?
    public let isFollowed: Bool
    public let phase: BroadcastAiringPhase
    public let clockText: String?
    public let statusLabel: String
    public let daypart: BroadcastChronicleDaypart
    public let episodeNumber: Int?
    public let isPremiere: Bool

    public var id: String { subject.id }

    public var episodeBadgeText: String? {
        if let episodeNumber, episodeNumber > 0 {
            return isPremiere ? "首播 · 第 \(episodeNumber) 话" : "第 \(episodeNumber) 话"
        }
        return isPremiere ? "首播" : nil
    }

    public init(
        subject: Subject,
        airingDisplay: CalendarAiringDisplay?,
        isFollowed: Bool,
        phase: BroadcastAiringPhase,
        clockText: String?,
        statusLabel: String,
        daypart: BroadcastChronicleDaypart,
        episodeNumber: Int? = nil,
        isPremiere: Bool = false
    ) {
        self.subject = subject
        self.airingDisplay = airingDisplay
        self.isFollowed = isFollowed
        self.phase = phase
        self.clockText = clockText
        self.statusLabel = statusLabel
        self.daypart = daypart
        self.episodeNumber = episodeNumber
        self.isPremiere = isPremiere
    }
}

/// One upcoming seasonal premiere whose official start date is strictly after
/// the currently selected calendar day.
public struct BroadcastUpcomingPremiere: Identifiable, Equatable, Sendable {
    public let subject: Subject
    public let premiereDate: Date
    public let clockText: String?
    public let dateLabel: String
    public let daysUntil: Int
    public let isFollowed: Bool

    public var id: String { subject.id }

    public var scheduleBadgeText: String {
        if let clockText, !clockText.isEmpty {
            return "\(dateLabel) \(clockText) 首播"
        }
        return "\(dateLabel) 首播"
    }

    public init(
        subject: Subject,
        premiereDate: Date,
        clockText: String?,
        dateLabel: String,
        daysUntil: Int,
        isFollowed: Bool
    ) {
        self.subject = subject
        self.premiereDate = premiereDate
        self.clockText = clockText
        self.dateLabel = dateLabel
        self.daysUntil = daysUntil
        self.isFollowed = isFollowed
    }
}

/// Curated Hero carousel lineup anchored to Today (with automatic fallback to
/// the nearest upcoming broadcast day if Today has zero shows).
public struct BroadcastHeroLineup: Equatable, Sendable {
    public let anchorDate: Date
    public let isToday: Bool
    public let relativeDayLabel: String
    public let items: [BroadcastHeroItem]

    public init(
        anchorDate: Date,
        isToday: Bool,
        relativeDayLabel: String,
        items: [BroadcastHeroItem]
    ) {
        self.anchorDate = anchorDate
        self.isToday = isToday
        self.relativeDayLabel = relativeDayLabel
        self.items = items
    }
}

/// Precomputed per-day pill summary for 7/14-day selector rails.
public struct BroadcastDaySummary: Identifiable, Equatable, Sendable {
    public let day: Date
    public let relativeLabel: String
    public let count: Int
    public let isToday: Bool
    public let hasFollowed: Bool

    public var id: TimeInterval { day.timeIntervalSince1970 }

    public init(
        day: Date,
        relativeLabel: String,
        count: Int,
        isToday: Bool,
        hasFollowed: Bool
    ) {
        self.day = day
        self.relativeLabel = relativeLabel
        self.count = count
        self.isToday = isToday
        self.hasFollowed = hasFollowed
    }
}

/// One row item in the Chronicle-style vertical broadcast timeline.
public struct BroadcastChronicleEntry: Identifiable, Equatable, Sendable {
    public let subject: Subject
    public let airingDisplay: CalendarAiringDisplay?
    public let isFollowed: Bool
    public let daypart: BroadcastChronicleDaypart
    public let phase: BroadcastAiringPhase
    public let clockText: String?
    public let statusTag: String?
    public let showClockLabel: Bool
    public let isFirstInDay: Bool
    public let isLastInDay: Bool
    public let episodeNumber: Int?
    public let isPremiere: Bool

    public var id: String { subject.id }

    public var isAired: Bool { phase.isAired }
    public var isLiveOrImminent: Bool { phase.isLiveOrImminent }

    public var episodeBadgeText: String? {
        if let episodeNumber, episodeNumber > 0 {
            return isPremiere ? "首播 · 第 \(episodeNumber) 话" : "第 \(episodeNumber) 话"
        }
        return isPremiere ? "首播" : nil
    }
}

/// Flattened lazy row for `LazyVStack` (iPhone & macOS) so each card and the
/// inline `NOW` divider virtualize independently with zero outer section `VStack`.
public enum BroadcastChronicleRow: Identifiable, Equatable, Sendable {
    case nowMarker(clockText: String)
    case entry(BroadcastChronicleEntry)

    public var id: String {
        switch self {
        case .nowMarker:
            return "broadcast-now-anchor"
        case .entry(let entry):
            return "chronicle-\(entry.id)"
        }
    }
}

/// Daypart-grouped broadcast shelf (used by Apple TV living-room chronicle shelves).
public struct BroadcastDaypartGroup: Identifiable, Equatable, Sendable {
    public let daypart: BroadcastChronicleDaypart
    public let entries: [BroadcastChronicleEntry]
    public let nowFrontierIndex: Int?

    public var id: String { daypart.id }
}

/// Single-pass derived broadcast snapshot for one selected day.
public struct BroadcastChronicleSnapshot: Equatable, Sendable {
    public let allCount: Int
    public let followedCount: Int
    public let upcomingCount: Int
    public let hasNowMarker: Bool
    public let displayByID: [String: CalendarAiringDisplay]
    public let followedIDs: Set<String>
    public let visibleSubjects: [Subject]
    public let rows: [BroadcastChronicleRow]
    public let daypartGroups: [BroadcastDaypartGroup]
}

public enum BroadcastChronicleBuilder {
    private static let weekdayPrefixes: Set<String> = [
        "周一", "周二", "周三", "周四", "周五", "周六", "周日"
    ]

    /// Splits a `CalendarAiringDisplay.shortLabel` (such as `"已播 10:00"`,
    /// `"稍后 17:00"`, or cross-day `"周日 17:00"`) into a clean `HH:mm` clock
    /// string and an optional cross-day weekday prefix so the timeline clock
    /// gutter always renders full, aligned `HH:mm` digits without truncation.
    public static func splitClockAndWeekday(from shortLabel: String?) -> (clock: String?, weekdayPrefix: String?) {
        guard var text = shortLabel?.trimmingCharacters(in: .whitespacesAndNewlines),
              !text.isEmpty else {
            return (nil, nil)
        }
        if text.hasPrefix("已播 ") {
            text = String(text.dropFirst(3)).trimmingCharacters(in: .whitespaces)
        } else if text.hasPrefix("稍后 ") {
            text = String(text.dropFirst(3)).trimmingCharacters(in: .whitespaces)
        }
        guard !text.isEmpty else { return (nil, nil) }

        if let spaceIdx = text.firstIndex(of: " ") {
            let prefix = String(text[..<spaceIdx])
            let rest = String(text[text.index(after: spaceIdx)...]).trimmingCharacters(in: .whitespaces)
            if weekdayPrefixes.contains(prefix), !rest.isEmpty {
                return (rest, prefix)
            }
        }
        return (text, nil)
    }

    /// Extracts clean `HH:mm` clock text from a `CalendarAiringDisplay.shortLabel`.
    public static func clockText(from shortLabel: String?) -> String? {
        splitClockAndWeekday(from: shortLabel).clock
    }

    /// Computes live airing phase relative to `now` (in minutes since midnight).
    public static func airingPhase(
        for display: CalendarAiringDisplay?,
        isToday: Bool,
        now: Date,
        calendar: Calendar = .current
    ) -> BroadcastAiringPhase {
        guard let display else { return .unknown }
        guard isToday else { return .scheduled }

        let comps = calendar.dateComponents([.hour, .minute], from: now)
        let nowMinutes = (comps.hour ?? 0) * 60 + (comps.minute ?? 0)
        let delta = display.sortMinutes - nowMinutes
        if delta <= 0 && delta > -30 {
            return .airingNow
        } else if delta > 0 {
            return .upcoming(minutesUntil: delta)
        } else {
            return .aired
        }
    }

    /// Human-readable Hero status pill label for the fixed Today carousel.
    public static func heroStatusLabel(
        phase: BroadcastAiringPhase,
        clockText: String?,
        isToday: Bool,
        relativeDayLabel: String
    ) -> String {
        if !isToday {
            if let clockText {
                return "\(relativeDayLabel)预告 · \(clockText)"
            }
            return "\(relativeDayLabel)放送预告"
        }
        switch phase {
        case .airingNow:
            if let clockText { return "正在播出 · \(clockText)" }
            return "正在播出"
        case .upcoming(let minutes):
            let countdown: String
            if minutes < 60 {
                countdown = "还有 \(max(1, minutes))m"
            } else {
                let h = minutes / 60
                let m = minutes % 60
                countdown = m == 0 ? "还有 \(h)h" : String(format: "还有 %dh %02dm", h, m)
            }
            if let clockText {
                return "今日 \(clockText) · \(countdown)"
            }
            return "今日待播 · \(countdown)"
        case .aired:
            if let clockText {
                return "今日已播 · \(clockText)"
            }
            return "今日已播"
        case .scheduled:
            if let clockText {
                return "今日放送 · \(clockText)"
            }
            return "今日放送"
        case .unknown:
            return "今日放送"
        }
    }

    /// Builds the curated Hero carousel lineup (default up to 5 shows) anchored
    /// to Today with automatic fallback to the nearest upcoming day if Today is empty.
    ///
    /// Four-tier selection priority:
    /// 0. Followed ("在看") + airing now or upcoming today (soonest first)
    /// 1. Followed ("在看") + aired / untimed today (rating descending)
    /// 2. Unfollowed + timed today (rating + artwork/synopsis completeness)
    /// 3. Unfollowed + untimed today (rating + artwork/synopsis completeness)
    public static func heroLineup(
        today: Date,
        todayEntries: [CalendarDayEntry],
        fallbackCandidates: [(date: Date, relativeLabel: String, entries: [CalendarDayEntry])] = [],
        now: Date,
        limit: Int = 5,
        preferWidescreen: Bool,
        hasPreferredArtwork: (Subject) -> Bool,
        hasSynopsis: (Subject) -> Bool,
        calendar: Calendar = .current
    ) -> BroadcastHeroLineup {
        let resolvedDate: Date
        let isToday: Bool
        let relativeLabel: String
        let pool: [CalendarDayEntry]

        if !todayEntries.isEmpty {
            resolvedDate = today
            isToday = true
            relativeLabel = "今天"
            pool = todayEntries
        } else if let fallback = fallbackCandidates.first(where: { !$0.entries.isEmpty }) {
            resolvedDate = fallback.date
            isToday = false
            relativeLabel = fallback.relativeLabel
            pool = fallback.entries
        } else {
            return BroadcastHeroLineup(anchorDate: today, isToday: true, relativeDayLabel: "今天", items: [])
        }

        struct ScoredCandidate {
            let entry: CalendarDayEntry
            let phase: BroadcastAiringPhase
            let tier: Int
            let urgencyMinutes: Int
            let score: Double
            let offset: Int
        }

        let scored: [ScoredCandidate] = pool.enumerated().map { offset, entry in
            let phase = airingPhase(for: entry.airingDisplay, isToday: isToday, now: now, calendar: calendar)
            let tier: Int
            let urgency: Int
            switch (entry.isFollowed, phase) {
            case (true, .airingNow):
                tier = 0
                urgency = 0
            case (true, .upcoming(let mins)):
                tier = 0
                urgency = max(1, mins)
            case (true, _):
                tier = 1
                urgency = Int.max
            case (false, .airingNow), (false, .upcoming), (false, .scheduled), (false, .aired):
                tier = 2
                if case .upcoming(let mins) = phase {
                    urgency = mins
                } else if case .airingNow = phase {
                    urgency = 0
                } else {
                    urgency = 10_000
                }
            case (false, .unknown):
                tier = 3
                urgency = Int.max
            }

            let rating = entry.subject.rating ?? 0
            let artBonus: Double = hasPreferredArtwork(entry.subject) ? (preferWidescreen ? 0.65 : 0.45) : 0
            let synopsisBonus: Double = hasSynopsis(entry.subject) ? 0.25 : 0
            let liveBonus: Double = (phase.isLiveOrImminent && isToday) ? 0.35 : 0
            return ScoredCandidate(
                entry: entry,
                phase: phase,
                tier: tier,
                urgencyMinutes: urgency,
                score: rating + artBonus + synopsisBonus + liveBonus,
                offset: offset
            )
        }

        let sorted = scored.sorted { lhs, rhs in
            if lhs.tier != rhs.tier { return lhs.tier < rhs.tier }
            if lhs.tier == 0 && lhs.urgencyMinutes != rhs.urgencyMinutes {
                return lhs.urgencyMinutes < rhs.urgencyMinutes
            }
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            if lhs.urgencyMinutes != rhs.urgencyMinutes {
                return lhs.urgencyMinutes < rhs.urgencyMinutes
            }
            return lhs.offset < rhs.offset
        }

        let items = sorted.prefix(max(1, limit)).map { item -> BroadcastHeroItem in
            let clock = clockText(from: item.entry.airingDisplay?.shortLabel)
            let label = heroStatusLabel(
                phase: item.phase,
                clockText: clock,
                isToday: isToday,
                relativeDayLabel: relativeLabel
            )
            return BroadcastHeroItem(
                subject: item.entry.subject,
                airingDisplay: item.entry.airingDisplay,
                isFollowed: item.entry.isFollowed,
                phase: item.phase,
                clockText: clock,
                statusLabel: label,
                daypart: BroadcastChronicleDaypart.from(sortMinutes: item.entry.airingDisplay?.sortMinutes),
                episodeNumber: item.entry.episodeNumber,
                isPremiere: item.entry.isPremiere
            )
        }

        return BroadcastHeroLineup(
            anchorDate: resolvedDate,
            isToday: isToday,
            relativeDayLabel: relativeLabel,
            items: items
        )
    }

    /// Single-pass Chronicle snapshot builder for one selected day.
    public static func snapshot(
        entries: [CalendarDayEntry],
        filter: BroadcastChronicleFilter,
        isSelectedToday: Bool,
        now: Date,
        calendar: Calendar = .current
    ) -> BroadcastChronicleSnapshot {
        var displayByID: [String: CalendarAiringDisplay] = Dictionary(minimumCapacity: entries.count)
        var followedIDs = Set<String>()
        var followedCount = 0
        var upcomingCount = 0

        struct PreEntry {
            let raw: CalendarDayEntry
            let phase: BroadcastAiringPhase
            let clock: String?
            let weekdayPrefix: String?
            let daypart: BroadcastChronicleDaypart
        }

        var preEntries: [PreEntry] = []
        preEntries.reserveCapacity(entries.count)

        for entry in entries {
            if let display = entry.airingDisplay {
                displayByID[entry.subject.id] = display
            }
            if entry.isFollowed {
                followedIDs.insert(entry.subject.id)
                followedCount += 1
            }
            let phase = airingPhase(for: entry.airingDisplay, isToday: isSelectedToday, now: now, calendar: calendar)
            if !isSelectedToday || !phase.isAired {
                upcomingCount += 1
            }
            let parsedClock = splitClockAndWeekday(from: entry.airingDisplay?.shortLabel)
            preEntries.append(
                PreEntry(
                    raw: entry,
                    phase: phase,
                    clock: parsedClock.clock,
                    weekdayPrefix: parsedClock.weekdayPrefix,
                    daypart: BroadcastChronicleDaypart.from(sortMinutes: entry.airingDisplay?.sortMinutes)
                )
            )
        }

        let filtered: [PreEntry]
        switch filter {
        case .all:
            filtered = preEntries
        case .followed:
            filtered = preEntries.filter { $0.raw.isFollowed }
        case .upcoming:
            filtered = isSelectedToday ? preEntries.filter { !$0.phase.isAired } : preEntries
        }

        let nowComps = calendar.dateComponents([.hour, .minute], from: now)
        let nowClock = String(format: "%02d:%02d", nowComps.hour ?? 0, nowComps.minute ?? 0)

        var entriesOut: [BroadcastChronicleEntry] = []
        entriesOut.reserveCapacity(filtered.count)
        var lastClockBucket: String? = nil

        for (index, item) in filtered.enumerated() {
            let clockBucket = "\(item.weekdayPrefix ?? "")|\(item.clock ?? "__untimed__")"
            let showClock = clockBucket != lastClockBucket
            lastClockBucket = clockBucket

            let baseTag: String?
            switch item.phase {
            case .airingNow: baseTag = "放送中"
            case .upcoming: baseTag = "稍后"
            case .aired: baseTag = "已播"
            case .scheduled, .unknown: baseTag = nil
            }
            let tag: String?
            if let prefix = item.weekdayPrefix, let baseTag {
                tag = "\(prefix)·\(baseTag)"
            } else {
                tag = item.weekdayPrefix ?? baseTag
            }

            entriesOut.append(
                BroadcastChronicleEntry(
                    subject: item.raw.subject,
                    airingDisplay: item.raw.airingDisplay,
                    isFollowed: item.raw.isFollowed,
                    daypart: item.daypart,
                    phase: item.phase,
                    clockText: item.clock,
                    statusTag: tag,
                    showClockLabel: showClock,
                    isFirstInDay: index == 0,
                    isLastInDay: index == filtered.count - 1,
                    episodeNumber: item.raw.episodeNumber,
                    isPremiere: item.raw.isPremiere
                )
            )
        }

        // Insert a single `NOW` marker on Today strictly between the last aired
        // timed entry and the first upcoming/airingNow timed entry.
        var nowInsertIndex: Int? = nil
        if isSelectedToday {
            let hasAiredTimed = entriesOut.contains { $0.clockText != nil && $0.isAired }
            if hasAiredTimed,
               let firstActiveIdx = entriesOut.firstIndex(where: {
                   $0.clockText != nil && !$0.isAired
               }) {
                nowInsertIndex = firstActiveIdx
            }
        }

        var rows: [BroadcastChronicleRow] = []
        rows.reserveCapacity(entriesOut.count + (nowInsertIndex != nil ? 1 : 0))
        for (index, entry) in entriesOut.enumerated() {
            if let insertAt = nowInsertIndex, insertAt == index {
                rows.append(.nowMarker(clockText: nowClock))
            }
            rows.append(.entry(entry))
        }

        // Daypart grouping for Apple TV living-room horizontal shelves.
        var bucketMap: [BroadcastChronicleDaypart: [BroadcastChronicleEntry]] = [:]
        for entry in entriesOut {
            bucketMap[entry.daypart, default: []].append(entry)
        }
        let groups: [BroadcastDaypartGroup] = BroadcastChronicleDaypart.allCases.compactMap { part in
            guard let items = bucketMap[part], !items.isEmpty else { return nil }
            let frontierIdx: Int?
            if isSelectedToday {
                frontierIdx = items.firstIndex(where: { $0.phase.isLiveOrImminent || ($0.clockText != nil && !$0.isAired) })
            } else {
                frontierIdx = nil
            }
            return BroadcastDaypartGroup(daypart: part, entries: items, nowFrontierIndex: frontierIdx)
        }

        return BroadcastChronicleSnapshot(
            allCount: entries.count,
            followedCount: followedCount,
            upcomingCount: upcomingCount,
            hasNowMarker: nowInsertIndex != nil,
            displayByID: displayByID,
            followedIDs: followedIDs,
            visibleSubjects: entriesOut.map(\.subject),
            rows: rows,
            daypartGroups: groups
        )
    }
}

@MainActor
public extension AppModel {
    /// Builds the fixed Today Hero lineup (fallback to nearest future day when
    /// Today has zero shows) using this model's current artwork and synopsis state.
    func broadcastHeroLineup(
        limit: Int = 5,
        preferWidescreen: Bool,
        calendar: Calendar? = nil
    ) -> BroadcastHeroLineup {
        let cal = calendar ?? broadcastCalendar
        let now = usesFixtures ? library.referenceDate : Date.now
        let today = cal.startOfDay(for: now)
        let todayEntries = calendarSortedDayEntries(on: today, calendar: cal)

        var fallbacks: [(date: Date, relativeLabel: String, entries: [CalendarDayEntry])] = []
        if todayEntries.isEmpty {
            let futureDays = calendarWindow.filter { $0 > today }
            for day in futureDays {
                let entries = calendarSortedDayEntries(on: day, calendar: cal)
                if !entries.isEmpty {
                    fallbacks.append((day, calendarRelativePrefix(for: day), entries))
                    break
                }
            }
        }

        return BroadcastChronicleBuilder.heroLineup(
            today: today,
            todayEntries: todayEntries,
            fallbackCandidates: fallbacks,
            now: now,
            limit: limit,
            preferWidescreen: preferWidescreen,
            hasPreferredArtwork: { subject in
                if preferWidescreen {
                    return wideArtworkState(for: subject).previewURL != nil || subject.backdropAsset != nil
                }
                return subject.preferredCardPosterURL != nil || subject.posterAsset != nil
            },
            hasSynopsis: { subject in
                !displaySynopsis(for: subject).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            },
            calendar: cal
        )
    }

    /// Precomputes the 7/14-day rail summaries, reusing the already-computed
    /// `selectedSnapshot` for the selected day so it is never queried twice.
    func broadcastDaySummaries(
        days: [Date],
        selectedDay: Date,
        referenceToday: Date,
        selectedSnapshot: BroadcastChronicleSnapshot,
        calendar: Calendar? = nil
    ) -> [BroadcastDaySummary] {
        let cal = calendar ?? broadcastCalendar
        return days.map { day in
            let isToday = cal.isDate(day, inSameDayAs: referenceToday)
            if cal.isDate(day, inSameDayAs: selectedDay) {
                return BroadcastDaySummary(
                    day: day,
                    relativeLabel: calendarRelativePrefix(for: day),
                    count: selectedSnapshot.allCount,
                    isToday: isToday,
                    hasFollowed: selectedSnapshot.followedCount > 0
                )
            }
            let subjects = calendarSubjects(for: day)
            return BroadcastDaySummary(
                day: day,
                relativeLabel: calendarRelativePrefix(for: day),
                count: subjects.count,
                isToday: isToday,
                hasFollowed: subjects.contains { calendarIsFollowed($0) }
            )
        }
    }
}
