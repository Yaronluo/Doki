import SwiftUI
import AppKit
import DokiCore
import DokiUI
import DokiAppCore

// MARK: - Broadcast Domain Models & Pure Logic (Preserved + Unified)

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

    var sharedFilter: BroadcastChronicleFilter {
        switch self {
        case .all: return .all
        case .followed: return .followed
        case .upcoming: return .upcoming
        }
    }
}

enum MacBroadcastViewMode: String, CaseIterable, Equatable, Sendable {
    case desk
    case weekMatrix

    var title: String {
        switch self {
        case .desk: return "时间线"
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
        case .unknown: return Color.white.opacity(0.65)
        }
    }

    init(shared: BroadcastChronicleDaypart) {
        switch shared {
        case .afternoon: self = .afternoon
        case .evening: self = .evening
        case .primeTime: self = .primeTime
        case .lateNight: self = .lateNight
        case .unknown: self = .unknown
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
    static let broadcastStartMinutes = 6 * 60
    static let chronicleMaxWidth: CGFloat = 920

    static func heroHeight(for viewportHeight: CGFloat) -> CGFloat {
        min(max(viewportHeight * 0.56, 400), 540)
    }

    static func daypart(forSortMinutes minutes: Int?) -> MacBroadcastDaypart {
        MacBroadcastDaypart(shared: BroadcastChronicleDaypart.from(sortMinutes: minutes))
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
        airingDisplay: (Subject) -> CalendarAiringDisplay?,
        calendar: Calendar = .current
    ) -> [Subject] {
        guard !subjects.isEmpty else { return [] }

        let keyed: [(subject: Subject, priority: Int, rating: Double, offset: Int)] = subjects.enumerated().map { offset, subject in
            let followed = isFollowed(subject)
            let cd = countdown(for: airingDisplay(subject), isToday: isToday, now: now, calendar: calendar)
            return (subject, cuePriority(followed: followed, countdown: cd), subject.rating ?? 0, offset)
        }
        let ranked = keyed.sorted { lhs, rhs in
            if lhs.priority != rhs.priority { return lhs.priority < rhs.priority }
            if lhs.rating != rhs.rating { return lhs.rating > rhs.rating }
            return lhs.offset < rhs.offset
        }
        return Array(ranked.prefix(max(1, limit)).map(\.subject))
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

    static func usesCompactDayPill(for width: CGFloat) -> Bool {
        width < 820
    }

    static func usesScrollableDayStrip(for width: CGFloat, dayCount: Int) -> Bool {
        dayCount > 7 || width < 560
    }

    static func usesStackedHeader(for width: CGFloat) -> Bool {
        width < 780
    }
}

// MARK: - 1. Fixed Today Widescreen Cinema Hero Carousel

struct MacBroadcastTodayHeroCarousel: View {
    @Bindable var model: AppModel
    let lineup: BroadcastHeroLineup
    @Binding var selectedIndex: Int
    let heroHeight: CGFloat
    let effectiveWidth: CGFloat

    @Environment(\.dokiReduceMotion) private var reduceMotion
    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    @Environment(\.dokiPureBlackDark) private var pureBlack
    @Environment(\.dokiMacTabActive) private var isTabActive
    @Environment(\.dokiIsScrolling) private var isScrolling

    @State private var extractor = SubjectPosterColorExtractor.shared
    @State private var bitmaps: [String: PlatformImage] = [:]
    @State private var bitmapSources: [String: String] = [:]
    @State private var failedIDs: Set<String> = []
    @State private var hoveringStage = false
    @State private var progress: CGFloat = 0
    @State private var rotationSequence: Int = 0

    private static let autoAdvanceSeconds: Double = 7.0

    private struct ArtworkWarmKey: Equatable {
        let ids: [String]
        let selected: Int
        let wides: [String]
        let soften: Bool
    }

    private var safeIndex: Int {
        guard !lineup.items.isEmpty else { return 0 }
        return min(max(selectedIndex, 0), lineup.items.count - 1)
    }

    private var activeItem: BroadcastHeroItem? {
        guard lineup.items.indices.contains(safeIndex) else { return nil }
        return lineup.items[safeIndex]
    }

    var body: some View {
        let items = lineup.items
        if let active = activeItem {
            let activeMelt = extractor.themePalette(for: active.subject, scheme: .dark, pureBlack: pureBlack).heroMelt
            let subjects = items.map(\.subject)

            ZStack(alignment: .bottomLeading) {
                // Full-bleed widescreen artwork with off-main-thread progressive bokeh
                // and seamless bottom alpha feather into `SharedFullPageThemeBackground`.
                ZStack {
                    heroCover(for: active.subject)
                        .id(active.subject.id)
                        .transition(reduceMotion ? .identity : .opacity)
                }
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.38), value: active.subject.id)
                .overlay {
                    LinearGradient(
                        stops: [
                            .init(color: activeMelt.opacity(0.80), location: 0.00),
                            .init(color: Color.black.opacity(0.50), location: 0.28),
                            .init(color: Color.black.opacity(0.18), location: 0.56),
                            .init(color: .clear, location: 0.82)
                        ],
                        startPoint: .bottomLeading,
                        endPoint: .topTrailing
                    )
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.45), value: activeMelt)
                }
                .mask {
                    LinearGradient(
                        stops: [
                            .init(color: .black, location: 0.00),
                            .init(color: .black, location: 0.64),
                            .init(color: .black.opacity(0.80), location: 0.78),
                            .init(color: .black.opacity(0.30), location: 0.91),
                            .init(color: .clear, location: 1.00)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                }
                .frame(maxWidth: .infinity)
                .frame(height: heroHeight)
                .allowsHitTesting(false)
                .accessibilityHidden(true)

                // Editorial metadata, synopsis & actions aligned to the centered reading column
                VStack(alignment: .leading, spacing: 0) {
                    Spacer(minLength: 0)

                    editorialBlock(for: active)
                        .id(active.subject.id)
                        .transition(reduceMotion ? .identity : .opacity)
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.24), value: active.subject.id)
                        .frame(maxWidth: MacBroadcastDeskLogic.chronicleMaxWidth, alignment: .leading)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.horizontal, MacDesignTokens.horizontalInset)
                        .padding(.bottom, items.count > 1 ? 34 : 24)
                }
                .frame(maxWidth: .infinity)
                .frame(height: heroHeight)

                // Centered minimalist dot pager with hover preview peek (manual switching only)
                if items.count > 1 {
                    MacBroadcastHeroPager(
                        model: model,
                        items: items,
                        activeIndex: safeIndex,
                        progress: 1,
                        staticFull: true
                    ) { target in
                        selectHero(target)
                    }
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.bottom, 6)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: heroHeight)
            .contentShape(Rectangle())
            .onHover { inside in
                if reduceMotion {
                    hoveringStage = inside
                } else {
                    withAnimation(.easeOut(duration: 0.18)) {
                        hoveringStage = inside
                    }
                }
            }
            .background {
                MacHeroInputMonitor(
                    scrollEnabled: hoveringStage && items.count > 1 && isTabActive,
                    allowArrowKeys: false
                ) { delta in
                    stepHero(by: delta)
                }
                .allowsHitTesting(false)
            }
            .contextMenu {
                macSubjectContextMenu(subject: active.subject, model: model)
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("calendar-today-hero")
            .task(id: ArtworkWarmKey(
                ids: subjects.map(\.id),
                selected: safeIndex,
                wides: subjects.map { model.wideArtworkState(for: $0).previewURL?.absoluteString ?? "" },
                soften: !reduceTransparency
            )) {
                await warmBitmaps(subjects: subjects, selected: safeIndex, soften: !reduceTransparency)
            }
            .task(id: "\(active.subject.id)|\(model.tmdbLanguage)") {
                guard model.needsChineseSynopsis(for: active.subject) else { return }
                try? await Task.sleep(for: .milliseconds(160))
                guard !Task.isCancelled else { return }
                await model.enrichSubjectMetadataIfNeeded(active.subject.id)
            }
        }
    }

    @ViewBuilder
    private func editorialBlock(for item: BroadcastHeroItem) -> some View {
        let subject = item.subject
        let hasCollection = model.hasCollection(for: subject)
        let followState = model.resolvedFollowState(for: subject.id)
        let followTitle = hasCollection ? followState.title : "追番"
        let playIntent = model.externalPlayIntent(for: subject)
        let synopsis = MacCatalogLogic.normalizedSynopsis(model.displaySynopsis(for: subject))

        VStack(alignment: .leading, spacing: 11) {
            // Top broadcast badge row
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(item.phase.isLiveOrImminent ? DokiTheme.accent : MacBroadcastDaypart(shared: item.daypart).tintColor)
                        .frame(width: 7, height: 7)
                        .shadow(color: item.phase.isLiveOrImminent ? DokiTheme.accent.opacity(0.75) : .clear, radius: 5)
                    Text(item.statusLabel)
                        .font(.caption.weight(.bold).monospacedDigit())
                        .foregroundStyle(.white)
                        .lineLimit(1)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(
                    reduceTransparency ? Color.black.opacity(0.72) : Color.black.opacity(0.42),
                    in: Capsule()
                )
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.18), lineWidth: 0.7))

                if let epBadge = item.episodeBadgeText {
                    Text(epBadge)
                        .font(.caption.weight(.bold).monospacedDigit())
                        .foregroundStyle(item.isPremiere ? .white : .white.opacity(0.92))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(
                            item.isPremiere
                                ? Color(dokiHex: "E85D75").opacity(0.86)
                                : Color.white.opacity(0.16),
                            in: Capsule()
                        )
                        .overlay(Capsule().strokeBorder(Color.white.opacity(0.20), lineWidth: 0.6))
                }

                if item.isFollowed {
                    HStack(spacing: 4) {
                        Image(systemName: "heart.fill")
                            .font(.system(size: 9.5, weight: .bold))
                        Text("在追")
                            .font(.caption.weight(.bold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(DokiTheme.accent.opacity(0.88), in: Capsule())
                }
            }

            // Transparent TMDB Logo or bold fallback typography
            DokiTitleArtwork(
                subject: subject,
                width: min(380, max(200, effectiveWidth - 120)),
                height: 74,
                resolutionGraceMilliseconds: 0,
                alignment: .bottomLeading,
                fallbackFontSize: 30,
                fallbackFontWeight: .heavy,
                fallbackColor: .white
            )
            .environment(\.colorScheme, .dark)
            .shadow(color: .black.opacity(0.46), radius: 12, y: 3)

            // Cinema metadata + reputation capsule
            VStack(alignment: .leading, spacing: 7) {
                DokiCinemaMetadataRow(
                    subject: subject,
                    scale: .regular,
                    maxGenres: 3,
                    showOngoingFallback: true
                ) {}

                DokiHeroReputationCapsule(
                    subject: subject,
                    badgeTint: DokiTheme.accent,
                    hasCollection: hasCollection,
                    followState: followState,
                    scale: .regular
                )
            }

            if let synopsis, !synopsis.isEmpty {
                Text(synopsis)
                    .font(.system(size: 13.5))
                    .lineSpacing(4)
                    .foregroundStyle(Color.white.opacity(0.84))
                    .lineLimit(2)
                    .frame(maxWidth: 480, alignment: .leading)
            }

            // Monochrome primary CTA + Liquid Glass secondary actions
            HStack(spacing: 10) {
                if playIntent.isPlayable {
                    Button {
                        model.playSubjectExternally(subject)
                    } label: {
                        Label(playIntent.buttonTitle, systemImage: "play.fill")
                    }
                    .buttonStyle(MacPrimaryCTAButtonStyle(height: 36, horizontalPadding: 18))
                } else {
                    Button {
                        model.pushMacSubject(subject.id)
                    } label: {
                        Label("进入详情", systemImage: "arrow.up.right.square")
                    }
                    .buttonStyle(MacPrimaryCTAButtonStyle(height: 36, horizontalPadding: 18))
                }

                Menu {
                    FollowStatusChoices(model: model, subject: subject)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: hasCollection ? "checkmark" : "plus")
                            .font(.caption.weight(.bold))
                            .contentTransition(.symbolEffect(.replace))
                        Text(followTitle)
                            .font(.subheadline.weight(.semibold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 15)
                    .frame(height: 36)
                    .modifier(MacCinemaCapsuleGlassModifier(reduceTransparency: reduceTransparency))
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()

                if playIntent.isPlayable {
                    Button {
                        model.pushMacSubject(subject.id)
                    } label: {
                        Image(systemName: "info")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 36, height: 36)
                            .modifier(MacCinemaCircleGlassModifier(reduceTransparency: reduceTransparency))
                    }
                    .buttonStyle(MacCardTapButtonStyle(pressedScale: 0.92))
                    .help("查看番剧详情")
                    .accessibilityLabel("查看番剧详情")
                }
            }
            .padding(.top, 2)
        }
        .frame(maxWidth: 540, alignment: .leading)
    }

    private func selectHero(_ index: Int) {
        guard lineup.items.indices.contains(index), index != safeIndex else { return }
        selectedIndex = index
    }

    private func stepHero(by delta: Int) {
        let count = lineup.items.count
        guard count > 1 else { return }
        let next = ((safeIndex + delta) % count + count) % count
        selectHero(next)
    }

    @ViewBuilder
    private func heroCover(for featured: Subject) -> some View {
        let activeImage = bitmaps[featured.id] ?? synchronousArtwork(for: featured)
        let isFailed = activeImage == nil && (
            failedIDs.contains(featured.id)
                || (model.wideArtworkState(for: featured) == .resolving && model.isDetailHeroTransientlyFailed(featured.id))
        )
        GeometryReader { geometry in
            DokiCelHeroStage(isReady: activeImage != nil, failed: isFailed, accentHex: featured.accentHex) {
                if let activeImage {
                    Image(platformImage: activeImage)
                        .resizable()
                        .scaledToFill()
                        .frame(width: geometry.size.width, height: geometry.size.height, alignment: .top)
                        .clipped()
                } else {
                    Color.clear
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
        }
    }

    private func synchronousArtwork(for featured: Subject) -> PlatformImage? {
        let state = model.wideArtworkState(for: featured)
        if state == .resolving { return nil }
        let url: URL? = state.previewURL ?? (state == .unavailable ? featured.preferredCardPosterURL : nil)
        if let url, let cached = DokiArtworkView.cachedImage(at: url, pixelLimit: 1600) {
            return cached
        }
        if let asset = featured.backdropAsset ?? featured.posterAsset,
           let bundled = PlatformImage.dokiNamed(asset) {
            return bundled
        }
        return nil
    }

    private func warmBitmaps(subjects: [Subject], selected: Int, soften: Bool) async {
        guard subjects.indices.contains(selected) else { return }
        let wanted = Set(subjects.map(\.id))
        bitmaps = bitmaps.filter { wanted.contains($0.key) }
        bitmapSources = bitmapSources.filter { wanted.contains($0.key) }
        failedIDs = failedIDs.filter { wanted.contains($0) }

        await loadBitmapAndColor(for: subjects[selected], soften: soften)
        guard subjects.count > 1 else { return }
        for idx in subjects.indices where idx != selected {
            guard !Task.isCancelled else { return }
            await loadBitmapAndColor(for: subjects[idx], soften: soften)
        }
    }

    private func applyRenderedImage(_ source: PlatformImage, sourceKey: String, for subjectID: String, soften: Bool) async {
        guard let cg = source.dokiCGImage else {
            bitmaps[subjectID] = source
            bitmapSources[subjectID] = sourceKey
            return
        }
        if let rendered = await MacHeroBackdropRenderer.shared.render(cg, soften: soften) {
            guard !Task.isCancelled else { return }
            bitmaps[subjectID] = PlatformImage.dokiFromCGImage(rendered.image)
            bitmapSources[subjectID] = sourceKey
            if let color = rendered.color {
                extractor.rememberHeroColor(color, for: subjectID)
            }
        } else {
            bitmaps[subjectID] = source
            bitmapSources[subjectID] = sourceKey
        }
    }

    private func loadBitmapAndColor(for subject: Subject, soften: Bool) async {
        failedIDs.remove(subject.id)
        await model.prepareWideArtwork(subject.id)
        let current = model.subject(id: subject.id) ?? subject
        let state = model.wideArtworkState(for: current)
        if state == .resolving {
            if model.isDetailHeroTransientlyFailed(subject.id) {
                failedIDs.insert(subject.id)
            }
            return
        }
        let resolvedURL: URL? = state.previewURL ?? (state == .unavailable ? current.preferredCardPosterURL : nil)
        let sourceKey = "\(resolvedURL?.absoluteString ?? "")|\(soften)"
        if bitmaps[subject.id] != nil, bitmapSources[subject.id] == sourceKey {
            return
        }
        if let url = resolvedURL {
            if let cached = DokiArtworkView.cachedImage(at: url, pixelLimit: 1600) {
                await applyRenderedImage(cached, sourceKey: sourceKey, for: subject.id, soften: soften)
                return
            }
            if let loaded = try? await DokiArtworkView.loadImage(at: url, pixelLimit: 1600),
               !Task.isCancelled {
                await applyRenderedImage(loaded, sourceKey: sourceKey, for: subject.id, soften: soften)
                return
            }
        }
        if let asset = current.backdropAsset ?? current.posterAsset,
           let bundled = PlatformImage.dokiNamed(asset) {
            await applyRenderedImage(bundled, sourceKey: "asset:\(asset)|\(soften)", for: subject.id, soften: soften)
            return
        }
        await extractor.primeIfNeeded(
            for: current,
            preferBackdrop: true,
            wideURL: model.wideArtworkState(for: current).previewURL,
            allowLegacyBackdrop: false
        )
    }
}

private struct MacBroadcastHeroPager: View {
    let model: AppModel
    let items: [BroadcastHeroItem]
    let activeIndex: Int
    let progress: CGFloat
    let staticFull: Bool
    let onSelect: (Int) -> Void

    @Environment(\.dokiReduceMotion) private var reduceMotion
    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    @State private var hoveredIndex: Int?
    @State private var peekIndex: Int?
    @State private var peekTask: Task<Void, Never>?

    var body: some View {
        let clampedProgress = staticFull ? 1.0 : min(max(progress, 0), 1)
        HStack(spacing: 7) {
            ForEach(Array(items.enumerated()), id: \.element.id) { idx, item in
                let isActive = idx == activeIndex
                let isHovered = hoveredIndex == idx
                let showsPeek = peekIndex == idx && !isActive

                Button {
                    peekTask?.cancel()
                    peekIndex = nil
                    onSelect(idx)
                } label: {
                    Group {
                        if isActive {
                            ZStack(alignment: .leading) {
                                Capsule()
                                    .fill(Color.white.opacity(0.28))
                                    .frame(width: 30, height: 6)
                                Rectangle()
                                    .fill(Color.white)
                                    .frame(width: 30, height: 6)
                                    .scaleEffect(x: max(0.01, clampedProgress), y: 1, anchor: .leading)
                            }
                            .frame(width: 30, height: 6, alignment: .leading)
                            .clipShape(Capsule())
                        } else {
                            Capsule()
                                .fill(Color.white.opacity(isHovered ? 0.85 : 0.36))
                                .frame(width: isHovered ? 10 : 6.5, height: 6)
                        }
                    }
                    .padding(.vertical, 8)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .overlay(alignment: .top) {
                    if showsPeek {
                        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
                        let url = model.wideArtworkState(for: item.subject).previewURL ?? item.subject.preferredCardPosterURL
                        VStack(alignment: .leading, spacing: 5) {
                            DokiArtworkView(
                                assetName: item.subject.backdropAsset ?? item.subject.posterAsset,
                                title: item.subject.title,
                                accentHex: item.subject.accentHex,
                                remoteURL: url,
                                retainWhileLoading: true,
                                pixelLimit: 320,
                                animateTransition: false
                            )
                            .frame(width: 148, height: 74)
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                            HStack(spacing: 5) {
                                Text(item.subject.title)
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.white)
                                    .lineLimit(1)
                                Spacer(minLength: 2)
                                if let clock = item.clockText {
                                    Text(clock)
                                        .font(.caption2.weight(.bold).monospacedDigit())
                                        .foregroundStyle(DokiTheme.accent)
                                }
                            }
                        }
                        .padding(7)
                        .frame(width: 162)
                        .background(
                            reduceTransparency ? Color(white: 0.14) : Color.black.opacity(0.76),
                            in: shape
                        )
                        .overlay(shape.strokeBorder(Color.white.opacity(0.18), lineWidth: 0.7))
                        .shadow(color: .black.opacity(0.45), radius: 14, y: 6)
                        .offset(y: -116)
                        .allowsHitTesting(false)
                        .transition(.opacity.combined(with: .scale(scale: 0.92, anchor: .bottom)))
                    }
                }
                .onHover { hovering in
                    if hovering {
                        hoveredIndex = idx
                        peekTask?.cancel()
                        guard idx != activeIndex else { peekIndex = nil; return }
                        if reduceMotion {
                            peekIndex = idx
                        } else {
                            peekTask = Task { @MainActor in
                                try? await Task.sleep(for: .milliseconds(90))
                                guard !Task.isCancelled, hoveredIndex == idx, idx != activeIndex else { return }
                                peekIndex = idx
                            }
                        }
                    } else if hoveredIndex == idx {
                        hoveredIndex = nil
                        peekTask?.cancel()
                        if peekIndex == idx { peekIndex = nil }
                    }
                }
                .accessibilityLabel("切换到今日放送 \(item.subject.title)")
                .accessibilityAddTraits(isActive ? .isSelected : [])
            }
        }
        .animation(reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.84), value: activeIndex)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: hoveredIndex)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: peekIndex)
        .onDisappear {
            peekTask?.cancel()
            peekTask = nil
        }
    }
}

// MARK: - 2. Centered Golden-Column Day Strip & Filter Bar

struct MacBroadcastDayStripBar: View {
    let calendarExtendedDays: Bool
    let daySummaries: [BroadcastDaySummary]
    let selectedDay: Date
    let isSelectedToday: Bool
    let relativeDayLabel: String
    let snapshot: BroadcastChronicleSnapshot
    let filter: MacBroadcastFilter
    let isRefreshing: Bool
    let effectiveWidth: CGFloat
    let dayRailNamespace: Namespace.ID
    let onSelectDay: (Date) -> Void
    let onSelectFilter: (MacBroadcastFilter) -> Void

    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    @Environment(\.dokiReduceMotion) private var reduceMotion

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        let compactPill = MacBroadcastDeskLogic.usesCompactDayPill(for: effectiveWidth)
        let pillAnimation = reduceMotion ? nil : MacMotion.sidebarSelection

        VStack(alignment: .leading, spacing: 12) {
            // 7 / 14-day sliding capsule rail (locally animated — zero global cascade)
            Group {
                if calendarExtendedDays || MacBroadcastDeskLogic.usesScrollableDayStrip(for: effectiveWidth, dayCount: daySummaries.count) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(daySummaries) { summary in
                                dayPill(for: summary, compact: compactPill)
                                    .frame(width: compactPill ? 82 : 108)
                            }
                        }
                        .animation(pillAnimation, value: selectedDay)
                    }
                    .accessibilityIdentifier("calendar-rail")
                } else {
                    HStack(spacing: compactPill ? 6 : 8) {
                        ForEach(daySummaries) { summary in
                            dayPill(for: summary, compact: compactPill)
                                .frame(maxWidth: .infinity)
                        }
                    }
                    .animation(pillAnimation, value: selectedDay)
                    .accessibilityIdentifier("calendar-rail")
                }
            }
            .padding(8)
            .background(
                reduceTransparency ? Color(white: 0.14) : Color.white.opacity(0.075),
                in: shape
            )
            .overlay {
                shape.strokeBorder(DokiCinemaSurfaces.specularRimGradient(hovering: false), lineWidth: 0.7)
            }

            // Editorial filter & day summary bar directly above the chronicle rail
            HStack(alignment: .center, spacing: 8) {
                HStack(spacing: 6) {
                    filterChip(.all, count: snapshot.allCount, identifier: "calendar-filter-all")
                    filterChip(.followed, count: snapshot.followedCount, identifier: "calendar-filter-followed")
                    if isSelectedToday {
                        filterChip(.upcoming, count: snapshot.upcomingCount, identifier: "calendar-filter-upcoming")
                    }
                }
                .fixedSize(horizontal: true, vertical: false)

                HStack(spacing: 6) {
                    Text("\(relativeDayLabel) · \(snapshot.allCount) 部")
                        .foregroundStyle(Color.white.opacity(0.72))
                        .contentTransition(.numericText())
                    Text("·")
                        .foregroundStyle(Color.white.opacity(0.32))
                    Text("已追 \(snapshot.followedCount) 部")
                        .foregroundStyle(snapshot.followedCount == 0 ? Color.white.opacity(0.55) : DokiTheme.accent)
                        .fontWeight(.semibold)
                        .contentTransition(.numericText())
                }
                .font(.caption.weight(.medium))
                .lineLimit(1)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(
                    reduceTransparency ? Color(white: 0.14) : Color.white.opacity(0.075),
                    in: Capsule()
                )
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.12), lineWidth: 0.6))
                .accessibilityIdentifier("calendar-day-summary")

                if isRefreshing {
                    HStack(spacing: 5) {
                        ProgressView()
                            .controlSize(.small)
                            .tint(.white)
                        Text("更新中…")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(Color.white.opacity(0.68))
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(Color.white.opacity(0.075), in: Capsule())
                }

                Spacer(minLength: 4)

                Label("北京时间", systemImage: "clock")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(Color.white.opacity(0.52))
                    .lineLimit(1)
            }
        }
    }

    private func dayPill(for summary: BroadcastDaySummary, compact: Bool) -> some View {
        let selected = Calendar.current.isDate(summary.day, inSameDayAs: selectedDay)
        return MacBroadcastDayPill(
            day: summary.day,
            relativeLabel: summary.relativeLabel,
            count: summary.count,
            selected: selected,
            isToday: summary.isToday,
            hasFollowed: summary.hasFollowed,
            compact: compact,
            selectionNamespace: dayRailNamespace
        ) {
            onSelectDay(summary.day)
        }
    }

    private func filterChip(_ candidate: MacBroadcastFilter, count: Int, identifier: String) -> some View {
        let active = filter == candidate
        return Button {
            onSelectFilter(candidate)
        } label: {
            HStack(spacing: 4) {
                Text(candidate.title)
                    .font(.caption.weight(.semibold))
                Text("\(count)")
                    .font(.caption2.weight(.bold).monospacedDigit())
                    .opacity(active ? 0.85 : 0.68)
            }
            .foregroundStyle(active ? Color(white: 0.08) : Color.white.opacity(0.88))
            .padding(.horizontal, 11)
            .padding(.vertical, 5.5)
            .background(
                active
                    ? Color.white
                    : (reduceTransparency ? Color(white: 0.16) : Color.white.opacity(0.09)),
                in: Capsule()
            )
            .overlay {
                Capsule().strokeBorder(active ? Color.clear : Color.white.opacity(0.14), lineWidth: 0.65)
            }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(identifier)
    }
}

private struct MacBroadcastDayPill: View {
    let day: Date
    let relativeLabel: String
    let count: Int
    let selected: Bool
    let isToday: Bool
    let hasFollowed: Bool
    let compact: Bool
    let selectionNamespace: Namespace.ID
    let action: () -> Void

    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @State private var hovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        let selectedInk = Color(white: 0.08)

        Button(action: action) {
            Group {
                if compact {
                    VStack(spacing: 2.5) {
                        HStack(spacing: 4) {
                            Text(relativeLabel)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(selected ? selectedInk.opacity(0.82) : (isToday ? DokiTheme.accent : Color.white.opacity(0.66)))
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                            if hasFollowed {
                                Circle()
                                    .fill(DokiTheme.accent)
                                    .frame(width: 5, height: 5)
                            }
                        }

                        Text(day, format: .dateTime.day())
                            .font(.system(size: 16, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(selected ? selectedInk : .white)
                            .lineLimit(1)
                            .minimumScaleFactor(0.82)

                        Text("\(count)部")
                            .font(.caption2.weight(.medium).monospacedDigit())
                            .foregroundStyle(selected ? selectedInk.opacity(0.72) : Color.white.opacity(0.56))
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 7)
                    .frame(maxWidth: .infinity)
                    .frame(height: 62)
                } else {
                    HStack(spacing: 6) {
                        VStack(alignment: .leading, spacing: 1.5) {
                            Text(relativeLabel)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(selected ? selectedInk.opacity(0.80) : (isToday ? DokiTheme.accent : Color.white.opacity(0.66)))
                                .lineLimit(1)

                            HStack(alignment: .firstTextBaseline, spacing: 4) {
                                Text(day, format: .dateTime.day())
                                    .font(.system(size: 17, weight: .bold, design: .rounded).monospacedDigit())
                                    .foregroundStyle(selected ? selectedInk : .white)
                                    .lineLimit(1)
                                    .fixedSize(horizontal: true, vertical: false)

                                Text("\(count)部")
                                    .font(.caption2.weight(.medium).monospacedDigit())
                                    .foregroundStyle(selected ? selectedInk.opacity(0.72) : Color.white.opacity(0.56))
                                    .lineLimit(1)
                                    .fixedSize(horizontal: true, vertical: false)
                            }
                        }

                        Spacer(minLength: 2)

                        if hasFollowed {
                            Circle()
                                .fill(DokiTheme.accent)
                                .frame(width: 6, height: 6)
                        }
                    }
                    .padding(.horizontal, 11)
                    .padding(.vertical, 7.5)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .frame(minHeight: 50)
                }
            }
            .background {
                ZStack {
                    if hovering && !selected {
                        shape.fill(reduceTransparency ? Color(white: 0.22) : Color.white.opacity(0.11))
                    } else if !selected {
                        shape.fill(Color.white.opacity(0.035))
                    }
                    if selected {
                        shape
                            .fill(Color.white)
                            .shadow(color: .black.opacity(0.32), radius: 8, y: 2)
                            .matchedGeometryEffect(id: "mac-broadcast-day-selection", in: selectionNamespace)
                    }
                }
            }
            .overlay {
                shape.strokeBorder(
                    selected ? .clear : Color.white.opacity(hovering ? 0.24 : 0.08),
                    lineWidth: hovering ? 0.9 : 0.6
                )
            }
            .overlay(alignment: .bottom) {
                if isToday && !selected {
                    Capsule()
                        .fill(DokiTheme.accent)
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

// MARK: - 3. Chronicle Timeline Row & NOW Optical Divider (Matches MacCreditCinemaTimelineRow)

struct MacBroadcastChronicleNowMarker: View {
    let clockText: String

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            Text("此刻")
                .font(.caption.weight(.bold))
                .foregroundStyle(DokiTheme.accent)
                .frame(width: 68, alignment: .trailing)

            ZStack {
                Circle()
                    .fill(DokiTheme.accent.opacity(0.28))
                    .frame(width: 16, height: 16)
                Circle()
                    .fill(DokiTheme.accent)
                    .frame(width: 8, height: 8)
                    .shadow(color: DokiTheme.accent.opacity(0.8), radius: 6)
            }
            .frame(width: 14)

            HStack(spacing: 8) {
                Text("NOW \(clockText)")
                    .font(.caption2.weight(.heavy).monospacedDigit())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 3.5)
                    .background(DokiTheme.accent, in: Capsule())
                    .shadow(color: DokiTheme.accent.opacity(0.45), radius: 6)

                Rectangle()
                    .fill(
                        LinearGradient(
                            colors: [DokiTheme.accent.opacity(0.70), DokiTheme.accent.opacity(0.10), .clear],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(height: 1.5)
            }
        }
        .padding(.vertical, 8)
        .accessibilityIdentifier("broadcast-now-anchor")
    }
}

struct MacBroadcastChronicleRowView: View {
    let entry: BroadcastChronicleEntry
    let model: AppModel
    let synopsis: String?

    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @State private var hovering = false

    private var trackedFollowState: Subject.FollowState? {
        let tracked = model.followOverrides[entry.subject.id] != nil
            || model.accountCollectionIDs.contains(entry.subject.id)
            || (model.usesFixtures && entry.isFollowed)
        guard tracked else { return nil }
        return model.resolvedFollowState(for: entry.subject.id)
    }

    private func followDotColor(for state: Subject.FollowState) -> Color {
        switch state {
        case .watching: return DokiTheme.accent
        case .completed: return Color(red: 0.25, green: 0.80, blue: 0.48)
        case .planned: return Color(red: 0.42, green: 0.68, blue: 1.0)
        case .paused: return Color(red: 0.96, green: 0.66, blue: 0.22)
        case .dropped: return Color.white.opacity(0.42)
        }
    }

    var body: some View {
        let cardShape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        let posterShape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        let metadata = MacCatalogLogic.metadataLine(for: entry.subject)

        HStack(alignment: .top, spacing: 14) {
            // Left clock gutter (matches Credit Chronicle year/month column)
            VStack(alignment: .trailing, spacing: 3) {
                if entry.showClockLabel {
                    if let clock = entry.clockText {
                        Text(clock)
                            .font(.system(size: 18, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(entry.isLiveOrImminent ? DokiTheme.accent : .white.opacity(entry.isAired ? 0.62 : 0.94))
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                    } else {
                        Text("待定")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(.white.opacity(0.76))
                            .lineLimit(1)
                    }

                    if let statusTag = entry.statusTag {
                        Text(statusTag)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(
                                entry.isLiveOrImminent
                                    ? DokiTheme.accent
                                    : (entry.isAired ? Color.white.opacity(0.44) : Color.white.opacity(0.62))
                            )
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                    } else if entry.clockText == nil {
                        Text("官方未定")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(Color.white.opacity(0.44))
                            .lineLimit(1)
                    }
                }
            }
            .frame(width: 72, alignment: .trailing)
            .padding(.top, 8)

            // Center optical timeline rail & glowing node dot
            VStack(spacing: 0) {
                Rectangle()
                    .fill(Color.white.opacity(entry.isFirstInDay ? 0 : 0.18))
                    .frame(width: 1.5, height: 14)

                Circle()
                    .fill(
                        entry.isLiveOrImminent
                            ? DokiTheme.accent
                            : (entry.showClockLabel ? Color.white : Color.white.opacity(0.48))
                    )
                    .frame(
                        width: entry.isLiveOrImminent ? 9 : (entry.showClockLabel ? 8 : 6),
                        height: entry.isLiveOrImminent ? 9 : (entry.showClockLabel ? 8 : 6)
                    )
                    .shadow(
                        color: entry.isLiveOrImminent
                            ? DokiTheme.accent.opacity(0.75)
                            : (entry.showClockLabel ? .white.opacity(0.42) : .clear),
                        radius: entry.isLiveOrImminent ? 6 : 5
                    )

                Rectangle()
                    .fill(Color.white.opacity(entry.isLastInDay ? 0 : 0.18))
                    .frame(width: 1.5)
                    .frame(maxHeight: .infinity)
            }
            .frame(width: 14)

            // Right translucent dark-glass work card
            ZStack(alignment: .bottomTrailing) {
                Button {
                    model.pushMacSubject(entry.subject.id)
                } label: {
                    HStack(alignment: .top, spacing: 16) {
                        DokiArtworkView(
                            assetName: entry.subject.posterAsset,
                            title: entry.subject.title,
                            accentHex: entry.subject.accentHex,
                            contentMode: .fill,
                            remoteURL: model.usesFixtures ? nil : entry.subject.preferredCardPosterURL,
                            retainWhileLoading: true,
                            pixelLimit: 320,
                            animateTransition: false
                        )
                        .frame(width: 72, height: 102)
                        .clipShape(posterShape)
                        .overlay {
                            posterShape.strokeBorder(Color.white.opacity(0.14), lineWidth: 0.6)
                        }
                        .shadow(color: .black.opacity(0.32), radius: 8, y: 4)
                        .scaleEffect(hovering && !reduceMotion ? 1.03 : 1.0)

                        VStack(alignment: .leading, spacing: 5) {
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text(entry.subject.title)
                                    .font(.system(size: 16, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .lineLimit(1)

                                if let epBadge = entry.episodeBadgeText {
                                    Text(epBadge)
                                        .font(.system(size: 10.5, weight: .bold).monospacedDigit())
                                        .foregroundStyle(entry.isPremiere ? .white : Color.white.opacity(0.86))
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 2)
                                        .background(
                                            entry.isPremiere
                                                ? DokiTheme.accent.opacity(0.85)
                                                : Color.white.opacity(0.13),
                                            in: Capsule()
                                        )
                                }

                                if entry.isFollowed && trackedFollowState == nil {
                                    Text("在追")
                                        .font(.system(size: 10.5, weight: .bold))
                                        .foregroundStyle(DokiTheme.accent)
                                        .padding(.horizontal, 6.5)
                                        .padding(.vertical, 2)
                                        .background(DokiTheme.accent.opacity(0.18), in: Capsule())
                                }

                                Spacer(minLength: 4)

                                Image(systemName: "chevron.right")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundStyle(.white.opacity(hovering ? 0.72 : 0.0))
                                    .offset(x: hovering || reduceMotion ? 0 : -4)
                            }

                            if !metadata.isEmpty {
                                Text(metadata)
                                    .font(.system(size: 12.5))
                                    .foregroundStyle(.white.opacity(0.60))
                                    .lineLimit(1)
                            }

                            Group {
                                if model.isSynopsisResolving(for: entry.subject) {
                                    DokiSynopsisSkeleton()
                                        .padding(.top, 1)
                                } else if let synopsis, !synopsis.isEmpty {
                                    Text(synopsis)
                                        .font(.system(size: 13))
                                        .foregroundStyle(.white.opacity(0.76))
                                        .lineLimit(2)
                                        .multilineTextAlignment(.leading)
                                        .padding(.top, 1)
                                }
                            }

                            Spacer(minLength: 2)

                            HStack(spacing: 12) {
                                if let rating = entry.subject.rating, rating > 0 {
                                    HStack(spacing: 5) {
                                        Text("BGM")
                                            .font(.system(size: 9.5, weight: .heavy))
                                            .tracking(0.3)
                                            .foregroundStyle(.white.opacity(0.84))
                                            .padding(.horizontal, 5)
                                            .padding(.vertical, 1.5)
                                            .background(Color.white.opacity(0.13), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                                        Text(String(format: "%.1f", rating))
                                            .font(.system(size: 13, weight: .bold).monospacedDigit())
                                            .foregroundStyle(Color(dokiHex: "F5A623"))
                                    }
                                }

                                if let follow = trackedFollowState {
                                    HStack(spacing: 5) {
                                        Circle()
                                            .fill(followDotColor(for: follow))
                                            .frame(width: 6.5, height: 6.5)
                                        Text(follow.title)
                                            .font(.system(size: 12, weight: .semibold))
                                            .foregroundStyle(.white.opacity(0.82))
                                    }
                                }

                                if entry.daypart != .unknown {
                                    Text(entry.daypart.title)
                                        .font(.system(size: 11.5, weight: .medium))
                                        .foregroundStyle(Color.white.opacity(0.46))
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, minHeight: 102, alignment: .topLeading)
                    }
                    .padding(12)
                    .background(
                        reduceTransparency
                            ? Color(white: hovering ? 0.19 : 0.14)
                            : Color.white.opacity(hovering ? 0.135 : 0.082),
                        in: cardShape
                    )
                    .overlay {
                        cardShape.strokeBorder(
                            DokiCinemaSurfaces.specularRimGradient(hovering: hovering),
                            lineWidth: hovering ? 1.0 : 0.6
                        )
                    }
                    .shadow(color: .black.opacity(hovering ? 0.30 : 0.12), radius: hovering ? 14 : 6, y: hovering ? 5 : 2)
                    .contentShape(cardShape)
                }
                .buttonStyle(MacCardTapButtonStyle(pressedScale: 0.988))

                if hovering {
                    let playIntent = model.externalPlayIntent(for: entry.subject)
                    if playIntent.isPlayable {
                        Button {
                            model.playSubjectExternally(entry.subject)
                        } label: {
                            Image(systemName: "play.fill")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(.black)
                                .frame(width: 30, height: 30)
                                .background(Color.white.opacity(0.96), in: Circle())
                                .shadow(color: .black.opacity(0.32), radius: 6, y: 2)
                        }
                        .buttonStyle(.plain)
                        .help(playIntent.helpText)
                        .padding(12)
                        .transition(.opacity.combined(with: .scale(scale: 0.9)))
                    }
                }
            }
            .macDebouncedHover(isHovering: $hovering)
            .onChange(of: hovering) { _, isHovering in
                if isHovering { model.preheatHoverChapters(subjectID: entry.subject.id) }
                else { model.cancelHoverChapterPreheat(subjectID: entry.subject.id) }
            }
            .contextMenu {
                macSubjectContextMenu(subject: entry.subject, model: model)
            }
            .padding(.bottom, entry.isLastInDay ? 0 : 14)
            .accessibilityIdentifier("poster-\(entry.subject.id)")
            .task(id: "\(entry.subject.id)|\(model.tmdbLanguage)") {
                guard model.needsChineseSynopsis(for: entry.subject) else { return }
                try? await Task.sleep(for: .milliseconds(180))
                guard !Task.isCancelled else { return }
                await model.enrichSubjectMetadataIfNeeded(entry.subject.id)
            }
        }
    }
}

// MARK: - Upcoming Seasonal Premieres Preview Section (本季即将开播)

struct MacBroadcastUpcomingPremieresSection: View {
    let premieres: [BroadcastUpcomingPremiere]
    @Bindable var model: AppModel
    @Binding var expanded: Bool

    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    @Environment(\.dokiReduceMotion) private var reduceMotion

    private var visiblePremieres: [BroadcastUpcomingPremiere] {
        expanded ? premieres : Array(premieres.prefix(6))
    }

    var body: some View {
        let cardShape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                HStack(spacing: 7) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 12.5, weight: .bold))
                        .foregroundStyle(DokiTheme.accent)
                    Text("本季即将开播")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(.white)
                }

                Text("\(premieres.count) 部")
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(Color.white.opacity(0.72))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2.5)
                    .background(Color.white.opacity(0.11), in: Capsule())

                Spacer(minLength: 8)

                if premieres.count > 6 {
                    Button {
                        if reduceMotion {
                            expanded.toggle()
                        } else {
                            withAnimation(.snappy(duration: 0.22)) {
                                expanded.toggle()
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(expanded ? "收起" : "查看全部 \(premieres.count) 部")
                            Image(systemName: expanded ? "chevron.up" : "chevron.down")
                                .font(.system(size: 10, weight: .bold))
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.white.opacity(0.78))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.white.opacity(0.10), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }

            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 260, maximum: 440), spacing: 12)],
                spacing: 12
            ) {
                ForEach(visiblePremieres) { item in
                    MacBroadcastUpcomingPremiereCard(item: item, model: model, cardShape: cardShape)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("calendar-upcoming-premieres")
    }
}

private struct MacBroadcastUpcomingPremiereCard: View {
    let item: BroadcastUpcomingPremiere
    @Bindable var model: AppModel
    let cardShape: RoundedRectangle

    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @State private var hovering = false

    var body: some View {
        let posterShape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        Button {
            model.pushMacSubject(item.subject.id)
        } label: {
            HStack(spacing: 12) {
                DokiArtworkView(
                    assetName: item.subject.posterAsset,
                    title: item.subject.title,
                    accentHex: item.subject.accentHex,
                    contentMode: .fill,
                    remoteURL: model.usesFixtures ? nil : item.subject.preferredCardPosterURL,
                    retainWhileLoading: true,
                    pixelLimit: 240,
                    animateTransition: false
                )
                .frame(width: 52, height: 74)
                .clipShape(posterShape)
                .overlay(posterShape.strokeBorder(Color.white.opacity(0.14), lineWidth: 0.5))

                VStack(alignment: .leading, spacing: 5) {
                    Text(item.subject.title)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)

                    HStack(spacing: 6) {
                        Text(item.scheduleBadgeText)
                            .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                            .foregroundStyle(DokiTheme.accent)
                            .lineLimit(1)

                        Text("\(item.daysUntil) 天后")
                            .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                            .foregroundStyle(Color.white.opacity(0.55))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(Color.white.opacity(0.09), in: Capsule())
                    }

                    HStack(spacing: 8) {
                        if let rating = item.subject.rating, rating > 0 {
                            Text(String(format: "BGM %.1f", rating))
                                .font(.system(size: 11, weight: .bold).monospacedDigit())
                                .foregroundStyle(Color(dokiHex: "F5A623"))
                        }
                        if item.isFollowed {
                            Text("在追")
                                .font(.system(size: 10.5, weight: .bold))
                                .foregroundStyle(DokiTheme.accent)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(10)
            .background(
                reduceTransparency
                    ? Color(white: hovering ? 0.18 : 0.13)
                    : Color.white.opacity(hovering ? 0.12 : 0.068),
                in: cardShape
            )
            .overlay {
                cardShape.strokeBorder(
                    DokiCinemaSurfaces.specularRimGradient(hovering: hovering),
                    lineWidth: hovering ? 0.9 : 0.55
                )
            }
            .contentShape(cardShape)
        }
        .buttonStyle(MacCardTapButtonStyle(pressedScale: 0.985))
        .onHover { hovering = $0 }
        .contextMenu {
            macSubjectContextMenu(subject: item.subject, model: model)
        }
    }
}

// MARK: - 4. Dark-Glass 7-Day Panoramic Broadcast Matrix (一周矩)

struct MacBroadcastWeekMatrix: View {
    @Bindable var model: AppModel
    let columns: [MacBroadcastMatrixColumn]
    let selectedDay: Date
    let effectiveWidth: CGFloat
    let onSelectDay: (Date) -> Void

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
            ? Color(white: 0.13)
            : Color.white.opacity(0.065)

        return VStack(alignment: .leading, spacing: 14) {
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
                                    .foregroundStyle(col.isToday ? DokiTheme.accent : (isSelected ? .white : Color.white.opacity(0.68)))
                                Text(col.day, format: .dateTime.month(.twoDigits).day(.twoDigits))
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(Color.white.opacity(0.55))
                            }
                            Spacer(minLength: 2)
                            Text("\(col.totalCount)")
                                .font(.caption2.weight(.bold).monospacedDigit())
                                .foregroundStyle(col.isToday ? .white : Color.white.opacity(0.75))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(
                                    col.isToday ? DokiTheme.accent : Color.white.opacity(0.10),
                                    in: Capsule()
                                )
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .frame(width: columnWidth, alignment: .leading)
                        .frame(maxWidth: columnWidth == nil ? .infinity : nil, alignment: .leading)
                        .background(
                            isSelected ? DokiTheme.accent.opacity(0.20) : Color.white.opacity(0.06),
                            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                        )
                        .overlay {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(
                                    isSelected ? DokiTheme.accent.opacity(0.55) : Color.white.opacity(0.10),
                                    lineWidth: 0.9
                                )
                        }
                    }
                    .buttonStyle(.plain)
                }
            }

            if activeDayparts.isEmpty {
                Text("当前筛选条件下本周暂无排片")
                    .font(.subheadline)
                    .foregroundStyle(Color.white.opacity(0.65))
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
                                .foregroundStyle(.white)
                            Text(part.rangeText)
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(Color.white.opacity(0.48))
                        }

                        HStack(alignment: .top, spacing: 10) {
                            ForEach(columns) { col in
                                let items = col.buckets[part] ?? []
                                VStack(alignment: .leading, spacing: 7) {
                                    if items.isEmpty {
                                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                                            .strokeBorder(
                                                Color.white.opacity(0.08),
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
                        shape.strokeBorder(Color.white.opacity(0.10), lineWidth: 0.75)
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
    let onOpenDetail: () -> Void

    @State private var hovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        Button(action: onOpenDetail) {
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
                        .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.5)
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
                        .foregroundStyle(.white)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(6)
            .background(
                hovering ? Color.white.opacity(0.14) : Color.white.opacity(0.075),
                in: shape
            )
            .overlay {
                shape.strokeBorder(
                    isFollowed ? DokiTheme.accent.opacity(0.45) : Color.white.opacity(0.10),
                    lineWidth: 0.75
                )
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityIdentifier("poster-\(subject.id)")
    }
}
