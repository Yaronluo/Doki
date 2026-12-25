import SwiftUI
import DokiCore
import DokiUI
import DokiAppCore

enum MacCatalogLogic {
    static func columns(for width: CGFloat) -> Int {
        if width >= 1240 { return 6 }
        if width >= 940 { return 5 }
        return 4
    }

    static func cardSize(
        for viewportWidth: CGFloat,
        horizontalInset: CGFloat = MacDiscoverPalette.horizontalInset,
        spacing: CGFloat = 18
    ) -> (columns: Int, width: CGFloat, height: CGFloat) {
        let cols = columns(for: viewportWidth)
        let available = max(480, viewportWidth - horizontalInset * 2)
        let rawWidth = floor((available - spacing * CGFloat(cols - 1)) / CGFloat(cols))
        let cardWidth = min(max(rawWidth, 136), 220)
        let cardHeight = (cardWidth * 1.5).rounded()
        return (cols, cardWidth, cardHeight)
    }

    static func listColumns(for width: CGFloat) -> Int {
        width >= 920 ? 2 : 1
    }

    static func sortChip(for sort: CatalogLibrarySort) -> (title: String, active: Bool) {
        switch sort {
        case .heat:
            return ("排序：热度", false)
        case .score, .latest:
            return ("排序：\(sort.title)", true)
        }
    }

    static func formChip(for form: CatalogLibraryForm?) -> (title: String, active: Bool) {
        guard let form else { return ("形式", false) }
        return (form.title, true)
    }

    static func genreChip(for tag: String?) -> (title: String, active: Bool) {
        guard let tag, !tag.isEmpty else { return ("题材", false) }
        return (tag, true)
    }

    static func seasonShortTitle(_ season: CatalogLibrarySeason) -> String {
        switch season {
        case .winter: "冬"
        case .spring: "春"
        case .summer: "夏"
        case .fall: "秋"
        }
    }

    static func seasonChipLabel(_ season: CatalogLibrarySeason) -> String {
        switch season {
        case .winter: "冬 1月"
        case .spring: "春 4月"
        case .summer: "夏 7月"
        case .fall: "秋 10月"
        }
    }

    static func timeChip(year: Int?, season: CatalogLibrarySeason?) -> (title: String, active: Bool) {
        guard let year else { return ("时间", false) }
        if let season {
            return ("\(year) \(seasonShortTitle(season))", true)
        }
        return ("\(year)", true)
    }

    static func qualityChip(
        minimumRating: Double?,
        minimumVotes: Int?,
        excludeFollowed: Bool
    ) -> (title: String, active: Bool) {
        let hasRating = (minimumRating ?? 0) > 0
        let hasVotes = (minimumVotes ?? 0) > 0
        let count = [hasRating, hasVotes, excludeFollowed].filter { $0 }.count
        guard count > 0 else { return ("口碑", false) }
        if count == 1 {
            if let minimumRating, minimumRating > 0 {
                return (String(format: "%.1f 分+", minimumRating), true)
            }
            if let minimumVotes, minimumVotes > 0 {
                return ("\(minimumVotes) 评+", true)
            }
            return ("隐藏已追", true)
        }
        return ("口碑 · \(count)", true)
    }

    static func applyingSeason(
        _ season: CatalogLibrarySeason?,
        to query: CatalogLibraryQuery,
        defaultYear: Int
    ) -> CatalogLibraryQuery {
        var updated = query
        if let season, updated.season != season {
            updated.season = season
            if updated.year == nil {
                updated.year = defaultYear
            }
        } else {
            updated.season = nil
        }
        return updated
    }

    static func applyingYear(_ year: Int?, to query: CatalogLibraryQuery) -> CatalogLibraryQuery {
        var updated = query
        updated.year = year
        if year == nil {
            updated.season = nil
        }
        return updated
    }

    static func starSymbol(forRating rating: Double, at index: Int) -> String {
        let scaled = rating / 2.0
        if scaled >= Double(index + 1) {
            return "star.fill"
        }
        if scaled >= Double(index) + 0.5 {
            return "star.leadinghalf.filled"
        }
        return "star"
    }

    static func normalizedSynopsis(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != "暂无简介", trimmed != "暂无介绍" else {
            return nil
        }
        return trimmed
    }

    static func metadataLine(for subject: Subject) -> String {
        var parts: [String] = []
        if subject.year > 0 {
            parts.append(String(subject.year))
        }
        if subject.totalEpisodes > 0 {
            parts.append("全 \(subject.totalEpisodes) 话")
        }
        for genre in subject.genres.prefix(2) where !genre.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            parts.append(genre)
        }
        return parts.joined(separator: " · ")
    }
}

struct MacCatalogView: View {
    @Bindable var model: AppModel
    var viewportSize: CGSize = CGSize(width: 1200, height: 780)
    var initialListMode: Bool? = nil

    @AppStorage("doki.mac.catalog.listMode") private var storedListMode = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiPureBlackDark) private var pureBlack
    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    @Environment(\.dokiReduceMotion) private var reduceMotion

    @State private var measuredWidth: CGFloat?
    @State private var showInspector = false
    @State private var inspectedSubjectID: String?

    private var browser: CatalogLibraryModel { model.catalogBrowser }

    private var scopeCaption: String {
        CatalogScopeCaption.make(
            query: browser.query,
            loadedCount: browser.subjects.count,
            reportedTotal: browser.reportedTotal
        )
    }

    private var inspectedSubject: Subject? {
        if let id = inspectedSubjectID {
            return browser.subjects.first(where: { $0.id == id }) ?? model.subject(id: id)
        }
        return browser.subjects.first
    }

    private var listMode: Bool {
        initialListMode ?? storedListMode
    }

    private var currentYear: Int {
        Calendar.current.component(.year, from: .now)
    }

    private var yearOptions: [Int] {
        CatalogLibraryYears.options(currentYear: currentYear)
    }

    private var yearGroups: [CatalogLibraryYearGroup] {
        CatalogLibraryYears.groups(yearOptions)
    }

    private var effectiveWidth: CGFloat {
        measuredWidth ?? viewportSize.width
    }

    private var layoutMetrics: (columns: Int, width: CGFloat, height: CGFloat) {
        MacCatalogLogic.cardSize(for: effectiveWidth)
    }

    private var activeGridColumns: Int {
        listMode ? MacCatalogLogic.listColumns(for: effectiveWidth) : layoutMetrics.columns
    }

    private func isFollowed(_ subject: Subject) -> Bool {
        if model.followOverrides[subject.id] != nil {
            return model.resolvedFollowState(for: subject.id) == .watching
        }
        if model.usesFixtures {
            return subject.followState == .watching
        }
        return model.resolvedFollowState(for: subject.id) == .watching || subject.followState == .watching
    }

    private func explicitFollowBadgeTitle(for subject: Subject) -> String? {
        if model.followOverrides[subject.id] != nil || model.accountCollectionIDs.contains(subject.id) {
            return model.resolvedFollowState(for: subject.id).title
        }
        if model.usesFixtures && subject.followState == .watching {
            return subject.followState.title
        }
        return nil
    }

    var body: some View {
        let metrics = layoutMetrics
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                headerRow
                    .padding(.top, 20)

                filterBar

                if let notice = browser.refreshNotice ?? browser.notice, !notice.isEmpty {
                    noticeBanner(notice)
                }

                contentArea(metrics: metrics)
            }
            .padding(.horizontal, MacDiscoverPalette.horizontalInset)
            .padding(.bottom, 40)
        }
        .macPreserveScrollOffset()
        .dokiScrollActivity()
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.width
        } action: { newWidth in
            if newWidth > 100, abs(newWidth - (measuredWidth ?? 0)) > 1 {
                measuredWidth = newWidth
            }
        }
        .background {
            MacCatalogAmbientBackdrop(subject: browser.subjects.first)
        }
        .inspector(isPresented: $showInspector) {
            MacCatalogQuickInspector(
                model: model,
                subject: inspectedSubject,
                onStep: { delta in stepInspectedSubject(by: delta) },
                onClose: {
                    withAnimation(reduceMotion ? nil : MacMotion.snappy) {
                        showInspector = false
                    }
                }
            )
            .inspectorColumnWidth(min: 280, ideal: 310, max: 350)
        }
        .macImmersiveScrollChrome(title: "番剧库")
        .toolbar {
            ToolbarSpacer(.flexible)
            ToolbarItemGroup(placement: .primaryAction) {
                viewModePicker
                inspectorToggleButton
                moreMenu
            }
        }
        .onKeyPress(.space) {
            withAnimation(reduceMotion ? nil : MacMotion.snappy) {
                if !showInspector && inspectedSubjectID == nil {
                    inspectedSubjectID = browser.subjects.first?.id
                }
                showInspector.toggle()
            }
            return .handled
        }
        .accessibilityIdentifier("catalog-root")
        .onAppear {
            browser.setColumns(activeGridColumns)
            browser.resume()
        }
        .onDisappear {
            browser.pause()
        }
        .onChange(of: activeGridColumns) { _, value in
            browser.setColumns(value)
        }
    }

    private func openInspector(for subject: Subject) {
        inspectedSubjectID = subject.id
        if reduceMotion {
            showInspector = true
        } else {
            withAnimation(MacMotion.snappy) {
                showInspector = true
            }
        }
    }

    private func stepInspectedSubject(by delta: Int) {
        let items = browser.subjects
        guard !items.isEmpty else { return }
        let currentIndex = items.firstIndex(where: { $0.id == inspectedSubject?.id }) ?? 0
        let nextIndex = (currentIndex + delta + items.count) % items.count
        inspectedSubjectID = items[nextIndex].id
    }

    // MARK: - Header & Toolbar

    private var headerRow: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text("番剧库")
                .font(.system(size: 30, weight: .bold))
                .tracking(-0.4)
                .foregroundStyle(.primary)

            Text(scopeCaption)
                .font(.subheadline.weight(.medium).monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)

            if browser.isSoftRefreshing {
                HStack(spacing: 6) {
                    ProgressView()
                        .controlSize(.small)
                    Text("正在更新…")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(pillInactiveFill, in: Capsule())
                .overlay {
                    Capsule().strokeBorder(pillBorderColor(active: false), lineWidth: 0.75)
                }
            }

            Spacer(minLength: 0)
        }
    }

    private var inspectorToggleButton: some View {
        Button {
            withAnimation(reduceMotion ? nil : MacMotion.snappy) {
                if !showInspector && inspectedSubjectID == nil {
                    inspectedSubjectID = browser.subjects.first?.id
                }
                showInspector.toggle()
            }
        } label: {
            Label("快速预览", systemImage: "sidebar.right")
        }
        .help(showInspector ? "隐藏快速预览 (空格)" : "打开快速预览 (空格)")
        .accessibilityIdentifier("catalog-inspector-toggle")
    }

    private var viewModePicker: some View {
        Picker("视图", selection: Binding(
            get: { listMode },
            set: { newValue in
                if reduceMotion {
                    storedListMode = newValue
                } else {
                    withAnimation(MacMotion.snappy) {
                        storedListMode = newValue
                    }
                }
            }
        )) {
            Label("海报墙", systemImage: "square.grid.2x2")
                .tag(false)
            Label("列表", systemImage: "list.bullet.rectangle")
                .tag(true)
        }
        .pickerStyle(.segmented)
        .frame(width: 92)
        .help(listMode ? "切换为海报墙" : "切换为映匣卡片列表")
        .accessibilityIdentifier("catalog-view-mode")
    }

    private var moreMenu: some View {
        Menu {
            Toggle(
                "隐藏已追番",
                isOn: Binding(
                    get: { browser.query.excludeFollowed },
                    set: { value in
                        var updated = browser.query
                        updated.excludeFollowed = value
                        browser.apply(updated)
                    }
                )
            )

            if browser.query.hasConditions {
                Divider()
                Button("重置全部筛选", role: .destructive) {
                    browser.apply(.initial)
                }
            }
        } label: {
            Image(systemName: "ellipsis.circle")
        }
        .help("更多筛选选项")
        .accessibilityLabel("更多筛选选项")
        .accessibilityIdentifier("catalog-more-menu")
    }

    // MARK: - Desktop Filter Bar

    private var filterBar: some View {
        let query = browser.query
        let sortState = MacCatalogLogic.sortChip(for: query.sort)
        let genreState = MacCatalogLogic.genreChip(for: query.tag)
        let timeState = MacCatalogLogic.timeChip(year: query.year, season: query.season)
        let formState = MacCatalogLogic.formChip(for: query.form)
        let qualityState = MacCatalogLogic.qualityChip(
            minimumRating: query.minimumRating,
            minimumVotes: query.minimumVotes,
            excludeFollowed: query.excludeFollowed
        )
        let ratings: [(title: String, value: Double?)] = [
            ("不限", nil),
            ("7.0+", 7.0),
            ("7.5+", 7.5),
            ("8.0+", 8.0),
            ("8.5+", 8.5)
        ]
        let voteOptions: [(title: String, value: Int?)] = [
            ("不限", nil),
            ("100+", 100),
            ("500+", 500),
            ("1000+", 1000)
        ]

        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Menu {
                    ForEach(query.availableSorts, id: \.self) { sort in
                        Toggle(
                            sort.title,
                            isOn: Binding(
                                get: { query.sort == sort },
                                set: { _ in
                                    var updated = query
                                    updated.sort = sort
                                    browser.apply(updated)
                                }
                            )
                        )
                    }
                } label: {
                    filterChipLabel(sortState.title, symbol: "arrow.up.arrow.down", active: sortState.active)
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityIdentifier("catalog-chip-sort")

                Menu {
                    menuToggle("全部", selected: query.tag == nil) {
                        var updated = query
                        updated.tag = nil
                        browser.apply(updated)
                    }
                    Divider()
                    ForEach(SharedCatalogGenres.all, id: \.self) { genre in
                        menuToggle(genre, selected: query.tag == genre) {
                            var updated = query
                            updated.tag = genre
                            browser.apply(updated)
                        }
                    }
                } label: {
                    filterChipLabel(genreState.title, symbol: "tag", active: genreState.active)
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityIdentifier("catalog-chip-genre")

                Menu {
                    Section("番季") {
                        menuToggle("全部季度", selected: query.season == nil) {
                            var updated = query
                            updated.season = nil
                            browser.apply(updated)
                        }
                        ForEach(CatalogLibrarySeason.allCases, id: \.self) { season in
                            menuToggle(
                                MacCatalogLogic.seasonChipLabel(season),
                                selected: query.season == season
                            ) {
                                let updated = MacCatalogLogic.applyingSeason(
                                    season,
                                    to: query,
                                    defaultYear: currentYear
                                )
                                browser.apply(updated)
                            }
                        }
                    }
                    Section("年份") {
                        menuToggle("全部年份", selected: query.year == nil) {
                            browser.apply(MacCatalogLogic.applyingYear(nil, to: query))
                        }
                        Menu {
                            menuToggle("全部年份", selected: query.year == nil) {
                                browser.apply(MacCatalogLogic.applyingYear(nil, to: query))
                            }
                            ForEach(yearGroups) { group in
                                Section(group.title) {
                                    ForEach(group.years, id: \.self) { year in
                                        menuToggle("\(year) 年", selected: query.year == year) {
                                            browser.apply(MacCatalogLogic.applyingYear(year, to: query))
                                        }
                                    }
                                }
                            }
                        } label: {
                            Text(query.year.map { "\($0) 年" } ?? "选择年份")
                        }
                    }
                } label: {
                    filterChipLabel(timeState.title, symbol: "calendar", active: timeState.active)
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityIdentifier("catalog-chip-time")

                Menu {
                    Toggle(
                        "全部形式",
                        isOn: Binding(
                            get: { query.form == nil },
                            set: { _ in
                                var updated = query
                                updated.form = nil
                                browser.apply(updated)
                            }
                        )
                    )
                    Divider()
                    ForEach(CatalogLibraryForm.allCases, id: \.self) { form in
                        Toggle(
                            form.title,
                            isOn: Binding(
                                get: { query.form == form },
                                set: { _ in
                                    var updated = query
                                    updated.form = form
                                    browser.apply(updated)
                                }
                            )
                        )
                    }
                } label: {
                    filterChipLabel(formState.title, symbol: "tv", active: formState.active)
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityIdentifier("catalog-chip-form")

                Menu {
                    Section("最低评分") {
                        ForEach(ratings, id: \.title) { option in
                            menuToggle(option.title, selected: query.minimumRating == option.value) {
                                var updated = query
                                updated.minimumRating = option.value
                                browser.apply(updated)
                            }
                        }
                    }
                    Section("最少评分人数") {
                        ForEach(voteOptions, id: \.title) { option in
                            menuToggle(option.title, selected: query.minimumVotes == option.value) {
                                var updated = query
                                updated.minimumVotes = option.value
                                browser.apply(updated)
                            }
                        }
                    }
                    Divider()
                    Toggle(
                        "隐藏已追番",
                        isOn: Binding(
                            get: { browser.query.excludeFollowed },
                            set: { value in
                                var updated = browser.query
                                updated.excludeFollowed = value
                                browser.apply(updated)
                            }
                        )
                    )
                } label: {
                    filterChipLabel(qualityState.title, symbol: "star", active: qualityState.active)
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityIdentifier("catalog-chip-quality")

                if query.hasConditions {
                    Button {
                        browser.apply(.initial)
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.counterclockwise")
                                .font(.caption.weight(.semibold))
                            Text("重置")
                                .font(.callout.weight(.medium))
                        }
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(pillInactiveFill, in: Capsule())
                        .overlay {
                            Capsule().strokeBorder(pillBorderColor(active: false), lineWidth: 0.75)
                        }
                    }
                    .buttonStyle(.plain)
                    .help("重置全部筛选条件")
                    .accessibilityIdentifier("catalog-chip-reset")
                }
            }
            .padding(.vertical, 2)
        }
    }

    private func menuToggle(_ title: String, selected: Bool,
                            action: @escaping () -> Void) -> some View {
        Toggle(title, isOn: Binding(get: { selected }, set: { _ in action() }))
    }

    private var pillActiveBackground: Color {
        scheme == .dark ? Color.white : Color(red: 0.11, green: 0.12, blue: 0.15)
    }

    private var pillActiveForeground: Color {
        scheme == .dark ? Color.black : Color.white
    }

    private var pillInactiveFill: Color {
        if reduceTransparency {
            return scheme == .dark ? Color(white: 0.16) : Color(white: 0.90)
        }
        return scheme == .dark ? Color.white.opacity(0.09) : Color.white.opacity(0.72)
    }

    private func pillBorderColor(active: Bool) -> Color {
        if active { return .clear }
        return scheme == .dark ? Color.white.opacity(0.14) : Color.black.opacity(0.08)
    }

    private func filterChipLabel(_ title: String, symbol: String? = nil, active: Bool) -> some View {
        HStack(spacing: 5) {
            if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: 10.5, weight: .semibold))
                    .opacity(active ? 0.92 : 0.68)
            }
            Text(title)
                .font(.callout.weight(active ? .semibold : .medium))
                .lineLimit(1)
            Image(systemName: "chevron.down")
                .font(.system(size: 9.5, weight: .bold))
                .opacity(0.72)
        }
        .foregroundStyle(active ? pillActiveForeground : .primary)
        .padding(.horizontal, 12.5)
        .padding(.vertical, 6.5)
        .background(active ? pillActiveBackground : pillInactiveFill, in: Capsule())
        .overlay {
            Capsule().strokeBorder(pillBorderColor(active: active), lineWidth: 0.75)
        }
    }

    private func noticeBanner(_ text: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "info.circle.fill")
                .font(.caption)
                .foregroundStyle(DokiTheme.accent)
            Text(text)
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(pillInactiveFill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(pillBorderColor(active: false), lineWidth: 0.75)
        }
    }

    // MARK: - Main Content Area

    @ViewBuilder
    private func contentArea(metrics: (columns: Int, width: CGFloat, height: CGFloat)) -> some View {
        if !browser.subjects.isEmpty {
            if listMode {
                richListView
                    .accessibilityIdentifier("catalog-grid")
            } else {
                posterGridView(metrics: metrics)
                    .accessibilityIdentifier("catalog-grid")
            }
            footerView(metrics: metrics)
        } else if browser.isLoading {
            skeletonLoadingView(metrics: metrics)
        } else if browser.didCancel {
            ContentUnavailableView {
                Label("已取消加载", systemImage: "xmark.circle")
            } description: {
                Text("你可以随时重新加载番剧库目录。")
            } actions: {
                Button("重新加载") {
                    browser.reload()
                }
                .buttonStyle(.borderedProminent)
            }
            .frame(maxWidth: .infinity, minHeight: 320)
            .accessibilityIdentifier("browse-cancelled")
        } else {
            VStack(spacing: 14) {
                SharedBrowseStateView(
                    isLoading: false,
                    error: browser.error ?? browser.pageError,
                    isEmpty: true,
                    emptyTitle: "暂无匹配番剧",
                    emptySystemImage: "square.grid.2x2",
                    emptyDescription: "当前筛选条件下没有结果，试试放宽年份、评分或题材。",
                    retry: { browser.retry() }
                )
                if browser.error == nil, browser.query.hasConditions {
                    Button("重置筛选条件") {
                        browser.apply(.initial)
                    }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("catalog-empty-reset")
                }
                if browser.error == nil, browser.pageError == nil,
                   browser.didLoad, browser.hasMore, !browser.isLoadingMore {
                    Button("继续加载") {
                        browser.loadMore()
                    }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("catalog-empty-continue")
                }
            }
            .frame(maxWidth: .infinity, minHeight: 300)
        }
    }

    @ViewBuilder
    private func posterGridView(metrics: (columns: Int, width: CGFloat, height: CGFloat)) -> some View {
        let subjects = GridRowAlignment.visibleItems(
            browser.subjects,
            columns: metrics.columns,
            hasMore: browser.hasMore
        )
        let rows = MacGridRows.chunk(subjects, columns: metrics.columns)
        let nearEndIDs = GridRowAlignment.nearEndIDs(in: subjects, columns: metrics.columns, preloadRows: 2)
        ForEach(rows) { row in
            HStack(alignment: .top, spacing: 18) {
                ForEach(row.items) { subject in
                    MacCatalogCleanPosterCard(
                        subject: subject,
                        width: metrics.width,
                        height: metrics.height,
                        model: model,
                        isFollowed: isFollowed(subject),
                        followBadgeTitle: explicitFollowBadgeTitle(for: subject),
                        isInspected: showInspector && inspectedSubject?.id == subject.id,
                        onInspect: { openInspector(for: subject) }
                    )
                }
                Spacer(minLength: 0)
            }
            .padding(.bottom, 6)
            .onAppear {
                if let last = row.items.last, nearEndIDs.contains(last.id) {
                    browser.nearing("catalog-\(last.id)")
                }
            }
        }
    }

    @ViewBuilder
    private var richListView: some View {
        let colCount = MacCatalogLogic.listColumns(for: effectiveWidth)
        let subjects = GridRowAlignment.visibleItems(
            browser.subjects,
            columns: colCount,
            hasMore: browser.hasMore
        )
        let rows = MacGridRows.chunk(subjects, columns: colCount)
        let nearEndIDs = GridRowAlignment.nearEndIDs(in: subjects, columns: colCount, preloadRows: 2)
        ForEach(rows) { row in
            HStack(alignment: .top, spacing: 16) {
                ForEach(row.items) { subject in
                    MacCatalogRichCard(
                        subject: subject,
                        model: model,
                        followBadgeTitle: explicitFollowBadgeTitle(for: subject),
                        synopsis: MacCatalogLogic.normalizedSynopsis(model.displaySynopsis(for: subject))
                    )
                }
                if row.items.count < colCount {
                    ForEach(0..<(colCount - row.items.count), id: \.self) { _ in
                        Color.clear.frame(maxWidth: .infinity)
                    }
                }
            }
            .onAppear {
                if let last = row.items.last, nearEndIDs.contains(last.id) {
                    browser.nearing("catalog-\(last.id)")
                }
            }
        }
    }

    private func skeletonLoadingView(metrics: (columns: Int, width: CGFloat, height: CGFloat)) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 10) {
                ProgressView()
                    .controlSize(.small)
                Text("正在加载番剧库…")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("取消") {
                    browser.cancelFirstLoad()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .accessibilityIdentifier("catalog-cancel-load")
            }

            if listMode {
                let colCount = MacCatalogLogic.listColumns(for: effectiveWidth)
                let gridColumns = Array(repeating: GridItem(.flexible(), spacing: 16), count: colCount)
                LazyVGrid(columns: gridColumns, spacing: 16) {
                    ForEach(0..<(colCount * 4), id: \.self) { _ in
                        MacCatalogSkeletonRichCard()
                    }
                }
            } else {
                let gridColumns = Array(repeating: GridItem(.flexible(), spacing: 18), count: metrics.columns)
                LazyVGrid(columns: gridColumns, spacing: 24) {
                    ForEach(0..<(metrics.columns * 2), id: \.self) { _ in
                        VStack(alignment: .leading, spacing: 7) {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(skeletonFill)
                                .frame(width: metrics.width, height: metrics.height)
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(skeletonFill)
                                .frame(width: metrics.width * 0.78, height: 14)
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(skeletonFill.opacity(0.7))
                                .frame(width: metrics.width * 0.48, height: 11)
                        }
                    }
                }
            }
        }
        .accessibilityIdentifier("browse-loading")
    }

    private var skeletonFill: Color {
        scheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.06)
    }

    @ViewBuilder
    private func footerView(metrics: (columns: Int, width: CGFloat, height: CGFloat)) -> some View {
        if browser.isLoadingMore {
            VStack(alignment: .leading, spacing: 12) {
                if listMode {
                    MacRichCardSkeletonRow(columns: MacCatalogLogic.listColumns(for: effectiveWidth))
                } else {
                    MacPosterSkeletonRow(
                        columns: metrics.columns,
                        cardWidth: metrics.width,
                        cardHeight: metrics.height
                    )
                }
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text("正在加载更多…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
            }
        } else if let pageError = browser.pageError {
            HStack {
                Button {
                    browser.retry()
                } label: {
                    Label("加载更多失败，点击重试 · \(pageError)", systemImage: "arrow.clockwise")
                        .font(.caption.weight(.medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
        } else if !browser.hasMore {
            VStack(spacing: 8) {
                Divider()
                    .opacity(0.5)
                Text(browser.endReason?.notice ?? "已显示全部 \(browser.subjects.count) 部符合条件的番剧")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 12)
            .padding(.bottom, 6)
        }
    }
}

// MARK: - Ambient Backdrop

struct MacCatalogAmbientBackdrop: View {
    let subject: Subject?

    var body: some View {
        MacAmbientHeaderBackdrop(
            subject: subject,
            preferBackdrop: false,
            bloomHeight: 260,
            lightStrength: 0.14,
            darkStrength: 0.34
        )
    }
}

// MARK: - 映匣-style Rich Subject Card

struct MacCatalogRichCard: View {
    let subject: Subject
    let model: AppModel
    var followBadgeTitle: String? = nil
    var synopsis: String? = nil

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @State private var hovering = false

    private var cardSurface: Color {
        MacDesignTokens.surface1(for: scheme, reduceTransparency: reduceTransparency)
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        let metadata = MacCatalogLogic.metadataLine(for: subject)
        let resolvedSynopsis = synopsis ?? MacCatalogLogic.normalizedSynopsis(model.displaySynopsis(for: subject))

        ZStack(alignment: .bottomTrailing) {
            Button {
                model.pushMacSubject(subject.id)
            } label: {
                HStack(alignment: .center, spacing: 14) {
                    DokiArtworkView(
                        assetName: subject.posterAsset,
                        title: subject.title,
                        accentHex: subject.accentHex,
                        remoteURL: subject.preferredCardPosterURL,
                        retainWhileLoading: true,
                        pixelLimit: MacDesignTokens.cardPosterPixelLimit,
                        animateTransition: true
                    )
                    .scaleEffect(hovering && !reduceMotion ? 1.035 : 1.0)
                    .frame(width: 84, height: 126)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(MacDiscoverPalette.cardStroke(for: scheme, hovering: false), lineWidth: 0.5)
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .center, spacing: 8) {
                            Text(subject.title)
                                .font(.headline.weight(.semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                                .multilineTextAlignment(.leading)

                            Spacer(minLength: 4)

                            if let followBadgeTitle {
                                Text(followBadgeTitle)
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(DokiTheme.accent)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2.5)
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
                            } else if let resolvedSynopsis {
                                Text(resolvedSynopsis)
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
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: 150, alignment: .leading)
                .background(cardSurface, in: shape)
                .overlay {
                    shape.strokeBorder(
                        MacDiscoverPalette.cardStroke(for: scheme, hovering: hovering),
                        lineWidth: hovering ? 1.2 : 0.75
                    )
                }
                .contentShape(shape)
            }
            .buttonStyle(MacCardTapButtonStyle(pressedScale: 0.985))

            if hovering {
                let playIntent = model.externalPlayIntent(for: subject)
                if playIntent.isPlayable {
                    Button {
                        model.playSubjectExternally(subject)
                    } label: {
                        Image(systemName: "play.fill")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(.black)
                            .frame(width: 30, height: 30)
                            .background(Color.white.opacity(0.95), in: Circle())
                            .shadow(color: .black.opacity(0.28), radius: 6, y: 2)
                    }
                    .buttonStyle(MacCardTapButtonStyle(pressedScale: 0.90))
                    .help(playIntent.helpText)
                    .padding(12)
                    .transition(.opacity.combined(with: .scale(scale: 0.86)))
                }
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

private struct MacCatalogSkeletonRichCard: View {
    @Environment(\.colorScheme) private var scheme

    private var fill: Color {
        scheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.06)
    }

    var body: some View {
        HStack(spacing: 14) {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(fill)
                .frame(width: 84, height: 126)
            VStack(alignment: .leading, spacing: 10) {
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(fill)
                    .frame(width: 180, height: 16)
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(fill.opacity(0.75))
                    .frame(width: 120, height: 12)
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(fill.opacity(0.6))
                    .frame(maxWidth: .infinity)
                    .frame(height: 12)
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(fill.opacity(0.6))
                    .frame(width: 210, height: 12)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxWidth: .infinity, minHeight: 150, alignment: .leading)
        .background(
            scheme == .dark ? Color.white.opacity(0.04) : Color.white.opacity(0.55),
            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
        )
        .macSkeletonPulse()
    }
}
