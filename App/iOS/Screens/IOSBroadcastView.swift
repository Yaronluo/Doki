#if os(iOS)
import SwiftUI
import DokiCore
import DokiUI
import DokiAppCore

@MainActor
@Observable
private final class IOSBroadcastScrollState {
    var showScrollEdge = false

    func update(_ offset: CGFloat, weekBoardMode: Bool) {
        let onThreshold: CGFloat = weekBoardMode ? 18 : 220
        let offThreshold: CGFloat = weekBoardMode ? 6 : 196
        let next = offset > (showScrollEdge ? offThreshold : onThreshold)
        if showScrollEdge != next { showScrollEdge = next }
    }
}

private struct IOSBroadcastTopScrollEdgeModifier: ViewModifier {
    let scroll: IOSBroadcastScrollState

    func body(content: Content) -> some View {
        content
            .scrollEdgeEffectStyle(.soft, for: .top)
            .scrollEdgeEffectHidden(!scroll.showScrollEdge, for: .top)
    }
}

struct IOSBroadcastView: View {
    @Bindable var model: AppModel
    var zoomNamespace: Namespace.ID
    var zoomCoordinator: IOSZoomCoordinator

    // Permanent dark jewel-tone cinema canvas matching Discover, Detail, Credit & Studio.
    private var scheme: ColorScheme { .dark }
    @Environment(\.dokiPureBlackDark) private var pureBlack
    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @Environment(\.dokiVisualEffectsLevel) private var effects
    @Environment(\.dokiLoadingAnimationStyle) private var loadingAnimationStyle
    @Environment(\.dokiOpenAIContext) private var openAIContext

    @Namespace private var dayRailNamespace
    @Namespace private var filterGlassNamespace

    @State private var heroPager = IOSHeroPagerState()
    @State private var scrollState = IOSBroadcastScrollState()
    @State private var weekBoardMode = false
    @State private var activeFilter: IOSBroadcastFilter = .all
    @State private var reminderTick = 0
    @State private var daySwipeTick = 0
    @State private var toastMessage: String?
    @State private var undoReminderSubject: Subject?
    @State private var undoReminderPreviousState: Bool = false
    @State private var toastDismissTask: Task<Void, Never>?
    @State private var dayContentOpacity: Double = 1.0
    @State private var dayContentOffsetY: CGFloat = 0
    @State private var dayTransitionSequence: Int = 0
    @State private var dayTransitionTask: Task<Void, Never>?
    @State private var showAllUpcomingPremieres = false

    private var selectedDay: Date {
        model.selectedCalendarDate
    }

    private var referenceToday: Date {
        model.usesFixtures ? model.library.referenceDate : Date.now
    }

    private var isSelectedToday: Bool {
        model.broadcastCalendar.isDate(selectedDay, inSameDayAs: referenceToday)
    }

    private var visibleDays: [Date] {
        Array(model.calendarWindow.prefix(7))
    }

    private var sharedFilter: BroadcastChronicleFilter {
        switch activeFilter {
        case .all: return .all
        case .followed: return .followed
        case .upcoming: return .upcoming
        }
    }

    private var cardSurfaceColor: Color {
        reduceTransparency ? Color(white: 0.14) : Color.white.opacity(0.085)
    }

    private var inactivePillColor: Color {
        reduceTransparency ? Color(white: 0.18) : Color.white.opacity(0.10)
    }

    var body: some View {
        let cal = model.broadcastCalendar
        let now = referenceToday
        let todayHeroLineup = model.broadcastHeroLineup(limit: 5, preferWidescreen: false, calendar: cal)
        let heroSubjects = todayHeroLineup.items.map(\.subject)
        let entries = model.calendarSortedDayEntries(on: selectedDay, calendar: cal)
        let snapshot = BroadcastChronicleBuilder.snapshot(
            entries: entries,
            filter: sharedFilter,
            isSelectedToday: isSelectedToday,
            now: now,
            calendar: cal
        )
        let daySummaries = model.broadcastDaySummaries(
            days: visibleDays,
            selectedDay: selectedDay,
            referenceToday: cal.startOfDay(for: now),
            selectedSnapshot: snapshot,
            calendar: cal
        )

        GeometryReader { geometry in
            let heroHeight = IOSHeroArtworkMetrics.heroHeight(forWidth: geometry.size.width)
            let heroStageHeight = IOSHeroArtworkMetrics.discoverHeroStageHeight(forWidth: geometry.size.width)

            ScrollViewReader { scrollProxy in
                ZStack(alignment: .top) {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            // 1. Fixed Today Vertical Portrait Hero Carousel (with pull-down stretch)
                            if !weekBoardMode && !todayHeroLineup.items.isEmpty {
                                broadcastPortraitHero(
                                    lineup: todayHeroLineup,
                                    heroHeight: heroHeight,
                                    heroStageHeight: heroStageHeight
                                )
                            } else {
                                Color.clear.frame(height: 126)
                            }

                            if let error = model.calendarTimesError {
                                errorNotice(error)
                                    .padding(.horizontal, IOSMetrics.horizontalPadding)
                                    .padding(.bottom, 12)
                            }

                            // 2. Inline Dark-Glass 7-Day Date Strip + Filter Bar
                            if !weekBoardMode {
                                inlineDayStrip(summaries: daySummaries)
                                    .padding(.horizontal, IOSMetrics.horizontalPadding)
                                    .padding(.top, todayHeroLineup.items.isEmpty ? 6 : 4)
                                    .padding(.bottom, 12)
                            }

                            daySummaryBar(
                                totalCount: snapshot.allCount,
                                followedCount: snapshot.followedCount,
                                upcomingCount: snapshot.upcomingCount
                            )
                            .padding(.horizontal, IOSMetrics.horizontalPadding)
                            .padding(.bottom, 16)

                            // 3. Main Content: Flattened Chronicle Timeline or 7-Day Program Board
                            if weekBoardMode {
                                IOSBroadcastWeekBoard(
                                    model: model,
                                    days: visibleDays,
                                    selectedDay: selectedDay,
                                    referenceToday: referenceToday,
                                    onlyFollowed: activeFilter == .followed,
                                    zoomNamespace: zoomNamespace,
                                    zoomCoordinator: zoomCoordinator,
                                    onSelectDayAndShowTimeline: { day in
                                        selectDay(day)
                                        weekBoardMode = false
                                    },
                                    onContextMenu: { AnyView(subjectContextMenu($0)) }
                                )
                                .padding(.horizontal, IOSMetrics.horizontalPadding)
                                .opacity(dayContentOpacity)
                                .offset(y: dayContentOffsetY)
                            } else if snapshot.allCount == 0 {
                                SharedBrowseStateView(
                                    isLoading: model.isRefreshing || model.isLoadingCalendarTimes,
                                    error: model.catalogError ?? model.calendarTimesError,
                                    isEmpty: true,
                                    emptyTitle: "当日无放送",
                                    emptySystemImage: "calendar",
                                    emptyDescription: "换一天看看，放送资料会在后台自动更新。",
                                    retry: {
                                        Task {
                                            await model.refreshResource(.calendar, force: true)
                                            await model.loadCalendarTimes(force: true)
                                            await model.verifyCalendarDayCompletion(on: selectedDay, force: true)
                                        }
                                    }
                                )
                                .padding(.horizontal, IOSMetrics.horizontalPadding)
                                .opacity(dayContentOpacity)
                                .offset(y: dayContentOffsetY)
                            } else if snapshot.rows.isEmpty {
                                emptyFilteredState
                                    .padding(.horizontal, IOSMetrics.horizontalPadding)
                                    .opacity(dayContentOpacity)
                                    .offset(y: dayContentOffsetY)
                            } else {
                                // Flattened Chronicle Timeline rows (direct LazyVStack children!)
                                ForEach(snapshot.rows) { row in
                                    Group {
                                        switch row {
                                        case .nowMarker(let clockText):
                                            chronicleNowMarker(clockText: clockText)
                                                .id("broadcast-now-anchor")
                                        case .entry(let entry):
                                            chronicleTimelineRow(entry)
                                        }
                                    }
                                    .padding(.horizontal, IOSMetrics.horizontalPadding)
                                    .opacity(dayContentOpacity)
                                    .offset(y: dayContentOffsetY)
                                }
                                .accessibilityIdentifier("calendar-grid")
                            }

                            if !weekBoardMode {
                                let upcomingPremieres = model.calendarUpcomingPremieres(after: selectedDay, limit: 24)
                                if !upcomingPremieres.isEmpty {
                                    upcomingPremieresSection(upcomingPremieres)
                                        .padding(.horizontal, IOSMetrics.horizontalPadding)
                                        .padding(.top, 22)
                                        .opacity(dayContentOpacity)
                                }
                            }
                        }
                        .padding(.bottom, 108)
                    }
                    .ignoresSafeArea(edges: .top)
                    .modifier(IOSBroadcastTopScrollEdgeModifier(scroll: scrollState))
                    .onScrollGeometryChange(for: CGFloat.self) { geo in
                        geo.contentOffset.y + geo.contentInsets.top
                    } action: { _, offset in
                        scrollState.update(offset, weekBoardMode: weekBoardMode)
                    }
                    .onChange(of: weekBoardMode) { _, _ in
                        scrollState.showScrollEdge = false
                    }
                    .scrollIndicators(.hidden)
                    .refreshable {
                        await model.refreshResource(.calendar, force: true)
                        await model.loadCalendarTimes(force: true)
                        await model.verifyCalendarDayCompletion(on: selectedDay, force: true)
                    }
                    .simultaneousGesture(
                        DragGesture(minimumDistance: 38)
                            .onEnded { value in
                                guard !weekBoardMode else { return }
                                let dx = value.translation.width
                                let dy = value.translation.height
                                // Only switch day on deliberate horizontal swipe below the Hero pager
                                guard abs(dx) > 68, abs(dx) > abs(dy) * 2.2, value.startLocation.y > heroStageHeight else { return }
                                stepCalendarDay(by: dx < 0 ? 1 : -1)
                            }
                    )
                    .background {
                        IOSHeroThemeBackground(pager: heroPager, subjects: heroSubjects)
                            .ignoresSafeArea(.container, edges: .vertical)
                            .allowsHitTesting(false)
                    }
                }
                .overlay(alignment: .bottom) {
                    if let toastMessage {
                        toastBanner(message: toastMessage)
                            .padding(.bottom, 16)
                            .transition(.opacity.combined(with: .move(edge: .bottom)))
                    }
                }
                .navigationTitle("")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar(.visible, for: .navigationBar)
                .toolbarBackground(.hidden, for: .navigationBar)
                .toolbarColorScheme(.dark, for: .navigationBar)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        IOSAIToolbarButton(
                            persona: model.ai.activePersona,
                            isStreaming: model.ai.isStreaming,
                            accessibilityLabel: "问 \(model.ai.activePersona.name)",
                            accessibilityIdentifier: "ios-broadcast-open-ai"
                        ) {
                            let cal = Calendar(identifier: .gregorian)
                            let sysW = cal.component(.weekday, from: selectedDay)
                            let isoWeekday = sysW == 1 ? 7 : sysW - 1
                            let label = "\(model.calendarRelativePrefix(for: selectedDay)) \(IOSBroadcastLogic.compactDayNumber(from: selectedDay))日"
                            openAIContext?(.broadcast(weekday: isoWeekday, dateLabel: label, watchingCount: snapshot.followedCount))
                        }
                    }
                    .sharedBackgroundVisibility(.hidden)

                    ToolbarSpacer(.fixed, placement: .topBarTrailing)

                    ToolbarItemGroup(placement: .topBarTrailing) {
                        if !isSelectedToday {
                            Button("今天") {
                                let target = model.calendarWindow.first {
                                    Calendar.current.isDate($0, inSameDayAs: referenceToday)
                                } ?? referenceToday
                                selectDay(target)
                            }
                            .font(.subheadline.weight(.semibold))
                            .accessibilityIdentifier("calendar-today-button")
                        } else if !weekBoardMode && snapshot.hasNowMarker {
                            Button {
                                if reduceMotion {
                                    scrollProxy.scrollTo("broadcast-now-anchor", anchor: .center)
                                } else {
                                    withAnimation(.snappy(duration: 0.36)) {
                                        scrollProxy.scrollTo("broadcast-now-anchor", anchor: .center)
                                    }
                                }
                            } label: {
                                Label("此刻", systemImage: "scope")
                                    .font(.subheadline.weight(.semibold))
                            }
                            .accessibilityIdentifier("calendar-now-jump")
                        }

                        Button {
                            if reduceMotion {
                                weekBoardMode.toggle()
                            } else {
                                withAnimation(.snappy(duration: 0.26)) {
                                    weekBoardMode.toggle()
                                }
                            }
                        } label: {
                            Image(systemName: weekBoardMode ? "list.bullet.below.rectangle" : "calendar.day.timeline.left")
                                .font(.body.weight(.semibold))
                                .foregroundStyle(.white)
                        }
                        .accessibilityIdentifier("calendar-mode-toggle")
                        .accessibilityLabel(weekBoardMode ? "切换放映时间轴" : "切换一周排片星盘")
                    }
                }
            }
        }
        .environment(\.colorScheme, .dark)
        .preferredColorScheme(.dark)
        .sensoryFeedback(.selection, trigger: daySwipeTick)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("calendar-root")
        .onDisappear {
            dayTransitionTask?.cancel()
            dayTransitionTask = nil
        }
        .task {
            model.normalizeCalendarSelection()
            await model.refreshResource(.calendar, force: false)
            await model.loadCalendarTimes(force: false)
            await model.verifyCalendarDayCompletion(on: selectedDay)
        }
        .task(id: selectedDay) {
            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled else { return }
            await model.verifyCalendarDayCompletion(on: selectedDay)
        }
    }

    // MARK: - 1. Fixed Today Vertical Portrait Hero Carousel

    @ViewBuilder
    private func broadcastPortraitHero(
        lineup: BroadcastHeroLineup,
        heroHeight: CGFloat,
        heroStageHeight: CGFloat
    ) -> some View {
        let subjects = lineup.items.map(\.subject)
        let current = heroPager.activeSubject(in: subjects) ?? subjects[0]
        let pages = lineup.items.map { item in
            let parts = [item.statusLabel, item.episodeBadgeText, item.isFollowed ? "在追" : nil].compactMap { $0 }
            return IOSHeroPage(
                subject: item.subject,
                synopsis: model.displaySynopsis(for: item.subject),
                badge: parts.joined(separator: " · "),
                isSynopsisLoading: model.isSynopsisResolving(for: item.subject),
                hasCollection: model.hasCollection(for: item.subject),
                followState: model.resolvedFollowState(for: item.subject.id)
            )
        }

        ZStack(alignment: .top) {
            IOSHeroArtworkBackground(model: model, subjects: subjects, pager: heroPager)
                .frame(height: heroHeight)
                .visualEffect { content, proxy in
                    let minY = proxy.frame(in: .scrollView).minY
                    let pull = reduceMotion ? 0 : max(0, minY)
                    let scale = heroHeight > 0 ? (1 + pull / heroHeight) : 1
                    return content.scaleEffect(scale, anchor: .bottom)
                }

            IOSNativeHeroPager(
                pages: pages,
                selection: current.id,
                appearance: IOSHeroAppearance(
                    scheme: .dark,
                    pureBlack: pureBlack,
                    effects: effects,
                    loadingAnimationStyle: loadingAnimationStyle
                ),
                reduceMotion: reduceMotion,
                onScroll: { heroPager.scrollPosition = $0 },
                onSelect: {
                    heroPager.activeHeroID = $0
                    heroPager.scrollPosition = nil
                },
                open: { subject in
                    zoomCoordinator.clear(for: subject.id)
                    model.calendarPath.append(AppRoute.subject(subject.id))
                }
            )
            .frame(height: heroStageHeight)
        }
        .frame(height: heroStageHeight)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("calendar-today-hero")
        .task(id: current.id) {
            async let artwork: Void = model.prepareDiscoveryArtwork(current.id)
            await model.prepareDiscoveryPortrait(current.id)
            await artwork
            if let logo = (model.subject(id: current.id) ?? current).titleLogoURL {
                try? await DokiArtworkView.prefetchTitleLogo(logo)
            }
            guard !Task.isCancelled, subjects.count > 1 else { return }
            let idx = heroPager.activeIndex(in: subjects)
            let neighborIndices = [
                (idx + 1) % subjects.count,
                (idx - 1 + subjects.count) % subjects.count
            ]
            var seen: Set<String> = [current.id]
            for neighborIndex in neighborIndices {
                guard !Task.isCancelled, subjects.indices.contains(neighborIndex) else { continue }
                let neighbor = subjects[neighborIndex]
                guard seen.insert(neighbor.id).inserted else { continue }
                await model.prepareDiscoveryArtwork(neighbor.id)
                await model.prepareDiscoveryPortrait(neighbor.id)
                if let logo = (model.subject(id: neighbor.id) ?? neighbor).titleLogoURL {
                    try? await DokiArtworkView.prefetchTitleLogo(logo)
                }
            }
        }
        .task(id: "\(current.id)|\(model.tmdbLanguage)") {
            guard model.needsChineseSynopsis(for: current) else { return }
            try? await Task.sleep(for: .milliseconds(160))
            guard !Task.isCancelled else { return }
            await model.enrichSubjectMetadataIfNeeded(current.id)
        }
    }

    // MARK: - 2. Inline 7-Day Dark-Glass Date Strip & Filter Bar

    private func inlineDayStrip(summaries: [BroadcastDaySummary]) -> some View {
        let trayShape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        let pillShape = RoundedRectangle(cornerRadius: 11, style: .continuous)

        return HStack(spacing: 4) {
            ForEach(summaries) { summary in
                let selected = Calendar.current.isDate(summary.day, inSameDayAs: selectedDay)
                Button {
                    daySwipeTick &+= 1
                    selectDay(summary.day)
                } label: {
                    VStack(spacing: 2.5) {
                        HStack(spacing: 2.5) {
                            Text(summary.relativeLabel)
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(
                                    selected
                                        ? Color(white: 0.10).opacity(0.80)
                                        : (summary.isToday ? IOSPalette.accent : Color.white.opacity(0.64))
                                )
                                .lineLimit(1)
                                .minimumScaleFactor(0.75)

                            if summary.hasFollowed {
                                Circle()
                                    .fill(IOSPalette.accent)
                                    .frame(width: 4.5, height: 4.5)
                            }
                        }

                        Text(IOSBroadcastLogic.compactDayNumber(from: summary.day, calendar: model.broadcastCalendar))
                            .font(.system(size: 15.5, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(selected ? Color(white: 0.08) : .white)
                            .lineLimit(1)

                        Text("\(summary.count)部")
                            .font(.system(size: 9.5, weight: .medium).monospacedDigit())
                            .foregroundStyle(
                                selected ? Color(white: 0.10).opacity(0.68) : Color.white.opacity(0.50)
                            )
                            .lineLimit(1)
                    }
                    .padding(.vertical, 7)
                    .frame(maxWidth: .infinity)
                    .background {
                        if selected {
                            pillShape
                                .fill(Color.white)
                                .shadow(color: .black.opacity(0.28), radius: 6, y: 2)
                                .matchedGeometryEffect(id: "ios-broadcast-day-pill", in: dayRailNamespace)
                        } else {
                            pillShape.fill(Color.white.opacity(0.03))
                        }
                    }
                    .overlay(alignment: .bottom) {
                        if summary.isToday && !selected {
                            Capsule()
                                .fill(IOSPalette.accent)
                                .frame(width: 14, height: 2)
                                .padding(.bottom, 2)
                        }
                    }
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("calendar-day-\(Int(summary.day.timeIntervalSince1970))")
            }
        }
        .animation(reduceMotion ? nil : .snappy(duration: 0.24, extraBounce: 0.03), value: selectedDay)
        .padding(5)
        .background(
            reduceTransparency ? Color(white: 0.14) : Color.white.opacity(0.08),
            in: trayShape
        )
        .overlay {
            trayShape.strokeBorder(Color.white.opacity(0.14), lineWidth: 0.65)
        }
        .accessibilityIdentifier("calendar-rail")
    }

    private func daySummaryBar(totalCount: Int, followedCount: Int, upcomingCount: Int) -> some View {
        HStack(spacing: 8) {
            HStack(spacing: 6) {
                filterPill(
                    title: "全部 \(totalCount)",
                    selected: activeFilter == .all,
                    identifier: "calendar-filter-all"
                ) {
                    selectFilter(.all)
                }

                filterPill(
                    title: "在追 \(followedCount)",
                    selected: activeFilter == .followed,
                    identifier: "calendar-filter-followed"
                ) {
                    selectFilter(.followed)
                }

                if isSelectedToday && !weekBoardMode && upcomingCount > 0 {
                    filterPill(
                        title: "待播 \(upcomingCount)",
                        selected: activeFilter == .upcoming,
                        identifier: "calendar-filter-upcoming"
                    ) {
                        selectFilter(.upcoming)
                    }
                }
            }

            Spacer(minLength: 4)

            Text("北京时间")
                .font(.caption2.weight(.medium))
                .foregroundStyle(.white.opacity(0.54))
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("calendar-day-summary")
    }

    private func filterPill(
        title: String,
        selected: Bool,
        identifier: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Text(title)
                .font(.caption.weight(.semibold))
                .monospacedDigit()
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .foregroundStyle(selected ? Color(white: 0.08) : Color.white.opacity(0.88))
                .background {
                    if selected {
                        Capsule()
                            .fill(Color.white)
                            .matchedGeometryEffect(id: "broadcast-filter-pill", in: filterGlassNamespace)
                    } else {
                        Capsule()
                            .fill(inactivePillColor)
                    }
                }
                .overlay {
                    Capsule().strokeBorder(selected ? .clear : Color.white.opacity(0.14), lineWidth: 0.5)
                }
        }
        .buttonStyle(.plain)
        .animation(reduceMotion ? nil : .snappy(duration: 0.22), value: activeFilter)
        .accessibilityIdentifier(identifier)
    }

    // MARK: - 3. Chronicle Broadcast Timeline Rows (Matches IOSStudioTimelineRow)

    private func chronicleNowMarker(clockText: String) -> some View {
        HStack(alignment: .center, spacing: 10) {
            Text("此刻")
                .font(.caption2.weight(.bold))
                .foregroundStyle(IOSPalette.accent)
                .frame(width: 46, alignment: .trailing)

            ZStack {
                Circle()
                    .fill(IOSPalette.accent.opacity(0.28))
                    .frame(width: 14, height: 14)
                Circle()
                    .fill(IOSPalette.accent)
                    .frame(width: 7, height: 7)
                    .shadow(color: IOSPalette.accent.opacity(0.8), radius: 5)
            }
            .frame(width: 10)

            HStack(spacing: 8) {
                Text("NOW \(clockText)")
                    .font(.system(size: 10.5, weight: .heavy, design: .rounded).monospacedDigit())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(IOSPalette.accent, in: Capsule())

                Rectangle()
                    .fill(
                        LinearGradient(
                            colors: [IOSPalette.accent.opacity(0.70), IOSPalette.accent.opacity(0.10), .clear],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(height: 1.5)
            }
        }
        .padding(.vertical, 8)
    }

    @ViewBuilder
    private func chronicleTimelineRow(_ entry: BroadcastChronicleEntry) -> some View {
        let subject = entry.subject
        let cardShape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        let posterShape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        let sourceID = "caltime-\(subject.id)"
        let synopsis = IOSBroadcastLogic.normalizedSynopsis(model.displaySynopsis(for: subject))
        let playIntent = model.externalPlayIntent(for: subject)
        let showQuickPlay = isSelectedToday && entry.isFollowed && entry.isAired && playIntent.isPlayable
        let trackedFollow: Subject.FollowState? = {
            let tracked = model.followOverrides[subject.id] != nil
                || model.accountCollectionIDs.contains(subject.id)
                || (model.usesFixtures && entry.isFollowed)
            return tracked ? model.resolvedFollowState(for: subject.id) : nil
        }()

        HStack(alignment: .top, spacing: 10) {
            // Left clock gutter (deduplicated per time slot, matching Chronicle rhythm)
            VStack(alignment: .trailing, spacing: 2) {
                if entry.showClockLabel {
                    if let clock = entry.clockText {
                        Text(clock)
                            .font(.system(size: 15, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(
                                entry.isLiveOrImminent
                                    ? IOSPalette.accent
                                    : Color.white.opacity(entry.isAired ? 0.58 : 0.95)
                            )
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                    } else {
                        Text("待定")
                            .font(.system(size: 13.5, weight: .bold))
                            .foregroundStyle(.white.opacity(0.76))
                            .lineLimit(1)
                    }

                    if let tag = entry.statusTag {
                        Text(tag)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(
                                entry.isLiveOrImminent
                                    ? IOSPalette.accent
                                    : Color.white.opacity(entry.isAired ? 0.44 : 0.62)
                            )
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                    }
                }
            }
            .frame(width: 56, alignment: .trailing)
            .padding(.top, 5)

            // Center optical vertical rail & node dot
            VStack(spacing: 0) {
                Rectangle()
                    .fill(Color.white.opacity(entry.isFirstInDay ? 0 : 0.20))
                    .frame(width: 1.5, height: 11)

                Circle()
                    .fill(
                        entry.isLiveOrImminent
                            ? IOSPalette.accent
                            : (entry.showClockLabel ? Color.white : Color.white.opacity(0.50))
                    )
                    .frame(
                        width: entry.isLiveOrImminent ? 8.5 : (entry.showClockLabel ? 8 : 6),
                        height: entry.isLiveOrImminent ? 8.5 : (entry.showClockLabel ? 8 : 6)
                    )
                    .shadow(
                        color: entry.isLiveOrImminent
                            ? IOSPalette.accent.opacity(0.75)
                            : (entry.showClockLabel ? .white.opacity(0.42) : .clear),
                        radius: 4.5
                    )

                Rectangle()
                    .fill(Color.white.opacity(entry.isLastInDay ? 0 : 0.20))
                    .frame(width: 1.5)
                    .frame(maxHeight: .infinity)
            }
            .frame(width: 10)

            // Right translucent dark-glass work card
            HStack(alignment: .center, spacing: 10) {
                NavigationLink(value: AppRoute.subject(subject.id)) {
                    HStack(alignment: .top, spacing: 11) {
                        DokiArtworkView(
                            assetName: subject.posterAsset,
                            title: subject.title,
                            accentHex: subject.accentHex,
                            contentMode: .fill,
                            remoteURL: model.usesFixtures ? nil : subject.preferredCardPosterURL,
                            retainWhileLoading: true,
                            pixelLimit: 300,
                            animateTransition: false
                        )
                        .frame(width: 66, height: 94)
                        .clipShape(posterShape)
                        .overlay {
                            posterShape.strokeBorder(
                                entry.isFollowed ? IOSPalette.accent.opacity(0.60) : Color.white.opacity(0.14),
                                lineWidth: entry.isFollowed ? 1.0 : 0.5
                            )
                        }
                        .modifier(OptionalZoomSourceModifier(sourceID: sourceID, namespace: zoomNamespace))

                        VStack(alignment: .leading, spacing: 4) {
                            Text(subject.title)
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(.white)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)

                            metaLine(subject)

                            Group {
                                if model.isSynopsisResolving(for: subject) {
                                    DokiSynopsisSkeleton()
                                } else if let synopsis, !synopsis.isEmpty {
                                    Text(synopsis)
                                        .font(.caption)
                                        .foregroundStyle(.white.opacity(0.72))
                                        .lineLimit(2)
                                        .multilineTextAlignment(.leading)
                                }
                            }

                            Spacer(minLength: 2)

                            if subject.rating != nil || trackedFollow != nil || entry.episodeBadgeText != nil {
                                HStack(spacing: 8) {
                                    if let epBadge = entry.episodeBadgeText {
                                        Text(epBadge)
                                            .font(.system(size: 10, weight: .bold).monospacedDigit())
                                            .foregroundStyle(entry.isPremiere ? .white : .white.opacity(0.88))
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(
                                                entry.isPremiere
                                                    ? IOSPalette.accent.opacity(0.86)
                                                    : Color.white.opacity(0.14),
                                                in: Capsule()
                                            )
                                    }

                                    if let rating = subject.rating, rating > 0 {
                                        HStack(spacing: 4) {
                                            Text("BGM")
                                                .font(.system(size: 9, weight: .heavy))
                                                .foregroundStyle(.white.opacity(0.86))
                                                .padding(.horizontal, 4.5)
                                                .padding(.vertical, 1.5)
                                                .background(Color.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                                            Text(String(format: "%.1f", rating))
                                                .font(.system(size: 12, weight: .bold).monospacedDigit())
                                                .foregroundStyle(IOSPalette.ratingGold)
                                        }
                                    }

                                    if let follow = trackedFollow {
                                        HStack(spacing: 4) {
                                            Circle()
                                                .fill(followDotColor(for: follow))
                                                .frame(width: 6, height: 6)
                                            Text(follow.title)
                                                .font(.system(size: 11, weight: .semibold))
                                                .foregroundStyle(.white.opacity(0.82))
                                        }
                                    }
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, minHeight: 94, alignment: .topLeading)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .simultaneousGesture(
                    TapGesture().onEnded {
                        zoomCoordinator.register(sourceID: sourceID, for: subject.id)
                    }
                )

                // Compact trailing quick-play & airing reminder controls
                VStack(spacing: 8) {
                    if showQuickPlay {
                        Button {
                            model.playSubjectExternally(subject)
                        } label: {
                            Image(systemName: "play.fill")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 34, height: 34)
                                .background(IOSPalette.accent, in: Circle())
                                .shadow(color: IOSPalette.accent.opacity(0.32), radius: 5, y: 2)
                        }
                        .buttonStyle(IOSPressScaleButtonStyle())
                        .accessibilityLabel("立即播放 \(subject.title)")
                        .accessibilityIdentifier("calendar-play-\(subject.id)")
                    }

                    reminderCircleButton(subject: subject)
                }
            }
            .padding(10)
            .background(cardSurfaceColor, in: cardShape)
            .overlay {
                cardShape.strokeBorder(
                    entry.isFollowed ? IOSPalette.accent.opacity(0.36) : Color.white.opacity(0.14),
                    lineWidth: entry.isFollowed ? 0.8 : 0.6
                )
            }
            .contextMenu {
                subjectContextMenu(subject)
            }
            .padding(.bottom, entry.isLastInDay ? 0 : 12)
            .task(id: "\(subject.id)|\(model.tmdbLanguage)") {
                guard model.needsChineseSynopsis(for: subject) else { return }
                try? await Task.sleep(for: .milliseconds(180))
                guard !Task.isCancelled else { return }
                await model.enrichSubjectMetadataIfNeeded(subject.id)
            }
        }
    }

    private func followDotColor(for state: Subject.FollowState) -> Color {
        switch state {
        case .watching: return IOSPalette.accent
        case .completed: return Color(red: 0.25, green: 0.80, blue: 0.48)
        case .planned: return Color(red: 0.42, green: 0.68, blue: 1.0)
        case .paused: return Color(red: 0.96, green: 0.66, blue: 0.22)
        case .dropped: return Color.white.opacity(0.42)
        }
    }

    @ViewBuilder
    private func upcomingPremieresSection(_ premieres: [BroadcastUpcomingPremiere]) -> some View {
        let visible = showAllUpcomingPremieres ? premieres : Array(premieres.prefix(6))
        let cardShape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        let posterShape = RoundedRectangle(cornerRadius: 8, style: .continuous)

        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "sparkles")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(IOSPalette.accent)
                Text("本季即将开播")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(.white)
                Text("\(premieres.count) 部")
                    .font(.caption2.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.74))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Color.white.opacity(0.12), in: Capsule())

                Spacer(minLength: 4)

                if premieres.count > 6 {
                    Button {
                        if reduceMotion {
                            showAllUpcomingPremieres.toggle()
                        } else {
                            withAnimation(.snappy(duration: 0.24)) {
                                showAllUpcomingPremieres.toggle()
                            }
                        }
                    } label: {
                        Text(showAllUpcomingPremieres ? "收起" : "查看全部")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white.opacity(0.78))
                    }
                    .buttonStyle(.plain)
                }
            }

            VStack(spacing: 10) {
                ForEach(visible) { item in
                    let sourceID = "calupcoming-\(item.subject.id)"
                    HStack(spacing: 10) {
                        NavigationLink(value: AppRoute.subject(item.subject.id)) {
                            HStack(spacing: 11) {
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
                                .frame(width: 48, height: 68)
                                .clipShape(posterShape)
                                .overlay(posterShape.strokeBorder(Color.white.opacity(0.14), lineWidth: 0.5))
                                .modifier(OptionalZoomSourceModifier(sourceID: sourceID, namespace: zoomNamespace))

                                VStack(alignment: .leading, spacing: 4) {
                                    Text(item.subject.title)
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundStyle(.white)
                                        .lineLimit(1)

                                    HStack(spacing: 6) {
                                        Text(item.scheduleBadgeText)
                                            .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                                            .foregroundStyle(IOSPalette.accent)
                                            .lineLimit(1)
                                        Text("\(item.daysUntil)天后")
                                            .font(.system(size: 10, weight: .medium).monospacedDigit())
                                            .foregroundStyle(.white.opacity(0.56))
                                            .padding(.horizontal, 5.5)
                                            .padding(.vertical, 1.5)
                                            .background(Color.white.opacity(0.09), in: Capsule())
                                    }

                                    if let rating = item.subject.rating, rating > 0 {
                                        Text(String(format: "BGM %.1f", rating))
                                            .font(.system(size: 11, weight: .bold).monospacedDigit())
                                            .foregroundStyle(IOSPalette.ratingGold)
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .simultaneousGesture(
                            TapGesture().onEnded {
                                zoomCoordinator.register(sourceID: sourceID, for: item.subject.id)
                            }
                        )

                        reminderCircleButton(subject: item.subject)
                    }
                    .padding(10)
                    .background(cardSurfaceColor, in: cardShape)
                    .overlay(cardShape.strokeBorder(Color.white.opacity(0.12), lineWidth: 0.55))
                    .contextMenu {
                        subjectContextMenu(item.subject)
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("calendar-upcoming-premieres")
    }

    // MARK: - Day Selection, Filter & GPU Content Transition

    private func selectDay(_ day: Date) {
        let normalized = Calendar.current.startOfDay(for: day)
        guard !Calendar.current.isDate(normalized, inSameDayAs: selectedDay) else { return }
        model.selectCalendarDay(normalized)
        triggerContentTransition()
    }

    private func selectFilter(_ candidate: IOSBroadcastFilter) {
        guard candidate != activeFilter else { return }
        activeFilter = candidate
        triggerContentTransition()
    }

    private func triggerContentTransition() {
        dayTransitionTask?.cancel()
        dayTransitionTask = nil
        dayTransitionSequence &+= 1
        let sequence = dayTransitionSequence

        var instant = Transaction()
        instant.disablesAnimations = true
        withTransaction(instant) {
            if !reduceMotion {
                dayContentOpacity = 0.14
                dayContentOffsetY = 5
            } else {
                dayContentOpacity = 1.0
                dayContentOffsetY = 0
            }
        }

        guard !reduceMotion else { return }
        dayTransitionTask = Task { @MainActor in
            await Task.yield()
            guard !Task.isCancelled, dayTransitionSequence == sequence else { return }
            withAnimation(.timingCurve(0.22, 1.0, 0.36, 1.0, duration: 0.20)) {
                dayContentOpacity = 1.0
                dayContentOffsetY = 0
            }
        }
    }

    private func stepCalendarDay(by delta: Int) {
        let cal = model.broadcastCalendar
        guard let currentIndex = visibleDays.firstIndex(where: { cal.isDate($0, inSameDayAs: selectedDay) }) else {
            return
        }
        let nextIndex = currentIndex + delta
        guard visibleDays.indices.contains(nextIndex) else { return }
        daySwipeTick &+= 1
        selectDay(visibleDays[nextIndex])
    }

    // MARK: - Reminder Toggle & Toast

    private func toggleReminder(for subject: Subject) {
        let previous = model.isAiringReminderEnabled(for: subject)
        let next = !previous
        let clock = IOSBroadcastLogic.gridBadgeText(
            for: model.calendarAiringDisplay(for: subject, on: selectedDay)
        ) ?? model.resolvedReminderSlot(for: subject)?.clockTime
        Task { @MainActor in
            if next {
                let granted = await AiringReminderScheduler.shared.requestAuthorizationIfNeeded()
                guard granted else {
                    model.airingRemindersAuthorized = false
                    showToast("通知权限未开启，未开启提醒；请到系统设置允许 Doki 通知")
                    return
                }
                model.setAiringReminder(true, for: subject)
                reminderTick &+= 1
                undoReminderSubject = subject
                undoReminderPreviousState = previous
                showToast(clock.map { "已开启 \($0) 开播提醒" } ?? "已开启开播提醒")
            } else {
                model.setAiringReminder(false, for: subject)
                reminderTick &+= 1
                undoReminderSubject = subject
                undoReminderPreviousState = previous
                showToast("已关闭开播提醒（收藏状态不变）")
                await AiringReminderScheduler.shared.cancelReminders(for: subject)
            }
            await AiringReminderScheduler.shared.refresh(from: model)
        }
    }

    private func undoLastReminderChange() {
        guard let subject = undoReminderSubject else { return }
        let targetState = undoReminderPreviousState
        undoReminderSubject = nil
        Task { @MainActor in
            model.setAiringReminder(targetState, for: subject)
            reminderTick &+= 1
            if !targetState {
                await AiringReminderScheduler.shared.cancelReminders(for: subject)
            }
            await AiringReminderScheduler.shared.refresh(from: model)
            showToast(targetState ? "已恢复开播提醒" : "已撤销提醒设置", allowUndo: false)
        }
    }

    private func reminderCircleButton(subject: Subject) -> some View {
        let reminderOn = model.isAiringReminderEnabled(for: subject)
        return Button {
            toggleReminder(for: subject)
        } label: {
            Group {
                if reminderOn {
                    Image(systemName: "bell.fill")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(IOSPalette.accent)
                        .symbolEffect(.wiggle, value: reminderOn)
                        .frame(width: 34, height: 34)
                        .background(IOSPalette.accent.opacity(0.22), in: Circle())
                        .overlay {
                            Circle()
                                .strokeBorder(IOSPalette.accent.opacity(0.45), lineWidth: 0.7)
                        }
                } else {
                    Image(systemName: "bell")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.80))
                        .frame(width: 34, height: 34)
                        .background(
                            reduceTransparency ? Color(white: 0.18) : Color.white.opacity(0.09),
                            in: Circle()
                        )
                        .overlay {
                            Circle()
                                .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.5)
                        }
                }
            }
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .sensoryFeedback(.impact(weight: .light), trigger: reminderTick)
        .accessibilityLabel(reminderOn ? "关闭开播提醒" : "开启开播提醒")
        .accessibilityIdentifier("calendar-follow-\(subject.id)")
    }

    private func toastBanner(message: String) -> some View {
        HStack(spacing: 12) {
            Text(message)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white)
                .lineLimit(2)

            if undoReminderSubject != nil {
                Button("撤销") {
                    undoLastReminderChange()
                }
                .font(.caption.weight(.bold))
                .foregroundStyle(IOSPalette.accent)
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .iosDetailGlassSurface(
            in: Capsule(),
            interactive: true,
            reduceTransparency: reduceTransparency,
            scheme: .dark
        )
        .shadow(color: .black.opacity(0.35), radius: 14, y: 6)
        .padding(.horizontal, 20)
    }

    // MARK: - Error, Empty, Metadata & Context Menu

    private func errorNotice(_ error: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.circle")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.orange)
            Text(error)
                .font(.caption)
                .foregroundStyle(.white.opacity(0.76))
            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.orange.opacity(0.15), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityIdentifier("calendar-times-error")
    }

    @ViewBuilder
    private func subjectContextMenu(_ subject: Subject) -> some View {
        Menu("追番状态") {
            FollowStatusChoices(model: model, subject: subject, accessibilityIDPrefix: "context-follow-state") {
                Task { await AiringReminderScheduler.shared.refresh(from: model) }
            }
        }
        let playIntent = model.externalPlayIntent(for: subject)
        if playIntent.isPlayable {
            Button {
                model.playSubjectExternally(subject)
            } label: {
                Label(playIntent.buttonTitle, systemImage: "play.fill")
            }
        }
        Button {
            model.openSubjectFromAnyTab(subject.id)
        } label: {
            Label("查看详情", systemImage: "info.circle")
        }
    }

    private var emptyFilteredState: some View {
        let isUpcomingEmpty = activeFilter == .upcoming
        return VStack(spacing: 12) {
            Image(systemName: isUpcomingEmpty ? "moon.zzz" : "bell.slash")
                .font(.title2)
                .foregroundStyle(.white.opacity(0.65))
            Text(isUpcomingEmpty ? "今日剩余放送已全部播完" : "当日暂无在追番剧")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
            Text(
                isUpcomingEmpty
                    ? "切换到全部放送回顾今日已播新番，或滑动查看明天排期。"
                    : "在全部放送中点按铃铛可设开播提醒，将作品标为「在看」即加入在追。"
            )
            .font(.caption)
            .foregroundStyle(.white.opacity(0.65))
            .multilineTextAlignment(.center)
            Button("查看全部放送") {
                selectFilter(.all)
            }
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(Color.white, in: Capsule())
            .foregroundStyle(Color(white: 0.08))
            .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 32)
        .padding(.horizontal, 20)
        .background(cardSurfaceColor, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.6)
        }
    }

    @ViewBuilder
    private func metaLine(_ subject: Subject) -> some View {
        let parts: [String] = {
            var items: [String] = []
            if subject.year > 0 { items.append("\(subject.year)") }
            if subject.totalEpisodes > 0 { items.append("全 \(subject.totalEpisodes) 话") }
            items.append(contentsOf: subject.genres.prefix(2))
            return items
        }()
        if !parts.isEmpty {
            Text(parts.joined(separator: " · "))
                .font(.system(size: 11.5))
                .foregroundStyle(.white.opacity(0.60))
                .lineLimit(1)
        }
    }

    private func showToast(_ message: String, allowUndo: Bool = true) {
        if !allowUndo {
            undoReminderSubject = nil
        }
        toastDismissTask?.cancel()
        if reduceMotion {
            toastMessage = message
        } else {
            withAnimation(.easeOut(duration: 0.2)) {
                toastMessage = message
            }
        }
        toastDismissTask = Task {
            try? await Task.sleep(for: .seconds(2.8))
            guard !Task.isCancelled else { return }
            if reduceMotion {
                toastMessage = nil
                undoReminderSubject = nil
            } else {
                withAnimation(.easeIn(duration: 0.2)) {
                    toastMessage = nil
                    undoReminderSubject = nil
                }
            }
        }
    }
}
#endif
