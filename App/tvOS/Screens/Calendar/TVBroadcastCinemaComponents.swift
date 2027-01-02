import SwiftUI
import DokiCore
import DokiUI
import DokiAppCore

// MARK: - tvOS Broadcast Cinema Domain Models & Pure Logic

enum TVBroadcastDaypart: String, CaseIterable, Identifiable, Equatable, Sendable {
    case afternoon
    case evening
    case primeTime
    case lateNight
    case unknown

    var id: String { rawValue }

    var title: String {
        switch self {
        case .afternoon: return "日间档"
        case .evening: return "傍晚档"
        case .primeTime: return "黄金档"
        case .lateNight: return "深夜档"
        case .unknown: return "时刻待定"
        }
    }

    var symbolName: String {
        switch self {
        case .afternoon: return "sun.max.fill"
        case .evening: return "sunset.fill"
        case .primeTime: return "sparkles"
        case .lateNight: return "moon.stars.fill"
        case .unknown: return "clock.badge.questionmark"
        }
    }

    var tintColor: Color {
        switch self {
        case .afternoon: return Color(red: 0.96, green: 0.62, blue: 0.04)
        case .evening: return Color(red: 0.98, green: 0.45, blue: 0.09)
        case .primeTime: return DokiTheme.accent
        case .lateNight: return Color(red: 0.56, green: 0.60, blue: 0.98)
        case .unknown: return .secondary
        }
    }
}

enum TVBroadcastCountdown: Equatable, Sendable {
    case airingNow
    case imminent(minutes: Int)
    case upcoming(hours: Int, minutes: Int)
    case justAired(minutesAgo: Int)
    case aired
    case scheduled(clock: String)
    case unknown

    var isLiveOrImminent: Bool {
        switch self {
        case .airingNow, .imminent: return true
        default: return false
        }
    }

    var isUpcoming: Bool {
        switch self {
        case .airingNow, .imminent, .upcoming: return true
        default: return false
        }
    }

    var stageBadgeText: String {
        switch self {
        case .airingNow:
            return "ON-AIR · 正在播出"
        case .imminent(let mins):
            return "即将开播 · 还有 \(max(1, mins)) 分钟"
        case .upcoming(let h, let m):
            if h == 0 { return "即将开播 · 还有 \(max(1, m)) 分钟" }
            return String(format: "今日待播 · 还有 %dh %02dm", h, max(0, m))
        case .justAired(let minsAgo):
            if minsAgo < 60 { return "刚播可看 · \(max(1, minsAgo)) 分钟前" }
            return "今日已播 · \(minsAgo / 60) 小时前"
        case .aired:
            return "今日已播 · 随时可看"
        case .scheduled(let clock):
            return "预计 \(clock) 播出"
        case .unknown:
            return "当日放送排期"
        }
    }

    var cardTagText: String? {
        switch self {
        case .airingNow: return "放送中"
        case .imminent(let m): return "\(max(1, m))m 后"
        case .upcoming(let h, let m):
            return h == 0 ? "\(max(1, m))m 后" : "\(h)h 后"
        case .justAired: return "刚播"
        case .aired: return "已播"
        case .scheduled, .unknown: return nil
        }
    }
}

struct TVBroadcastLineup: Equatable {
    let featured: [Subject]
    let archive: [Subject]
    /// Index in `featured` of the first upcoming/live show on today (when preceded by aired shows).
    let nowFrontierIndex: Int?
}

enum TVBroadcastCinemaLogic {
    static func daypart(forSortMinutes minutes: Int?) -> TVBroadcastDaypart {
        guard let raw = minutes else { return .unknown }
        let normalized = ((raw % 1440) + 1440) % 1440
        switch normalized {
        case 360..<1020: return .afternoon
        case 1020..<1200: return .evening
        case 1200..<1380: return .primeTime
        default: return .lateNight
        }
    }

    static func clockText(shortLabel: String?) -> String? {
        guard let raw = shortLabel?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else {
            return nil
        }
        if raw.hasPrefix("已播 ") || raw.hasPrefix("稍后 ") {
            return String(raw.dropFirst(3))
        }
        return raw
    }

    static func countdown(
        for display: CalendarAiringDisplay?,
        isToday: Bool,
        now: Date,
        calendar: Calendar = .current
    ) -> TVBroadcastCountdown {
        guard let display else { return .unknown }
        let clock = clockText(shortLabel: display.shortLabel) ?? display.shortLabel
        guard isToday else { return .scheduled(clock: clock) }

        let comps = calendar.dateComponents([.hour, .minute], from: now)
        let nowMinutes = (comps.hour ?? 0) * 60 + (comps.minute ?? 0)
        let delta = display.sortMinutes - nowMinutes

        if delta <= 0 && delta > -30 {
            return .airingNow
        } else if delta > 0 && delta <= 60 {
            return .imminent(minutes: delta)
        } else if delta > 60 {
            return .upcoming(hours: delta / 60, minutes: delta % 60)
        } else if delta <= -30 && delta > -120 {
            return .justAired(minutesAgo: max(1, -delta))
        } else {
            return .aired
        }
    }

    /// Splits the day's subjects into the prime 16:9 widescreen ON-AIR shelf
    /// (`featured`, max 8 items) and the lower poster archive (`archive`),
    /// guaranteeing every Subject ID appears at most once across the wall.
    static func splitLineup(
        subjects: [Subject],
        isToday: Bool,
        now: Date,
        maxFeatured: Int = 8,
        isFollowed: (Subject) -> Bool,
        airingDisplay: (Subject) -> CalendarAiringDisplay?
    ) -> TVBroadcastLineup {
        guard !subjects.isEmpty else {
            return TVBroadcastLineup(featured: [], archive: [], nowFrontierIndex: nil)
        }
        let cappedMax = max(1, maxFeatured)
        if subjects.count <= cappedMax {
            let ordered = orderFeatured(
                subjects,
                isToday: isToday,
                now: now,
                isFollowed: isFollowed,
                airingDisplay: airingDisplay
            )
            return TVBroadcastLineup(
                featured: ordered,
                archive: [],
                nowFrontierIndex: computeNowFrontier(in: ordered, isToday: isToday, now: now, airingDisplay: airingDisplay)
            )
        }

        // Prioritize followed + live/upcoming/just-aired shows for the top 16:9 widescreen shelf.
        let ranked = subjects.enumerated().sorted { lhs, rhs in
            let lScore = featuredScore(
                subject: lhs.element,
                isToday: isToday,
                now: now,
                followed: isFollowed(lhs.element),
                display: airingDisplay(lhs.element)
            )
            let rScore = featuredScore(
                subject: rhs.element,
                isToday: isToday,
                now: now,
                followed: isFollowed(rhs.element),
                display: airingDisplay(rhs.element)
            )
            if lScore != rScore { return lScore < rScore }
            return lhs.offset < rhs.offset
        }

        let featuredSet = Set(ranked.prefix(cappedMax).map(\.element.id))
        let featuredRaw = subjects.filter { featuredSet.contains($0.id) }
        let featured = orderFeatured(
            featuredRaw,
            isToday: isToday,
            now: now,
            isFollowed: isFollowed,
            airingDisplay: airingDisplay
        )
        let archive = subjects.filter { !featuredSet.contains($0.id) }
        return TVBroadcastLineup(
            featured: featured,
            archive: archive,
            nowFrontierIndex: computeNowFrontier(in: featured, isToday: isToday, now: now, airingDisplay: airingDisplay)
        )
    }

    private static func featuredScore(
        subject: Subject,
        isToday: Bool,
        now: Date,
        followed: Bool,
        display: CalendarAiringDisplay?
    ) -> Int {
        let cd = countdown(for: display, isToday: isToday, now: now)
        switch (followed, cd) {
        case (true, .airingNow), (true, .imminent): return 0
        case (true, .upcoming), (true, .justAired): return 1
        case (true, _): return 2
        case (false, .airingNow), (false, .imminent): return 3
        case (false, .upcoming), (false, .justAired): return 4
        case (false, .scheduled): return 5
        case (false, .aired): return 6
        case (false, .unknown): return 7
        }
    }

    private static func orderFeatured(
        _ subjects: [Subject],
        isToday: Bool,
        now: Date,
        isFollowed: (Subject) -> Bool,
        airingDisplay: (Subject) -> CalendarAiringDisplay?
    ) -> [Subject] {
        guard isToday else { return subjects }
        // Keep chronological order so horizontal scanning on Siri Remote reads naturally left-to-right,
        // while lifting followed shows within identical time slots.
        return subjects.enumerated().sorted { lhs, rhs in
            let lMins = airingDisplay(lhs.element)?.sortMinutes ?? Int.max
            let rMins = airingDisplay(rhs.element)?.sortMinutes ?? Int.max
            if lMins != rMins { return lMins < rMins }
            let lF = isFollowed(lhs.element)
            let rF = isFollowed(rhs.element)
            if lF != rF { return lF }
            return lhs.offset < rhs.offset
        }.map(\.element)
    }

    private static func computeNowFrontier(
        in subjects: [Subject],
        isToday: Bool,
        now: Date,
        airingDisplay: (Subject) -> CalendarAiringDisplay?
    ) -> Int? {
        guard isToday, !subjects.isEmpty else { return nil }
        return subjects.firstIndex { subject in
            countdown(for: airingDisplay(subject), isToday: true, now: now).isUpcoming
        }
    }

    static func stageSubject(
        focusedPosterID: String?,
        lineup: TVBroadcastLineup,
        isToday: Bool,
        now: Date,
        isFollowed: (Subject) -> Bool,
        airingDisplay: (Subject) -> CalendarAiringDisplay?
    ) -> Subject? {
        let all = lineup.featured + lineup.archive
        if let focusedPosterID,
           let match = all.first(where: { CalendarView.posterID(for: $0) == focusedPosterID }) {
            return match
        }
        if let frontier = lineup.nowFrontierIndex, lineup.featured.indices.contains(frontier) {
            return lineup.featured[frontier]
        }
        if let followed = all.first(where: isFollowed) {
            return followed
        }
        return all.first
    }
}

// MARK: - 4K Living Room ON-AIR Cinema Stage Header (Left Editorial Column Only)

struct TVBroadcastCinemaStageHeader: View {
    let subject: Subject
    let display: CalendarAiringDisplay?
    let isFollowed: Bool
    let isToday: Bool
    let referenceNow: Date
    let synopsis: String?
    let isSynopsisLoading: Bool
    let canQuickPlay: Bool
    let headerSubtitle: String
    let timeStatus: (text: String, isError: Bool)

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @Environment(\.dokiReduceTransparency) private var reduceTransparency

    var body: some View {
        let daypart = TVBroadcastCinemaLogic.daypart(forSortMinutes: display?.sortMinutes)
        let countdown = TVBroadcastCinemaLogic.countdown(for: display, isToday: isToday, now: referenceNow)
        let clock = TVBroadcastCinemaLogic.clockText(shortLabel: display?.shortLabel)
        let textInk: Color = scheme == .dark ? .white : Color(dokiHex: "14151A")
        let accent = TVDesignTokens.accent(for: scheme)

        // Strictly confined to the left 760pt editorial safe zone so the upper-right
        // 4K hero artwork (character faces & key visuals) stays 100% unobstructed.
        VStack(alignment: .leading, spacing: 14) {
            // Compact Page Eyebrow + Time/Error Status
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text("放送日历")
                    .font(.system(size: 26, weight: .bold))
                    .foregroundStyle(textInk)

                Text(headerSubtitle)
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(textInk.opacity(0.68))
                    .lineLimit(1)

                if timeStatus.isError {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(.orange)
                        Text(timeStatus.text)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(textInk)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 4)
                    .background(
                        Color.orange.opacity(scheme == .dark ? 0.24 : 0.16),
                        in: Capsule()
                    )
                }
            }

            // ON-AIR Broadcast Status Ribbon (Left-Aligned Only)
            HStack(spacing: 10) {
                HStack(spacing: 7) {
                    Circle()
                        .fill(countdown.isLiveOrImminent ? accent : daypart.tintColor)
                        .frame(width: 8, height: 8)
                    Text(daypart.title)
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(textInk)
                    if let clock {
                        Text("·")
                            .foregroundStyle(textInk.opacity(0.45))
                        Text(clock)
                            .font(.system(size: 17, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(textInk)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background(
                    scheme == .dark
                        ? Color.black.opacity(reduceTransparency ? 0.84 : 0.56)
                        : Color.white.opacity(reduceTransparency ? 0.96 : 0.84),
                    in: Capsule()
                )
                .overlay(
                    Capsule().strokeBorder(
                        scheme == .dark ? Color.white.opacity(0.18) : Color.black.opacity(0.09),
                        lineWidth: 1
                    )
                )

                Text(countdown.stageBadgeText)
                    .font(.system(size: 17, weight: .bold).monospacedDigit())
                    .foregroundStyle(countdown.isLiveOrImminent ? .white : textInk.opacity(0.88))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
                    .background(
                        countdown.isLiveOrImminent
                            ? accent
                            : (scheme == .dark ? Color.white.opacity(0.14) : Color.black.opacity(0.07)),
                        in: Capsule()
                    )

                if isFollowed {
                    HStack(spacing: 5) {
                        Image(systemName: "heart.fill")
                            .font(.system(size: 13, weight: .bold))
                        Text("在追")
                            .font(.system(size: 16, weight: .bold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 6)
                    .background(accent, in: Capsule())
                }
            }

            // Hero Title Artwork
            DokiTitleArtwork(
                subject: subject,
                width: 620,
                height: 102,
                resolutionGraceMilliseconds: 0,
                alignment: .bottomLeading,
                fallbackFontSize: 46,
                fallbackFontWeight: .heavy,
                fallbackColor: textInk
            )
            .shadow(color: scheme == .dark ? .black.opacity(0.48) : .clear, radius: 14, y: 6)

            // Metadata Strip + Quiet Play Hint Inline
            HStack(spacing: 12) {
                if let rating = subject.rating, rating > 0 {
                    HStack(spacing: 5) {
                        Image(systemName: "star.fill")
                            .font(.system(size: 17, weight: .bold))
                            .foregroundStyle(TVDesignTokens.rating(for: scheme))
                        Text(String(format: "%.1f", rating))
                            .fontWeight(.bold)
                            .foregroundStyle(textInk)
                    }
                    .monospacedDigit()
                }
                if subject.totalEpisodes > 0 {
                    Text("·").foregroundStyle(textInk.opacity(0.38))
                    Text("全 \(subject.totalEpisodes) 话")
                        .foregroundStyle(textInk.opacity(0.84))
                }
                if !subject.genres.isEmpty {
                    Text("·").foregroundStyle(textInk.opacity(0.38))
                    Text(subject.genres.prefix(3).joined(separator: " / "))
                        .foregroundStyle(textInk.opacity(0.80))
                        .lineLimit(1)
                }
                if canQuickPlay {
                    Text("·").foregroundStyle(textInk.opacity(0.38))
                    HStack(spacing: 5) {
                        Image(systemName: "playpause.fill")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(accent)
                        Text("按播放键直播")
                            .foregroundStyle(textInk.opacity(0.72))
                    }
                }
            }
            .font(.system(size: 20, weight: .semibold))

            // 2-Line Synopsis
            Group {
                if isSynopsisLoading {
                    DokiSynopsisSkeleton()
                        .frame(width: 660, alignment: .leading)
                } else if let text = synopsis?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
                    Text(text)
                        .font(.system(size: 20, weight: .regular))
                        .foregroundStyle(textInk.opacity(scheme == .dark ? 0.84 : 0.76))
                        .lineSpacing(5)
                        .lineLimit(2)
                        .frame(width: 700, alignment: .leading)
                }
            }

            Spacer(minLength: 0)
        }
        .frame(maxWidth: 760, maxHeight: .infinity, alignment: .topLeading)
        .padding(.horizontal, DokiTheme.pagePadding)
        .padding(.top, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .id(subject.id)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.24), value: subject.id)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("calendar-cinema-stage")
    }
}

// MARK: - 16:9 Widescreen ON-AIR Shelf Card

struct TVBroadcastWideCard: View {
    static let size = CGSize(width: 420, height: 312)

    let subject: Subject
    let model: AppModel
    let display: CalendarAiringDisplay?
    let isFollowed: Bool
    let isNowFrontier: Bool
    let isToday: Bool
    let referenceNow: Date
    let focused: Bool

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiVisualEffectsLevel) private var visualEffects

    private var ring: Color { TVDesignTokens.focusRing(for: scheme) }

    var body: some View {
        let daypart = TVBroadcastCinemaLogic.daypart(forSortMinutes: display?.sortMinutes)
        let countdown = TVBroadcastCinemaLogic.countdown(for: display, isToday: isToday, now: referenceNow)
        let clock = TVBroadcastCinemaLogic.clockText(shortLabel: display?.shortLabel) ?? "待定"
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)

        VStack(alignment: .leading, spacing: 10) {
            DokiLandscapeArtwork(
                subject: subject,
                wideState: model.wideArtworkState(for: subject)
            )
            .frame(width: 420, height: 236)
            .clipShape(shape)
            .overlay(alignment: .topLeading) {
                HStack(spacing: 6) {
                    if isNowFrontier || countdown.isLiveOrImminent {
                        Circle()
                            .fill(DokiTheme.accent)
                            .frame(width: 8, height: 8)
                    }
                    Text(clock)
                        .font(.system(size: 18, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(.white)
                    if let tag = countdown.cardTagText {
                        Text("· \(tag)")
                            .font(.system(size: 16, weight: .semibold).monospacedDigit())
                            .foregroundStyle(countdown.isLiveOrImminent ? Color(red: 1.0, green: 0.72, blue: 0.80) : Color.white.opacity(0.84))
                    }
                }
                .padding(.horizontal, 13)
                .padding(.vertical, 6)
                .background(
                    (isNowFrontier || countdown.isLiveOrImminent)
                        ? Color.black.opacity(0.82)
                        : Color.black.opacity(0.72),
                    in: Capsule()
                )
                .overlay(
                    Capsule().strokeBorder(
                        (isNowFrontier || countdown.isLiveOrImminent)
                            ? DokiTheme.accent.opacity(0.75)
                            : Color.white.opacity(0.18),
                        lineWidth: 1
                    )
                )
                .padding(12)
            }
            .overlay(alignment: .topTrailing) {
                HStack(spacing: 8) {
                    if isFollowed {
                        Text("在追")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 5)
                            .background(DokiTheme.accent.opacity(0.92), in: Capsule())
                    }
                    if let rating = subject.rating, rating > 0 {
                        HStack(spacing: 4) {
                            Text("★").foregroundStyle(TVDesignTokens.rating(for: .dark))
                            Text(String(format: "%.1f", rating)).foregroundStyle(.white)
                        }
                        .font(.system(size: 16, weight: .bold).monospacedDigit())
                        .padding(.horizontal, 11)
                        .padding(.vertical, 5)
                        .background(Color.black.opacity(0.74), in: Capsule())
                        .overlay(Capsule().strokeBorder(.white.opacity(0.18), lineWidth: 1))
                    }
                }
                .padding(12)
            }
            .overlay {
                if focused {
                    shape.strokeBorder(ring, lineWidth: 3.5)
                } else if isFollowed {
                    shape.strokeBorder(DokiTheme.accent.opacity(0.50), lineWidth: 1.5)
                } else {
                    shape.strokeBorder(TVDesignTokens.specularRim(for: scheme), lineWidth: 1)
                }
            }
            .shadow(
                color: visualEffects.disablesShadows ? .clear : TVDesignTokens.focusShadow(for: scheme, focused: focused),
                radius: focused ? 26 : 10,
                y: focused ? 12 : 5
            )

            Text(subject.title)
                .font(DokiType.cardTitle)
                .foregroundStyle(.primary)
                .lineLimit(1)
                .frame(width: 416, alignment: .leading)

            let metaParts = [
                daypart.title,
                subject.genres.prefix(2).joined(separator: " / ")
            ].filter { !$0.isEmpty }
            Text(metaParts.joined(separator: " · "))
                .font(DokiType.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .frame(width: 416, alignment: .leading)
        }
        .frame(width: Self.size.width, height: Self.size.height, alignment: .topLeading)
        .task(id: [subject.id, model.hubURLString, model.wideArtworkTriggerKey(for: subject.id)]) {
            await model.prepareWideArtwork(subject.id)
        }
    }
}

// MARK: - Living-Room Chronicle Time-Axis Section Header

struct TVBroadcastChronicleSectionHeader: View {
    let daypart: BroadcastChronicleDaypart
    let count: Int
    let isToday: Bool
    let showsNowIndicator: Bool
    let referenceNow: Date

    private var tintColor: Color {
        switch daypart {
        case .afternoon: return Color(red: 0.96, green: 0.62, blue: 0.04)
        case .evening: return Color(red: 0.98, green: 0.45, blue: 0.09)
        case .primeTime: return DokiTheme.accent
        case .lateNight: return Color(red: 0.56, green: 0.60, blue: 0.98)
        case .unknown: return Color.white.opacity(0.65)
        }
    }

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            ZStack {
                Circle()
                    .fill((showsNowIndicator ? DokiTheme.accent : tintColor).opacity(0.28))
                    .frame(width: 22, height: 22)
                Circle()
                    .fill(showsNowIndicator ? DokiTheme.accent : tintColor)
                    .frame(width: 10, height: 10)
                    .shadow(color: (showsNowIndicator ? DokiTheme.accent : tintColor).opacity(0.75), radius: 6)
            }

            Image(systemName: daypart.symbolName)
                .font(.system(size: 18, weight: .bold))
                .foregroundStyle(tintColor)

            Text(daypart.title)
                .font(.system(size: 26, weight: .bold))
                .foregroundStyle(.white)
                .lineLimit(1)

            Text(daypart.rangeText)
                .font(.system(size: 17, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(Color.white.opacity(0.56))
                .lineLimit(1)

            Text("\(count) 部")
                .font(.system(size: 16, weight: .bold).monospacedDigit())
                .foregroundStyle(.white.opacity(0.92))
                .padding(.horizontal, 11)
                .padding(.vertical, 4)
                .background(tintColor.opacity(0.24), in: Capsule())

            if isToday && showsNowIndicator {
                HStack(spacing: 6) {
                    Circle()
                        .fill(.white)
                        .frame(width: 6, height: 6)
                    Text("NOW \(DateFormatter.localizedString(from: referenceNow, dateStyle: .none, timeStyle: .short))")
                        .font(.system(size: 15, weight: .heavy, design: .rounded).monospacedDigit())
                        .foregroundStyle(.white)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 4)
                .background(DokiTheme.accent, in: Capsule())
                .shadow(color: DokiTheme.accent.opacity(0.55), radius: 8)
            }

            Rectangle()
                .fill(
                    LinearGradient(
                        colors: [tintColor.opacity(0.45), Color.white.opacity(0.10), .clear],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
                .frame(height: 1.5)
        }
        .padding(.horizontal, DokiTheme.pagePadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}
