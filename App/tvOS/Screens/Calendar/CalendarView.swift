import SwiftUI
import DokiCore
import DokiUI
import DokiAppCore

/// 「放送日历」4K Living-Room Jewel-Tone Cinema Chronicle:
/// Permanent jewel-tone deep cinema canvas (`SharedFullPageThemeBackground`) +
/// full-bleed 4K hero backdrop → fixed Today curated 5-show widescreen Hero
/// shelf → sleek optical 7/14-day rail (全部/在追 + 7/14天) → Chronicle
/// time-axis daypart shelves with optical nodes & live NOW indicator.
struct CalendarView: View {
    @Bindable var model: AppModel
    @State private var followedOnly = false
    @State private var stageVisible = true
    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    @Environment(\.dokiReduceMotion) private var reduceMotion

    private enum Layout {
        static let headerHeight: CGFloat = 96
        static let stageHeight: CGFloat = 356
        static let heroSectionHeaderHeight: CGFloat = 46
        static let railHeight: CGFloat = 54
        static let dayWidth: CGFloat = 152
        static let dayGap: CGFloat = 12
        static let summaryHeight: CGFloat = 42
        static let chronicleHeaderHeight: CGFloat = 52
        static let wideGap: CGFloat = 32
        static let posterTopGap: CGFloat = 18
        static let cardWidth: CGFloat = 240
        static let cardHeight: CGFloat = 426
        static let columnGap: CGFloat = 36
        static let rowGap: CGFloat = 36
    }

    private var days: [Date] { model.calendarWindow }
    private var selectedDate: Date { model.selectedCalendarDate }

    private var referenceNow: Date {
        model.usesFixtures ? model.library.referenceDate : Date.now
    }

    private var today: Date {
        model.broadcastCalendar.startOfDay(for: referenceNow)
    }

    private var isSelectedToday: Bool {
        model.broadcastCalendar.isDate(selectedDate, inSameDayAs: today)
    }

    private var timeStatus: (text: String, isError: Bool) {
        if let error = model.calendarTimesError { return (error, true) }
        if model.isLoadingCalendarTimes { return ("时间加载中…", false) }
        return ("时间：北京时间", false)
    }

    private func headerSubtitle(dayCount: Int) -> String {
        let weekday = DokiDate.weekdayName(model.broadcastCalendar.component(.weekday, from: selectedDate))
        let relative = model.calendarRelativePrefix(for: selectedDate)
        let prefix = relative == weekday ? "" : "\(relative) · "
        return "\(prefix)\(DokiDate.shortDate(selectedDate)) \(weekday) · \(dayCount) 部放送"
    }

    private func emptyNote(allCount: Int) -> String {
        if followedOnly && allCount > 0 {
            return "这一天没有在追的番剧放送。可切回「全部」查看当日 \(allCount) 部新番。"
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
        let cal = model.broadcastCalendar
        let todayHeroLineup = model.broadcastHeroLineup(limit: 5, preferWidescreen: true, calendar: cal)
        let entries = model.calendarSortedDayEntries(on: selectedDate, calendar: cal)
        let snapshot = BroadcastChronicleBuilder.snapshot(
            entries: entries,
            filter: followedOnly ? .followed : .all,
            isSelectedToday: isSelectedToday,
            now: referenceNow,
            calendar: cal
        )
        let resolvedStage = resolveStage(heroLineup: todayHeroLineup, snapshot: snapshot)
        let stageSubject = resolvedStage?.subject
        let stageWideURL = stageSubject.flatMap { model.wideArtworkState(for: $0).previewURL }
        let focusedWallSubjectID = focusedSubjectID(heroLineup: todayHeroLineup, snapshot: snapshot)
        let wallSections = buildSections(
            heroLineup: todayHeroLineup,
            snapshot: snapshot,
            resolvedStage: resolvedStage
        )
        let resolvedFocusID = currentFocusID(heroLineup: todayHeroLineup, snapshot: snapshot)

        ZStack(alignment: .topLeading) {
            // Permanent jewel-tone deep cinema canvas (never pure white),
            // live-tinted by the focused Today Hero or Chronicle show.
            SharedFullPageThemeBackground(
                subject: stageSubject,
                incomingSubject: nil,
                transitionProgress: 0,
                pullDown: 0,
                preferBackdrop: true,
                wideURL: stageWideURL,
                allowLegacyBackdrop: false
            )
            .environment(\.colorScheme, .dark)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.45), value: stageSubject?.id)
            .ignoresSafeArea()

            // Full-bleed 4K cinema backdrop driven by the focused/lead broadcast subject.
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
                sections: wallSections,
                active: model.calendarPath.isEmpty && model.playerRoute == nil,
                focusID: resolvedFocusID,
                onFocus: { id in
                    model.calendarFocusID = id
                    if let day = days.first(where: { Self.dayFocusID(for: $0) == id }) {
                        model.selectCalendarDay(day)
                    } else if snapshot.visibleSubjects.contains(where: { Self.posterID(for: $0) == id }) {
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
        .environment(\.colorScheme, .dark)
        .toolbar(.hidden, for: .navigationBar)
        .ignoresSafeArea(.container, edges: .bottom)
        .task {
            model.normalizeCalendarSelection()
            await model.loadCalendarTimes()
            await model.verifyCalendarDayCompletion(on: selectedDate)
        }
        .task(id: selectedDate) {
            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled else { return }
            await model.verifyCalendarDayCompletion(on: selectedDate)
        }
        .task(id: "\(model.hubURLString)|\(focusedWallSubjectID ?? "")") {
            let wall = todayHeroLineup.items.map(\.subject) + snapshot.visibleSubjects
            await model.scheduleFocusArtworkPreheat(centerID: focusedWallSubjectID, wall: wall)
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

    // MARK: - Stage & Focus Resolution

    private struct ResolvedStage {
        let subject: Subject
        let display: CalendarAiringDisplay?
        let isFollowed: Bool
        let isToday: Bool
        let subtitle: String
    }

    private func resolveStage(
        heroLineup: BroadcastHeroLineup,
        snapshot: BroadcastChronicleSnapshot
    ) -> ResolvedStage? {
        if let focus = model.calendarFocusID {
            if let idx = heroLineup.items.firstIndex(where: { Self.heroID(for: $0.subject) == focus }) {
                let item = heroLineup.items[idx]
                let label = heroLineup.isToday
                    ? "今日精选 \(idx + 1)/\(heroLineup.items.count) · \(item.statusLabel)"
                    : "\(heroLineup.relativeDayLabel)预告 \(idx + 1)/\(heroLineup.items.count)"
                return ResolvedStage(
                    subject: item.subject,
                    display: item.airingDisplay,
                    isFollowed: item.isFollowed,
                    isToday: heroLineup.isToday,
                    subtitle: label
                )
            }
            if let subject = snapshot.visibleSubjects.first(where: { Self.posterID(for: $0) == focus }) {
                return ResolvedStage(
                    subject: subject,
                    display: snapshot.displayByID[subject.id],
                    isFollowed: snapshot.followedIDs.contains(subject.id),
                    isToday: isSelectedToday,
                    subtitle: headerSubtitle(dayCount: snapshot.visibleSubjects.count)
                )
            }
        }
        if let lead = heroLineup.items.first {
            let label = heroLineup.isToday
                ? "今日精选 1/\(heroLineup.items.count) · \(lead.statusLabel)"
                : "\(heroLineup.relativeDayLabel)预告 1/\(heroLineup.items.count)"
            return ResolvedStage(
                subject: lead.subject,
                display: lead.airingDisplay,
                isFollowed: lead.isFollowed,
                isToday: heroLineup.isToday,
                subtitle: label
            )
        }
        if let fallback = snapshot.visibleSubjects.first {
            return ResolvedStage(
                subject: fallback,
                display: snapshot.displayByID[fallback.id],
                isFollowed: snapshot.followedIDs.contains(fallback.id),
                isToday: isSelectedToday,
                subtitle: headerSubtitle(dayCount: snapshot.visibleSubjects.count)
            )
        }
        return nil
    }

    private func focusedSubjectID(
        heroLineup: BroadcastHeroLineup,
        snapshot: BroadcastChronicleSnapshot
    ) -> String? {
        guard let focus = model.calendarFocusID else { return nil }
        if let item = heroLineup.items.first(where: { Self.heroID(for: $0.subject) == focus }) {
            return item.subject.id
        }
        return snapshot.visibleSubjects.first(where: { Self.posterID(for: $0) == focus })?.id
    }

    private func currentFocusID(
        heroLineup: BroadcastHeroLineup,
        snapshot: BroadcastChronicleSnapshot
    ) -> String {
        if let id = model.calendarFocusID, focusExists(id, heroLineup: heroLineup, snapshot: snapshot) {
            return id
        }
        return Self.dayFocusID(for: selectedDate)
    }

    private func focusExists(
        _ id: String,
        heroLineup: BroadcastHeroLineup,
        snapshot: BroadcastChronicleSnapshot
    ) -> Bool {
        id == "calendar-follow-toggle"
            || id == "calendar-range-toggle"
            || days.contains { Self.dayFocusID(for: $0) == id }
            || heroLineup.items.contains { Self.heroID(for: $0.subject) == id }
            || snapshot.visibleSubjects.contains { Self.posterID(for: $0) == id }
    }

    // MARK: - Sections (Today 4K Hero + Optical Day Strip + Chronicle Time-Axis Shelves)

    private func buildSections(
        heroLineup: BroadcastHeroLineup,
        snapshot: BroadcastChronicleSnapshot,
        resolvedStage: ResolvedStage?
    ) -> [TVWallSection] {
        var result: [TVWallSection] = []

        if let stage = resolvedStage {
            let heroPlayable = model.externalPlayIntent(for: stage.subject).isPlayable
            let heroSynopsis = model.displaySynopsis(for: stage.subject)
            result.append(
                TVWallSection(
                    id: "calendar-stage",
                    header: AnyView(
                        TVBroadcastCinemaStageHeader(
                            subject: stage.subject,
                            display: stage.display,
                            isFollowed: stage.isFollowed,
                            isToday: stage.isToday,
                            referenceNow: referenceNow,
                            synopsis: heroSynopsis,
                            isSynopsisLoading: model.isSynopsisResolving(for: stage.subject),
                            canQuickPlay: heroPlayable,
                            headerSubtitle: stage.subtitle,
                            timeStatus: timeStatus
                        )
                    ),
                    headerRevision: "\(stage.subject.id)|\(stage.display?.label ?? "")|\(stage.isFollowed)|\(model.isSynopsisResolving(for: stage.subject))|\(heroSynopsis)|\(stage.subtitle)|\(timeStatus.text)",
                    headerHeight: Layout.stageHeight
                )
            )
        } else {
            let subtitle = headerSubtitle(dayCount: snapshot.visibleSubjects.count)
            result.append(
                TVWallSection(
                    id: "calendar-header",
                    header: AnyView(
                        CompactPageHeader(title: "放送日历", subtitle: subtitle) {
                            HStack(spacing: 8) {
                                Image(systemName: timeStatus.isError ? "exclamationmark.triangle.fill" : "clock")
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(timeStatus.isError ? Color.orange : Color.white.opacity(0.65))
                                Text(timeStatus.text)
                                    .font(.system(size: 17, weight: .semibold))
                                    .foregroundStyle(timeStatus.isError ? Color.white : Color.white.opacity(0.75))
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(Color.white.opacity(0.10), in: Capsule())
                        }
                    ),
                    headerHeight: Layout.headerHeight
                )
            )
        }

        // 1. Optical 7/14-Day Strip + Filter Controls docked cleanly along the
        //    hero seam so the entire 4K stage, day rail, and Today Hero shelf
        //    fit 100% above the fold on 1080p/4K with zero top clipping.
        let daySummaries = model.broadcastDaySummaries(
            days: days,
            selectedDay: selectedDate,
            referenceToday: today,
            selectedSnapshot: snapshot
        )
        result.append(
            TVWallSection(
                id: "calendar-days",
                headerHeight: 0,
                size: CGSize(width: Layout.dayWidth, height: Layout.railHeight),
                gap: Layout.dayGap,
                spacing: 18,
                focusEntryID: Self.dayFocusID(for: selectedDate),
                items: daySummaries.map(dayItem) + [followFilterItem, rangeToggleItem]
            )
        )

        // 2. Fixed Today Curated 5-Show Widescreen Hero Carousel Shelf
        if !heroLineup.items.isEmpty {
            let shelfTitle = heroLineup.isToday ? "今日放送精选" : "\(heroLineup.relativeDayLabel)放送预告"
            result.append(
                TVWallSection(
                    id: "calendar-today-hero",
                    header: AnyView(
                        HStack(spacing: 12) {
                            Circle()
                                .fill(DokiTheme.accent)
                                .frame(width: 9, height: 9)
                                .shadow(color: DokiTheme.accent.opacity(0.75), radius: 6)
                            Text(shelfTitle)
                                .font(.system(size: 25, weight: .bold))
                                .foregroundStyle(.white)
                            Text("\(heroLineup.items.count) 部")
                                .font(.system(size: 17, weight: .semibold).monospacedDigit())
                                .foregroundStyle(Color.white.opacity(0.62))
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, DokiTheme.pagePadding)
                    ),
                    headerRevision: "\(shelfTitle)|\(heroLineup.items.count)",
                    headerHeight: Layout.heroSectionHeaderHeight,
                    size: TVBroadcastWideCard.size,
                    gap: Layout.wideGap,
                    spacing: 24,
                    grid: false,
                    focusEntryID: Self.heroID(for: heroLineup.items[0].subject),
                    posterTopGap: 12,
                    revealsWholeRow: true,
                    items: heroLineup.items.map { item in
                        heroWideItem(item, isTodayHero: heroLineup.isToday)
                    }
                )
            )
        }

        // 3. Day Summary Bar
        result.append(
            TVWallSection(
                id: "calendar-summary",
                header: AnyView(CalendarDaySummary(
                    date: selectedDate,
                    count: snapshot.visibleSubjects.count,
                    followed: snapshot.followedCount,
                    isToday: isSelectedToday,
                    showsNowPill: false,
                    referenceNow: referenceNow
                )),
                headerRevision: "\(Self.dayKey(selectedDate))|\(snapshot.visibleSubjects.count)|\(snapshot.followedCount)",
                headerHeight: Layout.summaryHeight
            )
        )

        guard !snapshot.daypartGroups.isEmpty else {
            result.append(TVWallSection(
                id: "calendar-empty",
                header: AnyView(CalendarEmptyNote(text: emptyNote(allCount: snapshot.allCount))),
                headerHeight: 60
            ))
            return result
        }

        // 4. Living-Room Chronicle Time-Axis Shelves grouped by Broadcast Daypart
        for group in snapshot.daypartGroups {
            let groupSubjects = group.entries.map(\.subject)
            let showsNow = isSelectedToday && group.nowFrontierIndex != nil
            result.append(
                TVWallSection(
                    id: "calendar-chronicle-\(group.daypart.id)",
                    header: AnyView(
                        TVBroadcastChronicleSectionHeader(
                            daypart: group.daypart,
                            count: group.entries.count,
                            isToday: isSelectedToday,
                            showsNowIndicator: showsNow,
                            referenceNow: referenceNow
                        )
                    ),
                    headerRevision: "\(Self.dayKey(selectedDate))|\(group.daypart.id)|\(group.entries.count)|\(showsNow)",
                    headerHeight: Layout.chronicleHeaderHeight,
                    size: CGSize(width: Layout.cardWidth, height: Layout.cardHeight),
                    gap: Layout.columnGap,
                    spacing: Layout.rowGap,
                    grid: false,
                    focusEntryID: rememberedPoster(in: groupSubjects) ?? Self.posterID(for: groupSubjects[0]),
                    posterTopGap: Layout.posterTopGap,
                    revealsWholeRow: true,
                    items: group.entries.map(posterItem)
                )
            )
        }

        let upcomingPremieres = model.calendarUpcomingPremieres(after: selectedDate, limit: 18)
        if !upcomingPremieres.isEmpty {
            result.append(
                TVWallSection(
                    id: "calendar-upcoming-premieres",
                    header: AnyView(
                        HStack(spacing: 12) {
                            Image(systemName: "sparkles")
                                .font(.system(size: 16, weight: .bold))
                                .foregroundStyle(DokiTheme.accent)
                            Text("本季即将开播")
                                .font(.system(size: 24, weight: .bold))
                                .foregroundStyle(.white)
                            DokiShelfBadgePill(text: "\(upcomingPremieres.count) 部")
                            Spacer()
                        }
                        .padding(.horizontal, DokiTheme.pagePadding)
                    ),
                    headerRevision: "upcoming-\(upcomingPremieres.count)",
                    headerHeight: Layout.heroSectionHeaderHeight,
                    size: CGSize(width: Layout.cardWidth, height: Layout.cardHeight),
                    gap: Layout.columnGap,
                    spacing: 24,
                    revealsWholeRow: true,
                    items: upcomingPremieres.map(upcomingPremiereItem)
                )
            )
        }

        return result
    }

    private func rememberedPoster(in subjects: [Subject]) -> String? {
        guard let id = model.calendarFocusByDay[Self.dayKey(selectedDate)],
              subjects.contains(where: { Self.posterID(for: $0) == id }) else { return nil }
        return id
    }

    private func dayItem(_ summary: BroadcastDaySummary) -> TVWallItem {
        let id = Self.dayFocusID(for: summary.day)
        let selected = Calendar.current.isDate(summary.day, inSameDayAs: selectedDate)
        return TVWallItem(
            id: id,
            label: "\(DokiDate.shortDate(summary.day))，\(DokiDate.weekdayName(Calendar.current.component(.weekday, from: summary.day)))，\(summary.relativeLabel)\(selected ? "，已选中" : "")，\(summary.count) 部",
            focusScale: 1,
            width: Layout.dayWidth,
            content: { focused in
                AnyView(CalendarDayTile(
                    date: summary.day,
                    count: summary.count,
                    selected: selected,
                    focused: focused,
                    isToday: summary.isToday,
                    hasFollowed: summary.hasFollowed
                ))
            },
            select: { model.selectCalendarDay(summary.day) }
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

    private func heroWideItem(_ item: BroadcastHeroItem, isTodayHero: Bool) -> TVWallItem {
        let subject = item.subject
        let label = "\(subject.title)，\(item.statusLabel)"
        return TVWallItem(
            id: Self.heroID(for: subject),
            label: label,
            poster: false,
            previewSubjectID: subject.id,
            menu: quickMenu(for: subject),
            revision: "\(subject.id)|\(subject.title)|\(model.wideArtworkTriggerKey(for: subject.id))|\(item.statusLabel)|\(item.isFollowed)",
            focusScale: 1.045,
            content: { focused in
                AnyView(TVBroadcastWideCard(
                    subject: subject,
                    model: model,
                    display: item.airingDisplay,
                    isFollowed: item.isFollowed,
                    isNowFrontier: item.phase.isLiveOrImminent,
                    isToday: isTodayHero,
                    referenceNow: referenceNow,
                    focused: focused
                ))
            },
            select: {
                model.calendarFocusID = Self.heroID(for: subject)
                model.transitionSourceID = nil
                model.selectPoster(subject, in: .calendar)
            }
        )
    }

    private func upcomingPremiereItem(_ item: BroadcastUpcomingPremiere) -> TVWallItem {
        let subject = item.subject
        let badge = DokiBadge(item.isFollowed ? "在追" : "首播", tone: .accent)
        return TVWallItem(
            id: "calendar-upcoming-\(subject.id)",
            label: "\(subject.title)，\(item.scheduleBadgeText)",
            poster: true,
            previewSubjectID: subject.id,
            menu: quickMenu(for: subject),
            revision: "\(subject.id)|\(item.scheduleBadgeText)|\(item.isFollowed)",
            content: { _ in
                AnyView(DokiPosterTile(
                    subject: subject,
                    badge: badge,
                    width: Layout.cardWidth,
                    timeLabel: item.scheduleBadgeText
                ))
            },
            select: {
                model.calendarFocusID = "calendar-upcoming-\(subject.id)"
                model.transitionSourceID = nil
                model.selectPoster(subject, in: .calendar)
            }
        )
    }

    private func posterItem(_ entry: BroadcastChronicleEntry) -> TVWallItem {
        let subject = entry.subject
        let display = entry.airingDisplay
        let followed = entry.isFollowed
        let badge: DokiBadge? = {
            if entry.isPremiere { return DokiBadge("首播", tone: .accent) }
            if followed { return DokiBadge("追", tone: .accent) }
            return nil
        }()
        let label = "\(subject.title)，\(display?.label ?? "时间未公布")\(entry.episodeBadgeText.map { "，\($0)" } ?? "")"
        let tileTimeLabel: String? = {
            switch (display?.shortLabel, entry.episodeBadgeText) {
            case let (clock?, ep?): return "\(clock) · \(ep)"
            case let (clock?, nil): return clock
            case let (nil, ep?): return ep
            case (nil, nil): return nil
            }
        }()
        return TVWallItem(
            id: Self.posterID(for: subject),
            label: label,
            poster: true,
            previewSubjectID: subject.id,
            menu: quickMenu(for: subject),
            revision: "\(subject.id)|\(subject.title)|\(subject.preferredCardPosterURL?.absoluteString ?? "")|\(tileTimeLabel ?? "")|\(followed)",
            content: { _ in
                AnyView(DokiPosterTile(
                    subject: subject,
                    badge: badge,
                    width: Layout.cardWidth,
                    timeLabel: tileTimeLabel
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

    static func heroID(for subject: Subject) -> String {
        "calendar-hero-\(subject.id)"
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
    var showsNowPill: Bool = true
    var referenceNow: Date = .now

    var body: some View {
        let accent = DokiTheme.accent
        HStack(alignment: .center, spacing: 16) {
            Text("\(DokiDate.shortDate(date)) · 放送时间线")
                .font(.system(size: 21, weight: .bold))
                .foregroundStyle(.white)
                .lineLimit(1)

            if isToday && showsNowPill {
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
                .background(accent.opacity(0.22), in: Capsule())
                .overlay(Capsule().strokeBorder(accent.opacity(0.38), lineWidth: 0.9))
            }

            Spacer(minLength: 20)

            Text("\(count) 部 · 已追 \(followed) 部")
                .font(.system(size: 19, weight: .medium).monospacedDigit())
                .foregroundStyle(Color.white.opacity(0.68))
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

    @Environment(\.dokiReduceTransparency) private var reduceTransparency

    var body: some View {
        let shape = Capsule()
        let ink: Color = focused
            ? TVDesignTokens.focusText(for: .dark)
            : (active ? .white : Color.white.opacity(0.92))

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
                shape.fill(TVDesignTokens.focusFill(for: .dark))
            } else if active {
                shape.fill(DokiTheme.accent)
            } else if reduceTransparency {
                shape.fill(TVDesignTokens.surface1(for: .dark, reduceTransparency: true))
            } else {
                shape.fill(Color.white.opacity(0.08))
            }
        }
        .overlay {
            if !focused {
                shape.strokeBorder(
                    active ? Color.white.opacity(0.28) : Color.white.opacity(0.14),
                    lineWidth: 1
                )
            }
        }
        .shadow(
            color: TVDesignTokens.focusShadow(for: .dark, focused: focused),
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
            .foregroundStyle(Color.white.opacity(0.68))
            .lineLimit(2)
            .padding(.horizontal, DokiTheme.pagePadding)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .accessibilityIdentifier("calendar-empty")
    }
}
