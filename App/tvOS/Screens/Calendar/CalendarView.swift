import SwiftUI
import DokiCore
import DokiUI
import DokiAppCore

/// 「放送日历」T1 Living Room ON-AIR Cinema:
/// Full-bleed 4K focus-driven cinema backdrop → compact header + floating optical
/// 7/14-day rail (with 全部/在追 toggle) → 4K live ON-AIR stage (TitleLogo + countdown
/// + synopsis) → horizontal 16:9 widescreen ON-AIR shelf (Play/Pause instant playback)
/// → lower 6-column archive wall when a day overflows 8 featured shows.
struct CalendarView: View {
    @Bindable var model: AppModel
    @State private var followedOnly = false
    @State private var stageVisible = true
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiReduceTransparency) private var reduceTransparency

    private enum Layout {
        static let headerHeight: CGFloat = 96
        static let stageHeight: CGFloat = 376
        static let railHeight: CGFloat = 54
        static let dayWidth: CGFloat = 152
        static let dayGap: CGFloat = 12
        static let summaryHeight: CGFloat = 42
        static let wideGap: CGFloat = 32
        static let posterTopGap: CGFloat = 22
        static let cardWidth: CGFloat = 240
        static let cardHeight: CGFloat = 426
        static let columnGap: CGFloat = 38
        static let rowGap: CGFloat = 40
    }

    private var days: [Date] { model.calendarWindow }
    private var selectedDate: Date { model.selectedCalendarDate }

    private var referenceNow: Date {
        model.usesFixtures ? model.library.referenceDate : Date.now
    }

    private var today: Date {
        Calendar.current.startOfDay(for: referenceNow)
    }

    private var isSelectedToday: Bool {
        Calendar.current.isDate(selectedDate, inSameDayAs: today)
    }

    private var allDaySubjects: [Subject] {
        model.calendarSortedSubjects(on: selectedDate)
    }

    private var daySubjects: [Subject] {
        followedOnly ? allDaySubjects.filter { model.calendarIsFollowed($0) } : allDaySubjects
    }

    private var lineup: TVBroadcastLineup {
        TVBroadcastCinemaLogic.splitLineup(
            subjects: daySubjects,
            isToday: isSelectedToday,
            now: referenceNow,
            maxFeatured: 8,
            isFollowed: { model.calendarIsFollowed($0) },
            airingDisplay: { model.calendarAiringDisplay(for: $0, on: selectedDate) }
        )
    }

    private var stageSubject: Subject? {
        TVBroadcastCinemaLogic.stageSubject(
            focusedPosterID: model.calendarFocusID,
            lineup: lineup,
            isToday: isSelectedToday,
            now: referenceNow,
            isFollowed: { model.calendarIsFollowed($0) },
            airingDisplay: { model.calendarAiringDisplay(for: $0, on: selectedDate) }
        )
    }

    private var headerSubtitle: String {
        let weekday = DokiDate.weekdayName(Calendar.current.component(.weekday, from: selectedDate))
        let relative = model.calendarRelativePrefix(for: selectedDate)
        let prefix = relative == weekday ? "" : "\(relative) · "
        return "\(prefix)\(DokiDate.shortDate(selectedDate)) \(weekday) · \(daySubjects.count) 部放送"
    }

    private var timeStatus: (text: String, isError: Bool) {
        if let error = model.calendarTimesError { return (error, true) }
        if model.isLoadingCalendarTimes { return ("时间加载中…", false) }
        return ("时间：北京时间", false)
    }

    private var followedCount: Int {
        allDaySubjects.filter { model.calendarIsFollowed($0) }.count
    }

    private var emptyNote: String {
        if followedOnly && !allDaySubjects.isEmpty {
            return "这一天没有在追的番剧放送。可切回「全部」查看当日 \(allDaySubjects.count) 部新番。"
        }
        if model.isRefreshing || model.isResourceRefreshing(.calendar) { return "正在加载放送表…" }
        if let error = model.catalogError, !error.isEmpty { return "放送表加载失败：\(error)" }
        return "这一天没有放送的番剧。可以换一个日期看看。"
    }

    private var followFilterItem: TVWallItem {
        TVWallItem(
            id: "calendar-follow-toggle",
            label: followedOnly ? "当前只看在追，按确认查看全部放送" : "只看我在追的番剧",
            focusScale: 1,
            width: 132,
            content: { focused in
                AnyView(TVBroadcastRailActionPill(
                    title: followedOnly ? "在追" : "全部",
                    systemImage: followedOnly ? "heart.fill" : "sparkles.tv",
                    active: followedOnly,
                    focused: focused
                ))
            },
            select: {
                followedOnly.toggle()
            }
        )
    }

    private var rangeToggleItem: TVWallItem {
        let extended = model.calendarExtendedDays
        return TVWallItem(
            id: "calendar-range-toggle",
            label: extended ? "切换为 7 天时间窗" : "展开 14 天放送时间窗",
            focusScale: 1,
            width: 134,
            content: { focused in
                AnyView(TVBroadcastRailActionPill(
                    title: extended ? "7 天" : "14 天",
                    systemImage: extended ? "calendar.badge.minus" : "calendar.badge.plus",
                    active: extended,
                    focused: focused
                ))
            },
            select: {
                model.calendarExtendedDays.toggle()
                model.normalizeCalendarSelection()
            }
        )
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            DokiBackground().ignoresSafeArea()

            // Full-bleed 4K cinema backdrop driven by the focused/lead broadcast subject.
            // Upper-right 4K visual stays 100% unobstructed; melts smoothly into the
            // docked day strip below y=540.
            if model.posterPreviewIDs[.calendar] == nil, let stageSubject {
                DokiHeroBackdrop(
                    subject: stageSubject,
                    wideState: model.wideArtworkState(for: stageSubject),
                    frosted: !stageVisible,
                    clearHeight: 620
                )
                .ignoresSafeArea()
            }

            PosterPreviewWall(model: model, tab: .calendar,
                sections: sections,
                active: model.calendarPath.isEmpty && model.playerRoute == nil,
                focusID: focusID,
                onFocus: { id in
                    model.calendarFocusID = id
                    if let day = days.first(where: { Self.dayFocusID(for: $0) == id }) {
                        model.selectCalendarDay(day)
                    } else if daySubjects.contains(where: { Self.posterID(for: $0) == id }) {
                        model.calendarFocusByDay[Self.dayKey(selectedDate)] = id
                    }
                },
                onBoundary: model.wallBoundary,
                onViewport: { topVisible in
                    model.rootHeaderVisible[.calendar] = topVisible
                    stageVisible = topVisible
                }
            )
        }
        .toolbar(.hidden, for: .navigationBar)
        .ignoresSafeArea(.container, edges: .bottom)
        .task {
            model.normalizeCalendarSelection()
            await model.loadCalendarTimes()
            await model.verifyCalendarDayCompletion(on: selectedDate)
        }
        .task(id: selectedDate) {
            await model.verifyCalendarDayCompletion(on: selectedDate)
        }
        .task(id: "\(model.hubURLString)|\(focusedPosterSubjectID ?? "")") {
            await model.scheduleFocusArtworkPreheat(centerID: focusedPosterSubjectID, wall: daySubjects)
        }
        .task(id: stageSubject.map { "\($0.id)|\(model.wideArtworkTriggerKey(for: $0.id))" } ?? "") {
            guard let stageSubject else { return }
            await model.prepareWideArtwork(stageSubject.id)
        }
        .task(id: stageSubject.map { "\($0.id)|\(model.tmdbLanguage)" } ?? "") {
            guard let stageSubject, model.needsChineseSynopsis(for: stageSubject) else { return }
            await model.enrichSubjectMetadataIfNeeded(stageSubject.id)
        }
    }

    private var focusedPosterSubjectID: String? {
        guard let focus = model.calendarFocusID else { return nil }
        return daySubjects.first(where: { Self.posterID(for: $0) == focus })?.id
    }

    // MARK: Focus

    private var focusID: String {
        if let id = model.calendarFocusID, exists(id) { return id }
        return Self.dayFocusID(for: selectedDate)
    }

    private func exists(_ id: String) -> Bool {
        id == "calendar-follow-toggle"
            || id == "calendar-range-toggle"
            || days.contains { Self.dayFocusID(for: $0) == id }
            || daySubjects.contains { Self.posterID(for: $0) == id }
    }

    // MARK: Sections

    private var sections: [TVWallSection] {
        var result: [TVWallSection] = []

        if let hero = stageSubject, !daySubjects.isEmpty {
            let heroDisplay = model.calendarAiringDisplay(for: hero, on: selectedDate)
            let heroPlayable = model.externalPlayIntent(for: hero).isPlayable
            let heroSynopsis = model.displaySynopsis(for: hero)
            result.append(
                TVWallSection(
                    id: "calendar-stage",
                    header: AnyView(
                        TVBroadcastCinemaStageHeader(
                            subject: hero,
                            display: heroDisplay,
                            isFollowed: model.calendarIsFollowed(hero),
                            isToday: isSelectedToday,
                            referenceNow: referenceNow,
                            synopsis: heroSynopsis,
                            isSynopsisLoading: model.isSynopsisResolving(for: hero),
                            canQuickPlay: heroPlayable,
                            headerSubtitle: headerSubtitle,
                            timeStatus: timeStatus
                        )
                    ),
                    headerRevision: "\(hero.id)|\(heroDisplay?.label ?? "")|\(model.calendarIsFollowed(hero))|\(model.isSynopsisResolving(for: hero))|\(heroSynopsis)|\(headerSubtitle)|\(timeStatus.text)",
                    headerHeight: Layout.stageHeight
                )
            )
        } else {
            result.append(
                TVWallSection(
                    id: "calendar-header",
                    header: AnyView(
                        CompactPageHeader(title: "放送日历", subtitle: headerSubtitle) {
                            HStack(spacing: 8) {
                                Image(systemName: timeStatus.isError ? "exclamationmark.triangle.fill" : "clock")
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(timeStatus.isError ? Color.orange : Color.secondary)
                                Text(timeStatus.text)
                                    .font(.system(size: 17, weight: .semibold))
                                    .foregroundStyle(timeStatus.isError ? Color.primary : Color.secondary)
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(Color.primary.opacity(0.08), in: Capsule())
                        }
                    ),
                    headerHeight: Layout.headerHeight
                )
            )
        }

        // Sleek single-line 7/14-day optical strip docked cleanly along the seam
        // below the 4K hero stage (never obstructing the upper-right artwork).
        result.append(
            TVWallSection(
                id: "calendar-days",
                headerHeight: 0,
                size: CGSize(width: Layout.dayWidth, height: Layout.railHeight),
                gap: Layout.dayGap,
                spacing: 14,
                focusEntryID: Self.dayFocusID(for: selectedDate),
                items: days.map(dayItem) + [followFilterItem, rangeToggleItem]
            )
        )

        result.append(
            TVWallSection(
                id: "calendar-summary",
                header: AnyView(CalendarDaySummary(
                    date: selectedDate,
                    count: daySubjects.count,
                    followed: followedCount,
                    isToday: isSelectedToday,
                    referenceNow: referenceNow
                )),
                headerRevision: "\(Self.dayKey(selectedDate))|\(daySubjects.count)|\(followedCount)",
                headerHeight: Layout.summaryHeight
            )
        )

        guard !daySubjects.isEmpty else {
            result.append(TVWallSection(
                id: "calendar-empty",
                header: AnyView(CalendarEmptyNote(text: emptyNote)),
                headerHeight: 60
            ))
            return result
        }

        // Prime 16:9 Widescreen ON-AIR Horizontal Shelf
        let currentLineup = lineup
        result.append(
            TVWallSection(
                id: "calendar-onair-shelf",
                headerHeight: 0,
                size: TVBroadcastWideCard.size,
                gap: Layout.wideGap,
                spacing: 28,
                grid: false,
                focusEntryID: rememberedFeaturedPoster(in: currentLineup.featured) ?? Self.posterID(for: currentLineup.featured[0]),
                posterTopGap: 14,
                revealsWholeRow: true,
                items: currentLineup.featured.enumerated().map { index, subject in
                    wideItem(subject, isNowFrontier: currentLineup.nowFrontierIndex == index)
                }
            )
        )

        // Lower 6-Column Archive Wall if the day has more than 8 shows
        if !currentLineup.archive.isEmpty {
            result.append(
                TVWallSection(
                    id: "calendar-grid",
                    header: AnyView(
                        HStack(spacing: 12) {
                            Text("更多当日放送")
                                .font(.system(size: 26, weight: .bold))
                                .foregroundStyle(.primary)
                            Text("\(currentLineup.archive.count) 部")
                                .font(.system(size: 18, weight: .semibold).monospacedDigit())
                                .foregroundStyle(.secondary)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, DokiTheme.pagePadding)
                    ),
                    headerHeight: 46,
                    size: CGSize(width: Layout.cardWidth, height: Layout.cardHeight),
                    gap: Layout.columnGap,
                    spacing: Layout.rowGap,
                    grid: true,
                    focusEntryID: rememberedArchivePoster(in: currentLineup.archive) ?? Self.posterID(for: currentLineup.archive[0]),
                    posterTopGap: Layout.posterTopGap,
                    revealsWholeRow: true,
                    items: currentLineup.archive.map(posterItem)
                )
            )
        }

        return result
    }

    private func rememberedFeaturedPoster(in featured: [Subject]) -> String? {
        guard let id = model.calendarFocusByDay[Self.dayKey(selectedDate)],
              featured.contains(where: { Self.posterID(for: $0) == id }) else { return nil }
        return id
    }

    private func rememberedArchivePoster(in archive: [Subject]) -> String? {
        guard let id = model.calendarFocusByDay[Self.dayKey(selectedDate)],
              archive.contains(where: { Self.posterID(for: $0) == id }) else { return nil }
        return id
    }

    private func dayItem(_ date: Date) -> TVWallItem {
        let subjects = model.calendarSubjects(for: date)
        let count = subjects.count
        let hasFollowed = subjects.contains { model.calendarIsFollowed($0) }
        let id = Self.dayFocusID(for: date)
        let selected = Calendar.current.isDate(date, inSameDayAs: selectedDate)
        let relative = model.calendarRelativePrefix(for: date)
        return TVWallItem(
            id: id,
            label: "\(DokiDate.shortDate(date))，\(DokiDate.weekdayName(Calendar.current.component(.weekday, from: date)))，\(relative)\(selected ? "，已选中" : "")，\(count) 部",
            focusScale: 1,
            width: Layout.dayWidth,
            content: { focused in
                AnyView(CalendarDayTile(
                    date: date,
                    count: count,
                    selected: selected,
                    focused: focused,
                    isToday: Calendar.current.isDate(date, inSameDayAs: today),
                    hasFollowed: hasFollowed
                ))
            },
            select: { model.selectCalendarDay(date) }
        )
    }

    private func quickMenu(for subject: Subject) -> [TVWallCommand] {
        var commands: [TVWallCommand] = []
        if model.externalPlayIntent(for: subject).isPlayable {
            commands.append(TVWallCommand(title: "播放") {
                model.playSubjectExternally(subject)
            })
        }
        commands.append(TVWallCommand(title: "查看详情") {
            model.calendarPath.append(.subject(subject.id))
        })
        return commands
    }

    private func wideItem(_ subject: Subject, isNowFrontier: Bool) -> TVWallItem {
        let display = model.calendarAiringDisplay(for: subject, on: selectedDate)
        let followed = model.calendarIsFollowed(subject)
        let label = "\(subject.title)，\(display?.label ?? "时间未公布")"
        return TVWallItem(
            id: Self.posterID(for: subject),
            label: label,
            poster: false,
            previewSubjectID: subject.id,
            menu: quickMenu(for: subject),
            revision: "\(subject.id)|\(subject.title)|\(model.wideArtworkTriggerKey(for: subject.id))|\(display?.label ?? "")|\(followed)|\(isNowFrontier)",
            focusScale: 1.045,
            content: { focused in
                AnyView(TVBroadcastWideCard(
                    subject: subject,
                    model: model,
                    display: display,
                    isFollowed: followed,
                    isNowFrontier: isNowFrontier,
                    isToday: isSelectedToday,
                    referenceNow: referenceNow,
                    focused: focused
                ))
            },
            select: {
                model.calendarFocusID = Self.posterID(for: subject)
                model.calendarFocusByDay[Self.dayKey(selectedDate)] = Self.posterID(for: subject)
                model.transitionSourceID = nil
                model.selectPoster(subject, in: .calendar)
            }
        )
    }

    private func posterItem(_ subject: Subject) -> TVWallItem {
        let display = model.calendarAiringDisplay(for: subject, on: selectedDate)
        let followed = model.calendarIsFollowed(subject)
        let badge: DokiBadge? = followed ? DokiBadge("追", tone: .accent) : nil
        let label = "\(subject.title)，\(display?.label ?? "时间未公布")"
        return TVWallItem(
            id: Self.posterID(for: subject),
            label: label,
            poster: true,
            previewSubjectID: subject.id,
            menu: quickMenu(for: subject),
            revision: "\(subject.id)|\(subject.title)|\(subject.preferredCardPosterURL?.absoluteString ?? "")|\(display?.label ?? "")|\(followed)",
            content: { _ in
                AnyView(DokiPosterTile(
                    subject: subject,
                    badge: badge,
                    width: Layout.cardWidth,
                    timeLabel: display?.shortLabel
                ))
            },
            select: {
                model.calendarFocusID = Self.posterID(for: subject)
                model.calendarFocusByDay[Self.dayKey(selectedDate)] = Self.posterID(for: subject)
                model.transitionSourceID = nil
                model.selectPoster(subject, in: .calendar)
            }
        )
    }

    static func dayFocusID(for date: Date) -> String {
        "calendar-day-\(date.timeIntervalSince1970)"
    }

    static func posterID(for subject: Subject) -> String {
        "calendar-\(subject.id)"
    }

    static func dayKey(_ date: Date) -> String {
        let components = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", components.year ?? 0, components.month ?? 0, components.day ?? 0)
    }
}

// MARK: - Day summary

struct CalendarDaySummary: View {
    let date: Date
    let count: Int
    let followed: Int
    var isToday: Bool = false
    var referenceNow: Date = .now

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let accent = TVDesignTokens.accent(for: scheme)
        HStack(alignment: .center, spacing: 16) {
            Text("\(DokiDate.shortDate(date)) · 当日放送")
                .font(.system(size: 21, weight: .bold))
                .foregroundStyle(.primary)
                .lineLimit(1)

            if isToday {
                HStack(spacing: 6) {
                    Circle()
                        .fill(accent)
                        .frame(width: 7, height: 7)
                    Text("NOW \(DateFormatter.localizedString(from: referenceNow, dateStyle: .none, timeStyle: .short))")
                        .font(.system(size: 16, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(accent)
                }
                .padding(.horizontal, 13)
                .padding(.vertical, 4)
                .background(
                    accent.opacity(scheme == .dark ? 0.22 : 0.14),
                    in: Capsule()
                )
                .overlay(
                    Capsule().strokeBorder(accent.opacity(scheme == .dark ? 0.35 : 0.28), lineWidth: 0.9)
                )
            }

            Spacer(minLength: 20)

            Text("\(count) 部 · 已追 \(followed) 部")
                .font(.system(size: 19, weight: .medium).monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(.horizontal, DokiTheme.pagePadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("calendar-day-summary")
    }
}

private struct TVBroadcastRailActionPill: View {
    let title: String
    let systemImage: String
    let active: Bool
    let focused: Bool

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiReduceTransparency) private var reduceTransparency

    var body: some View {
        let shape = Capsule()
        let ink: Color = focused
            ? TVDesignTokens.focusText(for: scheme)
            : (active
                ? .white
                : (scheme == .dark ? Color.white.opacity(0.92) : Color(dokiHex: "1D1D1F")))

        HStack(spacing: 7) {
            Image(systemName: systemImage)
                .font(.system(size: 15, weight: .bold))
            Text(title)
                .font(.system(size: 17, weight: .bold))
                .lineLimit(1)
        }
        .foregroundStyle(ink)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            if focused {
                shape.fill(TVDesignTokens.focusFill(for: scheme))
            } else if active {
                shape.fill(TVDesignTokens.accent(for: scheme))
            } else if reduceTransparency {
                shape.fill(TVDesignTokens.surface1(for: scheme, reduceTransparency: true))
            } else {
                shape.fill(
                    scheme == .dark
                        ? Color.white.opacity(0.08)
                        : Color.black.opacity(0.055)
                )
            }
        }
        .overlay {
            if !focused {
                shape.strokeBorder(
                    active
                        ? Color.white.opacity(0.28)
                        : (scheme == .dark ? Color.white.opacity(0.14) : Color.black.opacity(0.08)),
                    lineWidth: 1
                )
            }
        }
        .shadow(
            color: TVDesignTokens.focusShadow(for: scheme, focused: focused),
            radius: focused ? 18 : 0,
            y: focused ? 7 : 0
        )
        .contentShape(shape)
        .accessibilityHidden(true)
    }
}

struct CalendarEmptyNote: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 21, weight: .medium))
            .foregroundStyle(.secondary)
            .lineLimit(2)
            .padding(.horizontal, DokiTheme.pagePadding)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .accessibilityIdentifier("calendar-empty")
    }
}
