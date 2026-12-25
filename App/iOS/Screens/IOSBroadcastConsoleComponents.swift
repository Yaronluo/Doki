#if os(iOS)
import SwiftUI
import DokiCore
import DokiUI
import DokiAppCore

// MARK: - Broadcast Console Domain Models & Pure Logic

enum IOSBroadcastSlotState: Equatable, Sendable {
    case aired
    case upcoming
    case scheduled
    case unknown
}

enum IOSBroadcastFilter: String, CaseIterable, Equatable, Sendable {
    case all
    case followed
    case upcoming
}

enum IOSBroadcastDaypart: String, CaseIterable, Identifiable, Equatable, Sendable {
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
        case .afternoon: return Color(dokiHex: "F59E0B")
        case .evening: return Color(dokiHex: "F97316")
        case .primeTime: return IOSPalette.accent
        case .lateNight: return Color(dokiHex: "818CF8")
        case .unknown: return .secondary
        }
    }
}

enum IOSBroadcastCountdownState: Equatable, Sendable {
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

    var isUpcomingWindow: Bool {
        switch self {
        case .airingNow, .imminent: return true
        case .upcoming(let hours, _): return hours < 2
        default: return false
        }
    }

    var isAiredOrJustAired: Bool {
        switch self {
        case .aired, .justAired: return true
        default: return false
        }
    }

    var compactReadout: String {
        switch self {
        case .airingNow:
            return "正在播出"
        case .imminent(let minutes, let seconds):
            if minutes < 10 {
                return String(format: "%02d:%02d", max(0, minutes), max(0, seconds))
            }
            return "\(minutes) 分钟后"
        case .upcoming(let hours, let minutes):
            if hours == 0 {
                return "\(max(1, minutes)) 分钟后"
            }
            return String(format: "%dh %02dm", hours, max(0, minutes))
        case .justAired(let minutesAgo):
            if minutesAgo < 60 {
                return "\(max(1, minutesAgo)) 分钟前刚播"
            }
            let h = minutesAgo / 60
            return "\(h) 小时前已播"
        case .aired:
            return "今日已播"
        case .scheduled(let clock):
            return "\(clock) 播出"
        case .unknown:
            return "时刻待定"
        }
    }

    var heroCaption: String {
        switch self {
        case .airingNow: return "ON-AIR · 正在开播"
        case .imminent: return "即将开播"
        case .upcoming: return "距离开播"
        case .justAired: return "刚播可看"
        case .aired: return "今日已播"
        case .scheduled: return "排期时刻"
        case .unknown: return "放送排期"
        }
    }
}

struct IOSBroadcastSlotGroup: Identifiable, Equatable {
    let id: String
    let clockText: String
    let state: IOSBroadcastSlotState
    let sortMinutes: Int?
    let subjects: [Subject]

    init(
        id: String,
        clockText: String,
        state: IOSBroadcastSlotState,
        sortMinutes: Int? = nil,
        subjects: [Subject]
    ) {
        self.id = id
        self.clockText = clockText
        self.state = state
        self.sortMinutes = sortMinutes
        self.subjects = subjects
    }
}

struct IOSBroadcastDaypartSection: Identifiable, Equatable {
    let id: String
    let daypart: IOSBroadcastDaypart
    let startGlobalIndex: Int
    let groups: [IOSBroadcastSlotGroup]
}

struct IOSBroadcastHorizonNode: Identifiable, Equatable {
    let id: String
    let slotID: String
    let clockText: String
    let sortMinutes: Int
    let position: Double
    let isFollowed: Bool
    let isUpcoming: Bool
    let isMatchedByFilter: Bool
    let subjects: [Subject]
}

enum IOSBroadcastLogic {
    static func parseClockAndState(_ shortLabel: String?) -> (clock: String, state: IOSBroadcastSlotState) {
        guard let raw = shortLabel?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return ("时刻待定", .unknown)
        }
        if raw.hasPrefix("已播 ") {
            return (String(raw.dropFirst(3)), .aired)
        }
        if raw.hasPrefix("稍后 ") {
            return (String(raw.dropFirst(3)), .upcoming)
        }
        return (raw, .scheduled)
    }

    static func groupByTimeSlot(
        subjects: [Subject],
        shortLabelProvider: (Subject) -> String?
    ) -> [IOSBroadcastSlotGroup] {
        groupByTimeSlot(subjects: subjects) { subject in
            let label = shortLabelProvider(subject)
            return (label, nil)
        }
    }

    static func groupByTimeSlot(
        subjects: [Subject],
        slotInfoProvider: (Subject) -> (shortLabel: String?, sortMinutes: Int?)
    ) -> [IOSBroadcastSlotGroup] {
        var groups: [IOSBroadcastSlotGroup] = []
        for subject in subjects {
            let info = slotInfoProvider(subject)
            let parsed = parseClockAndState(info.shortLabel)
            if let last = groups.last, last.clockText == parsed.clock, last.state == parsed.state {
                groups[groups.count - 1] = IOSBroadcastSlotGroup(
                    id: last.id,
                    clockText: last.clockText,
                    state: last.state,
                    sortMinutes: last.sortMinutes ?? info.sortMinutes,
                    subjects: last.subjects + [subject]
                )
            } else {
                groups.append(
                    IOSBroadcastSlotGroup(
                        id: "\(groups.count)-\(parsed.clock)-\(parsed.state)",
                        clockText: parsed.clock,
                        state: parsed.state,
                        sortMinutes: info.sortMinutes,
                        subjects: [subject]
                    )
                )
            }
        }
        return groups
    }

    static func daypart(forSortMinutes sortMinutes: Int?, state: IOSBroadcastSlotState) -> IOSBroadcastDaypart {
        guard state != .unknown, let minutes = sortMinutes else { return .unknown }
        let normalized = ((minutes % (24 * 60)) + 24 * 60) % (24 * 60)
        // Late-night anime slots: 23:00–05:59 (or shifted > 24:00)
        if minutes >= 23 * 60 || normalized < 6 * 60 {
            return .lateNight
        }
        if normalized >= 20 * 60 {
            return .primeTime
        }
        if normalized >= 17 * 60 {
            return .evening
        }
        return .afternoon
    }

    static func sectionsByDaypart(from groups: [IOSBroadcastSlotGroup]) -> [IOSBroadcastDaypartSection] {
        var sections: [IOSBroadcastDaypartSection] = []
        for (index, group) in groups.enumerated() {
            let part = daypart(forSortMinutes: group.sortMinutes, state: group.state)
            if let last = sections.last, last.daypart == part {
                sections[sections.count - 1] = IOSBroadcastDaypartSection(
                    id: last.id,
                    daypart: last.daypart,
                    startGlobalIndex: last.startGlobalIndex,
                    groups: last.groups + [group]
                )
            } else {
                sections.append(
                    IOSBroadcastDaypartSection(
                        id: "\(sections.count)-\(part.rawValue)",
                        daypart: part,
                        startGlobalIndex: index,
                        groups: [group]
                    )
                )
            }
        }
        return sections
    }

    static func shouldInsertNowDivider(
        before index: Int,
        in groups: [IOSBroadcastSlotGroup],
        isToday: Bool
    ) -> Bool {
        guard isToday, index > 0, groups.indices.contains(index) else { return false }
        return groups[index].state == .upcoming && groups[index - 1].state == .aired
    }

    static func countdownState(
        sortMinutes: Int?,
        now: Date,
        isToday: Bool,
        fallbackClock: String?,
        calendar: Calendar = .current
    ) -> IOSBroadcastCountdownState {
        guard let sortMinutes else {
            if let fallbackClock, !fallbackClock.isEmpty, fallbackClock != "时刻待定" {
                return .scheduled(clock: fallbackClock)
            }
            return .unknown
        }
        guard isToday else {
            let clock = fallbackClock.flatMap { $0.isEmpty ? nil : $0 } ?? formattedClock(fromMinutes: sortMinutes)
            return .scheduled(clock: clock)
        }
        let comps = calendar.dateComponents([.hour, .minute, .second], from: now)
        let nowTotalSeconds = ((comps.hour ?? 0) * 60 + (comps.minute ?? 0)) * 60 + (comps.second ?? 0)
        let slotTotalSeconds = sortMinutes * 60
        let deltaSeconds = slotTotalSeconds - nowTotalSeconds

        if deltaSeconds > 0 {
            let totalMinutes = deltaSeconds / 60
            let remSeconds = deltaSeconds % 60
            if totalMinutes < 60 {
                return .imminent(minutes: totalMinutes, seconds: remSeconds)
            }
            return .upcoming(hours: totalMinutes / 60, minutes: totalMinutes % 60)
        }
        let elapsedMinutes = (-deltaSeconds) / 60
        if elapsedMinutes <= 25 {
            return .airingNow
        }
        if elapsedMinutes <= 180 {
            return .justAired(minutesAgo: elapsedMinutes)
        }
        return .aired
    }

    static func formattedClock(fromMinutes minutes: Int) -> String {
        let normalized = ((minutes % (24 * 60)) + 24 * 60) % (24 * 60)
        return String(format: "%02d:%02d", normalized / 60, normalized % 60)
    }

    static func spotlightSubject(
        in subjects: [Subject],
        followedIDs: Set<String>,
        shortLabelProvider: (Subject) -> String?
    ) -> Subject? {
        guard !subjects.isEmpty else { return nil }

        func state(of subject: Subject) -> IOSBroadcastSlotState {
            parseClockAndState(shortLabelProvider(subject)).state
        }

        if let firstUpcomingFollowed = subjects.first(where: {
            followedIDs.contains($0.id) && state(of: $0) == .upcoming
        }) {
            return firstUpcomingFollowed
        }

        let followed = subjects.filter { followedIDs.contains($0.id) }
        if let bestFollowed = followed.max(by: { ($0.rating ?? 0) < ($1.rating ?? 0) }) {
            let topRating = bestFollowed.rating ?? 0
            return followed.first { ($0.rating ?? 0) == topRating } ?? bestFollowed
        }

        let upcoming = subjects.filter { state(of: $0) == .upcoming }
        if let bestUpcoming = upcoming.max(by: { ($0.rating ?? 0) < ($1.rating ?? 0) }) {
            let topRating = bestUpcoming.rating ?? 0
            return upcoming.first { ($0.rating ?? 0) == topRating } ?? bestUpcoming
        }

        if let bestOverall = subjects.max(by: { ($0.rating ?? 0) < ($1.rating ?? 0) }) {
            let topRating = bestOverall.rating ?? 0
            return subjects.first { ($0.rating ?? 0) == topRating } ?? bestOverall
        }

        return subjects.first
    }

    /// Builds an ordered deck of spotlight candidates for the swipeable ON-AIR stage.
    /// First element always matches `spotlightSubject(in:followedIDs:shortLabelProvider:)`.
    static func spotlightCandidates(
        in subjects: [Subject],
        followedIDs: Set<String>,
        shortLabelProvider: (Subject) -> String?,
        limit: Int = 5
    ) -> [Subject] {
        guard !subjects.isEmpty, limit > 0 else { return [] }
        var ordered: [Subject] = []
        var seen = Set<String>()

        func append(_ subject: Subject) {
            guard ordered.count < limit, seen.insert(subject.id).inserted else { return }
            ordered.append(subject)
        }

        if let primary = spotlightSubject(in: subjects, followedIDs: followedIDs, shortLabelProvider: shortLabelProvider) {
            append(primary)
        }

        func state(of subject: Subject) -> IOSBroadcastSlotState {
            parseClockAndState(shortLabelProvider(subject)).state
        }

        let upcomingFollowed = subjects.filter { followedIDs.contains($0.id) && state(of: $0) == .upcoming }
        let otherFollowed = subjects
            .filter { followedIDs.contains($0.id) && !seen.contains($0.id) }
            .sorted { ($0.rating ?? 0) > ($1.rating ?? 0) }
        let upcomingAll = subjects
            .filter { state(of: $0) == .upcoming && !seen.contains($0.id) }
            .sorted { ($0.rating ?? 0) > ($1.rating ?? 0) }
        let remaining = subjects
            .filter { !seen.contains($0.id) }
            .sorted { ($0.rating ?? 0) > ($1.rating ?? 0) }

        for bucket in [upcomingFollowed, otherFollowed, upcomingAll, remaining] {
            for item in bucket {
                append(item)
            }
        }
        return ordered
    }

    static func horizonNodes(
        from groups: [IOSBroadcastSlotGroup],
        followedIDs: Set<String>,
        visibleIDs: Set<String>
    ) -> (nodes: [IOSBroadcastHorizonNode], windowStart: Int, windowEnd: Int) {
        let timedGroups = groups.compactMap { group -> (IOSBroadcastSlotGroup, Int)? in
            guard group.state != .unknown, let mins = group.sortMinutes else { return nil }
            return (group, mins)
        }
        guard !timedGroups.isEmpty else {
            return ([], 12 * 60, 26 * 60)
        }
        let minMinutes = timedGroups.map(\.1).min() ?? 12 * 60
        let maxMinutes = timedGroups.map(\.1).max() ?? 25 * 60
        let windowStart = min(12 * 60, max(0, ((minMinutes / 60) * 60) - 60))
        let windowEnd = max(25 * 60, ((maxMinutes / 60) * 60) + 60)

        let nodes = timedGroups.map { group, mins in
            IOSBroadcastHorizonNode(
                id: group.id,
                slotID: group.id,
                clockText: group.clockText,
                sortMinutes: mins,
                position: horizonFraction(minutes: mins, windowStart: windowStart, windowEnd: windowEnd),
                isFollowed: group.subjects.contains { followedIDs.contains($0.id) },
                isUpcoming: group.state == .upcoming,
                isMatchedByFilter: group.subjects.contains { visibleIDs.contains($0.id) },
                subjects: group.subjects
            )
        }
        return (nodes, windowStart, windowEnd)
    }

    static func horizonFraction(minutes: Int, windowStart: Int, windowEnd: Int) -> Double {
        let span = max(60, windowEnd - windowStart)
        return min(1.0, max(0.0, Double(minutes - windowStart) / Double(span)))
    }

    static func spectrumBarFraction(count: Int, maxCount: Int) -> Double {
        guard count > 0 else { return 0.14 }
        let safeMax = max(1, maxCount)
        let ratio = Double(count) / Double(safeMax)
        return min(1.0, max(0.26, ratio))
    }

    static func isFeatureRow(
        isFollowed: Bool,
        countdown: IOSBroadcastCountdownState
    ) -> Bool {
        isFollowed || countdown.isLiveOrImminent
    }

    struct FanBladeLayout: Equatable, Sendable {
        let angleDegrees: Double
        let scale: Double
        let opacity: Double
        let zIndex: Double
    }

    /// Computes true radial rotated fan blade angle, scale, opacity, and z-order relative to
    /// the continuous vertical wheel offset (`activeOffset` in fractional day indices).
    static func fanBladeLayout(
        index: Int,
        activeOffset: Double,
        angleStepDegrees: Double = 12.2
    ) -> FanBladeLayout {
        let delta = Double(index) - activeOffset
        let clampedDelta = min(3.4, max(-3.4, delta))
        let absDelta = abs(clampedDelta)
        let angle = clampedDelta * angleStepDegrees
        let scale = max(0.84, 1.04 - absDelta * 0.055)
        // Smoothly fade spokes out near the upper/lower tips of the crescent so text never clips harshly at the left bezel.
        let opacity = max(0.0, min(1.0, 1.0 - max(0.0, absDelta - 0.6) * 0.36))
        let zIndex = 10.0 - absDelta
        return FanBladeLayout(
            angleDegrees: angle,
            scale: scale,
            opacity: opacity,
            zIndex: zIndex
        )
    }

    /// Snaps a continuous wheel offset + predicted vertical drag velocity to a valid day index.
    static func snappedFanIndex(
        from offset: Double,
        predictedDeltaIndices: Double = 0,
        count: Int
    ) -> Int {
        guard count > 0 else { return 0 }
        let projected = offset + predictedDeltaIndices
        return min(count - 1, max(0, Int(projected.rounded())))
    }

    static func compactDayNumber(from date: Date, calendar: Calendar = .current) -> String {
        String(calendar.component(.day, from: date))
    }

    static func normalizedSynopsis(_ raw: String) -> String? {
        IOSSubjectDetailView.normalizedSynopsis(raw)
    }

    static func gridBadgeText(forShortLabel shortLabel: String?) -> String? {
        let parsed = parseClockAndState(shortLabel)
        guard parsed.state != .unknown else { return nil }
        return parsed.clock
    }

    static func gridBadgeText(for display: CalendarAiringDisplay?) -> String? {
        gridBadgeText(forShortLabel: display?.shortLabel)
    }
}

// MARK: - Ambient Mesh Backdrop (Light & Dark Adaptive)

struct IOSBroadcastAmbientMesh: View {
    let subject: Subject?
    let daypartTint: Color

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiPureBlackDark) private var pureBlack
    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @State private var extractor = IOSPosterColorExtractor.shared

    var body: some View {
        let base = IOSPalette.background(for: scheme, pureBlack: pureBlack)
        let ambient = reduceTransparency ? base : extractor.ambientColor(for: subject, scheme: scheme)
        let accentMix = reduceTransparency ? base : daypartTint

        Group {
            if reduceTransparency {
                base
            } else {
                MeshGradient(
                    width: 3,
                    height: 3,
                    points: [
                        [0.0, 0.0], [0.5, 0.0], [1.0, 0.0],
                        [0.0, 0.45], [0.52, 0.40], [1.0, 0.48],
                        [0.0, 1.0], [0.5, 1.0], [1.0, 1.0]
                    ],
                    colors: meshColors(base: base, ambient: ambient, accentMix: accentMix)
                )
            }
        }
        .frame(height: 500)
        .mask {
            LinearGradient(
                stops: [
                    .init(color: .black, location: 0.0),
                    .init(color: .black.opacity(0.85), location: 0.55),
                    .init(color: .clear, location: 1.0)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        .ignoresSafeArea(edges: .top)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.45), value: subject?.id)
        .task(id: subject?.id) {
            if let subject {
                await extractor.primeIfNeeded(for: subject)
            }
        }
    }

    private func meshColors(base: Color, ambient: Color, accentMix: Color) -> [Color] {
        if scheme == .dark {
            return [
                ambient.opacity(0.90), accentMix.opacity(0.32), ambient.opacity(0.75),
                ambient.opacity(0.42), accentMix.opacity(0.18), base.opacity(0.92),
                base, base, base
            ]
        } else {
            return [
                ambient.opacity(0.62), accentMix.opacity(0.18), ambient.opacity(0.45),
                ambient.opacity(0.24), accentMix.opacity(0.08), base.opacity(0.96),
                base, base, base
            ]
        }
    }
}

// MARK: - Flagship ON-AIR Spotlight Stage

struct IOSBroadcastOnAirStage: View {
    @Bindable var model: AppModel
    let candidates: [Subject]
    let selectedDay: Date
    let isToday: Bool
    let referenceNow: Date
    @Binding var activeSubjectID: String?
    let zoomNamespace: Namespace.ID
    let zoomCoordinator: IOSZoomCoordinator
    let onToggleReminder: (Subject) -> Void
    let onContextMenu: (Subject) -> AnyView

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    @State private var pulsePhase = false

    private var stageHeight: CGFloat {
        horizontalSizeClass == .regular ? 240 : 212
    }

    var body: some View {
        VStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 12) {
                    ForEach(candidates) { subject in
                        stageCard(for: subject)
                            .containerRelativeFrame(.horizontal)
                            .scrollTransition(.interactive, axis: .horizontal) { content, phase in
                                content
                                    .scaleEffect(reduceMotion ? 1.0 : (phase.isIdentity ? 1.0 : 0.94))
                                    .opacity(reduceMotion ? 1.0 : (phase.isIdentity ? 1.0 : 0.72))
                            }
                            .id(subject.id)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.viewAligned)
            .scrollPosition(id: $activeSubjectID)
            .frame(height: stageHeight)
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            .shadow(
                color: Color.black.opacity(scheme == .dark ? 0.38 : 0.14),
                radius: 16,
                y: 8
            )
            .accessibilityIdentifier("calendar-onair-stage")

            if candidates.count > 1 {
                HStack(spacing: 6) {
                    ForEach(candidates) { subject in
                        let isActive = (activeSubjectID ?? candidates.first?.id) == subject.id
                        Capsule(style: .continuous)
                            .fill(
                                isActive
                                    ? IOSPalette.accent
                                    : Color.primary.opacity(scheme == .dark ? 0.24 : 0.18)
                            )
                            .frame(width: isActive ? 18 : 6, height: 5)
                            .animation(reduceMotion ? nil : .snappy(duration: 0.24), value: isActive)
                    }
                }
                .padding(.top, 2)
                .accessibilityHidden(true)
            }
        }
        .onAppear {
            if activeSubjectID == nil || !candidates.contains(where: { $0.id == activeSubjectID }) {
                activeSubjectID = candidates.first?.id
            }
            if !reduceMotion {
                withAnimation(.easeInOut(duration: 1.5).repeatForever(autoreverses: true)) {
                    pulsePhase = true
                }
            }
        }
        .onChange(of: candidates.map(\.id)) { _, ids in
            if let current = activeSubjectID, ids.contains(current) { return }
            activeSubjectID = ids.first
        }
    }

    private func stageCard(for subject: Subject) -> some View {
        let display = model.calendarAiringDisplay(for: subject, on: selectedDay)
        let parsed = IOSBroadcastLogic.parseClockAndState(display?.shortLabel)
        let isFollowed = model.calendarIsFollowed(subject)
        let wideState = model.wideArtworkState(for: subject)
        let playIntent = model.externalPlayIntent(for: subject)
        let reminderOn = model.isAiringReminderEnabled(for: subject)
        let sourceID = "calstage-\(subject.id)"

        return TimelineView(.periodic(from: referenceNow, by: isToday ? 15 : 3600)) { timeline in
            let now = model.usesFixtures ? referenceNow : timeline.date
            let countdown = IOSBroadcastLogic.countdownState(
                sortMinutes: display?.sortMinutes,
                now: now,
                isToday: isToday,
                fallbackClock: parsed.clock
            )
            let showQuickPlay = isToday && countdown.isAiredOrJustAired && playIntent.isPlayable

            ZStack(alignment: .bottomLeading) {
                // 16:9 Canonical Backdrop or soft-focus poster mist — strictly bounded to card frame
                Color.clear
                    .overlay {
                        stageBackdrop(subject: subject, wideState: wideState)
                    }
                    .clipped()

                // Cinema legibility scrim (always crisp white foreground over artwork)
                LinearGradient(
                    stops: [
                        .init(color: .black.opacity(0.36), location: 0.0),
                        .init(color: .black.opacity(0.12), location: 0.32),
                        .init(color: .black.opacity(0.60), location: 0.66),
                        .init(color: .black.opacity(0.90), location: 1.0)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )

                // Navigation link covering artwork + title area
                NavigationLink(value: AppRoute.subject(subject.id)) {
                    Color.clear
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .simultaneousGesture(
                    TapGesture().onEnded {
                        zoomCoordinator.register(sourceID: sourceID, for: subject.id)
                    }
                )

                // Foreground overlay
                VStack(alignment: .leading, spacing: 0) {
                    // Top status pill row
                    HStack(spacing: 8) {
                        onAirStatusPill(
                            countdown: countdown,
                            isFollowed: isFollowed,
                            clock: parsed.clock
                        )

                        Spacer(minLength: 8)

                        if let rating = subject.rating, rating > 0 {
                            HStack(spacing: 3) {
                                Image(systemName: "star.fill")
                                    .font(.caption2)
                                    .foregroundStyle(IOSPalette.ratingGold)
                                Text(String(format: "%.1f", rating))
                                    .font(.caption.weight(.bold).monospacedDigit())
                                    .foregroundStyle(.white)
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 5)
                            .background(.black.opacity(0.46), in: Capsule())
                            .overlay {
                                Capsule().strokeBorder(.white.opacity(0.18), lineWidth: 0.5)
                            }
                        }
                    }

                    Spacer(minLength: 8)

                    // Bottom title + Flighty countdown ticker + glass CTA
                    HStack(alignment: .bottom, spacing: 12) {
                        VStack(alignment: .leading, spacing: 7) {
                            if subject.titleLogoURL != nil {
                                DokiTitleArtwork(
                                    subject: subject,
                                    width: 210,
                                    height: 44,
                                    resolutionGraceMilliseconds: 220,
                                    alignment: .leading,
                                    fallbackFontSize: 21,
                                    fallbackFontWeight: .bold,
                                    fallbackColor: .white
                                )
                                // Stage card always sits over a dark cinema scrim, so force dark scheme
                                // for TitleLogoContrastAnalyzer to add soft white halo behind dark logos.
                                .environment(\.colorScheme, .dark)
                                .allowsHitTesting(false)
                            } else {
                                Text(subject.title)
                                    .font(.title3.weight(.bold))
                                    .foregroundStyle(.white)
                                    .lineLimit(2)
                                    .shadow(color: .black.opacity(0.6), radius: 6, y: 2)
                                    .allowsHitTesting(false)
                            }

                            // Flighty-inspired precision clock & live countdown ticker
                            HStack(spacing: 7) {
                                Text(parsed.clock)
                                    .font(.system(size: 13, weight: .bold, design: .rounded).monospacedDigit())
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3.5)
                                    .background(.white.opacity(0.16), in: Capsule())

                                Text(countdown.compactReadout)
                                    .font(.system(size: 13, weight: .bold, design: .rounded).monospacedDigit())
                                    .foregroundStyle(
                                        countdown.isLiveOrImminent
                                            ? IOSPalette.accent
                                            : .white.opacity(0.92)
                                    )
                                    .contentTransition(.numericText(countsDown: true))
                                    .animation(reduceMotion ? nil : .snappy(duration: 0.25), value: countdown.compactReadout)

                                if let firstGenre = subject.genres.first, !firstGenre.isEmpty {
                                    Text("·")
                                        .font(.caption)
                                        .foregroundStyle(.white.opacity(0.42))
                                    Text(firstGenre)
                                        .font(.caption2.weight(.medium))
                                        .foregroundStyle(.white.opacity(0.76))
                                        .lineLimit(1)
                                }
                            }
                            .allowsHitTesting(false)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)

                        // Contextual right glass CTA (Play if aired & playable, else Reminder)
                        if showQuickPlay {
                            Button {
                                model.playSubjectExternally(subject)
                            } label: {
                                Label("播放", systemImage: "play.fill")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 9)
                                    .background(IOSPalette.accent, in: Capsule())
                                    .shadow(color: IOSPalette.accent.opacity(0.45), radius: 10, y: 3)
                            }
                            .buttonStyle(IOSPressScaleButtonStyle())
                            .accessibilityIdentifier("calendar-stage-play-\(subject.id)")
                        } else {
                            Button {
                                onToggleReminder(subject)
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: reminderOn ? "bell.fill" : "bell")
                                        .font(.caption.weight(.bold))
                                        .symbolEffect(.wiggle, value: reminderOn)
                                    Text(reminderOn ? "已提醒" : "提醒")
                                        .font(.caption.weight(.bold))
                                }
                                .foregroundStyle(.white)
                                .padding(.horizontal, 13)
                                .padding(.vertical, 9)
                                .background(
                                    reminderOn
                                        ? IOSPalette.accent.opacity(0.92)
                                        : Color.white.opacity(0.20),
                                    in: Capsule()
                                )
                                .overlay {
                                    Capsule()
                                        .strokeBorder(.white.opacity(reminderOn ? 0.42 : 0.30), lineWidth: 0.7)
                                }
                            }
                            .buttonStyle(IOSPressScaleButtonStyle())
                            .accessibilityIdentifier("calendar-stage-reminder-\(subject.id)")
                        }
                    }
                }
                .padding(16)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [.white.opacity(0.28), .white.opacity(0.06)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 0.8
                    )
            }
            .modifier(OptionalZoomSourceModifier(sourceID: sourceID, namespace: zoomNamespace))
            .contextMenu {
                onContextMenu(subject)
            }
            .task(id: model.wideArtworkTriggerKey(for: subject.id)) {
                await model.prepareWideArtwork(subject.id)
            }
        }
    }

    @ViewBuilder
    private func stageBackdrop(subject: Subject, wideState: WideArtworkState) -> some View {
        switch wideState {
        case .ready, .mapFallback, .resolving:
            DokiLandscapeArtwork(subject: subject, wideState: wideState)
        case .unavailable:
            // Soft-focus poster brand mist (never hard-crops vertical poster into sharp 16:9)
            GeometryReader { geo in
                ZStack {
                    Color(dokiHex: subject.accentHex).opacity(0.48)
                    DokiArtworkView(
                        assetName: subject.posterAsset,
                        title: subject.title,
                        accentHex: subject.accentHex,
                        remoteURL: subject.preferredCardPosterURL,
                        retainWhileLoading: true,
                        pixelLimit: 360
                    )
                    .scaledToFill()
                    .frame(width: geo.size.width, height: geo.size.height)
                    .blur(radius: reduceTransparency ? 12 : 24)
                    .scaleEffect(1.22)
                    .saturation(1.24)
                    .opacity(0.90)

                    // Crisp editorial inset poster floating upper-trailing, clear of bottom CTA
                    HStack {
                        Spacer()
                        VStack {
                            DokiArtworkView(
                                assetName: subject.posterAsset,
                                title: subject.title,
                                accentHex: subject.accentHex,
                                remoteURL: subject.preferredCardPosterURL,
                                retainWhileLoading: true,
                                pixelLimit: 420
                            )
                            .frame(width: 66, height: 99)
                            .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                            .overlay {
                                RoundedRectangle(cornerRadius: 11, style: .continuous)
                                    .strokeBorder(.white.opacity(0.28), lineWidth: 0.7)
                            }
                            .rotationEffect(.degrees(reduceMotion ? 0 : 2.5))
                            .shadow(color: .black.opacity(0.42), radius: 12, y: 6)
                            .padding(.top, 46)
                            .padding(.trailing, 18)
                            Spacer()
                        }
                    }
                }
                .frame(width: geo.size.width, height: geo.size.height)
                .clipped()
            }
        }
    }

    private func onAirStatusPill(
        countdown: IOSBroadcastCountdownState,
        isFollowed: Bool,
        clock: String
    ) -> some View {
        let labelText: String = {
            if countdown == .airingNow {
                return isFollowed ? "ON-AIR · 在追直播中" : "ON-AIR · 正在播出"
            }
            if isFollowed {
                switch countdown {
                case .imminent, .upcoming: return "下一班在追"
                case .justAired: return "在追 · 刚播可看"
                case .aired: return "今日在追"
                case .scheduled, .unknown: return "在追排期"
                case .airingNow: return "ON-AIR · 在追"
                }
            }
            return countdown.isLiveOrImminent ? "即将开播" : "今日焦点 · \(clock)"
        }()

        let isPulsing = countdown.isLiveOrImminent || (isFollowed && countdown.isUpcomingWindow)

        return HStack(spacing: 6) {
            ZStack {
                if isPulsing && !reduceMotion {
                    Circle()
                        .fill(IOSPalette.accent.opacity(pulsePhase ? 0.12 : 0.48))
                        .frame(width: pulsePhase ? 14 : 9, height: pulsePhase ? 14 : 9)
                }
                Circle()
                    .fill(isFollowed || countdown.isLiveOrImminent ? IOSPalette.accent : Color.white.opacity(0.85))
                    .frame(width: 6, height: 6)
            }
            .frame(width: 12, height: 12)

            Text(labelText)
                .font(.caption2.weight(.bold))
                .foregroundStyle(.white)
                .lineLimit(1)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(.black.opacity(0.46), in: Capsule())
        .overlay {
            Capsule()
                .strokeBorder(
                    (isFollowed ? IOSPalette.accent : Color.white).opacity(0.32),
                    lineWidth: 0.6
                )
        }
    }
}

// MARK: - 24h Broadcast Horizon Scrubber

struct IOSBroadcastHorizonScrubber: View {
    let nodes: [IOSBroadcastHorizonNode]
    let windowStart: Int
    let windowEnd: Int
    let isToday: Bool
    let referenceNow: Date
    let onScrubToSlot: (String) -> Void

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    @Environment(\.dokiReduceMotion) private var reduceMotion

    @State private var activeScrubNodeID: String?
    @State private var scrubTick = 0

    private var nowFraction: Double? {
        guard isToday else { return nil }
        let comps = Calendar.current.dateComponents([.hour, .minute], from: referenceNow)
        var mins = (comps.hour ?? 0) * 60 + (comps.minute ?? 0)
        if mins < 5 * 60 && windowEnd > 24 * 60 {
            mins += 24 * 60
        }
        guard mins >= windowStart && mins <= windowEnd else { return nil }
        return IOSBroadcastLogic.horizonFraction(minutes: mins, windowStart: windowStart, windowEnd: windowEnd)
    }

    private var activeNode: IOSBroadcastHorizonNode? {
        guard let activeScrubNodeID else { return nil }
        return nodes.first { $0.id == activeScrubNodeID }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "waveform.path.ecg")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(IOSPalette.accent)
                Text("24h 放送光轨")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.secondary)

                Spacer()

                if let activeNode {
                    HStack(spacing: 5) {
                        Text(activeNode.clockText)
                            .font(.caption2.weight(.bold).monospacedDigit())
                            .foregroundStyle(IOSPalette.accent)
                        Text(activeNode.subjects.first?.title ?? "")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        if activeNode.subjects.count > 1 {
                            Text("等\(activeNode.subjects.count)部")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                    .transition(.opacity)
                } else {
                    Text("滑动光轨快跳时段")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.horizontal, 4)

            GeometryReader { geo in
                let trackInset: CGFloat = 14
                let usableWidth = max(1, geo.size.width - trackInset * 2)

                ZStack(alignment: .leading) {
                    // Diurnal color filament
                    Capsule(style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [
                                    Color(dokiHex: "F59E0B").opacity(scheme == .dark ? 0.35 : 0.45),
                                    Color(dokiHex: "F97316").opacity(scheme == .dark ? 0.42 : 0.48),
                                    IOSPalette.accent.opacity(scheme == .dark ? 0.52 : 0.55),
                                    Color(dokiHex: "818CF8").opacity(scheme == .dark ? 0.55 : 0.50)
                                ],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(height: 3)
                        .padding(.horizontal, trackInset)

                    // NOW cursor bar
                    if let nowFraction {
                        let x = trackInset + usableWidth * nowFraction
                        RoundedRectangle(cornerRadius: 2, style: .continuous)
                            .fill(IOSPalette.accent)
                            .frame(width: 2.5, height: 18)
                            .shadow(color: IOSPalette.accent.opacity(0.65), radius: 5)
                            .position(x: x, y: geo.size.height * 0.42)
                    }

                    // Star nodes for every timed broadcast slot
                    ForEach(nodes) { node in
                        let x = trackInset + usableWidth * node.position
                        let isScrubbed = activeScrubNodeID == node.id
                        let diameter: CGFloat = isScrubbed ? 12 : (node.isFollowed ? 9 : 6.5)

                        ZStack {
                            if node.isFollowed || isScrubbed {
                                Circle()
                                    .fill(IOSPalette.accent.opacity(isScrubbed ? 0.34 : 0.22))
                                    .frame(width: diameter + 7, height: diameter + 7)
                            }
                            Circle()
                                .fill(
                                    node.isFollowed
                                        ? IOSPalette.accent
                                        : (node.isUpcoming
                                            ? Color.primary.opacity(scheme == .dark ? 0.85 : 0.72)
                                            : Color.secondary.opacity(0.55))
                                )
                                .frame(width: diameter, height: diameter)
                                .overlay {
                                    Circle()
                                        .strokeBorder(
                                            IOSPalette.background(for: scheme).opacity(0.85),
                                            lineWidth: 1.0
                                        )
                                }
                        }
                        .opacity(node.isMatchedByFilter ? 1.0 : 0.22)
                        .position(x: x, y: geo.size.height * 0.42)
                        .animation(reduceMotion ? nil : .snappy(duration: 0.18), value: isScrubbed)
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: node.isMatchedByFilter)
                    }

                    // Time ticks along the bottom
                    HStack {
                        ForEach(tickLabels, id: \.self) { label in
                            Text(label)
                                .font(.system(size: 9, weight: .semibold, design: .rounded).monospacedDigit())
                                .foregroundStyle(.tertiary)
                            if label != tickLabels.last {
                                Spacer()
                            }
                        }
                    }
                    .padding(.horizontal, trackInset - 2)
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    .padding(.bottom, 5)
                }
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            let fraction = min(1.0, max(0.0, (value.location.x - trackInset) / usableWidth))
                            if let nearest = nearestNode(to: fraction) {
                                if activeScrubNodeID != nearest.id {
                                    activeScrubNodeID = nearest.id
                                    scrubTick &+= 1
                                    onScrubToSlot(nearest.slotID)
                                }
                            }
                        }
                        .onEnded { _ in
                            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) {
                                activeScrubNodeID = nil
                            }
                        }
                )
            }
            .frame(height: 44)
            .background(
                reduceTransparency
                    ? IOSPalette.surface(for: scheme)
                    : (scheme == .dark ? Color.white.opacity(0.055) : Color.white.opacity(0.76)),
                in: RoundedRectangle(cornerRadius: 15, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .strokeBorder(IOSPalette.hairline(for: scheme), lineWidth: 0.5)
            }
        }
        .sensoryFeedback(.selection, trigger: scrubTick)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("24小时放送光轨，包含 \(nodes.count) 个播出时段")
        .accessibilityIdentifier("calendar-horizon-scrubber")
    }

    private var tickLabels: [String] {
        let startH = windowStart / 60
        let endH = windowEnd / 60
        let step = max(1, (endH - startH) / 4)
        return stride(from: startH, through: endH, by: step).prefix(5).map { hour in
            String(format: "%02d:00", hour % 24)
        }
    }

    private func nearestNode(to fraction: Double) -> IOSBroadcastHorizonNode? {
        let pool = nodes.filter(\.isMatchedByFilter)
        let activePool = pool.isEmpty ? nodes : pool
        return activePool.min { abs($0.position - fraction) < abs($1.position - fraction) }
    }
}

// MARK: - Liquid Glass Week Spectrum Rail

struct IOSBroadcastWeekSpectrumRail: View {
    @Bindable var model: AppModel
    let days: [Date]
    let selectedDay: Date
    let referenceToday: Date
    let dayRailNamespace: Namespace.ID
    let compact: Bool
    let onSelectDay: (Date) -> Void

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    @Environment(\.dokiReduceMotion) private var reduceMotion

    var body: some View {
        let counts = days.map { model.calendarSubjects(for: $0).count }
        let maxCount = max(1, counts.max() ?? 1)

        IOSGlassGroupContainer(spacing: 4) {
            HStack(spacing: 4) {
                ForEach(Array(days.enumerated()), id: \.element) { idx, day in
                    let selected = Calendar.current.isDate(day, inSameDayAs: selectedDay)
                    let isToday = Calendar.current.isDate(day, inSameDayAs: referenceToday)
                    let dayCount = counts[idx]
                    let hasFollowed = model.calendarSubjects(for: day).contains(where: model.calendarIsFollowed)
                    let barRatio = IOSBroadcastLogic.spectrumBarFraction(count: dayCount, maxCount: maxCount)

                    Button {
                        onSelectDay(day)
                    } label: {
                        VStack(spacing: compact ? 2 : 4) {
                            Text(model.calendarRelativePrefix(for: day))
                                .font(.system(size: compact ? 10 : 11, weight: selected ? .bold : .medium))
                                .lineLimit(1)
                                .minimumScaleFactor(0.75)

                            Text(IOSBroadcastLogic.compactDayNumber(from: day))
                                .font(.system(size: compact ? 15 : 18, weight: .bold, design: .rounded).monospacedDigit())

                            if !compact {
                                // Broadcast density spectrum micro-bar
                                ZStack(alignment: .center) {
                                    Capsule(style: .continuous)
                                        .fill(
                                            selected
                                                ? IOSPalette.primaryCTAForeground(for: scheme).opacity(0.22)
                                                : Color.primary.opacity(scheme == .dark ? 0.12 : 0.08)
                                        )
                                        .frame(width: 24, height: 3.5)

                                    Capsule(style: .continuous)
                                        .fill(
                                            isToday || hasFollowed
                                                ? IOSPalette.accent
                                                : (selected
                                                    ? IOSPalette.primaryCTAForeground(for: scheme).opacity(0.72)
                                                    : Color.secondary.opacity(0.55))
                                        )
                                        .frame(width: max(5, 24 * barRatio), height: 3.5)
                                }
                                .frame(height: 5)
                            } else {
                                Circle()
                                    .fill(
                                        isToday || hasFollowed
                                            ? IOSPalette.accent
                                            : Color.clear
                                    )
                                    .frame(width: 4, height: 4)
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, compact ? 5 : 8)
                        .foregroundStyle(
                            selected
                                ? IOSPalette.primaryCTAForeground(for: scheme)
                                : .primary
                        )
                        .background {
                            if selected {
                                RoundedRectangle(cornerRadius: compact ? 11 : 13, style: .continuous)
                                    .fill(IOSPalette.primaryCTABackground(for: scheme))
                                    .matchedGeometryEffect(id: "broadcast-day-selection", in: dayRailNamespace)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("calendar-day-\(Int(day.timeIntervalSince1970))")
                }
            }
            .padding(5)
            .iosDetailGlassSurface(
                in: RoundedRectangle(cornerRadius: compact ? 15 : 18, style: .continuous),
                interactive: false,
                reduceTransparency: reduceTransparency,
                scheme: scheme
            )
        }
        .accessibilityElement(children: .contain)
        .animation(reduceMotion ? nil : .snappy(duration: 0.24), value: selectedDay)
        .accessibilityIdentifier("calendar-rail")
    }
}

// MARK: - Optical Glass Radial Fan Date Dial (真光学玻璃扇形上下滑动日期转盘)

struct IOSBroadcastFanDateDial: View {
    @Bindable var model: AppModel
    let days: [Date]
    let selectedDay: Date
    let referenceToday: Date
    let onSelectDay: (Date) -> Void
    let onDismiss: () -> Void

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    @Environment(\.dokiReduceMotion) private var reduceMotion

    @State private var wheelOffset: Double = 0
    @State private var dragStartOffset: Double?
    @State private var isDragging = false
    @State private var lastDetentIndex: Int = 0
    @State private var detentTick = 0

    private let dragPointsPerStep: CGFloat = 40
    private let angleStepDegrees: Double = 12.2

    private var initialSelectedIndex: Int {
        days.firstIndex(where: { Calendar.current.isDate($0, inSameDayAs: selectedDay) }) ?? 0
    }

    private var activeIndex: Int {
        IOSBroadcastLogic.snappedFanIndex(from: wheelOffset, count: days.count)
    }

    var body: some View {
        let counts = days.map { model.calendarSubjects(for: $0).count }
        let followedFlags = days.map { model.calendarSubjects(for: $0).contains(where: model.calendarIsFollowed) }

        GeometryReader { geo in
            // True off-left circular pivot creating an unmistakable sculpted radial fan wing (~166pt wide),
            // rendered with live Gaussian optical glass (.ultraThinMaterial / .thinMaterial) & specular rims.
            let bladeWidth: CGFloat = 126
            let innerRadius: CGFloat = 186
            let centerRadius: CGFloat = innerRadius + bladeWidth / 2
            let pivotX: CGFloat = 28 - innerRadius
            let pivotY: CGFloat = min(max(geo.size.height * 0.48, 286), 336)
            let outerArcRadius: CGFloat = innerRadius + bladeWidth + 18

            ZStack(alignment: .topLeading) {
                // Invisible full-screen hit catcher — tap outside to close cleanly with zero dark scrim
                Color.clear
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture {
                        onDismiss()
                    }

                // Machined Optical Glass Crescent Lens (live .ultraThinMaterial refraction + specular rim)
                opticalGlassCrescent(outerRadius: outerArcRadius, innerRadius: innerRadius)
                    .position(x: pivotX, y: pivotY)

                // Luminous left 0° focal jewel indicator
                Capsule(style: .continuous)
                    .fill(IOSPalette.accent)
                    .frame(width: 4, height: 15)
                    .shadow(color: IOSPalette.accent.opacity(0.75), radius: 6)
                    .position(x: 13, y: pivotY)
                    .allowsHitTesting(false)

                // 7 Radiating Tilted Optical Glass Fan Spokes
                ZStack {
                    ForEach(Array(days.enumerated()), id: \.element) { idx, day in
                        let layout = IOSBroadcastLogic.fanBladeLayout(
                            index: idx,
                            activeOffset: wheelOffset,
                            angleStepDegrees: angleStepDegrees
                        )
                        let radians = layout.angleDegrees * .pi / 180.0
                        let bladeX = pivotX + centerRadius * cos(radians)
                        let bladeY = pivotY + centerRadius * sin(radians)
                        let isFocused = idx == activeIndex
                        let isToday = Calendar.current.isDate(day, inSameDayAs: referenceToday)

                        opticalGlassSpoke(
                            day: day,
                            isFocused: isFocused,
                            isToday: isToday,
                            hasFollowed: followedFlags[idx],
                            totalCount: counts[idx],
                            width: bladeWidth
                        )
                        .scaleEffect(layout.scale)
                        .rotationEffect(.degrees(layout.angleDegrees))
                        .opacity(layout.opacity)
                        .zIndex(layout.zIndex)
                        .position(x: bladeX, y: bladeY)
                        .onTapGesture {
                            guard !isDragging else { return }
                            selectAndClose(index: idx)
                        }
                    }
                }
            }
            .contentShape(Rectangle())
            // highPriorityGesture guarantees instant 120Hz finger tracking with zero AppModel churn mid-drag.
            .highPriorityGesture(
                DragGesture(minimumDistance: 5)
                    .onChanged { value in
                        if dragStartOffset == nil {
                            dragStartOffset = wheelOffset
                            isDragging = true
                        }
                        let start = dragStartOffset ?? wheelOffset
                        let raw = start - Double(value.translation.height / dragPointsPerStep)
                        let maxIdx = Double(max(0, days.count - 1))
                        let bounded: Double
                        if raw < 0 {
                            bounded = raw * 0.24
                        } else if raw > maxIdx {
                            bounded = maxIdx + (raw - maxIdx) * 0.24
                        } else {
                            bounded = raw
                        }
                        wheelOffset = bounded

                        let nearest = IOSBroadcastLogic.snappedFanIndex(from: bounded, count: days.count)
                        if nearest != lastDetentIndex {
                            lastDetentIndex = nearest
                            detentTick &+= 1
                        }
                    }
                    .onEnded { value in
                        let predictedExtra = Double(-value.predictedEndTranslation.height + value.translation.height)
                            / Double(dragPointsPerStep) * 0.26
                        let target = IOSBroadcastLogic.snappedFanIndex(
                            from: wheelOffset,
                            predictedDeltaIndices: predictedExtra,
                            count: days.count
                        )
                        dragStartOffset = nil
                        isDragging = false
                        snapAndCommit(index: target)
                    }
            )
        }
        .sensoryFeedback(.selection, trigger: detentTick)
        .onAppear {
            let startIdx = initialSelectedIndex
            wheelOffset = Double(startIdx)
            lastDetentIndex = startIdx
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("calendar-rail")
    }

    /// Real frosted optical glass crescent lens (live backdrop blur + specular rim + subtle etched ticks).
    private func opticalGlassCrescent(outerRadius: CGFloat, innerRadius: CGFloat) -> some View {
        let midRadius = (outerRadius + innerRadius) / 2
        let bandWidth = outerRadius - innerRadius + 20
        let arcMask = Circle()
            .trim(from: 0.0, to: 0.25)
            .stroke(.black, style: StrokeStyle(lineWidth: bandWidth, lineCap: .round))
            .frame(width: midRadius * 2, height: midRadius * 2)
            .rotationEffect(.degrees(-45))

        return ZStack {
            // 1. Real live optical glass blur masked cleanly to the sculpted crescent arc
            Group {
                if reduceTransparency {
                    IOSPalette.surface(for: scheme).opacity(0.95)
                } else {
                    Rectangle()
                        .fill(scheme == .dark ? .ultraThinMaterial : .regularMaterial)
                        .overlay {
                            // Subtle optical glass specular wash
                            LinearGradient(
                                stops: [
                                    .init(color: .white.opacity(scheme == .dark ? 0.14 : 0.42), location: 0.0),
                                    .init(color: .white.opacity(scheme == .dark ? 0.03 : 0.10), location: 0.55),
                                    .init(color: .white.opacity(scheme == .dark ? 0.09 : 0.28), location: 1.0)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        }
                }
            }
            .frame(width: outerRadius * 2 + 40, height: outerRadius * 2 + 40)
            .mask { arcMask }
            .shadow(
                color: Color.black.opacity(scheme == .dark ? 0.48 : 0.14),
                radius: 22,
                x: 6,
                y: 8
            )

            // 2. Razor-sharp specular glass outer edge highlight
            Circle()
                .trim(from: 0.0, to: 0.245)
                .stroke(
                    LinearGradient(
                        stops: [
                            .init(color: .white.opacity(scheme == .dark ? 0.42 : 0.85), location: 0.0),
                            .init(color: .white.opacity(scheme == .dark ? 0.18 : 0.45), location: 0.5),
                            .init(color: .white.opacity(scheme == .dark ? 0.34 : 0.72), location: 1.0)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    style: StrokeStyle(lineWidth: 1.0, lineCap: .round)
                )
                .frame(width: (outerRadius + 8) * 2, height: (outerRadius + 8) * 2)
                .rotationEffect(.degrees(-44))

            // 3. Delicate etched platinum ticks along the inner side of the specular rim
            ForEach(-5...5, id: \.self) { step in
                Capsule()
                    .fill(
                        step == 0
                            ? IOSPalette.accent
                            : (scheme == .dark ? Color.white.opacity(0.28) : Color.black.opacity(0.22))
                    )
                    .frame(width: step == 0 ? 10 : (step % 2 == 0 ? 5 : 3), height: step == 0 ? 2 : 0.9)
                    .offset(x: outerRadius - 1)
                    .rotationEffect(.degrees(Double(step) * 6.5))
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// Individual rotated spoke finished with real translucent glass material & specular highlight rim.
    private func opticalGlassSpoke(
        day: Date,
        isFocused: Bool,
        isToday: Bool,
        hasFollowed: Bool,
        totalCount: Int,
        width: CGFloat
    ) -> some View {
        let dayNum = IOSBroadcastLogic.compactDayNumber(from: day)
        let prefix = model.calendarRelativePrefix(for: day)

        return HStack(spacing: 6) {
            Text(dayNum)
                .font(.system(size: isFocused ? 16 : 14, weight: .bold, design: .rounded).monospacedDigit())
                .frame(minWidth: 20, alignment: .leading)

            Text(prefix)
                .font(.system(size: isFocused ? 13.5 : 12.5, weight: isFocused ? .semibold : .medium))
                .lineLimit(1)

            Spacer(minLength: 2)

            if isToday || hasFollowed {
                Circle()
                    .fill(IOSPalette.accent)
                    .frame(width: 5, height: 5)
            }

            if totalCount > 0 {
                Text("\(totalCount)")
                    .font(.system(size: 11, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(
                        isFocused
                            ? IOSPalette.primaryCTAForeground(for: scheme).opacity(0.70)
                            : .secondary
                    )
            }
        }
        .padding(.horizontal, 12)
        .frame(width: isFocused ? width + 10 : width, height: isFocused ? 39 : 34)
        .foregroundStyle(
            isFocused
                ? IOSPalette.primaryCTAForeground(for: scheme)
                : .primary
        )
        .background {
            if isFocused {
                Capsule(style: .continuous)
                    .fill(IOSPalette.primaryCTABackground(for: scheme))
                    .overlay {
                        // Subtle top inner specular sheen on focused jewel pill
                        Capsule(style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [.white.opacity(scheme == .dark ? 0.16 : 0.22), .clear],
                                    startPoint: .top,
                                    endPoint: .center
                                )
                            )
                    }
                    .shadow(
                        color: Color.black.opacity(scheme == .dark ? 0.44 : 0.18),
                        radius: 12,
                        y: 4
                    )
            } else if reduceTransparency {
                Capsule(style: .continuous)
                    .fill(IOSPalette.elevatedSurface(for: scheme))
            } else {
                Capsule(style: .continuous)
                    .fill(.thinMaterial)
                    .overlay {
                        Capsule(style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [
                                        .white.opacity(scheme == .dark ? 0.16 : 0.50),
                                        .white.opacity(scheme == .dark ? 0.02 : 0.08)
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                    }
                    .shadow(
                        color: Color.black.opacity(scheme == .dark ? 0.24 : 0.08),
                        radius: 6,
                        y: 2
                    )
            }
        }
        .overlay {
            Capsule(style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: isFocused
                            ? [
                                isToday ? IOSPalette.accent.opacity(0.72) : .white.opacity(0.38),
                                .white.opacity(0.08)
                            ]
                            : [
                                .white.opacity(scheme == .dark ? 0.34 : 0.78),
                                .white.opacity(scheme == .dark ? 0.08 : 0.22),
                                .white.opacity(scheme == .dark ? 0.20 : 0.55)
                            ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: isFocused ? 0.9 : 0.7
                )
        }
        .contentShape(Capsule())
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel("\(prefix) \(dayNum)日，\(totalCount)部放送")
        .accessibilityIdentifier("calendar-day-\(Int(day.timeIntervalSince1970))")
    }

    private func snapAndCommit(index: Int) {
        guard days.indices.contains(index) else { return }
        if index != lastDetentIndex {
            lastDetentIndex = index
            detentTick &+= 1
        }
        if reduceMotion {
            wheelOffset = Double(index)
        } else {
            withAnimation(.interactiveSpring(response: 0.22, dampingFraction: 0.86)) {
                wheelOffset = Double(index)
            }
        }
        onSelectDay(days[index])
    }

    private func selectAndClose(index: Int) {
        guard days.indices.contains(index) else { return }
        lastDetentIndex = index
        detentTick &+= 1
        if reduceMotion {
            wheelOffset = Double(index)
        } else {
            withAnimation(.interactiveSpring(response: 0.20, dampingFraction: 0.88)) {
                wheelOffset = Double(index)
            }
        }
        onDismiss()
        onSelectDay(days[index])
    }
}

// MARK: - NOW Breathing Horizon Divider

struct IOSBroadcastNowHorizon: View {
    let clockText: String

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @State private var glow = false

    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                ZStack {
                    if !reduceMotion {
                        Circle()
                            .fill(IOSPalette.accent.opacity(glow ? 0.14 : 0.42))
                            .frame(width: glow ? 14 : 9, height: glow ? 14 : 9)
                    }
                    Circle()
                        .fill(IOSPalette.accent)
                        .frame(width: 6, height: 6)
                }
                .frame(width: 12, height: 12)

                Text("NOW · \(clockText)")
                    .font(.caption2.weight(.bold).monospacedDigit())
                    .foregroundStyle(IOSPalette.accent)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .iosDetailGlassSurface(
                in: Capsule(),
                interactive: false,
                reduceTransparency: reduceTransparency,
                scheme: scheme,
                tint: IOSPalette.accent.opacity(0.16)
            )

            Rectangle()
                .fill(
                    LinearGradient(
                        colors: [
                            IOSPalette.accent.opacity(0.75),
                            IOSPalette.accent.opacity(0.18),
                            Color.clear
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
                .frame(height: 1.2)
        }
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 1.6).repeatForever(autoreverses: true)) {
                glow = true
            }
        }
        .accessibilityIdentifier("calendar-now-divider")
    }
}

// MARK: - Second Perspective: 7-Day Program Board (一周排片星盘)

struct IOSBroadcastWeekBoard: View {
    @Bindable var model: AppModel
    let days: [Date]
    let selectedDay: Date
    let referenceToday: Date
    let onlyFollowed: Bool
    let zoomNamespace: Namespace.ID
    let zoomCoordinator: IOSZoomCoordinator
    let onSelectDayAndShowTimeline: (Date) -> Void
    let onContextMenu: (Subject) -> AnyView

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiReduceTransparency) private var reduceTransparency

    private var laneSurface: Color {
        if reduceTransparency {
            return IOSPalette.surface(for: scheme)
        }
        return scheme == .dark ? Color.white.opacity(0.05) : Color.white.opacity(0.80)
    }

    var body: some View {
        let maxCount = max(1, days.map { model.calendarSubjects(for: $0).count }.max() ?? 1)
        // Order Week Board with Today first, then upcoming days, then recent past days
        let orderedDays: [Date] = {
            let todayStart = Calendar.current.startOfDay(for: referenceToday)
            let upcomingOrToday = days.filter { Calendar.current.startOfDay(for: $0) >= todayStart }
            let past = days.filter { Calendar.current.startOfDay(for: $0) < todayStart }.reversed()
            return upcomingOrToday + past
        }()

        LazyVStack(alignment: .leading, spacing: 14) {
            ForEach(orderedDays, id: \.self) { day in
                let allForDay = model.calendarSortedSubjects(on: day)
                let followedForDay = allForDay.filter(model.calendarIsFollowed)
                let visibleForDay: [Subject] = {
                    if onlyFollowed { return followedForDay }
                    // Prioritize followed shows first in each weekly swimlane for immediate scanning
                    let followedIDs = Set(followedForDay.map(\.id))
                    let rest = allForDay.filter { !followedIDs.contains($0.id) }
                    return followedForDay + rest
                }()
                let isToday = Calendar.current.isDate(day, inSameDayAs: referenceToday)
                let isSelected = Calendar.current.isDate(day, inSameDayAs: selectedDay)
                let density = IOSBroadcastLogic.spectrumBarFraction(count: allForDay.count, maxCount: maxCount)

                VStack(alignment: .leading, spacing: 10) {
                    // Lane Header
                    Button {
                        onSelectDayAndShowTimeline(day)
                    } label: {
                        HStack(spacing: 10) {
                            HStack(spacing: 6) {
                                if isToday {
                                    Circle()
                                        .fill(IOSPalette.accent)
                                        .frame(width: 6, height: 6)
                                }
                                Text(model.calendarRelativePrefix(for: day))
                                    .font(.subheadline.weight(.bold))
                                    .foregroundStyle(isToday ? IOSPalette.accent : .primary)
                                Text(IOSBroadcastLogic.compactDayNumber(from: day) + "日")
                                    .font(.caption.weight(.semibold).monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }

                            // Mini density bar
                            Capsule(style: .continuous)
                                .fill(
                                    !followedForDay.isEmpty
                                        ? IOSPalette.accent.opacity(0.75)
                                        : Color.secondary.opacity(0.35)
                                )
                                .frame(width: max(10, 44 * density), height: 4)

                            Spacer()

                            HStack(spacing: 6) {
                                if !followedForDay.isEmpty {
                                    Text("在追 \(followedForDay.count)")
                                        .font(.caption2.weight(.bold).monospacedDigit())
                                        .foregroundStyle(IOSPalette.accent)
                                }
                                Text("\(allForDay.count) 部")
                                    .font(.caption2.weight(.medium).monospacedDigit())
                                    .foregroundStyle(.secondary)
                                Image(systemName: "chevron.right")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.tertiary)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    if visibleForDay.isEmpty {
                        Text(onlyFollowed ? "当日暂无在追番剧" : "当日暂无排期")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding(.vertical, 8)
                    } else {
                        ScrollView(.horizontal, showsIndicators: false) {
                            LazyHStack(alignment: .top, spacing: 10) {
                                ForEach(visibleForDay) { subject in
                                    weekPosterTile(subject: subject, day: day)
                                }
                            }
                            .padding(.horizontal, 12)
                        }
                        .padding(.horizontal, -12)
                    }
                }
                .padding(12)
                .background(laneSurface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(
                            isSelected
                                ? IOSPalette.accent.opacity(0.45)
                                : IOSPalette.hairline(for: scheme),
                            lineWidth: isSelected ? 1.0 : 0.5
                        )
                }
            }
        }
        .accessibilityIdentifier("calendar-grid")
    }

    private func weekPosterTile(subject: Subject, day: Date) -> some View {
        let display = model.calendarAiringDisplay(for: subject, on: day)
        let badge = IOSBroadcastLogic.gridBadgeText(for: display)
        let isFollowed = model.calendarIsFollowed(subject)
        let sourceID = "calweek-\(Int(day.timeIntervalSince1970))-\(subject.id)"

        return NavigationLink(value: AppRoute.subject(subject.id)) {
            VStack(alignment: .leading, spacing: 5) {
                ZStack(alignment: .topLeading) {
                    DokiArtworkView(
                        assetName: subject.posterAsset,
                        title: subject.title,
                        accentHex: subject.accentHex,
                        remoteURL: subject.preferredCardPosterURL,
                        retainWhileLoading: true,
                        pixelLimit: 360
                    )
                    .frame(width: 88, height: 132)
                    .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .strokeBorder(
                                isFollowed ? IOSPalette.accent.opacity(0.75) : IOSPalette.hairline(for: scheme),
                                lineWidth: isFollowed ? 1.4 : 0.5
                            )
                    }

                    if let badge {
                        Text(badge)
                            .font(.system(size: 10, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(.black.opacity(0.68), in: Capsule())
                            .padding(6)
                    }

                    if isFollowed {
                        HStack {
                            Spacer()
                            Circle()
                                .fill(IOSPalette.accent)
                                .frame(width: 7, height: 7)
                                .overlay {
                                    Circle().strokeBorder(.black.opacity(0.35), lineWidth: 0.8)
                                }
                                .padding(7)
                        }
                    }
                }
                .frame(width: 88, height: 132)
                .modifier(OptionalZoomSourceModifier(sourceID: sourceID, namespace: zoomNamespace))

                Text(subject.title)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .frame(width: 88, alignment: .leading)
            }
        }
        .buttonStyle(.plain)
        .simultaneousGesture(
            TapGesture().onEnded {
                zoomCoordinator.register(sourceID: sourceID, for: subject.id)
            }
        )
        .contextMenu {
            onContextMenu(subject)
        }
    }
}
#endif
