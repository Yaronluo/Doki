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
        guard let raw = shortLabel?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else {
            return nil
        }
        if raw.hasPrefix("已播 ") {
            return String(raw.dropFirst(3))
        }
        if raw.hasPrefix("稍后 ") {
            return String(raw.dropFirst(3))
        }
        return raw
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
    /// Back-compat entry for snapshot tests (`false` = 时段台, `true` = 一周矩).
    var initialListMode: Bool? = nil

    @AppStorage("doki.mac.calendar.viewMode") private var storedViewModeRaw = MacBroadcastViewMode.desk.rawValue
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiPureBlackDark) private var pureBlack
    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @Environment(\.dokiOpenAIContext) private var openAIContext
    @Environment(\.dokiMacTabActive) private var isTabActive

    @State private var filter: MacBroadcastFilter = .all
    @State private var measuredWidth: CGFloat?
    @State private var activeMonitorSubjectID: String?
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

    private var selectedDay: Date {
        model.selectedCalendarDate
    }

    private var referenceToday: Date {
        let calendar = Calendar.current
        return calendar.startOfDay(for: model.usesFixtures ? model.library.referenceDate : Date.now)
    }

    private var isSelectedToday: Bool {
        Calendar.current.isDate(selectedDay, inSameDayAs: referenceToday)
    }

    private var allDaySubjects: [Subject] {
        model.calendarSortedSubjects(on: selectedDay)
    }

    private var followedSubjects: [Subject] {
        allDaySubjects.filter { model.calendarIsFollowed($0) }
    }

    private var upcomingCount: Int {
        guard isSelectedToday else { return allDaySubjects.count }
        return allDaySubjects.filter {
            MacCalendarLogic.airingPhase(for: model.calendarAiringDisplay(for: $0, on: selectedDay)) != .aired
        }.count
    }

    private var visibleSubjects: [Subject] {
        MacBroadcastDeskLogic.filteredSubjects(
            allDaySubjects,
            filter: filter,
            isToday: isSelectedToday,
            isFollowed: { model.calendarIsFollowed($0) },
            airingDisplay: { model.calendarAiringDisplay(for: $0, on: selectedDay) }
        )
    }

    private var cueSubjects: [Subject] {
        MacBroadcastDeskLogic.cueStackCandidates(
            subjects: visibleSubjects.isEmpty ? allDaySubjects : visibleSubjects,
            isToday: isSelectedToday,
            now: model.usesFixtures ? model.library.referenceDate : Date.now,
            limit: 5,
            isFollowed: { model.calendarIsFollowed($0) },
            airingDisplay: { model.calendarAiringDisplay(for: $0, on: selectedDay) }
        )
    }

    private var activeMonitorSubject: Subject? {
        if let activeMonitorSubjectID,
           let match = allDaySubjects.first(where: { $0.id == activeMonitorSubjectID }) {
            return match
        }
        return cueSubjects.first ?? visibleSubjects.first ?? allDaySubjects.first
    }

    private var horizonMarkers: [MacBroadcastHorizonMarker] {
        MacBroadcastDeskLogic.horizonMarkers(
            subjects: visibleSubjects,
            isFollowed: { model.calendarIsFollowed($0) },
            airingDisplay: { model.calendarAiringDisplay(for: $0, on: selectedDay) }
        )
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
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 18) {
                    headerRow
                        .padding(.top, 56)

                    if let error = model.calendarTimesError, !error.isEmpty {
                        errorBanner(error)
                    }

                    if viewMode == .desk {
                        MacBroadcastControlStrip(
                            model: model,
                            days: model.calendarWindow,
                            selectedDay: selectedDay,
                            referenceToday: referenceToday,
                            markers: horizonMarkers,
                            isSelectedToday: isSelectedToday,
                            activeSubjectID: activeMonitorSubject?.id,
                            effectiveWidth: effectiveWidth,
                            dayRailNamespace: dayRailNamespace,
                            onSelectDay: { day in
                                selectDay(day)
                            },
                            onFocusMarker: { subject in
                                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
                                    activeMonitorSubjectID = subject.id
                                }
                            },
                            onInspectMarker: { subject in
                                let part = MacBroadcastDeskLogic.daypart(
                                    forSortMinutes: model.calendarAiringDisplay(for: subject, on: selectedDay)?.sortMinutes
                                )
                                withAnimation(reduceMotion ? nil : MacMotion.snappy) {
                                    proxy.scrollTo("daypart-\(part.id)", anchor: .top)
                                }
                            }
                        )

                        if let monitorSubject = activeMonitorSubject, !visibleSubjects.isEmpty {
                            MacBroadcastOnAirStage(
                                model: model,
                                activeSubject: monitorSubject,
                                cueSubjects: cueSubjects,
                                selectedDay: selectedDay,
                                isSelectedToday: isSelectedToday,
                                effectiveWidth: effectiveWidth,
                                onSelectCue: { subject in
                                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.22)) {
                                        activeMonitorSubjectID = subject.id
                                    }
                                }
                            )
                        }

                        deskContentArea
                    } else {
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
                }
                .padding(.horizontal, MacDiscoverPalette.horizontalInset)
                .padding(.bottom, 40)
            }
            .macPreserveScrollOffset()
            .dokiScrollActivity()
        }
        .macDebouncedWidth(debounceMilliseconds: 120, threshold: 12) { newWidth in
            measuredWidth = newWidth
        }
        .background {
            MacAmbientHeaderBackdrop(
                subject: activeMonitorSubject,
                preferBackdrop: true,
                wideURL: activeMonitorSubject.flatMap { model.wideArtworkState(for: $0).previewURL },
                bloomHeight: 360,
                lightStrength: 0.26,
                darkStrength: 0.48
            )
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
                    withAnimation(reduceMotion ? nil : MacMotion.snappy) {
                        filter = (filter == .followed) ? .all : .followed
                    }
                },
                onAskAI: {
                    let ctx = broadcastAIContext()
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
                postVisibleBroadcastAIContext()
            }
        }
        .onChange(of: isTabActive) { _, active in
            if active {
                postVisibleBroadcastAIContext()
            } else {
                NotificationCenter.default.post(name: .dokiMacSetVisibleAIContext, object: nil)
            }
        }
        .onChange(of: selectedDay) { _, _ in
            activeMonitorSubjectID = nil
            if isTabActive {
                postVisibleBroadcastAIContext()
            }
        }
        .onChange(of: allDaySubjects.count) { _, _ in
            if isTabActive {
                postVisibleBroadcastAIContext()
            }
        }
        .onDisappear {
            NotificationCenter.default.post(name: .dokiMacSetVisibleAIContext, object: nil)
        }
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

    private func broadcastAIContext() -> AIPageContext {
        let appleWeekday = Calendar.current.component(.weekday, from: selectedDay)
        let isoWeekday = appleWeekday == 1 ? 7 : appleWeekday - 1
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "M月d日 EEEE"
        let dateLabel = isSelectedToday ? "今天 · \(formatter.string(from: selectedDay))" : formatter.string(from: selectedDay)
        return .broadcast(
            weekday: isoWeekday,
            dateLabel: dateLabel,
            watchingCount: followedSubjects.count
        )
    }

    private func postVisibleBroadcastAIContext() {
        NotificationCenter.default.post(name: .dokiMacSetVisibleAIContext, object: broadcastAIContext())
    }

    // MARK: - Header & Filter Chips

    @ViewBuilder
    private var headerRow: some View {
        let stacked = MacBroadcastDeskLogic.usesStackedHeader(for: effectiveWidth)
        if stacked {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text("放送")
                        .font(.system(size: 30, weight: .bold))
                        .tracking(-0.4)
                        .foregroundStyle(.primary)

                    Spacer(minLength: 8)

                    Label("北京时间", systemImage: "clock")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                HStack(alignment: .center, spacing: 8) {
                    filterChipsGroup
                    daySummaryPill
                    if model.isRefreshing || model.isLoadingCalendarTimes {
                        refreshingPill
                    }
                    Spacer(minLength: 0)
                }
            }
        } else {
            HStack(alignment: .center, spacing: 12) {
                Text("放送")
                    .font(.system(size: 30, weight: .bold))
                    .tracking(-0.4)
                    .foregroundStyle(.primary)

                filterChipsGroup
                daySummaryPill

                if model.isRefreshing || model.isLoadingCalendarTimes {
                    refreshingPill
                }

                Spacer(minLength: 8)

                Label("北京时间", systemImage: "clock")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }

    private var filterChipsGroup: some View {
        HStack(spacing: 6) {
            filterChip(.all, count: allDaySubjects.count, identifier: "calendar-filter-all")
            filterChip(.followed, count: followedSubjects.count, identifier: "calendar-filter-followed")
            if isSelectedToday {
                filterChip(.upcoming, count: upcomingCount, identifier: "calendar-filter-upcoming")
            }
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private var daySummaryPill: some View {
        HStack(spacing: 6) {
            Text("\(model.calendarRelativePrefix(for: selectedDay)) · \(allDaySubjects.count) 部")
                .foregroundStyle(.secondary)
                .contentTransition(.numericText())
            Text("·")
                .foregroundStyle(.tertiary)
            Text("已追 \(followedSubjects.count) 部")
                .foregroundStyle(followedSubjects.isEmpty ? Color.secondary : DokiTheme.accent)
                .fontWeight(.semibold)
                .contentTransition(.numericText())
        }
        .font(.caption.weight(.medium))
        .lineLimit(1)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(pillInactiveFill, in: Capsule())
        .overlay {
            Capsule().strokeBorder(pillBorderColor, lineWidth: 0.75)
        }
        .accessibilityIdentifier("calendar-day-summary")
    }

    private var refreshingPill: some View {
        HStack(spacing: 6) {
            ProgressView()
                .controlSize(.small)
            Text("更新中…")
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(pillInactiveFill, in: Capsule())
        .overlay {
            Capsule().strokeBorder(pillBorderColor, lineWidth: 0.75)
        }
    }

    private func filterChip(_ candidate: MacBroadcastFilter, count: Int, identifier: String) -> some View {
        let active = filter == candidate
        let selectedInk = MacDesignTokens.ctaText(for: scheme)
        return Button {
            withAnimation(reduceMotion ? nil : MacMotion.snappy) {
                filter = candidate
            }
        } label: {
            HStack(spacing: 4) {
                Text(candidate.title)
                    .font(.caption.weight(.semibold))
                Text("\(count)")
                    .font(.caption2.weight(.bold).monospacedDigit())
                    .opacity(active ? 0.85 : 0.7)
            }
            .foregroundStyle(active ? selectedInk : .primary)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(
                active ? MacDesignTokens.ctaFill(for: scheme) : pillInactiveFill,
                in: Capsule()
            )
            .overlay {
                Capsule().strokeBorder(active ? .clear : pillBorderColor, lineWidth: 0.75)
            }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(identifier)
    }

    private var viewModePicker: some View {
        Picker("视图", selection: Binding(
            get: { viewMode },
            set: { newValue in
                if reduceMotion {
                    storedViewModeRaw = newValue.rawValue
                } else {
                    withAnimation(MacMotion.snappy) {
                        storedViewModeRaw = newValue.rawValue
                    }
                }
            }
        )) {
            Label("时段台", systemImage: "rectangle.grid.1x2")
                .tag(MacBroadcastViewMode.desk)
            Label("一周矩", systemImage: "calendar.day.timeline.left")
                .tag(MacBroadcastViewMode.weekMatrix)
        }
        .pickerStyle(.segmented)
        .frame(width: 96)
        .help(viewMode == .desk ? "切换为一周全景排片矩" : "切换为当日时段导播台")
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

    // MARK: - Desk Content Area (Daypart Sections)

    @ViewBuilder
    private var deskContentArea: some View {
        if !visibleSubjects.isEmpty {
            let sections = MacBroadcastDeskLogic.daypartSections(
                for: visibleSubjects,
                airingDisplay: { model.calendarAiringDisplay(for: $0, on: selectedDay) }
            )
            let colCount = MacCatalogLogic.listColumns(for: effectiveWidth)

            ForEach(sections) { section in
                VStack(alignment: .leading, spacing: 12) {
                    daypartHeader(section)
                        .id("daypart-\(section.daypart.id)")

                    let rows = MacGridRows.chunk(section.subjects, columns: colCount)
                    ForEach(rows) { row in
                        HStack(alignment: .top, spacing: 14) {
                            ForEach(row.items) { subject in
                                MacBroadcastDaypartCard(
                                    subject: subject,
                                    model: model,
                                    display: model.calendarAiringDisplay(for: subject, on: selectedDay),
                                    daypart: section.daypart,
                                    isFollowed: model.calendarIsFollowed(subject),
                                    synopsis: MacCatalogLogic.normalizedSynopsis(model.displaySynopsis(for: subject))
                                )
                            }
                            if row.items.count < colCount {
                                ForEach(0..<(colCount - row.items.count), id: \.self) { _ in
                                    Color.clear.frame(maxWidth: .infinity)
                                }
                            }
                        }
                    }
                }
                .padding(.top, 4)
            }
        } else if model.isRefreshing || model.isLoadingCalendarTimes {
            skeletonView
        } else {
            emptyStateView
        }
    }

    private func daypartHeader(_ section: MacBroadcastDaypartSection) -> some View {
        HStack(alignment: .center, spacing: 8) {
            Image(systemName: section.daypart.symbolName)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(section.daypart.tintColor)

            Text(section.daypart.title)
                .font(.system(size: 18, weight: .bold))
                .tracking(-0.2)
                .foregroundStyle(.primary)

            Text(section.daypart.rangeText)
                .font(.caption.weight(.medium).monospacedDigit())
                .foregroundStyle(.tertiary)

            Text("\(section.subjects.count)")
                .font(.caption2.weight(.bold).monospacedDigit())
                .foregroundStyle(section.daypart.tintColor)
                .padding(.horizontal, 7)
                .padding(.vertical, 2.5)
                .background(section.daypart.tintColor.opacity(0.14), in: Capsule())

            Rectangle()
                .fill(
                    LinearGradient(
                        colors: [section.daypart.tintColor.opacity(0.32), .clear],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
                .frame(height: 1)
        }
    }

    private var skeletonView: some View {
        let fill = scheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.06)
        let colCount = MacCatalogLogic.listColumns(for: effectiveWidth)
        let gridColumns = Array(repeating: GridItem(.flexible(), spacing: 14), count: colCount)
        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("正在加载当日放送…")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            LazyVGrid(columns: gridColumns, spacing: 14) {
                ForEach(0..<(colCount * 3), id: \.self) { _ in
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(fill)
                        .frame(height: 140)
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
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
                        filter = .all
                    }
                }
                .buttonStyle(.borderedProminent)
            } else if !isSelectedToday {
                Button("回到今天") {
                    selectDay(referenceToday)
                }
                .buttonStyle(.bordered)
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
                .foregroundStyle(.secondary)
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
        .background(pillInactiveFill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(pillBorderColor, lineWidth: 0.75)
        }
        .accessibilityIdentifier("calendar-times-error")
    }

    // MARK: - Actions & Tokens

    private func selectDay(_ day: Date) {
        withAnimation(reduceMotion ? nil : MacMotion.snappy) {
            model.selectCalendarDay(day)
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

    private var pillInactiveFill: Color {
        if reduceTransparency {
            return scheme == .dark ? Color(red: 0.15, green: 0.155, blue: 0.18) : Color.white
        }
        return scheme == .dark ? Color.white.opacity(0.08) : Color.white.opacity(0.76)
    }

    private var pillBorderColor: Color {
        scheme == .dark ? Color.white.opacity(0.14) : Color.black.opacity(0.09)
    }
}

/// Isolates `MacAICompanionHostState.isContextDrawerVisible` inside a leaf
/// modifier so toggling the trailing AI inspector never forces `MacCalendarView`
/// to re-evaluate day sorting, cue stacks, or broadcast grids on the open frame.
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
                        if !isSelectedToday {
                            Button(action: onBackToday) {
                                Label("回到今天", systemImage: "arrow.uturn.backward")
                            }
                            .help("回到今天 (T)")
                            .accessibilityIdentifier("calendar-back-today")
                        }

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
