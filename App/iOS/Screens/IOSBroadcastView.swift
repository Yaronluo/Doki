#if os(iOS)
import SwiftUI
import DokiCore
import DokiUI
import DokiAppCore

struct IOSBroadcastView: View {
    @Bindable var model: AppModel
    var zoomNamespace: Namespace.ID
    var zoomCoordinator: IOSZoomCoordinator

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiPureBlackDark) private var pureBlack
    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @Environment(\.dokiOpenAIContext) private var openAIContext

    @Namespace private var dayRailNamespace
    @Namespace private var filterGlassNamespace

    @State private var weekBoardMode = false
    @State private var showDateFan = false
    @State private var activeFilter: IOSBroadcastFilter = .all
    @State private var activeSpotlightID: String?
    @State private var reminderTick = 0
    @State private var daySwipeTick = 0
    @State private var fanOpenTick = 0
    @State private var toastMessage: String?
    @State private var undoReminderSubject: Subject?
    @State private var undoReminderPreviousState: Bool = false
    @State private var toastDismissTask: Task<Void, Never>?

    private var selectedDay: Date {
        model.selectedCalendarDate
    }

    private var referenceToday: Date {
        model.usesFixtures ? model.library.referenceDate : Date.now
    }

    private var isSelectedToday: Bool {
        Calendar.current.isDate(selectedDay, inSameDayAs: referenceToday)
    }

    private var visibleDays: [Date] {
        Array(model.calendarWindow.prefix(7))
    }

    private var currentTimeClock: String {
        let components = Calendar.current.dateComponents([.hour, .minute], from: referenceToday)
        return String(format: "%02d:%02d", components.hour ?? 0, components.minute ?? 0)
    }

    private func isFollowed(_ subject: Subject) -> Bool {
        model.calendarIsFollowed(subject)
    }

    private var cardSurfaceColor: Color {
        if reduceTransparency {
            return IOSPalette.surface(for: scheme)
        }
        return scheme == .dark ? Color.white.opacity(0.055) : Color.white.opacity(0.82)
    }

    private var featureCardSurfaceColor: Color {
        if reduceTransparency {
            return IOSPalette.elevatedSurface(for: scheme)
        }
        return scheme == .dark ? Color.white.opacity(0.085) : Color.white.opacity(0.92)
    }

    private var inactivePillColor: Color {
        if reduceTransparency {
            return IOSPalette.elevatedSurface(for: scheme)
        }
        return scheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.055)
    }

    var body: some View {
        let daySubjects = model.calendarSortedSubjects(on: selectedDay)
        let dayFollowed = daySubjects.filter(isFollowed)
        let followedIDs = Set(dayFollowed.map(\.id))

        let upcomingSubjects = daySubjects.filter { subject in
            let parsed = IOSBroadcastLogic.parseClockAndState(
                model.calendarAiringDisplay(for: subject, on: selectedDay)?.shortLabel
            )
            return parsed.state == .upcoming
        }

        let dayVisible: [Subject] = {
            switch activeFilter {
            case .all: return daySubjects
            case .followed: return dayFollowed
            case .upcoming: return upcomingSubjects
            }
        }()

        let spotlightCandidates = IOSBroadcastLogic.spotlightCandidates(
            in: daySubjects,
            followedIDs: followedIDs,
            shortLabelProvider: { model.calendarAiringDisplay(for: $0, on: selectedDay)?.shortLabel },
            limit: 5
        )
        let activeSpotlight = spotlightCandidates.first { $0.id == activeSpotlightID } ?? spotlightCandidates.first

        let visibleGroups = IOSBroadcastLogic.groupByTimeSlot(subjects: dayVisible) { subject in
            let display = model.calendarAiringDisplay(for: subject, on: selectedDay)
            return (display?.shortLabel, display?.sortMinutes)
        }
        let visibleSections = IOSBroadcastLogic.sectionsByDaypart(from: visibleGroups)
        let hasNowDivider = visibleGroups.indices.contains { index in
            IOSBroadcastLogic.shouldInsertNowDivider(before: index, in: visibleGroups, isToday: isSelectedToday)
        }
        let activeDaypartTint: Color = {
            if let subject = activeSpotlight {
                let display = model.calendarAiringDisplay(for: subject, on: selectedDay)
                let parsed = IOSBroadcastLogic.parseClockAndState(display?.shortLabel)
                return IOSBroadcastLogic.daypart(forSortMinutes: display?.sortMinutes, state: parsed.state).tintColor
            }
            return IOSPalette.accent
        }()

        ScrollViewReader { scrollProxy in
            ZStack(alignment: .top) {
                IOSPalette.background(for: scheme, pureBlack: pureBlack).ignoresSafeArea()
                IOSBroadcastAmbientMesh(subject: activeSpotlight, daypartTint: activeDaypartTint)

                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 14) {
                        if let error = model.calendarTimesError {
                            errorNotice(error)
                        }

                        // 1. Flagship ON-AIR Spotlight Stage (in Timeline mode)
                        if !weekBoardMode && !spotlightCandidates.isEmpty {
                            IOSBroadcastOnAirStage(
                                model: model,
                                candidates: spotlightCandidates,
                                selectedDay: selectedDay,
                                isToday: isSelectedToday,
                                referenceNow: referenceToday,
                                activeSubjectID: $activeSpotlightID,
                                zoomNamespace: zoomNamespace,
                                zoomCoordinator: zoomCoordinator,
                                onToggleReminder: { toggleReminder(for: $0) },
                                onContextMenu: { AnyView(subjectContextMenu($0)) }
                            )
                        }

                        // 2. Liquid Glass Filter Bar
                        daySummaryBar(
                            totalCount: daySubjects.count,
                            followedCount: dayFollowed.count,
                            upcomingCount: upcomingSubjects.count
                        )

                        // 5. Main Content Area (Timeline or 7-Day Program Board)
                        if daySubjects.isEmpty && !weekBoardMode {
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
                        } else if weekBoardMode {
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
                                    if reduceMotion {
                                        weekBoardMode = false
                                    } else {
                                        withAnimation(.snappy(duration: 0.28)) {
                                            weekBoardMode = false
                                        }
                                    }
                                },
                                onContextMenu: { AnyView(subjectContextMenu($0)) }
                            )
                        } else if dayVisible.isEmpty {
                            emptyFilteredState
                        } else {
                            daypartTimeline(
                                sections: visibleSections,
                                allVisibleGroups: visibleGroups
                            )
                            .accessibilityIdentifier("calendar-grid")
                        }
                    }
                    .padding(.horizontal, IOSMetrics.horizontalPadding)
                    .padding(.top, 6)
                    .padding(.bottom, 100)
                }
                .scrollIndicators(.hidden)
                .refreshable {
                    await model.refreshResource(.calendar, force: true)
                    await model.loadCalendarTimes(force: true)
                    await model.verifyCalendarDayCompletion(on: selectedDay, force: true)
                }
                .simultaneousGesture(
                    DragGesture(minimumDistance: 36)
                        .onEnded { value in
                            guard !weekBoardMode else { return }
                            let dx = value.translation.width
                            let dy = value.translation.height
                            // Only trigger day switch on deliberate horizontal swipe outside the stage
                            guard abs(dx) > 68, abs(dx) > abs(dy) * 2.2, value.startLocation.y > 260 else { return }
                            stepCalendarDay(by: dx < 0 ? 1 : -1)
                        }
                )
            }
            .overlay {
                if showDateFan {
                    IOSBroadcastFanDateDial(
                        model: model,
                        days: visibleDays,
                        selectedDay: selectedDay,
                        referenceToday: referenceToday,
                        onSelectDay: { day in
                            selectDay(day)
                        },
                        onDismiss: {
                            closeDateFan()
                        }
                    )
                    .transition(
                        reduceMotion
                            ? .opacity
                            : .opacity.combined(with: .scale(scale: 0.90, anchor: .leading))
                    )
                    .zIndex(50)
                }
            }
            .overlay(alignment: .bottom) {
                if let toastMessage {
                    toastBanner(message: toastMessage)
                        .padding(.bottom, 16)
                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                }
            }
            .navigationTitle("放送")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        toggleDateFan()
                    } label: {
                        HStack(spacing: 5) {
                            Circle()
                                .fill(isSelectedToday ? IOSPalette.accent : Color.primary.opacity(0.48))
                                .frame(width: 6, height: 6)
                            Text("\(model.calendarRelativePrefix(for: selectedDay)) \(IOSBroadcastLogic.compactDayNumber(from: selectedDay))")
                                .font(.subheadline.weight(.semibold).monospacedDigit())
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.system(size: 9.5, weight: .bold))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .simultaneousGesture(
                        LongPressGesture(minimumDuration: 0.25)
                            .onEnded { _ in
                                openDateFan()
                            }
                    )
                    .accessibilityLabel("切换放送日期，当前 \(model.calendarRelativePrefix(for: selectedDay)) \(IOSBroadcastLogic.compactDayNumber(from: selectedDay))日")
                    .accessibilityIdentifier("calendar-date-trigger")
                }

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
                        let watching = model.calendarSubjects(for: selectedDay).filter { model.calendarIsFollowed($0) }.count
                        openAIContext?(.broadcast(weekday: isoWeekday, dateLabel: label, watchingCount: watching))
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
                    } else if !weekBoardMode && hasNowDivider {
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
                            .foregroundStyle(.primary)
                    }
                    .accessibilityIdentifier("calendar-mode-toggle")
                    .accessibilityLabel(weekBoardMode ? "切换放映时间轴" : "切换一周排片星盘")
                }
            }
        }
        .sensoryFeedback(.selection, trigger: daySwipeTick)
        .sensoryFeedback(.impact(weight: .medium), trigger: fanOpenTick)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("calendar-root")
        .task {
            model.normalizeCalendarSelection()
            await model.refreshResource(.calendar, force: false)
            await model.loadCalendarTimes(force: false)
            await model.verifyCalendarDayCompletion(on: selectedDay)
        }
        .task(id: selectedDay) {
            await model.verifyCalendarDayCompletion(on: selectedDay)
        }
    }

    // MARK: - Day Selection & Swipe Helpers

    private func selectDay(_ day: Date) {
        if reduceMotion {
            model.selectCalendarDay(day)
        } else {
            withAnimation(.snappy(duration: 0.24)) {
                model.selectCalendarDay(day)
            }
        }
        activeSpotlightID = nil
    }

    private func openDateFan() {
        guard !showDateFan else { return }
        fanOpenTick &+= 1
        if reduceMotion {
            showDateFan = true
        } else {
            withAnimation(.interactiveSpring(response: 0.26, dampingFraction: 0.84)) {
                showDateFan = true
            }
        }
    }

    private func closeDateFan() {
        guard showDateFan else { return }
        if reduceMotion {
            showDateFan = false
        } else {
            withAnimation(.interactiveSpring(response: 0.22, dampingFraction: 0.88)) {
                showDateFan = false
            }
        }
    }

    private func toggleDateFan() {
        if showDateFan {
            closeDateFan()
        } else {
            openDateFan()
        }
    }

    private func stepCalendarDay(by delta: Int) {
        guard let currentIndex = visibleDays.firstIndex(where: { Calendar.current.isDate($0, inSameDayAs: selectedDay) }) else {
            return
        }
        let nextIndex = currentIndex + delta
        guard visibleDays.indices.contains(nextIndex) else { return }
        daySwipeTick &+= 1
        selectDay(visibleDays[nextIndex])
    }

    // MARK: - Filter Bar

    private func daySummaryBar(totalCount: Int, followedCount: Int, upcomingCount: Int) -> some View {
        HStack(spacing: 8) {
            IOSGlassGroupContainer(spacing: 6) {
                HStack(spacing: 6) {
                    filterPill(
                        title: "全部 \(totalCount)",
                        selected: activeFilter == .all,
                        identifier: "calendar-filter-all"
                    ) {
                        activeFilter = .all
                    }

                    filterPill(
                        title: "在追 \(followedCount)",
                        selected: activeFilter == .followed,
                        identifier: "calendar-filter-followed"
                    ) {
                        activeFilter = .followed
                    }

                    if isSelectedToday && !weekBoardMode && upcomingCount > 0 {
                        filterPill(
                            title: "待播 \(upcomingCount)",
                            selected: activeFilter == .upcoming,
                            identifier: "calendar-filter-upcoming"
                        ) {
                            activeFilter = .upcoming
                        }
                    }
                }
            }

            Spacer(minLength: 4)

            Text("北京时间")
                .font(.caption2.weight(.medium))
                .foregroundStyle(.secondary)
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
        Button {
            if reduceMotion {
                action()
            } else {
                withAnimation(.snappy(duration: 0.24)) {
                    action()
                }
            }
        } label: {
            Text(title)
                .font(.caption.weight(.semibold))
                .monospacedDigit()
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .foregroundStyle(
                    selected ? IOSPalette.primaryCTAForeground(for: scheme) : .primary
                )
                .background {
                    if selected {
                        Capsule()
                            .fill(IOSPalette.primaryCTABackground(for: scheme))
                            .matchedGeometryEffect(id: "broadcast-filter-pill", in: filterGlassNamespace)
                    } else {
                        Capsule()
                            .fill(inactivePillColor)
                    }
                }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(identifier)
    }

    // MARK: - Daypart Optical Fiber Timeline

    private func daypartTimeline(
        sections: [IOSBroadcastDaypartSection],
        allVisibleGroups: [IOSBroadcastSlotGroup]
    ) -> some View {
        LazyVStack(alignment: .leading, spacing: 20) {
            ForEach(sections) { section in
                VStack(alignment: .leading, spacing: 12) {
                    daypartHeader(section.daypart, count: section.groups.reduce(0) { $0 + $1.subjects.count })

                    ForEach(Array(section.groups.enumerated()), id: \.element.id) { localIndex, group in
                        let globalIndex = section.startGlobalIndex + localIndex
                        VStack(alignment: .leading, spacing: 10) {
                            if IOSBroadcastLogic.shouldInsertNowDivider(
                                before: globalIndex,
                                in: allVisibleGroups,
                                isToday: isSelectedToday
                            ) {
                                IOSBroadcastNowHorizon(clockText: currentTimeClock)
                                    .id("broadcast-now-anchor")
                                    .padding(.vertical, 4)
                            }

                            slotTimelineCluster(group)
                                .id(group.id)
                        }
                    }
                }
            }
        }
    }

    private func daypartHeader(_ daypart: IOSBroadcastDaypart, count: Int) -> some View {
        HStack(spacing: 7) {
            Image(systemName: daypart.symbolName)
                .font(.caption.weight(.bold))
                .foregroundStyle(daypart.tintColor)

            Text(daypart.title)
                .font(.caption.weight(.bold))
                .foregroundStyle(.primary)

            Text(daypart.rangeText)
                .font(.caption2.weight(.medium).monospacedDigit())
                .foregroundStyle(.secondary)

            Rectangle()
                .fill(IOSPalette.hairline(for: scheme))
                .frame(height: 0.6)

            Text("\(count) 部")
                .font(.caption2.weight(.semibold).monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .padding(.top, 2)
    }

    private func slotTimelineCluster(_ group: IOSBroadcastSlotGroup) -> some View {
        let isUpcoming = group.state == .upcoming
        let fiberColor: Color = isUpcoming
            ? IOSPalette.accent.opacity(scheme == .dark ? 0.65 : 0.72)
            : Color.secondary.opacity(scheme == .dark ? 0.28 : 0.24)

        return HStack(alignment: .top, spacing: 10) {
            // Left continuous optical time fiber
            VStack(spacing: 6) {
                ZStack {
                    if isUpcoming {
                        Circle()
                            .fill(IOSPalette.accent.opacity(0.22))
                            .frame(width: 14, height: 14)
                    }
                    Circle()
                        .fill(isUpcoming ? IOSPalette.accent : Color.secondary.opacity(0.5))
                        .frame(width: 7, height: 7)
                }
                .frame(width: 14, height: 14)
                .padding(.top, 3)

                Capsule(style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [fiberColor, fiberColor.opacity(0.18)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .frame(width: 1.8)
                    .frame(maxHeight: .infinity)
            }
            .frame(width: 14)

            // Right slot header + cinema cards
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 7) {
                    Text(group.clockText)
                        .font(.subheadline.weight(.bold).monospacedDigit())
                        .foregroundStyle(isUpcoming ? .primary : .secondary)

                    if let stateText = slotStateLabel(for: group.state) {
                        Text(stateText)
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(isUpcoming ? IOSPalette.accent : .secondary)
                    }

                    Spacer()

                    if group.subjects.count > 1 {
                        Text("\(group.subjects.count) 部同档")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.tertiary)
                    }
                }

                VStack(spacing: 10) {
                    ForEach(group.subjects) { subject in
                        timelineRowCard(subject: subject, slotSortMinutes: group.sortMinutes, slotClock: group.clockText)
                    }
                }
            }
        }
    }

    private func slotStateLabel(for state: IOSBroadcastSlotState) -> String? {
        switch state {
        case .upcoming: return "即将播出"
        case .aired: return "已播"
        case .scheduled, .unknown: return nil
        }
    }

    @ViewBuilder
    private func timelineRowCard(
        subject: Subject,
        slotSortMinutes: Int?,
        slotClock: String
    ) -> some View {
        let followed = isFollowed(subject)
        let countdown = IOSBroadcastLogic.countdownState(
            sortMinutes: slotSortMinutes,
            now: referenceToday,
            isToday: isSelectedToday,
            fallbackClock: slotClock
        )
        let isFeature = IOSBroadcastLogic.isFeatureRow(isFollowed: followed, countdown: countdown)
        let playIntent = model.externalPlayIntent(for: subject)
        let showQuickPlay = isSelectedToday && followed && countdown.isAiredOrJustAired && playIntent.isPlayable
        let sourceID = "caltime-\(subject.id)"
        let synopsis = IOSBroadcastLogic.normalizedSynopsis(model.displaySynopsis(for: subject))
        let posterWidth: CGFloat = isFeature ? 70 : 62
        let posterHeight: CGFloat = isFeature ? 105 : 93

        HStack(alignment: .center, spacing: 12) {
            NavigationLink(value: AppRoute.subject(subject.id)) {
                HStack(alignment: .top, spacing: 12) {
                    ZStack(alignment: .topLeading) {
                        DokiArtworkView(
                            assetName: subject.posterAsset,
                            title: subject.title,
                            accentHex: subject.accentHex,
                            remoteURL: subject.preferredCardPosterURL,
                            retainWhileLoading: true,
                            pixelLimit: 480
                        )
                        .frame(width: posterWidth, height: posterHeight)
                        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .strokeBorder(
                                    followed ? IOSPalette.accent.opacity(0.65) : IOSPalette.hairline(for: scheme),
                                    lineWidth: followed ? 1.1 : 0.5
                                )
                        }
                        .shadow(
                            color: followed
                                ? Color(dokiHex: subject.accentHex).opacity(scheme == .dark ? 0.35 : 0.16)
                                : .clear,
                            radius: 8,
                            y: 3
                        )
                        .modifier(OptionalZoomSourceModifier(sourceID: sourceID, namespace: zoomNamespace))
                    }

                    VStack(alignment: .leading, spacing: 5) {
                        // Top micro badges for followed / imminent / just aired
                        if followed || countdown.isLiveOrImminent || countdown.isAiredOrJustAired {
                            HStack(spacing: 6) {
                                if followed {
                                    Text("在追")
                                        .font(.system(size: 10, weight: .bold))
                                        .foregroundStyle(IOSPalette.accent)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(IOSPalette.accent.opacity(0.14), in: Capsule())
                                }
                                if isSelectedToday && (countdown.isLiveOrImminent || countdown.isUpcomingWindow) {
                                    Text(countdown.compactReadout)
                                        .font(.system(size: 10, weight: .bold, design: .rounded).monospacedDigit())
                                        .foregroundStyle(countdown.isLiveOrImminent ? IOSPalette.accent : .secondary)
                                } else if case .justAired = countdown, isSelectedToday {
                                    Text(countdown.compactReadout)
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }

                        Text(subject.title)
                            .font((isFeature ? Font.subheadline : Font.subheadline).weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)

                        metaLine(subject)

                        Group {
                            if model.isSynopsisResolving(for: subject) {
                                DokiSynopsisSkeleton()
                                    .transition(.opacity)
                            } else if let synopsis {
                                Text(synopsis)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.leading)
                                    .transition(.opacity)
                            }
                        }
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: model.isSynopsisResolving(for: subject))
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 2)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .simultaneousGesture(
                TapGesture().onEnded {
                    zoomCoordinator.register(sourceID: sourceID, for: subject.id)
                }
            )

            // Right action cluster (quick Play when aired & followed, plus Reminder bell)
            VStack(spacing: 8) {
                if showQuickPlay {
                    Button {
                        model.playSubjectExternally(subject)
                    } label: {
                        Image(systemName: "play.fill")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 36, height: 36)
                            .background(IOSPalette.accent, in: Circle())
                            .shadow(color: IOSPalette.accent.opacity(0.32), radius: 6, y: 2)
                    }
                    .buttonStyle(IOSPressScaleButtonStyle())
                    .accessibilityLabel("立即播放 \(subject.title)")
                    .accessibilityIdentifier("calendar-play-\(subject.id)")
                }

                reminderCircleButton(subject: subject)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, isFeature ? 13 : 11)
        .background {
            RoundedRectangle(cornerRadius: 17, style: .continuous)
                .fill(isFeature ? featureCardSurfaceColor : cardSurfaceColor)
                .overlay(alignment: .leading) {
                    if followed {
                        RoundedRectangle(cornerRadius: 17, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [
                                        IOSPalette.accent.opacity(scheme == .dark ? 0.14 : 0.08),
                                        .clear
                                    ],
                                    startPoint: .leading,
                                    endPoint: .center
                                )
                            )
                            .allowsHitTesting(false)
                    }
                }
        }
        .overlay {
            RoundedRectangle(cornerRadius: 17, style: .continuous)
                .strokeBorder(
                    followed
                        ? IOSPalette.accent.opacity(scheme == .dark ? 0.34 : 0.26)
                        : IOSPalette.hairline(for: scheme),
                    lineWidth: followed ? 0.8 : 0.5
                )
        }
        .scrollTransition(.interactive, axis: .vertical) { content, phase in
            content
                .scaleEffect(reduceMotion ? 1.0 : (phase.isIdentity ? 1.0 : 0.968))
                .opacity(reduceMotion ? 1.0 : (phase.isIdentity ? 1.0 : 0.86))
        }
        .contextMenu {
            subjectContextMenu(subject)
        }
        .task(id: "\(subject.id)|\(model.tmdbLanguage)") {
            guard model.needsChineseSynopsis(for: subject) else { return }
            await model.enrichSubjectMetadataIfNeeded(subject.id)
        }
    }

    // MARK: - Reminder Toggle & Toast

    private func toggleReminder(for subject: Subject) {
        let previous = model.isAiringReminderEnabled(for: subject)
        let next = !previous
        let clock = IOSBroadcastLogic.gridBadgeText(
            for: model.calendarAiringDisplay(for: subject, on: selectedDay)
        )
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
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(IOSPalette.accent)
                        .symbolEffect(.wiggle, value: reminderOn)
                        .frame(width: 36, height: 36)
                        .background(
                            IOSPalette.accent.opacity(
                                reduceTransparency ? 0.24 : (scheme == .dark ? 0.22 : 0.14)
                            ),
                            in: Circle()
                        )
                        .overlay {
                            Circle()
                                .strokeBorder(IOSPalette.accent.opacity(0.42), lineWidth: 0.7)
                        }
                } else {
                    Image(systemName: "bell")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.primary.opacity(0.82))
                        .frame(width: 36, height: 36)
                        .background(
                            reduceTransparency
                                ? IOSPalette.surface(for: scheme)
                                : (scheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.05)),
                            in: Circle()
                        )
                        .overlay {
                            Circle()
                                .strokeBorder(IOSPalette.hairline(for: scheme), lineWidth: 0.5)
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
                .foregroundStyle(scheme == .dark ? .white : .primary)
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
            scheme: scheme
        )
        .shadow(color: .black.opacity(scheme == .dark ? 0.35 : 0.14), radius: 14, y: 6)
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
                .foregroundStyle(.secondary)
            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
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
                .foregroundStyle(.secondary)
            Text(isUpcomingEmpty ? "今日剩余放送已全部播完" : "当日暂无在追番剧")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
            Text(
                isUpcomingEmpty
                    ? "切换到全部放送回顾今日已播新番，或滑动查看明天排期。"
                    : "在全部放送中点按铃铛可设开播提醒，将作品标为「在看」即加入在追。"
            )
            .font(.caption)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            Button("查看全部放送") {
                if reduceMotion {
                    activeFilter = .all
                } else {
                    withAnimation(.snappy(duration: 0.22)) {
                        activeFilter = .all
                    }
                }
            }
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(IOSPalette.primaryCTABackground(for: scheme), in: Capsule())
            .foregroundStyle(IOSPalette.primaryCTAForeground(for: scheme))
            .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 32)
        .padding(.horizontal, 20)
        .background(cardSurfaceColor, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(IOSPalette.hairline(for: scheme), lineWidth: 0.5)
        }
    }

    @ViewBuilder
    private func metaLine(_ subject: Subject) -> some View {
        HStack(spacing: 6) {
            if let rating = subject.rating, rating > 0 {
                HStack(spacing: 2) {
                    Image(systemName: "star.fill")
                        .foregroundStyle(IOSPalette.ratingGold)
                    Text(String(format: "%.1f", rating))
                        .monospacedDigit()
                }
            }
            let genres = subject.genres.prefix(2).joined(separator: " / ")
            if !genres.isEmpty {
                Text(genres)
                    .lineLimit(1)
            } else if let badge = subject.seasonBadge {
                Text(badge)
                    .lineLimit(1)
            } else if subject.totalEpisodes > 0 {
                Text("全 \(subject.totalEpisodes) 话")
                    .lineLimit(1)
            }
        }
        .font(.caption2)
        .foregroundStyle(.secondary)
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
