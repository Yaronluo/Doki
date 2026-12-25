import SwiftUI
import DokiCore
import DokiUI
import DokiAppCore

// MARK: - Broadcast Control Desk Domain Models & Pure Logic

enum MacBroadcastFilter: String, CaseIterable, Equatable, Sendable {
    case all
    case followed
    case upcoming

    var title: String {
        switch self {
        case .all: return "全部"
        case .followed: return "在追"
        case .upcoming: return "待播"
        }
    }
}

enum MacBroadcastViewMode: String, CaseIterable, Equatable, Sendable {
    case desk
    case weekMatrix

    var title: String {
        switch self {
        case .desk: return "时段台"
        case .weekMatrix: return "一周矩"
        }
    }
}

enum MacBroadcastDaypart: String, CaseIterable, Identifiable, Equatable, Sendable {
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

    var rangeText: String {
        switch self {
        case .afternoon: return "06:00–16:59"
        case .evening: return "17:00–19:59"
        case .primeTime: return "20:00–22:59"
        case .lateNight: return "23:00–05:59"
        case .unknown: return "待官方排期"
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
        case .lateNight: return Color(red: 0.51, green: 0.55, blue: 0.97)
        case .unknown: return .secondary
        }
    }
}

enum MacBroadcastCountdown: Equatable, Sendable {
    case airingNow
    case imminent(minutes: Int, seconds: Int)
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

    var isAired: Bool {
        switch self {
        case .aired, .justAired: return true
        default: return false
        }
    }

    var compactLabel: String {
        switch self {
        case .airingNow:
            return "正在播出"
        case .imminent(let minutes, let seconds):
            if minutes < 10 {
                return String(format: "%02d:%02d", max(0, minutes), max(0, seconds))
            }
            return "还有 \(minutes)m"
        case .upcoming(let hours, let minutes):
            if hours == 0 { return "还有 \(max(1, minutes))m" }
            return String(format: "还有 %dh %02dm", hours, max(0, minutes))
        case .justAired(let minutesAgo):
            if minutesAgo < 60 { return "\(max(1, minutesAgo))m 前已播" }
            return "\(minutesAgo / 60)h 前已播"
        case .aired:
            return "今日已播"
        case .scheduled(let clock):
            return "\(clock) 播出"
        case .unknown:
            return "时刻待定"
        }
    }

    var stageCaption: String {
        switch self {
        case .airingNow: return "ON-AIR · 正在播出"
        case .imminent: return "即将开播"
        case .upcoming: return "今日待播"
        case .justAired: return "刚播可看"
        case .aired: return "今日已播"
        case .scheduled: return "排期放送"
        case .unknown: return "当日放送"
        }
    }
}

struct MacBroadcastDaypartSection: Identifiable, Equatable {
    let daypart: MacBroadcastDaypart
    let subjects: [Subject]
    var id: String { daypart.id }
}

struct MacBroadcastHorizonMarker: Identifiable, Equatable {
    let id: String
    let subject: Subject
    let clockText: String
    let fraction: Double
    let daypart: MacBroadcastDaypart
    let isFollowed: Bool
    let isAired: Bool
}

struct MacBroadcastMatrixColumn: Identifiable, Equatable {
    let day: Date
    let relativeLabel: String
    let isToday: Bool
    let totalCount: Int
    let followedCount: Int
    let buckets: [MacBroadcastDaypart: [Subject]]

    var id: TimeInterval { day.timeIntervalSince1970 }
}

enum MacBroadcastDeskLogic {
    /// Broadcast day runs 06:00 (0.0) through next day 05:59 (1.0), keeping
    /// late-night anime (00:00–05:59) naturally after 23:30 on the right edge.
    static let broadcastStartMinutes = 6 * 60

    static func daypart(forSortMinutes minutes: Int?) -> MacBroadcastDaypart {
        guard let raw = minutes else { return .unknown }
        let normalized = ((raw % 1440) + 1440) % 1440
        switch normalized {
        case 360..<1020: return .afternoon   // 06:00 - 16:59
        case 1020..<1200: return .evening    // 17:00 - 19:59
        case 1200..<1380: return .primeTime  // 20:00 - 22:59
        default: return .lateNight           // 23:00 - 05:59
        }
    }

    static func horizonFraction(forSortMinutes minutes: Int) -> Double {
        let normalized = ((minutes % 1440) + 1440) % 1440
        let shifted = normalized >= broadcastStartMinutes
            ? normalized - broadcastStartMinutes
            : normalized + (1440 - broadcastStartMinutes)
        return min(max(Double(shifted) / 1440.0, 0.02), 0.98)
    }

    static func nowHorizonFraction(now: Date, calendar: Calendar = .current) -> Double {
        let comps = calendar.dateComponents([.hour, .minute], from: now)
        let mins = (comps.hour ?? 0) * 60 + (comps.minute ?? 0)
        return horizonFraction(forSortMinutes: mins)
    }

    static func countdown(
        for display: CalendarAiringDisplay?,
        isToday: Bool,
        now: Date,
        calendar: Calendar = .current
    ) -> MacBroadcastCountdown {
        guard let display else { return .unknown }
        let clock = MacCalendarLogic.clockText(for: display) ?? display.shortLabel
        guard isToday else {
            return .scheduled(clock: clock)
        }

        let nowComps = calendar.dateComponents([.hour, .minute, .second], from: now)
        let nowSeconds = (nowComps.hour ?? 0) * 3600 + (nowComps.minute ?? 0) * 60 + (nowComps.second ?? 0)
        let slotSeconds = display.sortMinutes * 60
        let delta = slotSeconds - nowSeconds

        if delta <= 0 && delta > -1800 {
            return .airingNow
        } else if delta > 0 && delta <= 3600 {
            return .imminent(minutes: delta / 60, seconds: delta % 60)
        } else if delta > 3600 {
            return .upcoming(hours: delta / 3600, minutes: (delta % 3600) / 60)
        } else if delta <= -1800 && delta > -7200 {
            return .justAired(minutesAgo: max(1, (-delta) / 60))
        } else {
            return .aired
        }
    }

    static func filteredSubjects(
        _ subjects: [Subject],
        filter: MacBroadcastFilter,
        isToday: Bool,
        isFollowed: (Subject) -> Bool,
        airingDisplay: (Subject) -> CalendarAiringDisplay?
    ) -> [Subject] {
        switch filter {
        case .all:
            return subjects
        case .followed:
            return subjects.filter(isFollowed)
        case .upcoming:
            guard isToday else { return subjects }
            return subjects.filter { subject in
                MacCalendarLogic.airingPhase(for: airingDisplay(subject)) != .aired
            }
        }
    }

    static func daypartSections(
        for subjects: [Subject],
        airingDisplay: (Subject) -> CalendarAiringDisplay?
    ) -> [MacBroadcastDaypartSection] {
        guard !subjects.isEmpty else { return [] }
        var grouped: [MacBroadcastDaypart: [Subject]] = [:]
        for subject in subjects {
            let part = daypart(forSortMinutes: airingDisplay(subject)?.sortMinutes)
            grouped[part, default: []].append(subject)
        }
        return MacBroadcastDaypart.allCases.compactMap { part in
            guard let items = grouped[part], !items.isEmpty else { return nil }
            return MacBroadcastDaypartSection(daypart: part, subjects: items)
        }
    }

    static func cueStackCandidates(
        subjects: [Subject],
        isToday: Bool,
        now: Date,
        limit: Int = 5,
        isFollowed: (Subject) -> Bool,
        airingDisplay: (Subject) -> CalendarAiringDisplay?
    ) -> [Subject] {
        guard !subjects.isEmpty else { return [] }

        let ranked = subjects.enumerated().sorted { lhs, rhs in
            let lFollowed = isFollowed(lhs.element)
            let rFollowed = isFollowed(rhs.element)
            let lCountdown = countdown(for: airingDisplay(lhs.element), isToday: isToday, now: now)
            let rCountdown = countdown(for: airingDisplay(rhs.element), isToday: isToday, now: now)

            let lPriority = cuePriority(followed: lFollowed, countdown: lCountdown)
            let rPriority = cuePriority(followed: rFollowed, countdown: rCountdown)
            if lPriority != rPriority { return lPriority < rPriority }

            let lRating = lhs.element.rating ?? 0
            let rRating = rhs.element.rating ?? 0
            if lRating != rRating { return lRating > rRating }

            return lhs.offset < rhs.offset
        }
        return Array(ranked.prefix(max(1, limit)).map(\.element))
    }

    private static func cuePriority(followed: Bool, countdown: MacBroadcastCountdown) -> Int {
        switch (followed, countdown) {
        case (true, .airingNow), (true, .imminent): return 0
        case (true, .upcoming), (true, .justAired): return 1
        case (true, .scheduled), (true, .aired), (true, .unknown): return 2
        case (false, .airingNow), (false, .imminent): return 3
        case (false, .upcoming), (false, .justAired): return 4
        case (false, .scheduled): return 5
        case (false, .aired): return 6
        case (false, .unknown): return 7
        }
    }

    static func horizonMarkers(
        subjects: [Subject],
        isFollowed: (Subject) -> Bool,
        airingDisplay: (Subject) -> CalendarAiringDisplay?
    ) -> [MacBroadcastHorizonMarker] {
        subjects.compactMap { subject in
            guard let display = airingDisplay(subject) else { return nil }
            let clock = MacCalendarLogic.clockText(for: display) ?? display.shortLabel
            let phase = MacCalendarLogic.airingPhase(for: display)
            return MacBroadcastHorizonMarker(
                id: subject.id,
                subject: subject,
                clockText: clock,
                fraction: horizonFraction(forSortMinutes: display.sortMinutes),
                daypart: daypart(forSortMinutes: display.sortMinutes),
                isFollowed: isFollowed(subject),
                isAired: phase == .aired
            )
        }
    }

    static func weekMatrixColumns(
        days: [Date],
        referenceToday: Date,
        filter: MacBroadcastFilter,
        relativeLabel: (Date) -> String,
        subjectsForDay: (Date) -> [Subject],
        isFollowed: (Subject) -> Bool,
        airingDisplay: (Subject, Date) -> CalendarAiringDisplay?
    ) -> [MacBroadcastMatrixColumn] {
        let calendar = Calendar.current
        return days.map { day in
            let isToday = calendar.isDate(day, inSameDayAs: referenceToday)
            let rawSubjects = subjectsForDay(day)
            let visible = filteredSubjects(
                rawSubjects,
                filter: filter,
                isToday: isToday,
                isFollowed: isFollowed,
                airingDisplay: { airingDisplay($0, day) }
            )
            var buckets: [MacBroadcastDaypart: [Subject]] = [:]
            for subject in visible {
                let part = daypart(forSortMinutes: airingDisplay(subject, day)?.sortMinutes)
                buckets[part, default: []].append(subject)
            }
            return MacBroadcastMatrixColumn(
                day: day,
                relativeLabel: relativeLabel(day),
                isToday: isToday,
                totalCount: visible.count,
                followedCount: rawSubjects.filter(isFollowed).count,
                buckets: buckets
            )
        }
    }

    static func usesSideBySideStage(for width: CGFloat) -> Bool {
        width >= 860
    }
}

// MARK: - Integrated Control Strip (7/14-Day Cursor + 24h Interactive Optical Horizon)

struct MacBroadcastControlStrip: View {
    @Bindable var model: AppModel
    let days: [Date]
    let selectedDay: Date
    let referenceToday: Date
    let markers: [MacBroadcastHorizonMarker]
    let isSelectedToday: Bool
    let activeSubjectID: String?
    let dayRailNamespace: Namespace.ID
    let onSelectDay: (Date) -> Void
    let onFocusMarker: (Subject) -> Void
    let onInspectMarker: (Subject) -> Void

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @Environment(\.dokiIsScrolling) private var scrollActive

    @State private var hoveredMarkerID: String?

    private var hoveredMarker: MacBroadcastHorizonMarker? {
        guard let hoveredMarkerID else { return nil }
        return markers.first { $0.id == hoveredMarkerID }
    }

    private var consoleSurface: Color {
        if reduceTransparency {
            return scheme == .dark ? Color(red: 0.12, green: 0.125, blue: 0.15) : Color.white
        }
        return scheme == .dark ? Color.white.opacity(0.06) : Color.white.opacity(0.76)
    }

    private var borderColor: Color {
        scheme == .dark ? Color.white.opacity(0.11) : Color.black.opacity(0.07)
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        VStack(alignment: .leading, spacing: 10) {
            dayStripRow

            if !markers.isEmpty {
                Divider()
                    .opacity(scheme == .dark ? 0.18 : 0.35)
                horizonBar
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background {
            if reduceTransparency {
                shape.fill(consoleSurface)
            } else {
                shape
                    .fill(.ultraThinMaterial)
                    .overlay(shape.fill(consoleSurface.opacity(scheme == .dark ? 0.45 : 0.65)))
            }
        }
        .overlay {
            shape.strokeBorder(borderColor, lineWidth: 0.75)
        }
    }

    @ViewBuilder
    private var dayStripRow: some View {
        if model.calendarExtendedDays || days.count > 7 {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(days, id: \.self) { day in
                        dayPill(for: day)
                            .frame(width: 102)
                    }
                }
            }
            .accessibilityIdentifier("calendar-rail")
        } else {
            HStack(spacing: 8) {
                ForEach(days, id: \.self) { day in
                    dayPill(for: day)
                        .frame(maxWidth: .infinity)
                }
            }
            .accessibilityIdentifier("calendar-rail")
        }
    }

    private func dayPill(for day: Date) -> some View {
        let calendar = Calendar.current
        let selected = calendar.isDate(day, inSameDayAs: selectedDay)
        let isToday = calendar.isDate(day, inSameDayAs: referenceToday)
        let subjects = model.calendarSubjects(for: day)
        let hasFollowed = subjects.contains { model.calendarIsFollowed($0) }

        return MacBroadcastDayPill(
            day: day,
            relativeLabel: model.calendarRelativePrefix(for: day),
            count: subjects.count,
            selected: selected,
            isToday: isToday,
            hasFollowed: hasFollowed,
            selectionNamespace: dayRailNamespace
        ) {
            onSelectDay(day)
        }
    }

    private var horizonBar: some View {
        let nowDate = model.usesFixtures ? model.library.referenceDate : Date.now
        return TimelineView(.periodic(from: nowDate, by: (model.usesFixtures || scrollActive) ? 3600 : 30)) { context in
            let currentNow = model.usesFixtures ? model.library.referenceDate : context.date
            let nowFraction = MacBroadcastDeskLogic.nowHorizonFraction(now: currentNow)

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    HStack(spacing: 5) {
                        Image(systemName: "waveform.path.ecg")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(DokiTheme.accent)
                        Text("24h 放送光轨")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }

                    if let hovered = hoveredMarker {
                        let cd = MacBroadcastDeskLogic.countdown(
                            for: model.calendarAiringDisplay(for: hovered.subject, on: selectedDay),
                            isToday: isSelectedToday,
                            now: currentNow
                        )
                        HStack(spacing: 6) {
                            Circle()
                                .fill(hovered.daypart.tintColor)
                                .frame(width: 6, height: 6)
                            Text(hovered.clockText)
                                .font(.caption.weight(.bold).monospacedDigit())
                                .foregroundStyle(.primary)
                            Text(hovered.subject.title)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            Text("· \(cd.compactLabel)")
                                .font(.caption2.weight(.medium).monospacedDigit())
                                .foregroundStyle(cd.isLiveOrImminent ? DokiTheme.accent : .secondary)
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3)
                        .background(
                            scheme == .dark ? Color.white.opacity(0.11) : Color.black.opacity(0.055),
                            in: Capsule()
                        )
                        .transition(.opacity)
                    } else {
                        Text("悬停光点预览，点击定位导播监视器")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 4)

                    if isSelectedToday {
                        HStack(spacing: 4) {
                            Circle()
                                .fill(DokiTheme.accent)
                                .frame(width: 5, height: 5)
                            Text("NOW \(DateFormatter.localizedString(from: currentNow, dateStyle: .none, timeStyle: .short))")
                                .font(.caption2.weight(.bold).monospacedDigit())
                                .foregroundStyle(DokiTheme.accent)
                        }
                    }
                }
                .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: hoveredMarkerID)

                GeometryReader { geo in
                    let trackWidth = max(1, geo.size.width)
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(
                                LinearGradient(
                                    colors: [
                                        MacBroadcastDaypart.afternoon.tintColor.opacity(scheme == .dark ? 0.35 : 0.28),
                                        MacBroadcastDaypart.evening.tintColor.opacity(scheme == .dark ? 0.42 : 0.34),
                                        DokiTheme.accent.opacity(scheme == .dark ? 0.50 : 0.40),
                                        MacBroadcastDaypart.lateNight.tintColor.opacity(scheme == .dark ? 0.42 : 0.34)
                                    ],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                            )
                            .frame(height: 4)

                        if isSelectedToday {
                            let x = trackWidth * nowFraction
                            Capsule()
                                .fill(DokiTheme.accent)
                                .frame(width: 2.5, height: 18)
                                .shadow(color: DokiTheme.accent.opacity(0.55), radius: 4)
                                .position(x: x, y: geo.size.height * 0.5)
                                .allowsHitTesting(false)
                        }

                        ForEach(markers) { marker in
                            let isHovered = hoveredMarkerID == marker.id
                            let isActive = activeSubjectID == marker.id
                            let dotSize: CGFloat = (isHovered || isActive) ? 13 : (marker.isFollowed ? 10 : 8)
                            let x = trackWidth * marker.fraction

                            Button {
                                onFocusMarker(marker.subject)
                                onInspectMarker(marker.subject)
                            } label: {
                                ZStack {
                                    if marker.isFollowed || isActive || isHovered {
                                        Circle()
                                            .fill(marker.daypart.tintColor.opacity(0.24))
                                            .frame(width: dotSize + 8, height: dotSize + 8)
                                    }
                                    Circle()
                                        .fill(
                                            isActive || isHovered
                                                ? DokiTheme.accent
                                                : (marker.isFollowed
                                                    ? DokiTheme.accent
                                                    : (marker.isAired
                                                        ? Color.secondary.opacity(0.75)
                                                        : (scheme == .dark ? Color.white.opacity(0.90) : Color(white: 0.18))))
                                        )
                                        .frame(width: dotSize, height: dotSize)
                                        .overlay {
                                            Circle()
                                                .strokeBorder(
                                                    scheme == .dark ? Color.black.opacity(0.55) : Color.white.opacity(0.95),
                                                    lineWidth: 1.5
                                                )
                                        }
                                }
                                .frame(width: 24, height: 24)
                                .contentShape(Circle())
                            }
                            .buttonStyle(.plain)
                            .position(x: x, y: geo.size.height * 0.5)
                            .onHover { hovering in
                                if hovering {
                                    hoveredMarkerID = marker.id
                                    onFocusMarker(marker.subject)
                                } else if hoveredMarkerID == marker.id {
                                    hoveredMarkerID = nil
                                }
                            }
                            .help("\(marker.clockText) \(marker.subject.title)")
                        }
                    }
                }
                .frame(height: 24)

                GeometryReader { labelGeo in
                    let w = max(1, labelGeo.size.width)
                    let ticks: [(String, Int)] = [
                        ("06:00", 6 * 60),
                        ("10:00", 10 * 60),
                        ("14:00", 14 * 60),
                        ("18:00", 18 * 60),
                        ("21:00", 21 * 60),
                        ("00:00", 24 * 60),
                        ("03:00", 27 * 60)
                    ]
                    ZStack(alignment: .leading) {
                        ForEach(ticks, id: \.0) { label, mins in
                            let frac = MacBroadcastDeskLogic.horizonFraction(forSortMinutes: mins)
                            Text(label)
                                .font(.system(size: 10, weight: .medium, design: .rounded).monospacedDigit())
                                .foregroundStyle(.tertiary)
                                .position(x: w * frac, y: 7)
                        }
                    }
                }
                .frame(height: 14)
            }
            .accessibilityIdentifier("calendar-horizon-bar")
        }
    }
}

private struct MacBroadcastDayPill: View {
    let day: Date
    let relativeLabel: String
    let count: Int
    let selected: Bool
    let isToday: Bool
    let hasFollowed: Bool
    let selectionNamespace: Namespace.ID
    let action: () -> Void

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @State private var hovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
        let selectedInk = MacDesignTokens.ctaText(for: scheme)
        Button(action: action) {
            HStack(spacing: 6) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(relativeLabel)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(selected ? selectedInk.opacity(0.84) : (isToday ? MacDesignTokens.accent(for: scheme) : .secondary))
                        .lineLimit(1)

                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(day, format: .dateTime.day())
                            .font(.system(size: 17, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(selected ? selectedInk : .primary)

                        Text("\(count)部")
                            .font(.caption2.weight(.medium).monospacedDigit())
                            .foregroundStyle(selected ? selectedInk.opacity(0.75) : .secondary)
                    }
                }

                Spacer(minLength: 2)

                if hasFollowed {
                    Circle()
                        .fill(selected ? DokiTheme.accent : MacDesignTokens.accent(for: scheme))
                        .frame(width: 6, height: 6)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                ZStack {
                    if hovering && !selected {
                        shape.fill(MacDesignTokens.surface2(for: scheme, reduceTransparency: reduceTransparency))
                    } else if !selected {
                        shape.fill(scheme == .dark ? Color.white.opacity(0.035) : Color.black.opacity(0.025))
                    }
                    if selected {
                        shape
                            .fill(MacDesignTokens.ctaFill(for: scheme))
                            .shadow(
                                color: .black.opacity(scheme == .dark ? 0.34 : 0.15),
                                radius: 7,
                                y: 2
                            )
                            .matchedGeometryEffect(id: "mac-broadcast-day-selection", in: selectionNamespace)
                    }
                }
            }
            .overlay {
                shape.strokeBorder(
                    selected
                        ? .clear
                        : MacDiscoverPalette.cardStroke(for: scheme, hovering: hovering),
                    lineWidth: hovering ? 1 : 0.65
                )
            }
            .overlay(alignment: .bottom) {
                if isToday && !selected {
                    Capsule()
                        .fill(MacDesignTokens.accent(for: scheme))
                        .frame(width: 20, height: 2.5)
                        .padding(.bottom, 2)
                }
            }
            .scaleEffect(hovering && !selected && !reduceMotion ? 1.015 : 1.0)
            .animation(reduceMotion ? nil : MacMotion.micro, value: hovering)
        }
        .buttonStyle(MacCardTapButtonStyle(pressedScale: 0.97))
        .onHover { hovering = $0 }
        .accessibilityIdentifier("calendar-day-\(Int(day.timeIntervalSince1970))")
    }
}

// MARK: - Asymmetric 62/38 ON-AIR Monitor + Up Next Cue Stack

struct MacBroadcastOnAirStage: View {
    @Bindable var model: AppModel
    let activeSubject: Subject
    let cueSubjects: [Subject]
    let selectedDay: Date
    let isSelectedToday: Bool
    let effectiveWidth: CGFloat
    let onSelectCue: (Subject) -> Void
    let onInspect: (Subject) -> Void

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @Environment(\.dokiIsScrolling) private var scrollActive

    private var sideBySide: Bool {
        MacBroadcastDeskLogic.usesSideBySideStage(for: effectiveWidth)
    }

    private var monitorHeight: CGFloat {
        sideBySide ? 336 : 268
    }

    var body: some View {
        Group {
            if sideBySide {
                HStack(alignment: .top, spacing: 14) {
                    monitorCard
                        .frame(maxWidth: .infinity)
                        .frame(height: monitorHeight)

                    cueStackPanel
                        .frame(width: min(max(300, effectiveWidth * 0.34), 376))
                        .frame(height: monitorHeight)
                }
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    monitorCard
                        .frame(maxWidth: .infinity)
                        .frame(height: monitorHeight)

                    if cueSubjects.count > 1 {
                        cueStackPanel
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("calendar-onair-stage")
        .task(id: "\(activeSubject.id)|\(model.wideArtworkTriggerKey(for: activeSubject.id))") {
            await model.prepareWideArtwork(activeSubject.id)
        }
        .task(id: "\(activeSubject.id)|\(model.tmdbLanguage)") {
            guard model.needsChineseSynopsis(for: activeSubject) else { return }
            await model.enrichSubjectMetadataIfNeeded(activeSubject.id)
        }
    }

    private var monitorCard: some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        let display = model.calendarAiringDisplay(for: activeSubject, on: selectedDay)
        let daypart = MacBroadcastDeskLogic.daypart(forSortMinutes: display?.sortMinutes)
        let isFollowed = model.calendarIsFollowed(activeSubject)
        let hasCollection = model.hasCollection(for: activeSubject)
        let followTitle = hasCollection ? model.resolvedFollowState(for: activeSubject.id).title : "追番"
        let playIntent = model.externalPlayIntent(for: activeSubject)
        let nowDate = model.usesFixtures ? model.library.referenceDate : Date.now

        return TimelineView(.periodic(from: nowDate, by: (model.usesFixtures || scrollActive) ? 3600 : 15)) { context in
            let currentNow = model.usesFixtures ? model.library.referenceDate : context.date
            let countdown = MacBroadcastDeskLogic.countdown(for: display, isToday: isSelectedToday, now: currentNow)

            Color.clear
                .overlay {
                    DokiLandscapeArtwork(
                        subject: activeSubject,
                        wideState: model.wideArtworkState(for: activeSubject)
                    )
                    .id(activeSubject.id)
                    .transition(reduceMotion ? .identity : .opacity)
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.32), value: activeSubject.id)
                }
                .clipped()
                .overlay {
                    // Subtle cinema legibility veil only along bottom/left for typography
                    LinearGradient(
                        stops: [
                            .init(color: Color.black.opacity(0.18), location: 0.0),
                            .init(color: Color.black.opacity(0.06), location: 0.35),
                            .init(color: Color.black.opacity(0.68), location: 0.78),
                            .init(color: Color.black.opacity(0.86), location: 1.0)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                }
                .overlay {
                    VStack(alignment: .leading, spacing: 0) {
                        HStack(alignment: .center, spacing: 8) {
                            HStack(spacing: 6) {
                                Circle()
                                    .fill(countdown.isLiveOrImminent ? DokiTheme.accent : daypart.tintColor)
                                    .frame(width: 7, height: 7)
                                Text(countdown.stageCaption)
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(.white)
                                if let clock = MacCalendarLogic.clockText(for: display) {
                                    Text("·")
                                        .foregroundStyle(.white.opacity(0.5))
                                    Text("\(daypart.title) \(clock)")
                                        .font(.caption.weight(.semibold).monospacedDigit())
                                        .foregroundStyle(.white.opacity(0.92))
                                }
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Color.black.opacity(0.56), in: Capsule())
                            .overlay(Capsule().strokeBorder(Color.white.opacity(0.18), lineWidth: 0.75))

                            if isSelectedToday && display != nil {
                                Text(countdown.compactLabel)
                                    .font(.caption.weight(.bold).monospacedDigit())
                                    .contentTransition(.numericText())
                                    .foregroundStyle(countdown.isLiveOrImminent ? .white : .white.opacity(0.92))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(
                                        (countdown.isLiveOrImminent ? DokiTheme.accent : Color.black.opacity(0.52)),
                                        in: Capsule()
                                    )
                            }

                            Spacer(minLength: 8)

                            if isFollowed {
                                Label("在追", systemImage: "heart.fill")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 4.5)
                                    .background(DokiTheme.accent.opacity(0.88), in: Capsule())
                            }

                            if let rating = activeSubject.rating, rating > 0 {
                                HStack(spacing: 4) {
                                    Image(systemName: "star.fill")
                                        .font(.caption2)
                                        .foregroundStyle(Color(red: 1.0, green: 0.78, blue: 0.24))
                                    Text(String(format: "%.1f", rating))
                                        .font(.caption.weight(.bold).monospacedDigit())
                                        .foregroundStyle(.white)
                                }
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4.5)
                                .background(Color.black.opacity(0.56), in: Capsule())
                                .overlay(Capsule().strokeBorder(Color.white.opacity(0.16), lineWidth: 0.75))
                            }
                        }

                        Spacer(minLength: 10)

                        VStack(alignment: .leading, spacing: 8) {
                            DokiTitleArtwork(
                                subject: activeSubject,
                                width: 340,
                                height: 64,
                                resolutionGraceMilliseconds: 0,
                                alignment: .bottomLeading,
                                fallbackFontSize: 28,
                                fallbackFontWeight: .heavy,
                                fallbackColor: .white
                            )
                            .environment(\.colorScheme, .dark)
                            .shadow(color: .black.opacity(0.45), radius: 10, y: 3)

                            let synopsis = MacCatalogLogic.normalizedSynopsis(model.displaySynopsis(for: activeSubject))
                            if let synopsis, !synopsis.isEmpty {
                                Text(synopsis)
                                    .font(.callout)
                                    .foregroundStyle(Color.white.opacity(0.84))
                                    .lineLimit(2)
                                    .frame(maxWidth: 520, alignment: .leading)
                            }

                            HStack(spacing: 9) {
                                if playIntent.isPlayable {
                                    Button {
                                        model.playSubjectExternally(activeSubject)
                                    } label: {
                                        Label(playIntent.buttonTitle, systemImage: "play.fill")
                                    }
                                    .buttonStyle(MacPrimaryCTAButtonStyle(height: 34, horizontalPadding: 16))
                                } else {
                                    Button {
                                        model.pushMacSubject(activeSubject.id)
                                    } label: {
                                        Label("进入详情", systemImage: "arrow.up.right.square")
                                    }
                                    .buttonStyle(MacPrimaryCTAButtonStyle(height: 34, horizontalPadding: 16))
                                }

                                if playIntent.isPlayable {
                                    Button {
                                        model.pushMacSubject(activeSubject.id)
                                    } label: {
                                        Label("详情", systemImage: "info.circle")
                                            .font(.subheadline.weight(.medium))
                                            .foregroundStyle(.white)
                                            .padding(.horizontal, 12)
                                            .frame(height: 34)
                                            .background(Color.white.opacity(0.16), in: Capsule())
                                            .overlay(Capsule().strokeBorder(Color.white.opacity(0.24), lineWidth: 0.75))
                                    }
                                    .buttonStyle(.plain)
                                }

                                Menu {
                                    FollowStatusChoices(model: model, subject: activeSubject)
                                } label: {
                                    HStack(spacing: 5) {
                                        Image(systemName: hasCollection ? "checkmark" : "plus")
                                            .font(.caption.weight(.bold))
                                        Text(followTitle)
                                            .font(.subheadline.weight(.medium))
                                    }
                                    .foregroundStyle(.white)
                                }
                                .menuStyle(.borderlessButton)
                                .tint(.white)
                                .padding(.horizontal, 12)
                                .frame(height: 34)
                                .background(Color.white.opacity(0.16), in: Capsule())
                                .overlay(Capsule().strokeBorder(Color.white.opacity(0.24), lineWidth: 0.75))
                                .fixedSize()

                                Spacer(minLength: 4)

                                Button {
                                    onInspect(activeSubject)
                                } label: {
                                    Image(systemName: "sidebar.right")
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(.white)
                                        .frame(width: 34, height: 34)
                                        .background(Color.white.opacity(0.16), in: Circle())
                                        .overlay(Circle().strokeBorder(Color.white.opacity(0.24), lineWidth: 0.75))
                                }
                                .buttonStyle(.plain)
                                .help("在右侧快检抽屉中查看 (空格)")
                            }
                            .padding(.top, 2)
                        }
                    }
                    .padding(18)
                }
                .clipShape(shape)
                .overlay {
                    shape.strokeBorder(
                        scheme == .dark ? Color.white.opacity(0.14) : Color.black.opacity(0.08),
                        lineWidth: 0.75
                    )
                }
                .shadow(color: .black.opacity(scheme == .dark ? 0.32 : 0.12), radius: 14, y: 6)
                .contextMenu {
                    macSubjectContextMenu(subject: activeSubject, model: model)
                }
        }
    }

    private var cueStackPanel: some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        let surface: Color = reduceTransparency
            ? (scheme == .dark ? Color(red: 0.13, green: 0.135, blue: 0.16) : Color.white)
            : (scheme == .dark ? Color.white.opacity(0.065) : Color.white.opacity(0.78))

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(isSelectedToday ? "UP NEXT · 导播队列" : "当日焦点排片")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
                    .tracking(0.4)
                Spacer(minLength: 4)
                Text("\(cueSubjects.count) 部")
                    .font(.caption2.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 4)

            VStack(spacing: 6) {
                ForEach(cueSubjects) { subject in
                    MacBroadcastCueRow(
                        subject: subject,
                        display: model.calendarAiringDisplay(for: subject, on: selectedDay),
                        isFollowed: model.calendarIsFollowed(subject),
                        isSelectedToday: isSelectedToday,
                        referenceNow: model.usesFixtures ? model.library.referenceDate : Date.now,
                        isActive: subject.id == activeSubject.id,
                        onSelect: { onSelectCue(subject) },
                        onOpenDetail: { model.pushMacSubject(subject.id) }
                    )
                    .contextMenu {
                        macSubjectContextMenu(subject: subject, model: model)
                    }
                }
            }

            Spacer(minLength: 0)
        }
        .padding(12)
        .background {
            if reduceTransparency {
                shape.fill(surface)
            } else {
                shape
                    .fill(.ultraThinMaterial)
                    .overlay(shape.fill(surface.opacity(scheme == .dark ? 0.40 : 0.65)))
            }
        }
        .overlay {
            shape.strokeBorder(
                scheme == .dark ? Color.white.opacity(0.11) : Color.black.opacity(0.07),
                lineWidth: 0.75
            )
        }
        .accessibilityIdentifier("calendar-followed-spotlight")
    }
}

private struct MacBroadcastCueRow: View {
    let subject: Subject
    let display: CalendarAiringDisplay?
    let isFollowed: Bool
    let isSelectedToday: Bool
    let referenceNow: Date
    let isActive: Bool
    let onSelect: () -> Void
    let onOpenDetail: () -> Void

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @State private var hovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
        let clock = MacCalendarLogic.clockText(for: display) ?? "待定"
        let countdown = MacBroadcastDeskLogic.countdown(for: display, isToday: isSelectedToday, now: referenceNow)

        Button {
            if isActive {
                onOpenDetail()
            } else {
                onSelect()
            }
        } label: {
            HStack(spacing: 9) {
                Capsule()
                    .fill(isActive ? DokiTheme.accent : Color.clear)
                    .frame(width: 3, height: 28)

                DokiArtworkView(
                    assetName: subject.posterAsset,
                    title: subject.title,
                    accentHex: subject.accentHex,
                    remoteURL: subject.preferredCardPosterURL,
                    retainWhileLoading: true,
                    pixelLimit: 180,
                    animateTransition: false
                )
                .frame(width: 30, height: 42)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text(subject.title)
                            .font(.subheadline.weight(isActive ? .bold : .semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        if isFollowed {
                            Circle()
                                .fill(DokiTheme.accent)
                                .frame(width: 5, height: 5)
                        }
                    }

                    HStack(spacing: 6) {
                        Text(clock)
                            .font(.caption2.weight(.bold).monospacedDigit())
                            .foregroundStyle(isActive ? DokiTheme.accent : .secondary)
                        Text("·")
                            .foregroundStyle(.tertiary)
                        Text(countdown.compactLabel)
                            .font(.caption2.weight(.medium).monospacedDigit())
                            .foregroundStyle(countdown.isLiveOrImminent ? DokiTheme.accent : .secondary)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Image(systemName: isActive ? "chevron.right" : "play.circle")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(isActive ? DokiTheme.accent : .secondary.opacity(hovering ? 0.9 : 0.35))
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background {
                if isActive {
                    shape.fill(
                        scheme == .dark
                            ? DokiTheme.accent.opacity(0.16)
                            : DokiTheme.accent.opacity(0.10)
                    )
                } else if hovering {
                    shape.fill(scheme == .dark ? Color.white.opacity(0.07) : Color.black.opacity(0.04))
                }
            }
            .overlay {
                if isActive {
                    shape.strokeBorder(DokiTheme.accent.opacity(0.40), lineWidth: 0.75)
                }
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .macDebouncedHover(isHovering: $hovering)
        .onChange(of: hovering) { _, isHovering in
            if isHovering && !isActive {
                onSelect()
            }
        }
        .animation(reduceMotion ? nil : MacMotion.micro, value: isActive)
        .accessibilityIdentifier("spotlight-\(subject.id)")
    }
}

// MARK: - Daypart Deck Card (时段台播控卡)

struct MacBroadcastDaypartCard: View {
    let subject: Subject
    let model: AppModel
    let display: CalendarAiringDisplay?
    let daypart: MacBroadcastDaypart
    let isFollowed: Bool
    let isSelectedForInspect: Bool
    let synopsis: String?
    let onInspect: () -> Void

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @State private var hovering = false

    private var cardSurface: Color {
        if reduceTransparency {
            return scheme == .dark ? Color(red: 0.13, green: 0.135, blue: 0.16) : Color.white
        }
        return scheme == .dark ? Color.white.opacity(0.068) : Color.white.opacity(0.84)
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        let metadata = MacCatalogLogic.metadataLine(for: subject)
        let clock = MacCalendarLogic.clockText(for: display)
        let tag = MacCalendarLogic.statusTag(for: display)

        ZStack(alignment: .bottomTrailing) {
            Button {
                model.pushMacSubject(subject.id)
            } label: {
                HStack(alignment: .center, spacing: 12) {
                    VStack(spacing: 5) {
                        Text(clock ?? "待定")
                            .font(.system(size: clock != nil && clock!.count <= 5 ? 17 : 13, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(clock != nil ? .primary : .secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)

                        if let tag {
                            let tagColor: Color = tag.isAired
                                ? Color(red: 0.16, green: 0.66, blue: 0.36)
                                : Color(red: 0.88, green: 0.50, blue: 0.10)
                            Text(tag.text)
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(tagColor)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(tagColor.opacity(0.13), in: Capsule())
                        }
                    }
                    .frame(width: 58)

                    Capsule()
                        .fill(daypart.tintColor.opacity(scheme == .dark ? 0.55 : 0.45))
                        .frame(width: 2.5, height: 84)

                    DokiArtworkView(
                        assetName: subject.posterAsset,
                        title: subject.title,
                        accentHex: subject.accentHex,
                        remoteURL: subject.preferredCardPosterURL,
                        retainWhileLoading: true,
                        pixelLimit: 440,
                        animateTransition: true
                    )
                    .scaleEffect(hovering && !reduceMotion ? 1.035 : 1.0)
                    .frame(width: 78, height: 116)
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .strokeBorder(MacDiscoverPalette.cardStroke(for: scheme, hovering: false), lineWidth: 0.5)
                    }

                    VStack(alignment: .leading, spacing: 5) {
                        HStack(alignment: .center, spacing: 6) {
                            Text(subject.title)
                                .font(.headline.weight(.semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(1)

                            Spacer(minLength: 4)

                            if isFollowed {
                                Text("在追")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(DokiTheme.accent)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2)
                                    .background(DokiTheme.accent.opacity(0.14), in: Capsule())
                            }
                        }

                        if let rating = subject.rating, rating > 0 {
                            HStack(spacing: 5) {
                                MacFiveStarStrip(rating: rating)
                                Text(String(format: "%.1f", rating))
                                    .font(.caption.weight(.bold).monospacedDigit())
                                    .foregroundStyle(.primary)
                            }
                        }

                        if !metadata.isEmpty {
                            Text(metadata)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }

                        Group {
                            if model.isSynopsisResolving(for: subject) {
                                DokiSynopsisSkeleton()
                                    .padding(.top, 1)
                                    .transition(.opacity)
                            } else if let synopsis {
                                Text(synopsis)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.leading)
                                    .padding(.top, 1)
                                    .transition(.opacity)
                            }
                        }
                        .animation(.easeOut(duration: 0.2), value: model.isSynopsisResolving(for: subject))
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(11)
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: 140, alignment: .leading)
                .background(cardSurface, in: shape)
                .overlay {
                    shape.strokeBorder(
                        isSelectedForInspect
                            ? DokiTheme.accent.opacity(0.75)
                            : MacDiscoverPalette.cardStroke(for: scheme, hovering: hovering),
                        lineWidth: (isSelectedForInspect || hovering) ? 1.3 : 0.75
                    )
                }
                .contentShape(shape)
            }
            .buttonStyle(MacCardTapButtonStyle(pressedScale: 0.985))

            if hovering || isSelectedForInspect {
                HStack(spacing: 6) {
                    Button(action: onInspect) {
                        Image(systemName: "sidebar.right")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.primary)
                            .frame(width: 28, height: 28)
                            .background(
                                scheme == .dark ? Color.white.opacity(0.16) : Color.white.opacity(0.95),
                                in: Circle()
                            )
                            .shadow(color: .black.opacity(0.22), radius: 4, y: 1)
                    }
                    .buttonStyle(.plain)
                    .help("在右侧快检抽屉中查看")

                    let playIntent = model.externalPlayIntent(for: subject)
                    if playIntent.isPlayable {
                        Button {
                            model.playSubjectExternally(subject)
                        } label: {
                            Image(systemName: "play.fill")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(.black)
                                .frame(width: 28, height: 28)
                                .background(Color.white.opacity(0.96), in: Circle())
                                .shadow(color: .black.opacity(0.28), radius: 5, y: 2)
                        }
                        .buttonStyle(.plain)
                        .help(playIntent.helpText)
                    }
                }
                .padding(10)
                .transition(.opacity.combined(with: .scale(scale: 0.9)))
            }
        }
        .macDebouncedHover(isHovering: $hovering)
        .onChange(of: hovering) { _, isHovering in
            if isHovering { model.preheatHoverChapters(subjectID: subject.id) }
            else { model.cancelHoverChapterPreheat(subjectID: subject.id) }
        }
        .contextMenu {
            macSubjectContextMenu(subject: subject, model: model)
        }
        .accessibilityIdentifier("poster-\(subject.id)")
        .task(id: "\(subject.id)|\(model.tmdbLanguage)") {
            guard model.needsChineseSynopsis(for: subject) else { return }
            await model.enrichSubjectMetadataIfNeeded(subject.id)
        }
    }
}

// MARK: - 7-Day Panoramic Broadcast Matrix (一周全景排片矩)

struct MacBroadcastWeekMatrix: View {
    @Bindable var model: AppModel
    let columns: [MacBroadcastMatrixColumn]
    let selectedDay: Date
    let inspectedSubjectID: String?
    let effectiveWidth: CGFloat
    let onSelectDay: (Date) -> Void
    let onInspectSubject: (Subject, Date) -> Void

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiReduceTransparency) private var reduceTransparency

    private var activeDayparts: [MacBroadcastDaypart] {
        MacBroadcastDaypart.allCases.filter { part in
            columns.contains { !($0.buckets[part] ?? []).isEmpty }
        }
    }

    private var needsHorizontalScroll: Bool {
        columns.count > 7 || effectiveWidth < 940
    }

    var body: some View {
        Group {
            if needsHorizontalScroll {
                ScrollView(.horizontal, showsIndicators: true) {
                    matrixBody(columnWidth: 168)
                        .fixedSize(horizontal: true, vertical: false)
                }
            } else {
                matrixBody(columnWidth: nil)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("calendar-week-matrix")
    }

    private func matrixBody(columnWidth: CGFloat?) -> some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        let boardSurface: Color = reduceTransparency
            ? (scheme == .dark ? Color(red: 0.11, green: 0.115, blue: 0.14) : Color.white)
            : (scheme == .dark ? Color.white.opacity(0.045) : Color.white.opacity(0.72))

        return VStack(alignment: .leading, spacing: 14) {
            // Day Header Row
            HStack(alignment: .center, spacing: 10) {
                ForEach(columns) { col in
                    let isSelected = Calendar.current.isDate(col.day, inSameDayAs: selectedDay)
                    Button {
                        onSelectDay(col.day)
                    } label: {
                        HStack(spacing: 6) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(col.relativeLabel)
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(col.isToday ? DokiTheme.accent : (isSelected ? .primary : .secondary))
                                Text(col.day, format: .dateTime.month(.twoDigits).day(.twoDigits))
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 2)
                            Text("\(col.totalCount)")
                                .font(.caption2.weight(.bold).monospacedDigit())
                                .foregroundStyle(col.isToday ? .white : .secondary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(
                                    col.isToday
                                        ? DokiTheme.accent
                                        : (scheme == .dark ? Color.white.opacity(0.09) : Color.black.opacity(0.06)),
                                    in: Capsule()
                                )
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .frame(width: columnWidth, alignment: .leading)
                        .frame(maxWidth: columnWidth == nil ? .infinity : nil, alignment: .leading)
                        .background(
                            isSelected
                                ? (scheme == .dark ? DokiTheme.accent.opacity(0.18) : DokiTheme.accent.opacity(0.11))
                                : (scheme == .dark ? Color.white.opacity(0.04) : Color.black.opacity(0.025)),
                            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                        )
                        .overlay {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(
                                    isSelected ? DokiTheme.accent.opacity(0.45) : Color.clear,
                                    lineWidth: 1
                                )
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)

            if activeDayparts.isEmpty {
                Text("当前筛选条件下本周暂无排片")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 160)
            } else {
                ForEach(activeDayparts) { part in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 6) {
                            Image(systemName: part.symbolName)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(part.tintColor)
                            Text(part.title)
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(.primary)
                            Text(part.rangeText)
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.tertiary)
                        }

                        HStack(alignment: .top, spacing: 10) {
                            ForEach(columns) { col in
                                let items = col.buckets[part] ?? []
                                VStack(alignment: .leading, spacing: 7) {
                                    if items.isEmpty {
                                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                                            .strokeBorder(
                                                scheme == .dark ? Color.white.opacity(0.06) : Color.black.opacity(0.05),
                                                style: StrokeStyle(lineWidth: 0.75, dash: [4, 4])
                                            )
                                            .frame(height: 54)
                                    } else {
                                        ForEach(items) { subject in
                                            MacBroadcastMatrixTile(
                                                subject: subject,
                                                clockText: MacCalendarLogic.clockText(
                                                    for: model.calendarAiringDisplay(for: subject, on: col.day)
                                                ),
                                                daypart: part,
                                                isFollowed: model.calendarIsFollowed(subject),
                                                isSelected: inspectedSubjectID == subject.id,
                                                onInspect: { onInspectSubject(subject, col.day) },
                                                onOpenDetail: { model.pushMacSubject(subject.id) }
                                            )
                                            .contextMenu {
                                                macSubjectContextMenu(subject: subject, model: model)
                                            }
                                        }
                                    }
                                }
                                .frame(width: columnWidth, alignment: .topLeading)
                                .frame(maxWidth: columnWidth == nil ? .infinity : nil, alignment: .topLeading)
                            }
                        }
                    }
                    .padding(12)
                    .background(boardSurface, in: shape)
                    .overlay {
                        shape.strokeBorder(
                            scheme == .dark ? Color.white.opacity(0.09) : Color.black.opacity(0.06),
                            lineWidth: 0.75
                        )
                    }
                }
            }
        }
    }
}

private struct MacBroadcastMatrixTile: View {
    let subject: Subject
    let clockText: String?
    let daypart: MacBroadcastDaypart
    let isFollowed: Bool
    let isSelected: Bool
    let onInspect: () -> Void
    let onOpenDetail: () -> Void

    @Environment(\.colorScheme) private var scheme
    @State private var hovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        HStack(spacing: 7) {
            DokiArtworkView(
                assetName: subject.posterAsset,
                title: subject.title,
                accentHex: subject.accentHex,
                remoteURL: subject.preferredCardPosterURL,
                retainWhileLoading: true,
                pixelLimit: 140,
                animateTransition: false
            )
            .frame(width: 28, height: 40)
            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .strokeBorder(scheme == .dark ? Color.white.opacity(0.12) : Color.black.opacity(0.10), lineWidth: 0.5)
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text(clockText ?? "待定")
                        .font(.system(size: 10, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(isFollowed ? DokiTheme.accent : daypart.tintColor)
                    if isFollowed {
                        Circle()
                            .fill(DokiTheme.accent)
                            .frame(width: 4.5, height: 4.5)
                    }
                }
                Text(subject.title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(6)
        .background {
            shape.fill(
                isSelected
                    ? DokiTheme.accent.opacity(scheme == .dark ? 0.22 : 0.14)
                    : (hovering
                        ? (scheme == .dark ? Color.white.opacity(0.11) : Color.white)
                        : (scheme == .dark ? Color.white.opacity(0.055) : Color.white.opacity(0.92)))
            )
        }
        .overlay {
            shape.strokeBorder(
                isSelected
                    ? DokiTheme.accent.opacity(0.75)
                    : (isFollowed
                        ? DokiTheme.accent.opacity(0.35)
                        : (scheme == .dark ? Color.white.opacity(0.09) : Color.black.opacity(0.06))),
                lineWidth: isSelected ? 1.25 : 0.75
            )
        }
        .contentShape(shape)
        .onTapGesture(count: 2) { onOpenDetail() }
        .onTapGesture(count: 1) { onInspect() }
        .onHover { hovering = $0 }
        .accessibilityIdentifier("poster-\(subject.id)")
    }
}

// MARK: - Native Right-Side Quick Inspector Drawer

struct MacBroadcastInspectorPanel: View {
    @Bindable var model: AppModel
    let subject: Subject?
    let day: Date
    let isToday: Bool
    let onClose: () -> Void

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Group {
            if let subject {
                inspectorContent(for: subject)
            } else {
                ContentUnavailableView(
                    "选择一部番剧",
                    systemImage: "sparkles.tv",
                    description: Text("单击排片卡片、悬停 24h 光轨或按空格键即可在此快速预览。")
                )
            }
        }
        .accessibilityIdentifier("calendar-inspector")
    }

    private func inspectorContent(for subject: Subject) -> some View {
        let display = model.calendarAiringDisplay(for: subject, on: day)
        let nowDate = model.usesFixtures ? model.library.referenceDate : Date.now
        let countdown = MacBroadcastDeskLogic.countdown(for: display, isToday: isToday, now: nowDate)
        let playIntent = model.externalPlayIntent(for: subject)
        let hasCollection = model.hasCollection(for: subject)
        let followTitle = hasCollection ? model.resolvedFollowState(for: subject.id).title : "追番"
        let synopsis = MacCatalogLogic.normalizedSynopsis(model.displaySynopsis(for: subject))

        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("放送快检")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button(action: onClose) {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("关闭快检抽屉 (空格)")
                }

                Color.clear
                    .aspectRatio(16.0 / 9.0, contentMode: .fit)
                    .overlay {
                        DokiLandscapeArtwork(
                            subject: subject,
                            wideState: model.wideArtworkState(for: subject)
                        )
                    }
                    .clipped()
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(scheme == .dark ? Color.white.opacity(0.14) : Color.black.opacity(0.08), lineWidth: 0.75)
                    }

                VStack(alignment: .leading, spacing: 6) {
                    Text(subject.title)
                        .font(.title3.weight(.bold))
                        .foregroundStyle(.primary)

                    HStack(spacing: 6) {
                        Text(display?.label ?? "时间未定")
                            .font(.caption.weight(.bold).monospacedDigit())
                            .foregroundStyle(DokiTheme.accent)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(DokiTheme.accent.opacity(0.14), in: Capsule())

                        if isToday && display != nil {
                            Text(countdown.compactLabel)
                                .font(.caption.weight(.semibold).monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                HStack(spacing: 10) {
                    if let rating = subject.rating, rating > 0 {
                        Label(String(format: "%.1f", rating), systemImage: "star.fill")
                            .font(.subheadline.weight(.bold).monospacedDigit())
                            .foregroundStyle(MacDesignTokens.rating(for: scheme))
                    }
                    if subject.totalEpisodes > 0 {
                        Text("全 \(subject.totalEpisodes) 话")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                    }
                    if subject.year > 0 {
                        Text(String(subject.year))
                            .font(.caption.weight(.medium).monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }

                if !subject.genres.isEmpty {
                    Text(subject.genres.prefix(4).joined(separator: " · "))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                VStack(spacing: 8) {
                    if playIntent.isPlayable {
                        Button {
                            model.playSubjectExternally(subject)
                        } label: {
                            Label(playIntent.buttonTitle, systemImage: "play.fill")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(MacPrimaryCTAButtonStyle(height: 34, horizontalPadding: 14))
                    }

                    HStack(spacing: 8) {
                        Button {
                            model.pushMacSubject(subject.id)
                        } label: {
                            Label("完整详情", systemImage: "arrow.up.right.square")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.regular)

                        Menu {
                            FollowStatusChoices(model: model, subject: subject)
                        } label: {
                            Label(followTitle, systemImage: hasCollection ? "checkmark" : "plus")
                                .frame(maxWidth: .infinity)
                        }
                        .menuStyle(.borderedButton)
                    }
                }

                Divider()

                if let synopsis, !synopsis.isEmpty {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("剧情简介")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.secondary)
                        Text(synopsis)
                            .font(.callout)
                            .foregroundStyle(.primary.opacity(0.86))
                            .lineSpacing(3)
                    }
                }
            }
            .padding(14)
        }
        .task(id: "\(subject.id)|\(model.wideArtworkTriggerKey(for: subject.id))") {
            await model.prepareWideArtwork(subject.id)
        }
        .task(id: "\(subject.id)|\(model.tmdbLanguage)") {
            guard model.needsChineseSynopsis(for: subject) else { return }
            await model.enrichSubjectMetadataIfNeeded(subject.id)
        }
    }
}
