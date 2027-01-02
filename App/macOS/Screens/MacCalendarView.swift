import SwiftUI
import DokiCore
import DokiUI
import DokiAI
import DokiAppCore

enum MacCalendarLogic {
    enum AiringPhase: Equatable, Sendable {
        case upcoming
        case aired
        case scheduled
        case unknown
    }

    struct BroadcastSection: Identifiable, Equatable {
        let id: String
        let title: String
        let subjects: [Subject]
    }

    static func airingPhase(for display: CalendarAiringDisplay?) -> AiringPhase {
        airingPhase(shortLabel: display?.shortLabel)
    }

    static func airingPhase(shortLabel: String?) -> AiringPhase {
        guard let raw = shortLabel?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else {
            return .unknown
        }
        if raw.hasPrefix("已播 ") {
            return .aired
        }
        if raw.hasPrefix("稍后 ") {
            return .upcoming
        }
        return .scheduled
    }

    static func clockText(for display: CalendarAiringDisplay?) -> String? {
        clockText(shortLabel: display?.shortLabel)
    }

    static func clockText(shortLabel: String?) -> String? {
        BroadcastChronicleBuilder.clockText(from: shortLabel)
    }

    static func statusTag(for display: CalendarAiringDisplay?) -> (text: String, isAired: Bool)? {
        statusTag(shortLabel: display?.shortLabel)
    }

    static func statusTag(shortLabel: String?) -> (text: String, isAired: Bool)? {
        guard let raw = shortLabel?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else {
            return nil
        }
        if raw.hasPrefix("已播 ") {
            return ("已播", true)
        }
        if raw.hasPrefix("稍后 ") {
            return ("稍后", false)
        }
        return nil
    }

    static func sections(
        for subjects: [Subject],
        isToday: Bool,
        airingDisplay: (Subject) -> CalendarAiringDisplay?
    ) -> [BroadcastSection] {
        sections(for: subjects, isToday: isToday) { airingDisplay($0)?.shortLabel }
    }

    static func sections(
        for subjects: [Subject],
        isToday: Bool,
        shortLabel: (Subject) -> String?
    ) -> [BroadcastSection] {
        guard !subjects.isEmpty else { return [] }

        if isToday {
            var upcoming: [Subject] = []
            var aired: [Subject] = []
            var scheduled: [Subject] = []
            var unknown: [Subject] = []

            for subject in subjects {
                switch airingPhase(shortLabel: shortLabel(subject)) {
                case .upcoming: upcoming.append(subject)
                case .aired: aired.append(subject)
                case .scheduled: scheduled.append(subject)
                case .unknown: unknown.append(subject)
                }
            }

            var result: [BroadcastSection] = []
            if !upcoming.isEmpty {
                result.append(BroadcastSection(id: "upcoming", title: "即将播出", subjects: upcoming))
            }
            if !aired.isEmpty {
                result.append(BroadcastSection(id: "aired", title: "今日已播", subjects: aired))
            }
            if !scheduled.isEmpty {
                result.append(BroadcastSection(id: "scheduled", title: "今日放送", subjects: scheduled))
            }
            if !unknown.isEmpty {
                result.append(BroadcastSection(id: "unknown", title: "时间未定", subjects: unknown))
            }
            return result
        }

        var timed: [Subject] = []
        var untimed: [Subject] = []
        for subject in subjects {
            if airingPhase(shortLabel: shortLabel(subject)) == .unknown {
                untimed.append(subject)
            } else {
                timed.append(subject)
            }
        }

        if !timed.isEmpty && !untimed.isEmpty {
            return [
                BroadcastSection(id: "timed", title: "当日时刻", subjects: timed),
                BroadcastSection(id: "untimed", title: "时间未定", subjects: untimed)
            ]
        }
        return [BroadcastSection(id: "all", title: "全部放送", subjects: subjects)]
    }

    static func spotlightColumns(for width: CGFloat, itemCount: Int) -> Int {
        guard itemCount > 1 else { return 1 }
        return width >= 820 ? 2 : 1
    }
}

struct MacCalendarView: View {
    @Bindable var model: AppModel
    var viewportSize: CGSize = CGSize(width: 1200, height: 780)
    /// Back-compat entry for snapshot tests (`false` = 时间线, `true` = 一周矩).
    var initialListMode: Bool? = nil

    @AppStorage("doki.mac.calendar.viewMode") private var storedViewModeRaw = MacBroadcastViewMode.desk.rawValue
    @Environment(\.dokiPureBlackDark) private var pureBlack
    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @Environment(\.dokiOpenAIContext) private var openAIContext
    @Environment(\.dokiMacTabActive) private var isTabActive

    private static let broadcastContextFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "M月d日 EEEE"
        return formatter
    }()

    @State private var filter: MacBroadcastFilter = .all
    @State private var measuredWidth: CGFloat?
    @State private var heroSelectedIndex: Int = 0
    @State private var isScrolledPastHero: Bool = false
    @State private var dayContentOpacity: Double = 1.0
    @State private var dayContentOffsetY: CGFloat = 0
    @State private var dayTransitionSequence: Int = 0
    @State private var dayTransitionTask: Task<Void, Never>?
    @State private var showAllUpcomingPremieres = false
    @State private var extractor = SubjectPosterColorExtractor.shared
    @Namespace private var dayRailNamespace

    private var viewMode: MacBroadcastViewMode {
        if let initialListMode {
            return initialListMode ? .weekMatrix : .desk
        }
        return MacBroadcastViewMode(rawValue: storedViewModeRaw) ?? .desk
    }

    private var effectiveWidth: CGFloat {
        measuredWidth ?? viewportSize.width
    }

    private var heroHeight: CGFloat {
        MacBroadcastDeskLogic.heroHeight(for: viewportSize.height)
    }

    private var selectedDay: Date {
        model.selectedCalendarDate
    }

    private var referenceToday: Date {
        let calendar = model.broadcastCalendar
        return calendar.startOfDay(for: model.usesFixtures ? model.library.referenceDate : Date.now)
    }

    private var isSelectedToday: Bool {
        model.broadcastCalendar.isDate(selectedDay, inSameDayAs: referenceToday)
    }

    private var weekMatrixColumns: [MacBroadcastMatrixColumn] {
        MacBroadcastDeskLogic.weekMatrixColumns(
            days: model.calendarWindow,
            referenceToday: referenceToday,
            filter: filter,
            relativeLabel: { model.calendarRelativePrefix(for: $0) },
            subjectsForDay: { model.calendarSortedSubjects(on: $0) },
            isFollowed: { model.calendarIsFollowed($0) },
            airingDisplay: { model.calendarAiringDisplay(for: $0, on: $1) }
        )
    }

    var body: some View {
        let cal = model.broadcastCalendar
        let now = model.usesFixtures ? model.library.referenceDate : Date.now
        let days = model.calendarWindow
        let todayHeroLineup = model.broadcastHeroLineup(limit: 5, preferWidescreen: true, calendar: cal)
        let activeHeroSubject: Subject? = {
            guard !todayHeroLineup.items.isEmpty else { return nil }
            let idx = min(max(heroSelectedIndex, 0), todayHeroLineup.items.count - 1)
            return todayHeroLineup.items[idx].subject
        }()
        let entries = model.calendarSortedDayEntries(on: selectedDay, calendar: cal)
        let snapshot = BroadcastChronicleBuilder.snapshot(
            entries: entries,
            filter: filter.sharedFilter,
            isSelectedToday: isSelectedToday,
            now: now,
            calendar: cal
        )
        let daySummaries = viewMode == .desk
            ? model.broadcastDaySummaries(
                days: days,
                selectedDay: selectedDay,
                referenceToday: referenceToday,
                selectedSnapshot: snapshot,
                calendar: cal
            )
            : []
        let activeHeroWideURL = activeHeroSubject.flatMap { model.wideArtworkState(for: $0).previewURL }
        let themeMelt = extractor.themePalette(for: activeHeroSubject, scheme: .dark, pureBlack: pureBlack).heroMelt

        ZStack(alignment: .top) {
            // Permanent jewel-tone deep cinema backdrop (zero pure-white canvas),
            // extending seamlessly under the native macOS 26 Liquid Glass sidebar.
            SharedFullPageThemeBackground(
                subject: activeHeroSubject,
                incomingSubject: nil,
                transitionProgress: 0,
                pullDown: 0,
                preferBackdrop: true,
                wideURL: activeHeroWideURL,
                allowLegacyBackdrop: false
            )
            .environment(\.colorScheme, .dark)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.50), value: activeHeroSubject?.id)
            .modifier(MacCalendarSidebarBleedModifier(isTabActive: isTabActive))
            .ignoresSafeArea()

            ScrollViewReader { _ in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        // 1. Fixed Today Widescreen Cinema Hero Carousel
                        if !todayHeroLineup.items.isEmpty {
                            MacBroadcastTodayHeroCarousel(
                                model: model,
                                lineup: todayHeroLineup,
                                selectedIndex: $heroSelectedIndex,
                                heroHeight: heroHeight,
                                effectiveWidth: effectiveWidth
                            )
                            .padding(.bottom, 12)
                        } else {
                            Color.clear.frame(height: 68)
                        }

                        if let error = model.calendarTimesError, !error.isEmpty {
                            errorBanner(error)
                                .frame(maxWidth: MacBroadcastDeskLogic.chronicleMaxWidth, alignment: .leading)
                                .frame(maxWidth: .infinity, alignment: .center)
                                .padding(.horizontal, MacDesignTokens.horizontalInset)
                                .padding(.bottom, 14)
                        }

                        if viewMode == .desk {
                            // 2. Centered Golden-Column Day Strip + Filters
                            MacBroadcastDayStripBar(
                                calendarExtendedDays: model.calendarExtendedDays,
                                daySummaries: daySummaries,
                                selectedDay: selectedDay,
                                isSelectedToday: isSelectedToday,
                                relativeDayLabel: model.calendarRelativePrefix(for: selectedDay),
                                snapshot: snapshot,
                                filter: filter,
                                isRefreshing: model.isRefreshing || model.isLoadingCalendarTimes,
                                effectiveWidth: effectiveWidth,
                                dayRailNamespace: dayRailNamespace,
                                onSelectDay: { day in
                                    selectDay(day)
                                },
                                onSelectFilter: { candidate in
                                    selectFilter(candidate)
                                }
                            )
                            .frame(maxWidth: MacBroadcastDeskLogic.chronicleMaxWidth, alignment: .leading)
                            .frame(maxWidth: .infinity, alignment: .center)
                            .padding(.horizontal, MacDesignTokens.horizontalInset)
                            .padding(.bottom, 20)

                            // 3. Flattened Lazy Chronicle Timeline (direct LazyVStack children!)
                            chronicleContentArea(snapshot: snapshot)

                            // 4. Upcoming Seasonal Premieres Preview (strictly after selectedDay)
                            let upcomingPremieres = model.calendarUpcomingPremieres(after: selectedDay, limit: 24)
                            if !upcomingPremieres.isEmpty {
                                MacBroadcastUpcomingPremieresSection(
                                    premieres: upcomingPremieres,
                                    model: model,
                                    expanded: $showAllUpcomingPremieres
                                )
                                .frame(maxWidth: MacBroadcastDeskLogic.chronicleMaxWidth, alignment: .leading)
                                .frame(maxWidth: .infinity, alignment: .center)
                                .padding(.horizontal, MacDesignTokens.horizontalInset)
                                .padding(.top, 26)
                                .opacity(dayContentOpacity)
                            }
                        } else {
                            // Alternative panoramic 7-day board in matching dark-glass cinema style
                            VStack(alignment: .leading, spacing: 14) {
                                HStack(alignment: .center, spacing: 10) {
                                    Text("一周排片矩")
                                        .font(.system(size: 24, weight: .bold))
                                        .foregroundStyle(.white)
                                    Spacer(minLength: 4)
                                    Label("北京时间", systemImage: "clock")
                                        .font(.caption.weight(.medium))
                                        .foregroundStyle(Color.white.opacity(0.55))
                                }

                                MacBroadcastWeekMatrix(
                                    model: model,
                                    columns: weekMatrixColumns,
                                    selectedDay: selectedDay,
                                    effectiveWidth: effectiveWidth,
                                    onSelectDay: { day in
                                        selectDay(day)
                                    }
                                )
                            }
                            .padding(.horizontal, MacDesignTokens.horizontalInset)
                            .opacity(dayContentOpacity)
                            .offset(y: dayContentOffsetY)
                        }
                    }
                    .padding(.bottom, 48)
                }
                .ignoresSafeArea(.container, edges: .top)
                .onScrollGeometryChange(for: Bool.self) { geo in
                    (geo.contentOffset.y + geo.contentInsets.top) > max(120, heroHeight - 96)
                } action: { _, passed in
                    if passed != isScrolledPastHero {
                        isScrolledPastHero = passed
                    }
                }
                .macPreserveScrollOffset()
                .dokiScrollActivity()
            }

            // Soft jewel-tone top edge veil that fades in only once scrolled past the Hero
            LinearGradient(
                stops: [
                    .init(color: themeMelt.opacity(0.94), location: 0.00),
                    .init(color: themeMelt.opacity(0.72), location: 0.44),
                    .init(color: themeMelt.opacity(0.24), location: 0.78),
                    .init(color: .clear, location: 1.00)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: 74)
            .ignoresSafeArea(edges: .top)
            .opacity(isScrolledPastHero ? 1.0 : 0.0)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.24), value: isScrolledPastHero)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.45), value: themeMelt)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
        .environment(\.colorScheme, .dark)
        .macDebouncedWidth(debounceMilliseconds: 120, threshold: 12) { newWidth in
            guard abs(newWidth - effectiveWidth) >= 12 else { return }
            measuredWidth = newWidth
        }
        .macImmersiveScrollChrome(title: "放送")
        .modifier(
            MacCalendarToolbarChromeModifier(
                isSelectedToday: isSelectedToday,
                isFollowedFilter: filter == .followed,
                persona: model.ai.activePersona,
                isAIStreaming: model.ai.isStreaming,
                onBackToday: { selectDay(referenceToday) },
                onToggleFollowed: {
                    selectFilter(filter == .followed ? .all : .followed)
                },
                onAskAI: {
                    let ctx = broadcastAIContext(followedCount: snapshot.followedCount)
                    if let openAIContext {
                        openAIContext(ctx)
                    } else {
                        NotificationCenter.default.post(name: .dokiMacOpenAIContext, object: ctx)
                    }
                },
                viewModePicker: { viewModePicker },
                moreMenu: { moreMenu }
            )
        )
        .onKeyPress(.leftArrow) {
            guard isTabActive else { return .ignored }
            return stepSelectedDay(by: -1)
        }
        .onKeyPress(.rightArrow) {
            guard isTabActive else { return .ignored }
            return stepSelectedDay(by: 1)
        }
        .onKeyPress(characters: CharacterSet(charactersIn: "tT")) { _ in
            guard isTabActive else { return .ignored }
            selectDay(referenceToday)
            return .handled
        }
        .onKeyPress(characters: CharacterSet(charactersIn: "1234567")) { press in
            guard isTabActive,
                  press.modifiers.contains(.command),
                  let digit = Int(press.characters),
                  model.calendarWindow.indices.contains(digit - 1) else {
                return .ignored
            }
            selectDay(model.calendarWindow[digit - 1])
            return .handled
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("calendar-root")
        .onAppear {
            if isTabActive {
                postVisibleBroadcastAIContext(followedCount: snapshot.followedCount)
            }
        }
        .onChange(of: isTabActive) { _, active in
            if active {
                postVisibleBroadcastAIContext(followedCount: snapshot.followedCount)
            } else {
                NotificationCenter.default.post(name: .dokiMacSetVisibleAIContext, object: nil)
            }
        }
        .onChange(of: selectedDay) { _, _ in
            if isTabActive {
                postVisibleBroadcastAIContext(followedCount: snapshot.followedCount)
            }
        }
        .onChange(of: snapshot.allCount) { _, _ in
            if isTabActive {
                postVisibleBroadcastAIContext(followedCount: snapshot.followedCount)
            }
        }
        .onDisappear {
            dayTransitionTask?.cancel()
            dayTransitionTask = nil
            NotificationCenter.default.post(name: .dokiMacSetVisibleAIContext, object: nil)
        }
        .task {
            model.normalizeCalendarSelection()
            if !snapshot.visibleSubjects.isEmpty {
                try? await Task.sleep(for: .milliseconds(220))
                guard !Task.isCancelled else { return }
            }
            await model.refreshResource(.calendar, force: false)
            await model.loadCalendarTimes(force: false)
            await model.verifyCalendarDayCompletion(on: selectedDay)
        }
        .task(id: selectedDay) {
            try? await Task.sleep(for: .milliseconds(220))
            guard !Task.isCancelled else { return }
            await model.verifyCalendarDayCompletion(on: selectedDay)
        }
    }

    // MARK: - Flattened Lazy Chronicle Timeline

    @ViewBuilder
    private func chronicleContentArea(snapshot: BroadcastChronicleSnapshot) -> some View {
        if !snapshot.rows.isEmpty {
            ForEach(snapshot.rows) { row in
                Group {
                    switch row {
                    case .nowMarker(let clockText):
                        MacBroadcastChronicleNowMarker(clockText: clockText)
                    case .entry(let entry):
                        MacBroadcastChronicleRowView(
                            entry: entry,
                            model: model,
                            synopsis: MacCatalogLogic.normalizedSynopsis(model.displaySynopsis(for: entry.subject))
                        )
                    }
                }
                .frame(maxWidth: MacBroadcastDeskLogic.chronicleMaxWidth, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.horizontal, MacDesignTokens.horizontalInset)
                .opacity(dayContentOpacity)
                .offset(y: dayContentOffsetY)
            }
        } else if model.isRefreshing || model.isLoadingCalendarTimes {
            skeletonView
                .frame(maxWidth: MacBroadcastDeskLogic.chronicleMaxWidth, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.horizontal, MacDesignTokens.horizontalInset)
                .opacity(dayContentOpacity)
                .offset(y: dayContentOffsetY)
        } else {
            emptyStateView
                .frame(maxWidth: MacBroadcastDeskLogic.chronicleMaxWidth, alignment: .center)
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.horizontal, MacDesignTokens.horizontalInset)
                .opacity(dayContentOpacity)
                .offset(y: dayContentOffsetY)
        }
    }

    private var skeletonView: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                    .tint(.white)
                Text("正在加载当日放送时间线…")
                    .font(.subheadline)
                    .foregroundStyle(Color.white.opacity(0.68))
            }
            ForEach(0..<4, id: \.self) { _ in
                HStack(alignment: .top, spacing: 14) {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.white.opacity(0.10))
                        .frame(width: 56, height: 22)
                        .padding(.top, 8)
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(Color.white.opacity(0.08))
                        .frame(height: 126)
                }
            }
        }
    }

    private var emptyStateView: some View {
        VStack(spacing: 14) {
            SharedBrowseStateView(
                isLoading: false,
                error: model.catalogError ?? model.calendarTimesError,
                isEmpty: true,
                emptyTitle: filter == .followed
                    ? "当日暂无在追番剧放送"
                    : (filter == .upcoming ? "今日已全部播出" : "当日无放送"),
                emptySystemImage: filter == .followed ? "heart.slash" : "calendar",
                emptyDescription: filter != .all
                    ? "切换到全部放送看看当天其他新番，或者切换其他日期。"
                    : "换一天看看，放送资料会在后台自动更新。",
                retry: {
                    Task {
                        await model.refreshResource(.calendar, force: true)
                        await model.loadCalendarTimes(force: true)
                        await model.verifyCalendarDayCompletion(on: selectedDay, force: true)
                    }
                }
            )

            if filter != .all {
                Button("显示全部放送") {
                    selectFilter(.all)
                }
                .buttonStyle(MacPrimaryCTAButtonStyle(height: 34, horizontalPadding: 16))
            } else if !isSelectedToday {
                Button("回到今天") {
                    selectDay(referenceToday)
                }
                .buttonStyle(MacPrimaryCTAButtonStyle(height: 34, horizontalPadding: 16))
            }
        }
        .frame(maxWidth: .infinity, minHeight: 260)
    }

    private func errorBanner(_ text: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.caption)
                .foregroundStyle(.orange)
            Text(text)
                .font(.caption)
                .foregroundStyle(Color.white.opacity(0.78))
            Spacer(minLength: 0)
            Button("重试") {
                Task { await model.loadCalendarTimes(force: true) }
            }
            .buttonStyle(.plain)
            .font(.caption.weight(.semibold))
            .foregroundStyle(DokiTheme.accent)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.75)
        }
        .accessibilityIdentifier("calendar-times-error")
    }

    // MARK: - Toolbar Pickers & Actions

    private var viewModePicker: some View {
        Picker("视图", selection: Binding(
            get: { viewMode },
            set: { newValue in
                storedViewModeRaw = newValue.rawValue
                triggerContentTransition()
            }
        )) {
            Label("时间线", systemImage: "list.bullet.below.rectangle")
                .tag(MacBroadcastViewMode.desk)
            Label("一周矩", systemImage: "calendar.day.timeline.left")
                .tag(MacBroadcastViewMode.weekMatrix)
        }
        .pickerStyle(.segmented)
        .frame(width: 96)
        .help(viewMode == .desk ? "切换为一周全景排片矩" : "切换为编年史放送时间线")
        .accessibilityIdentifier("calendar-view-mode")
    }

    private var moreMenu: some View {
        Menu {
            Button {
                Task {
                    await model.refreshResource(.calendar, force: true)
                    await model.loadCalendarTimes(force: true)
                    await model.verifyCalendarDayCompletion(on: selectedDay, force: true)
                }
            } label: {
                Label("刷新放送与时刻表", systemImage: "arrow.clockwise")
            }

            Toggle("展开 14 天视野", isOn: $model.calendarExtendedDays)

            Divider()

            Label("快捷键：←/→ 切日 · ⌘1-7 直达 · T 回到今天", systemImage: "keyboard")
                .disabled(true)
            Label("时刻基准：北京时间 (UTC+8)", systemImage: "clock")
                .disabled(true)
        } label: {
            Image(systemName: "ellipsis.circle")
        }
        .help("更多放送选项")
        .accessibilityLabel("更多放送选项")
        .accessibilityIdentifier("calendar-more-menu")
    }

    private func selectDay(_ day: Date) {
        let normalized = Calendar.current.startOfDay(for: day)
        guard !Calendar.current.isDate(normalized, inSameDayAs: selectedDay) else { return }

        // Keep day swap outside global `withAnimation` so `NSToolbar` and the
        // lazy chronicle rows never enter a structural layout transition.
        // Day-pill capsule glides via its local `.animation`, while the
        // timeline below runs a zero-layout GPU dissolve + micro-glide.
        model.selectCalendarDay(normalized)
        triggerContentTransition()
    }

    private func selectFilter(_ candidate: MacBroadcastFilter) {
        guard candidate != filter else { return }
        filter = candidate
        triggerContentTransition()
    }

    private func triggerContentTransition() {
        dayTransitionTask?.cancel()
        dayTransitionTask = nil
        dayTransitionSequence &+= 1
        let sequence = dayTransitionSequence
        let shouldAnimate = !reduceMotion && !MacMotion.isAutomatedCapture

        var instant = Transaction()
        instant.disablesAnimations = true
        withTransaction(instant) {
            if shouldAnimate {
                dayContentOpacity = 0.14
                dayContentOffsetY = 5
            } else {
                dayContentOpacity = 1.0
                dayContentOffsetY = 0
            }
        }

        guard shouldAnimate else { return }
        dayTransitionTask = Task { @MainActor in
            await Task.yield()
            guard !Task.isCancelled, dayTransitionSequence == sequence else { return }
            withAnimation(MacMotion.calendarDayTransition) {
                dayContentOpacity = 1.0
                dayContentOffsetY = 0
            }
        }
    }

    private func stepSelectedDay(by offset: Int) -> KeyPress.Result {
        let days = model.calendarWindow
        guard let index = days.firstIndex(where: { Calendar.current.isDate($0, inSameDayAs: selectedDay) }) else {
            return .ignored
        }
        let target = index + offset
        guard days.indices.contains(target) else { return .ignored }
        selectDay(days[target])
        return .handled
    }

    private func broadcastAIContext(followedCount: Int) -> AIPageContext {
        let appleWeekday = Calendar.current.component(.weekday, from: selectedDay)
        let isoWeekday = appleWeekday == 1 ? 7 : appleWeekday - 1
        let formatted = Self.broadcastContextFormatter.string(from: selectedDay)
        let dateLabel = isSelectedToday ? "今天 · \(formatted)" : formatted
        return .broadcast(
            weekday: isoWeekday,
            dateLabel: dateLabel,
            watchingCount: followedCount
        )
    }

    private func postVisibleBroadcastAIContext(followedCount: Int) {
        NotificationCenter.default.post(
            name: .dokiMacSetVisibleAIContext,
            object: broadcastAIContext(followedCount: followedCount)
        )
    }
}

private struct MacCalendarSidebarBleedModifier: ViewModifier {
    let isTabActive: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if isTabActive {
            content.backgroundExtensionEffect()
        } else {
            content
        }
    }
}

private struct MacCalendarToolbarChromeModifier<ModePicker: View, MoreMenu: View>: ViewModifier {
    let isSelectedToday: Bool
    let isFollowedFilter: Bool
    let persona: AIPersona
    let isAIStreaming: Bool
    let onBackToday: () -> Void
    let onToggleFollowed: () -> Void
    let onAskAI: () -> Void
    @ViewBuilder let viewModePicker: () -> ModePicker
    @ViewBuilder let moreMenu: () -> MoreMenu
    @Environment(\.dokiMacTabActive) private var isTabActive

    func body(content: Content) -> some View {
        content
            .toolbar {
                if isTabActive {
                    ToolbarSpacer(.flexible)
                    ToolbarItemGroup(placement: .primaryAction) {
                        Button(action: onBackToday) {
                            Label("回到今天", systemImage: "arrow.uturn.backward")
                        }
                        .disabled(isSelectedToday)
                        .help("回到今天 (T)")
                        .accessibilityIdentifier("calendar-back-today")

                        Button(action: onToggleFollowed) {
                            Label {
                                Text("只看在追")
                            } icon: {
                                Image(systemName: isFollowedFilter ? "heart.fill" : "heart")
                                    .contentTransition(.symbolEffect(.replace))
                            }
                            .foregroundStyle(isFollowedFilter ? DokiTheme.accent : .primary)
                        }
                        .help(isFollowedFilter ? "显示当日全部放送" : "只看我在追的番剧")
                        .accessibilityIdentifier("calendar-followed-only")

                        viewModePicker()
                    }
                    ToolbarItem(placement: .primaryAction) {
                        MacAIToolbarButton(
                            persona: persona,
                            isStreaming: isAIStreaming,
                            helpText: "结合当前放送日程向 \(persona.name) 提问 (⌘J)",
                            accessibilityIdentifier: "calendar-ask-ai",
                            action: onAskAI
                        )
                    }
                    .sharedBackgroundVisibility(.hidden)
                    ToolbarItemGroup(placement: .primaryAction) {
                        moreMenu()
                    }
                }
            }
    }
}
