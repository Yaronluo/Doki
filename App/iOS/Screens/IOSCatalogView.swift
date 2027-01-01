#if os(iOS)
import SwiftUI
import DokiCore
import DokiUI
import DokiAppCore

enum IOSCatalogLogic {
    static func sortChip(for sort: CatalogLibrarySort) -> (title: String, active: Bool) {
        switch sort {
        case .heat:
            return ("热度", false)
        case .score, .latest:
            return (sort.title, true)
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
                return (String(format: "%.1f+", minimumRating), true)
            }
            if let minimumVotes, minimumVotes > 0 {
                return ("\(minimumVotes)评+", true)
            }
            return ("隐藏已追", true)
        }
        return ("口碑·\(count)", true)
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

    /// Groups descending year options into descending decades for the native
    /// year submenu, so the 1950–current+2 range stays navigable.
    static func yearGroups(from years: [Int]) -> [CatalogLibraryYearGroup] {
        CatalogLibraryYears.groups(years)
    }

    static func starSymbol(forRating rating: Double, at index: Int) -> String {
        IOSRichCardHelpers.starSymbol(forRating: rating, at: index)
    }

    static func listMetadataLine(for subject: Subject) -> String {
        IOSRichCardHelpers.metadataLine(for: subject)
    }

    @MainActor
    static func normalizedSynopsis(_ raw: String) -> String? {
        IOSSubjectDetailView.normalizedSynopsis(raw)
    }
}

struct IOSCatalogView: View {
    @Bindable var model: AppModel
    var zoomNamespace: Namespace.ID
    var zoomCoordinator: IOSZoomCoordinator
    var onOpenAIChat: (() -> Void)? = nil

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiPureBlackDark) private var pureBlack
    @Environment(\.dokiReduceTransparency) private var reduceTransparency

    @State private var listMode = false
    @AppStorage("doki.ios.catalog.twoColumnGrid") private var twoColumnGrid = false

    private var browser: CatalogLibraryModel { model.catalogBrowser }

    private var gridColumnCount: Int {
        twoColumnGrid ? 2 : IOSMetrics.gridColumns
    }

    private var gridCardWidth: CGFloat {
        twoColumnGrid ? 174 : IOSMetrics.gridCardWidth
    }

    private var gridCardHeight: CGFloat {
        (gridCardWidth * 1.5).rounded()
    }

    private var currentYear: Int {
        Calendar.current.component(.year, from: .now)
    }

    private var yearOptions: [Int] {
        CatalogLibraryYears.options(currentYear: currentYear)
    }

    private var yearGroups: [CatalogLibraryYearGroup] {
        IOSCatalogLogic.yearGroups(from: yearOptions)
    }

    private var listCardSurface: Color {
        if reduceTransparency {
            return IOSPalette.surface(for: scheme)
        }
        return scheme == .dark ? Color.white.opacity(0.065) : Color.white.opacity(0.76)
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
        ZStack(alignment: .top) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    filterChipStrip
                        .padding(.horizontal, -IOSMetrics.horizontalPadding)

                    if let notice = browser.refreshNotice ?? browser.notice, !notice.isEmpty {
                        noticeBanner(notice)
                    }

                    if !browser.subjects.isEmpty {
                        if listMode {
                            catalogListView
                        } else {
                            IOSPosterGrid(
                                subjects: browser.subjects,
                                columns: gridColumnCount,
                                cardWidth: gridCardWidth,
                                cardHeight: gridCardHeight,
                                posterRadius: twoColumnGrid ? 12 : 10,
                                model: model,
                                ratingMeta: { subject in
                                    var tailParts: [String] = []
                                    if subject.year > 0 { tailParts.append(String(subject.year)) }
                                    if twoColumnGrid, let genre = subject.genres.first, !genre.isEmpty {
                                        tailParts.append(genre)
                                    }
                                    return (
                                        score: subject.rating,
                                        tail: tailParts.isEmpty ? nil : tailParts.joined(separator: " · ")
                                    )
                                },
                                topTrailingDotColor: { subject in
                                    isFollowed(subject) ? IOSPalette.accent : nil
                                },
                                topTrailingBadge: { subject in
                                    guard !isFollowed(subject) else { return nil }
                                    return explicitFollowBadgeTitle(for: subject)
                                },
                                sourcePrefix: "catalog",
                                zoomNamespace: zoomNamespace,
                                zoomCoordinator: zoomCoordinator,
                                tracksScrollPosition: false,
                                hasMore: browser.hasMore,
                                showsLoadingSkeletonRow: browser.isLoadingMore,
                                onNearEnd: {
                                    if let last = browser.subjects.last {
                                        browser.nearing("catalog-\(last.id)")
                                    }
                                }
                            )
                            .accessibilityIdentifier("catalog-grid")
                        }

                        if browser.isLoadingMore {
                            ProgressView()
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                        } else if let pageError = browser.pageError {
                            Button {
                                browser.retry()
                            } label: {
                                Label("加载更多失败，点击重试 · \(pageError)", systemImage: "arrow.clockwise")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 8)
                                    .iosDetailGlassSurface(
                                        in: Capsule(),
                                        reduceTransparency: reduceTransparency,
                                        scheme: scheme
                                    )
                            }
                            .buttonStyle(.plain)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                        }
                    } else {
                        VStack(spacing: 12) {
                            SharedBrowseStateView(
                                isLoading: browser.isLoading,
                                error: browser.error ?? browser.pageError,
                                isEmpty: browser.subjects.isEmpty,
                                emptyTitle: "暂无条目",
                                emptySystemImage: "square.grid.2x2",
                                emptyDescription: "调整筛选条件后再试。",
                                retry: { browser.retry() }
                            )

                            if !browser.isLoading, browser.error == nil, browser.query.hasConditions {
                                Button("重置筛选") {
                                    browser.apply(.initial)
                                }
                                .font(.subheadline.weight(.semibold))
                                .padding(.horizontal, 18)
                                .padding(.vertical, 9)
                                .background(IOSPalette.primaryCTABackground(for: scheme), in: Capsule())
                                .foregroundStyle(IOSPalette.primaryCTAForeground(for: scheme))
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("catalog-empty-reset")
                            }

                            if !browser.isLoading, !browser.isLoadingMore, browser.error == nil,
                               browser.pageError == nil, browser.didLoad, browser.hasMore {
                                Button("继续加载") {
                                    browser.loadMore()
                                }
                                .font(.subheadline.weight(.semibold))
                                .padding(.horizontal, 18)
                                .padding(.vertical, 9)
                                .background(IOSPalette.secondaryCTABackground(for: scheme), in: Capsule())
                                .foregroundStyle(.primary)
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("catalog-empty-continue")
                            }
                        }
                    }
                }
                .padding(.horizontal, IOSMetrics.horizontalPadding)
                .padding(.top, 2)
                .padding(.bottom, 96)
            }
            .scrollIndicators(.hidden)
        }
        .background(alignment: .top) {
            ZStack(alignment: .top) {
                IOSPalette.background(for: scheme, pureBlack: pureBlack).ignoresSafeArea()
                IOSCatalogAmbientWash(subject: browser.subjects.first)
            }
        }
        .navigationTitle("片库")
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            if let onOpenAIChat {
                ToolbarItem(placement: .topBarTrailing) {
                    IOSAIToolbarButton(
                        persona: model.ai.activePersona,
                        isStreaming: model.ai.isStreaming,
                        accessibilityLabel: "问 \(model.ai.activePersona.name)",
                        accessibilityIdentifier: "ios-catalog-open-ai",
                        action: onOpenAIChat
                    )
                }
                .sharedBackgroundVisibility(.hidden)

                ToolbarSpacer(.fixed, placement: .topBarTrailing)
            }

            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    listMode.toggle()
                } label: {
                    Image(systemName: listMode ? "square.grid.2x2" : "list.bullet.below.rectangle")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.primary)
                }
                .accessibilityIdentifier("catalog-mode-toggle")
                .accessibilityLabel(listMode ? "切换海报网格" : "切换卡片列表")

                Menu {
                    if !listMode {
                        Picker("海报密度", selection: $twoColumnGrid) {
                            Label("3 列标准", systemImage: "square.grid.3x3")
                                .tag(false)
                            Label("2 列大海报", systemImage: "square.grid.2x2")
                                .tag(true)
                        }
                        Divider()
                    }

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
                    Image(systemName: "ellipsis")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.primary)
                }
                .accessibilityIdentifier("catalog-more-menu")
                .accessibilityLabel("更多筛选选项")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("catalog-root")
        .onAppear {
            browser.setColumns(listMode ? 1 : gridColumnCount)
            browser.resume()
        }
        .onChange(of: listMode) { _, isList in
            browser.setColumns(isList ? 1 : gridColumnCount)
        }
        .onChange(of: twoColumnGrid) { _, _ in
            if !listMode {
                browser.setColumns(gridColumnCount)
            }
        }
        .onDisappear {
            browser.pause()
        }
    }

    // MARK: - Filter Chip Strip

    private var filterChipStrip: some View {
        let query = browser.query
        let sortState = IOSCatalogLogic.sortChip(for: query.sort)
        let formState = IOSCatalogLogic.formChip(for: query.form)
        let genreState = IOSCatalogLogic.genreChip(for: query.tag)
        let timeState = IOSCatalogLogic.timeChip(year: query.year, season: query.season)
        let qualityState = IOSCatalogLogic.qualityChip(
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
            IOSGlassGroupContainer(spacing: 7) {
                HStack(spacing: 7) {
                    Menu {
                        ForEach(query.availableSorts, id: \.self) { sort in
                            Button {
                                var updated = query
                                updated.sort = sort
                                browser.apply(updated)
                            } label: {
                                menuLabel(sort.title, selected: query.sort == sort)
                            }
                        }
                    } label: {
                        chipLabel(sortState.title, symbol: "arrow.up.arrow.down", active: sortState.active)
                    }
                    .accessibilityIdentifier("catalog-chip-sort")

                    Menu {
                        Button {
                            var updated = query
                            updated.form = nil
                            browser.apply(updated)
                        } label: {
                            menuLabel("全部形式", selected: query.form == nil)
                        }
                        ForEach(CatalogLibraryForm.allCases, id: \.self) { form in
                            Button {
                                var updated = query
                                updated.form = form
                                browser.apply(updated)
                            } label: {
                                menuLabel(form.title, selected: query.form == form)
                            }
                        }
                    } label: {
                        chipLabel(formState.title, symbol: "tv", active: formState.active)
                    }
                    .accessibilityIdentifier("catalog-chip-form")

                    Menu {
                        Button {
                            var updated = query
                            updated.tag = nil
                            browser.apply(updated)
                        } label: {
                            menuLabel("全部", selected: query.tag == nil)
                        }
                        Divider()
                        ForEach(SharedCatalogGenres.all, id: \.self) { genre in
                            Button {
                                var updated = query
                                updated.tag = query.tag == genre ? nil : genre
                                browser.apply(updated)
                            } label: {
                                menuLabel(genre, selected: query.tag == genre)
                            }
                        }
                    } label: {
                        chipLabel(genreState.title, symbol: "tag", active: genreState.active)
                    }
                    .accessibilityIdentifier("catalog-chip-genre")

                    Menu {
                        Section("番季") {
                            Button {
                                var updated = query
                                updated.season = nil
                                browser.apply(updated)
                            } label: {
                                menuLabel("全部季度", selected: query.season == nil)
                            }
                            ForEach(CatalogLibrarySeason.allCases, id: \.self) { season in
                                Button {
                                    let updated = IOSCatalogLogic.applyingSeason(
                                        season,
                                        to: query,
                                        defaultYear: currentYear
                                    )
                                    browser.apply(updated)
                                } label: {
                                    menuLabel(
                                        IOSCatalogLogic.seasonChipLabel(season),
                                        selected: query.season == season
                                    )
                                }
                            }
                        }
                        Section("年份") {
                            Button {
                                let updated = IOSCatalogLogic.applyingYear(nil, to: query)
                                browser.apply(updated)
                            } label: {
                                menuLabel("全部年份", selected: query.year == nil)
                            }
                            Menu {
                                Button {
                                    let updated = IOSCatalogLogic.applyingYear(nil, to: query)
                                    browser.apply(updated)
                                } label: {
                                    menuLabel("全部年份", selected: query.year == nil)
                                }
                                ForEach(yearGroups) { group in
                                    Section(group.title) {
                                        ForEach(group.years, id: \.self) { year in
                                            Button {
                                                let updated = IOSCatalogLogic.applyingYear(
                                                    query.year == year ? nil : year,
                                                    to: query
                                                )
                                                browser.apply(updated)
                                            } label: {
                                                menuLabel(String(year), selected: query.year == year)
                                            }
                                        }
                                    }
                                }
                            } label: {
                                Text(query.year.map { "\($0) 年" } ?? "选择年份")
                            }
                        }
                    } label: {
                        chipLabel(timeState.title, symbol: "calendar", active: timeState.active)
                    }
                    .accessibilityIdentifier("catalog-chip-time")

                    Menu {
                        Section("最低评分") {
                            ForEach(ratings, id: \.title) { option in
                                Button {
                                    var updated = query
                                    updated.minimumRating = option.value
                                    browser.apply(updated)
                                } label: {
                                    menuLabel(option.title, selected: query.minimumRating == option.value)
                                }
                            }
                        }
                        Section("最少评分人数") {
                            ForEach(voteOptions, id: \.title) { option in
                                Button {
                                    var updated = query
                                    updated.minimumVotes = option.value
                                    browser.apply(updated)
                                } label: {
                                    menuLabel(option.title, selected: query.minimumVotes == option.value)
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
                        chipLabel(qualityState.title, symbol: "star", active: qualityState.active)
                    }
                    .accessibilityIdentifier("catalog-chip-quality")

                    if query.hasConditions {
                        Button {
                            browser.apply(.initial)
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(.primary)
                                .frame(width: 36, height: 36)
                                .iosDetailGlassSurface(
                                    in: Circle(),
                                    reduceTransparency: reduceTransparency,
                                    scheme: scheme
                                )
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("重置筛选")
                        .accessibilityIdentifier("catalog-reset-filters")
                    }
                }
                .padding(.horizontal, IOSMetrics.horizontalPadding)
                .padding(.vertical, 6)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("catalog-filter-strip")
            }
        }
        .scrollClipDisabled()
    }

    private func chipLabel(_ title: String, symbol: String? = nil, active: Bool) -> some View {
        HStack(spacing: 3.5) {
            if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: 9.5, weight: .semibold))
                    .opacity(active ? 0.92 : 0.70)
            }
            Text(title)
                .font(.footnote.weight(.semibold))
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
            Image(systemName: "chevron.down")
                .font(.system(size: 9, weight: .bold))
                .opacity(0.74)
        }
        .padding(.horizontal, 10)
        .frame(height: 34)
        .fixedSize(horizontal: true, vertical: false)
        .foregroundStyle(active ? IOSPalette.primaryCTAForeground(for: scheme) : .primary)
        .modifier(
            CatalogChipSurfaceModifier(
                highlighted: active,
                reduceTransparency: reduceTransparency,
                scheme: scheme
            )
        )
        .contentShape(Capsule())
    }

    @ViewBuilder
    private func menuLabel(_ title: String, selected: Bool) -> some View {
        if selected {
            Label(title, systemImage: "checkmark")
        } else {
            Text(title)
        }
    }

    // MARK: - List View

    private var catalogListView: some View {
        LazyVStack(spacing: 12) {
            ForEach(Array(browser.subjects.enumerated()), id: \.element.id) { index, subject in
                catalogListRow(subject)
                    .onAppear {
                        if index >= browser.subjects.count - 4 {
                            browser.nearing("catalog-\(subject.id)")
                        }
                    }
            }
        }
        .scrollTargetLayout()
        .accessibilityIdentifier("catalog-list")
    }

    private func catalogListRow(_ subject: Subject) -> some View {
        IOSRichSubjectCard(
            subject: subject,
            model: model,
            sourceID: "catalog-list-\(subject.id)",
            zoomNamespace: zoomNamespace,
            zoomCoordinator: zoomCoordinator,
            isFollowed: isFollowed(subject),
            followBadgeTitle: explicitFollowBadgeTitle(for: subject),
            synopsis: IOSCatalogLogic.normalizedSynopsis(model.displaySynopsis(for: subject)),
            titleLineLimit: 1
        )
    }

    private func noticeBanner(_ notice: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "info.circle")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            Text(notice)
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(listCardSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(IOSPalette.hairline(for: scheme), lineWidth: 0.5)
        }
    }
}

private struct IOSCatalogAmbientWash: View {
    let subject: Subject?
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiPureBlackDark) private var pureBlack
    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @State private var extractor = IOSPosterColorExtractor.shared

    var body: some View {
        let base = IOSPalette.background(for: scheme, pureBlack: pureBlack)
        let tint = reduceTransparency ? base : extractor.ambientColor(for: subject, scheme: scheme)
        ZStack(alignment: .top) {
            RadialGradient(
                colors: [
                    tint.opacity(scheme == .dark ? 0.34 : 0.22),
                    tint.opacity(scheme == .dark ? 0.12 : 0.08),
                    .clear
                ],
                center: UnitPoint(x: 0.5, y: 0.0),
                startRadius: 20,
                endRadius: 340
            )
            .frame(height: 340)
            .ignoresSafeArea(edges: .top)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.40), value: subject?.id)
        .task(id: subject?.id) {
            if let subject {
                await extractor.primeIfNeeded(for: subject)
            }
        }
    }
}

private struct CatalogChipSurfaceModifier: ViewModifier {
    let highlighted: Bool
    let reduceTransparency: Bool
    let scheme: ColorScheme

    func body(content: Content) -> some View {
        if highlighted {
            content.background(IOSPalette.primaryCTABackground(for: scheme), in: Capsule())
        } else {
            content.iosDetailGlassSurface(
                in: Capsule(),
                reduceTransparency: reduceTransparency,
                scheme: scheme
            )
        }
    }
}

#endif
