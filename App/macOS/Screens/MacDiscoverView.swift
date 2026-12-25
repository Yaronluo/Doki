import AppKit
import SwiftUI
import DokiCore
import DokiUI
import DokiAppCore

/// Flagship macOS Discover view: full-bleed cinema hero stage, unified transparent
/// toolbar transition, edge-to-edge horizontal shelves, Netflix-style TOP 10,
/// and desktop hover affordances tuned for both Light (primary) and Dark modes.
struct MacDiscoverView: View {
    @Bindable var model: AppModel
    var viewportSize: CGSize = CGSize(width: 1200, height: 780)
    var initialScrollTarget: DiscoverySectionID? = nil
    private var externalHeroStage: MacHeroStageState?

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiPureBlackDark) private var pureBlack
    @Environment(\.dokiReduceMotion) private var reduceMotion

    @State private var ownedHeroStage = MacHeroStageState()
    @State private var hasAppeared = false
    @State private var showRandomBox = false
    @State private var randomBoxPick: DiscoveryRandomPick?
    @State private var showLayoutEditor = false

    init(
        model: AppModel,
        viewportSize: CGSize = CGSize(width: 1200, height: 780),
        initialScrollTarget: DiscoverySectionID? = nil,
        heroStage: MacHeroStageState? = nil
    ) {
        self.model = model
        self.viewportSize = viewportSize
        self.initialScrollTarget = initialScrollTarget
        self.externalHeroStage = heroStage
    }

    private var heroStage: MacHeroStageState {
        externalHeroStage ?? ownedHeroStage
    }

    private var heroSubjects: [Subject] {
        model.discoverHeroSubjects
    }

    private var heroHeight: CGFloat {
        min(max(viewportSize.height * 0.58, 400), 510)
    }

    private var cardWidth: CGFloat {
        if viewportSize.width >= 1420 { return 160 }
        if viewportSize.width >= 1140 { return 152 }
        return 140
    }

    private var cardHeight: CGFloat {
        (cardWidth * 1.5).rounded()
    }

    private var continueWidth: CGFloat {
        viewportSize.width >= 1360 ? 284 : 268
    }

    private func sectionVisible(_ id: DiscoverySectionID) -> Bool {
        model.discoverySectionLayout.isVisible(id)
    }

    var body: some View {
        #if DEBUG
        if let target = resolvedDebugScrollTarget {
            ScrollViewReader { proxy in
                discoverContent
                    .onAppear { proxy.scrollTo(target, anchor: .top) }
            }
        } else {
            discoverContent
        }
        #else
        if let initialScrollTarget {
            ScrollViewReader { proxy in
                discoverContent
                    .onAppear { proxy.scrollTo(initialScrollTarget, anchor: .top) }
            }
        } else {
            discoverContent
        }
        #endif
    }

    #if DEBUG
    private var resolvedDebugScrollTarget: DiscoverySectionID? {
        if let initialScrollTarget { return initialScrollTarget }
        if model.usesFixtures, ProcessInfo.processInfo.arguments.contains("--demo-dark-horse-artwork") {
            return .darkHorses
        }
        return nil
    }
    #endif

    private var discoverContent: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 30) {
                heroSection

                continueWatchingSection

                if sectionVisible(.popularTopTen) {
                    popularSection
                        .id(DiscoverySectionID.popularTopTen)
                }
                if sectionVisible(.schedule) {
                    scheduleSection
                }
                if sectionVisible(.wishAlerts) {
                    wishAlertsSection
                }
                if sectionVisible(.darkHorses) {
                    darkHorsesSection
                        .id(DiscoverySectionID.darkHorses)
                }

                personalSection

                if sectionVisible(.editorialCollections) {
                    editorialCollectionsSection
                }
                if sectionVisible(.studios) {
                    studiosSection
                }
                if sectionVisible(.rankings) {
                    rankingsSection
                }
                if sectionVisible(.genres) {
                    genresSection
                }
                if sectionVisible(.creators) {
                    creatorsSection
                }
                if sectionVisible(.changeTaste) {
                    changeTasteSection
                }

                if !model.usesFixtures && model.curationLoading && model.discoverStudios.isEmpty && model.discoverCreators.isEmpty {
                    HStack(spacing: 10) {
                        ProgressView()
                            .controlSize(.small)
                        Text("正在加载更多策展栏目…")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 16)
                    .accessibilityIdentifier("discover-curation-loading")
                }
            }
            .padding(.bottom, 44)
        }
        .macPreserveScrollOffset()
        .dokiScrollActivity()
        .background {
            MacDiscoverThemeBackdrop(stage: heroStage, subjects: heroSubjects, model: model)
        }
        .macImmersiveScrollChrome(title: "发现", threshold: heroHeight - 92) { scrolled in
            if heroStage.isScrolledPastHero != scrolled {
                heroStage.isScrolledPastHero = scrolled
            }
        }
        .toolbar {
            ToolbarSpacer(.flexible)
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    randomBoxPick = model.pickDiscoveryRandomBox()
                    showRandomBox = true
                } label: {
                    Image(systemName: "dice")
                        .symbolEffect(.bounce, value: showRandomBox)
                }
                .help("手气不错 · 随机盲盒")
                .accessibilityLabel("手气不错 · 随机盲盒")
                .accessibilityIdentifier("discover-random-button")

                Button {
                    showLayoutEditor = true
                } label: {
                    Image(systemName: "slider.horizontal.3")
                }
                .help("自定义首页栏目")
                .accessibilityLabel("自定义首页栏目")
                .accessibilityIdentifier("discover-header-layout-button")
            }
        }
        .accessibilityIdentifier("discover-root")
        .task {
            if !hasAppeared {
                hasAppeared = true
                if model.usesFixtures { await model.refreshDiscoveryCuration() }
            }
        }
        .task(id: model.popularSubjects.isEmpty) {
            guard !model.usesFixtures, !model.popularSubjects.isEmpty else { return }
            await model.refreshDiscoveryCuration()
        }
        .sheet(isPresented: $showRandomBox) {
            SharedRandomBoxSheet(model: model, initialPick: randomBoxPick) { subject in
                model.discoverPath.append(.subject(subject.id))
            }
        }
        .sheet(isPresented: $showLayoutEditor) {
            SharedDiscoverLayoutSheet(model: model)
        }
    }

    @ViewBuilder
    private var heroSection: some View {
        if heroSubjects.isEmpty {
            if model.popularError == nil || model.isDiscoverFreshnessGating {
                let meltColor = DokiTheme.pageBackground(for: scheme, pureBlack: pureBlack)
                DokiCelHeroStage(isReady: false, failed: false, graceDuration: 0) {
                    Color.clear
                }
                .frame(maxWidth: .infinity)
                .frame(height: heroHeight)
                .overlay(alignment: .bottom) {
                    LinearGradient(
                        stops: [
                            .init(color: .clear, location: 0.0),
                            .init(color: meltColor.opacity(0.44), location: 0.38),
                            .init(color: meltColor.opacity(0.88), location: 0.72),
                            .init(color: meltColor, location: 1.0)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: 260)
                    .allowsHitTesting(false)
                }
                .accessibilityHidden(true)
            } else {
                Color.clear.frame(height: 64)
            }
        } else {
            MacHeroStage(
                model: model,
                stage: heroStage,
                subjects: heroSubjects,
                heroHeight: heroHeight,
                isModalPresented: showRandomBox || showLayoutEditor
            )
        }
    }

    @ViewBuilder
    private var continueWatchingSection: some View {
        let items = model.continueWatching
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                MacShelfHeader(title: "继续观看")
                MacHorizontalRail {
                    LazyHStack(alignment: .top, spacing: 14) {
                        ForEach(items) { item in
                            MacContinueStillCard(model: model, item: item, width: continueWidth) {
                                model.resume(item)
                            }
                        }
                    }
                    .padding(.vertical, 6)
                }
                .accessibilityIdentifier("discover-continue-shelf")
                .task(id: items.map(\.id)) { model.prepareContinueWatchingStills() }
            }
        }
    }

    @ViewBuilder
    private var popularSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            MacShelfHeader(
                title: "正在热播",
                badge: "TOP 10",
                titleAccessibilityID: "discover-popular-title"
            )

            let subjects = model.discoverPopularShelfSubjects
            if subjects.isEmpty {
                if model.popularError != nil {
                    SharedBrowseStateView(
                        isLoading: model.activeRefreshKeys.contains(where: { $0.contains("popular") }) || model.popularIsProvisional,
                        error: model.popularError,
                        isEmpty: true,
                        emptyTitle: "暂无热播",
                        emptySystemImage: "sparkles",
                        emptyDescription: "内容会在后台自动更新，请稍后再看。",
                        retry: { Task { await model.refreshResource(.popular, force: true) } }
                    )
                    .padding(.horizontal, MacDiscoverPalette.horizontalInset)
                    .accessibilityIdentifier("discover-popular-error")
                } else {
                    MacHorizontalRail {
                        HStack(spacing: 18) {
                            ForEach(0..<6, id: \.self) { _ in
                                DokiCelShimmerSurface()
                                    .frame(width: 140, height: 210)
                                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                    .overlay {
                                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                                            .strokeBorder(MacDesignTokens.hairline(for: scheme), lineWidth: 0.75)
                                    }
                            }
                        }
                        .padding(.vertical, 8)
                    }
                    .accessibilityIdentifier("discover-popular-loading")
                }
            } else {
                MacHorizontalRail {
                    LazyHStack(alignment: .top, spacing: 18) {
                        ForEach(Array(subjects.prefix(10).enumerated()), id: \.element.id) { index, subject in
                            MacTopTenCard(
                                rank: index + 1,
                                subject: subject,
                                model: model
                            ) {
                                MacHeroRankFill(stage: heroStage, subjects: heroSubjects)
                            }
                        }
                    }
                    .padding(.vertical, 8)
                }
                .accessibilityIdentifier("discover-popular-grid")
            }
        }
    }

    @ViewBuilder
    private var scheduleSection: some View {
        let schedule = model.discoverSchedule
        if !schedule.items.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                MacShelfHeader(title: schedule.title) {
                    Button {
                        model.selectedTab = .calendar
                    } label: {
                        MacShelfTrailingLabel(title: "完整周历")
                    }
                    .buttonStyle(.plain)
                }
                MacHorizontalRail {
                    LazyHStack(alignment: .top, spacing: 14) {
                        ForEach(schedule.items) { item in
                            SharedScheduleStripCard(item: item, width: 142, height: 213)
                        }
                    }
                    .padding(.vertical, 6)
                }
            }
            .accessibilityIdentifier("discover-schedule-section")
        }
    }

    @ViewBuilder
    private var wishAlertsSection: some View {
        let alerts = model.discoverWishAlerts
        if !alerts.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                MacShelfHeader(
                    title: "想看清单有动静",
                    badge: "\(alerts.count) 部可关注"
                )
                MacHorizontalRail {
                    LazyHStack(alignment: .top, spacing: 14) {
                        ForEach(alerts) { alert in
                            SharedWishAlertCard(alert: alert, width: 142, height: 213)
                        }
                    }
                    .padding(.vertical, 6)
                }
            }
            .accessibilityIdentifier("discover-wish-alerts-section")
        }
    }

    @ViewBuilder
    var darkHorsesSection: some View {
        let horses = model.discoverDarkHorses
        if !horses.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                MacShelfHeader(title: "本周口碑黑马") {
                    NavigationLink(value: AppRoute.discoveryDarkHorses) {
                        MacShelfTrailingLabel(title: "查看全部")
                    }
                    .buttonStyle(.plain)
                }
                MacHorizontalRail {
                    LazyHStack(alignment: .top, spacing: 16) {
                        ForEach(horses) { subject in
                            SharedDarkHorseCard(subject: subject, model: model)
                        }
                    }
                    .padding(.vertical, 6)
                }
            }
            .accessibilityIdentifier("discover-dark-horses-section")
        }
    }

    @ViewBuilder
    private var personalSection: some View {
        let visibleShelves = model.discoverPersonalShelves.filter { shelf in
            switch shelf.kind {
            case .seedForYou, .seedForYouB: return sectionVisible(.personalSeeds)
            case .seasonTaste, .season: return sectionVisible(.seasonForYou)
            case .forYouHighRated, .completed: return sectionVisible(.bingeComplete)
            default: return true
            }
        }
        if !visibleShelves.isEmpty {
            ForEach(visibleShelves) { shelf in
                let subjects = shelf.picks.compactMap {
                    model.subject(id: $0.subjectID) ?? model.catalogSubjects[$0.subjectID]
                }
                if !subjects.isEmpty {
                    let canSeeAll = model.personalShelfHasMore(shelf.kind)
                    VStack(alignment: .leading, spacing: 12) {
                        MacShelfHeader(title: shelf.title) {
                            if canSeeAll {
                                NavigationLink(value: AppRoute.discoveryShelf(shelf.id)) {
                                    MacShelfTrailingLabel(title: "查看全部")
                                }
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("shelf-more-\(shelf.id)")
                            }
                        }
                        MacHorizontalRail {
                            LazyHStack(alignment: .top, spacing: 14) {
                                ForEach(subjects) { subject in
                                    MacPosterCard(
                                        subject: subject,
                                        width: cardWidth,
                                        height: cardHeight,
                                        model: model
                                    )
                                }
                            }
                            .padding(.vertical, 6)
                        }
                        .accessibilityIdentifier("discover-shelf-\(shelf.id)")
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var editorialCollectionsSection: some View {
        let collections = model.discoverEditorialCollections
        if !collections.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                MacShelfHeader(title: "Doki 策展特辑") {
                    NavigationLink(value: AppRoute.discoveryAllCollections) {
                        MacShelfTrailingLabel(title: "全部特辑")
                    }
                    .buttonStyle(.plain)
                }
                let covers = DiscoveryCuration.distinctCollectionCovers(for: collections.map(\.subjects))
                MacHorizontalRail {
                    LazyHStack(alignment: .top, spacing: 16) {
                        ForEach(Array(collections.enumerated()), id: \.element.collection.id) { index, entry in
                            SharedEditorialCollectionCard(
                                collection: entry.collection,
                                subjects: entry.subjects,
                                coverSubject: covers[index],
                                model: model
                            )
                        }
                    }
                    .padding(.vertical, 6)
                }
            }
            .accessibilityIdentifier("discover-collections-section")
        }
    }

    @ViewBuilder
    private var studiosSection: some View {
        let studios = model.discoverStudios
        if !studios.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                MacShelfHeader(title: "名门动画厂牌")
                MacHorizontalRail {
                    LazyHStack(alignment: .top, spacing: 14) {
                        ForEach(studios, id: \.studio.id) { entry in
                            SharedStudioBrandCard(studio: entry.studio, subjects: entry.subjects)
                        }
                    }
                    .padding(.vertical, 6)
                }
            }
            .accessibilityIdentifier("discover-studios-section")
        }
    }

    @ViewBuilder
    private var rankingsSection: some View {
        let rankings = model.discoverRankings
        if !rankings.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                MacShelfHeader(title: "殿堂榜单")
                MacHorizontalRail {
                    LazyHStack(alignment: .top, spacing: 16) {
                        ForEach(rankings, id: \.ranking.id) { entry in
                            SharedRankingMosaicCard(ranking: entry.ranking, subjects: entry.subjects)
                        }
                    }
                    .padding(.vertical, 6)
                }
            }
            .accessibilityIdentifier("discover-rankings-section")
        }
    }

    @ViewBuilder
    private var genresSection: some View {
        let genres = model.discoverGenres
        if !genres.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                MacShelfHeader(title: "按题材与氛围探索")
                MacHorizontalRail {
                    LazyHStack(alignment: .top, spacing: 14) {
                        ForEach(genres, id: \.genre.id) { entry in
                            SharedGenreFanCard(genre: entry.genre, posters: entry.posters) {
                                model.openTagSearch(entry.genre.tag)
                            }
                        }
                    }
                    .padding(.vertical, 6)
                }
            }
            .accessibilityIdentifier("discover-genres-section")
        }
    }

    @ViewBuilder
    private var creatorsSection: some View {
        let creators = model.discoverCreators
        if !creators.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                MacShelfHeader(title: "焦点监督与声优")
                MacHorizontalRail {
                    LazyHStack(alignment: .top, spacing: 16) {
                        ForEach(creators, id: \.creator.personID) { entry in
                            SharedCreatorCircleCard(creator: entry.creator, avatarURL: entry.avatarURL)
                        }
                    }
                    .padding(.vertical, 6)
                }
            }
            .accessibilityIdentifier("discover-creators-section")
        }
    }

    @ViewBuilder
    private var changeTasteSection: some View {
        if let shelf = model.discoverChangeTasteShelf {
            let subjects = shelf.picks.compactMap {
                model.subject(id: $0.subjectID) ?? model.catalogSubjects[$0.subjectID]
            }
            if !subjects.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    MacShelfHeader(title: shelf.title) {
                        if model.personalShelfHasMore(shelf.kind) {
                            NavigationLink(value: AppRoute.discoveryShelf(shelf.id)) {
                                MacShelfTrailingLabel(title: "查看全部")
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("shelf-more-\(shelf.id)")
                        }
                    }
                    MacHorizontalRail {
                        LazyHStack(alignment: .top, spacing: 14) {
                            ForEach(subjects) { subject in
                                MacPosterCard(
                                    subject: subject,
                                    width: cardWidth,
                                    height: cardHeight,
                                    model: model
                                )
                            }
                        }
                        .padding(.vertical, 6)
                    }
                    .accessibilityIdentifier("discover-shelf-\(shelf.id)")
                }
            }
        }
    }
}

/// Discrete desktop Hero stage state observed ONLY by the full-page theme
/// backdrop, Hero artwork stage, page indicator, and TOP 10 rank fills so Hero
/// transitions never re-evaluate the 12 horizontal shelves.
@MainActor
@Observable
final class MacHeroStageState {
    var activeHeroID: String?
    var outgoingHeroID: String?
    var transitionSequence: Int = 0
    var transitionDirection: Int = 1
    var isScrolledPastHero: Bool = false

    func activeIndex(in subjects: [Subject]) -> Int {
        guard let activeHeroID,
              let idx = subjects.firstIndex(where: { $0.id == activeHeroID }) else {
            return 0
        }
        return idx
    }

    func activeSubject(in subjects: [Subject]) -> Subject? {
        guard !subjects.isEmpty else { return nil }
        return subjects[activeIndex(in: subjects)]
    }

    func outgoingSubject(in subjects: [Subject]) -> Subject? {
        guard let outgoingHeroID else { return nil }
        return subjects.first(where: { $0.id == outgoingHeroID })
    }

    func reconcile(with subjects: [Subject]) {
        guard !subjects.isEmpty else {
            activeHeroID = nil
            outgoingHeroID = nil
            return
        }
        if let activeHeroID, subjects.contains(where: { $0.id == activeHeroID }) {
            if let outgoingHeroID, !subjects.contains(where: { $0.id == outgoingHeroID }) {
                self.outgoingHeroID = nil
            }
            return
        }
        activeHeroID = subjects[0].id
        outgoingHeroID = nil
    }

    @discardableResult
    func select(targetIndex: Int, in subjects: [Subject], explicitDirection: Int? = nil) -> Bool {
        guard subjects.indices.contains(targetIndex) else { return false }
        let currentIndex = activeIndex(in: subjects)
        let currentID = subjects[currentIndex].id
        let targetID = subjects[targetIndex].id
        guard targetID != currentID else { return false }

        let dir: Int
        if let explicitDirection, explicitDirection != 0 {
            dir = explicitDirection > 0 ? 1 : -1
        } else {
            dir = targetIndex > currentIndex ? 1 : -1
        }

        outgoingHeroID = currentID
        activeHeroID = targetID
        transitionDirection = dir
        transitionSequence &+= 1
        return true
    }

    @discardableResult
    func step(by delta: Int, in subjects: [Subject]) -> Bool {
        let count = subjects.count
        guard count > 1, delta != 0 else { return false }
        let currentIndex = activeIndex(in: subjects)
        let wrapped = (((currentIndex + delta) % count) + count) % count
        return select(targetIndex: wrapped, in: subjects, explicitDirection: delta > 0 ? 1 : -1)
    }

    func finishTransition(sequence: Int) {
        guard transitionSequence == sequence else { return }
        outgoingHeroID = nil
    }
}

private struct MacHeroRankFill: View {
    let stage: MacHeroStageState
    let subjects: [Subject]
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiPureBlackDark) private var pureBlack

    var body: some View {
        let fillColor = MacDesignTokens.canvas(for: scheme, pureBlack: pureBlack)
        Rectangle()
            .fill(fillColor)
    }
}

private struct MacDiscoverThemeBackdrop: View {
    let stage: MacHeroStageState
    let subjects: [Subject]
    let model: AppModel
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiPureBlackDark) private var pureBlack
    @Environment(\.dokiReduceMotion) private var reduceMotion

    var body: some View {
        let active = stage.activeSubject(in: subjects)
        let wideURL = active.flatMap { model.wideArtworkState(for: $0).previewURL }
        MacAmbientHeaderBackdrop(
            subject: active,
            preferBackdrop: true,
            wideURL: wideURL,
            allowLegacyBackdrop: false,
            bloomHeight: 540,
            lightStrength: 0.16,
            darkStrength: 0.42
        )
    }
}

private struct MacHeroPageIndicator: View {
    let activeIndex: Int
    let subjects: [Subject]
    let ink: Color
    let progress: CGFloat
    let staticFull: Bool
    let onSelect: (Int) -> Void

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @State private var hoveredIndex: Int?

    var body: some View {
        let clampedProgress = staticFull ? 1.0 : min(max(progress, 0), 1)
        HStack(spacing: 6) {
            ForEach(Array(subjects.enumerated()), id: \.element.id) { idx, subject in
                let isActive = idx == activeIndex
                let isHovered = hoveredIndex == idx
                Button {
                    onSelect(idx)
                } label: {
                    Group {
                        if isActive {
                            ZStack(alignment: .leading) {
                                Capsule()
                                    .fill(ink.opacity(0.26))
                                    .frame(width: 34, height: 5.5)
                                Rectangle()
                                    .fill(ink)
                                    .frame(width: 34, height: 5.5)
                                    .scaleEffect(x: max(0.01, clampedProgress), y: 1, anchor: .leading)
                            }
                            .frame(width: 34, height: 5.5, alignment: .leading)
                            .clipShape(Capsule())
                        } else {
                            Capsule()
                                .fill(ink.opacity(isHovered ? 0.62 : 0.30))
                                .frame(width: isHovered ? 10 : 7, height: 5.5)
                        }
                    }
                    .padding(.vertical, 6)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { hovering in
                    if hovering {
                        hoveredIndex = idx
                    } else if hoveredIndex == idx {
                        hoveredIndex = nil
                    }
                }
                .help(subject.title)
                .accessibilityLabel("切换到 \(subject.title)")
                .accessibilityAddTraits(isActive ? .isSelected : [])
            }
        }
        .animation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.84), value: activeIndex)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: hoveredIndex)
        .padding(.horizontal, 10)
        .padding(.vertical, 2)
        .background(ink.opacity(scheme == .dark ? 0.16 : 0.08), in: Capsule())
        .overlay {
            Capsule().strokeBorder(ink.opacity(0.14), lineWidth: 0.5)
        }
        .padding(.trailing, 28)
        .padding(.bottom, 22)
    }
}

/// Desktop cinema Hero stage: dip-less backdrop dissolve with micro-parallax
/// settle, direct A-to-B theme/TOP 10 color sync, in-place staggered editorial
/// copy, pauseable 7.5s progress capsule, and trackpad/keyboard step control.
private struct MacHeroStage: View {
    @Bindable var model: AppModel
    @Bindable var stage: MacHeroStageState
    let subjects: [Subject]
    let heroHeight: CGFloat
    let isModalPresented: Bool

    private static let dwellDuration: TimeInterval = 7.5

    private struct DwellTaskKey: Hashable {
        let sequence: Int
        let canAdvance: Bool
        let count: Int
    }

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @Environment(\.dokiIsScrolling) private var isScrolling
    @Environment(\.controlActiveState) private var controlActiveState

    @State private var heroHovering = false
    @State private var progressFraction: CGFloat = 0
    @State private var remainingDwell: TimeInterval = MacHeroStage.dwellDuration
    @State private var segmentStartedAt: Date?
    @State private var trackedSequence: Int = -1

    private var canAutoAdvance: Bool {
        subjects.count > 1
            && !heroHovering
            && !stage.isScrolledPastHero
            && !isScrolling
            && !isModalPresented
            && model.discoverPath.isEmpty
            && model.playerRoute == nil
            && controlActiveState == .key
            && !reduceMotion
            && !model.usesFixtures
    }

    private func performSwitch(_ action: () -> Bool) {
        let animation: Animation = reduceMotion
            ? .easeInOut(duration: 0.20)
            : .timingCurve(0.22, 1.0, 0.36, 1.0, duration: 0.62)
        let changed = withAnimation(animation) {
            action()
        }
        if changed {
            let seq = stage.transitionSequence
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(reduceMotion ? 240 : 660))
                stage.finishTransition(sequence: seq)
            }
        }
    }

    private func selectHero(targetIndex: Int) {
        performSwitch {
            stage.select(targetIndex: targetIndex, in: subjects)
        }
    }

    private func stepHero(by delta: Int) {
        performSwitch {
            stage.step(by: delta, in: subjects)
        }
    }

    var body: some View {
        let ink: Color = scheme == .dark ? .white : Color(dokiHex: "111113")
        let active = stage.activeSubject(in: subjects)
        let activeIndex = stage.activeIndex(in: subjects)

        ZStack(alignment: .bottomTrailing) {
            MacHeroArtworkStage(
                model: model,
                stage: stage,
                subjects: subjects,
                heroHeight: heroHeight
            )

            if let active {
                ZStack(alignment: .bottomLeading) {
                    Button {
                        model.discoverPath.append(.subject(active.id))
                    } label: {
                        Color.clear
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(active.title)
                    .accessibilityHint("查看详情")
                    .accessibilityIdentifier("hero-detail-button")

                    MacHeroCopyStage(
                        model: model,
                        featured: active,
                        ink: ink,
                        scheme: scheme,
                        sequence: stage.transitionSequence,
                        direction: stage.transitionDirection,
                        onOpenDetail: { model.discoverPath.append(.subject(active.id)) }
                    )
                }
            }

            if subjects.count > 1 {
                MacHeroPageIndicator(
                    activeIndex: activeIndex,
                    subjects: subjects,
                    ink: ink,
                    progress: progressFraction,
                    staticFull: reduceMotion || model.usesFixtures,
                    onSelect: selectHero(targetIndex:)
                )
            }
        }
        .background {
            MacHeroInputMonitor(
                scrollEnabled: subjects.count > 1 && heroHovering && !stage.isScrolledPastHero && !isModalPresented && model.playerRoute == nil,
                allowArrowKeys: subjects.count > 1 && !stage.isScrolledPastHero && !isModalPresented && model.discoverPath.isEmpty && model.playerRoute == nil,
                onStep: stepHero(by:)
            )
        }
        .frame(maxWidth: .infinity)
        .frame(height: heroHeight)
        .clipped()
        .onHover { heroHovering = $0 }
        .onAppear {
            stage.reconcile(with: subjects)
            model.preheatHeroChapters(activeID: stage.activeSubject(in: subjects)?.id, lineup: subjects)
        }
        .onChange(of: subjects.map(\.id)) { _, _ in
            stage.reconcile(with: subjects)
            model.preheatHeroChapters(activeID: stage.activeSubject(in: subjects)?.id, lineup: subjects)
        }
        .onChange(of: active?.id) { _, newID in
            model.preheatHeroChapters(activeID: newID, lineup: subjects)
        }
        .task(id: DwellTaskKey(sequence: stage.transitionSequence, canAdvance: canAutoAdvance, count: subjects.count)) {
            if trackedSequence != stage.transitionSequence {
                trackedSequence = stage.transitionSequence
                remainingDwell = Self.dwellDuration
                segmentStartedAt = nil
                var tx = Transaction()
                tx.disablesAnimations = true
                withTransaction(tx) {
                    progressFraction = 0
                }
            }

            guard canAutoAdvance else {
                if let started = segmentStartedAt {
                    let elapsed = Date().timeIntervalSince(started)
                    remainingDwell = max(0.25, remainingDwell - elapsed)
                    segmentStartedAt = nil
                    let frozen = CGFloat(min(1, max(0, 1.0 - remainingDwell / Self.dwellDuration)))
                    var tx = Transaction()
                    tx.disablesAnimations = true
                    withTransaction(tx) {
                        progressFraction = frozen
                    }
                }
                return
            }

            try? await Task.sleep(for: .milliseconds(16))
            guard !Task.isCancelled else { return }

            segmentStartedAt = Date()
            withAnimation(.linear(duration: remainingDwell)) {
                progressFraction = 1.0
            }

            do {
                try await Task.sleep(for: .seconds(remainingDwell))
                try Task.checkCancellation()
            } catch {
                return
            }

            segmentStartedAt = nil
            remainingDwell = Self.dwellDuration
            stepHero(by: 1)
        }
        .accessibilityIdentifier("discover-hero-carousel")
    }
}

private struct MacHeroCopyExitModifier: ViewModifier {
    let offsetX: CGFloat
    let opacity: Double

    func body(content: Content) -> some View {
        content
            .offset(x: offsetX)
            .opacity(opacity)
    }
}

private struct MacHeroCopyStage: View {
    let model: AppModel
    let featured: Subject
    let ink: Color
    let scheme: ColorScheme
    let sequence: Int
    let direction: Int
    let onOpenDetail: () -> Void

    @Environment(\.dokiReduceMotion) private var reduceMotion

    var body: some View {
        let dir = CGFloat(direction >= 0 ? 1 : -1)
        let exitTransition: AnyTransition = .modifier(
            active: MacHeroCopyExitModifier(
                offsetX: reduceMotion ? 0 : -dir * 10,
                opacity: 0
            ),
            identity: MacHeroCopyExitModifier(
                offsetX: 0,
                opacity: 1
            )
        )

        ZStack(alignment: .bottomLeading) {
            MacHeroCopyContent(
                model: model,
                featured: featured,
                ink: ink,
                scheme: scheme,
                sequence: sequence,
                direction: direction,
                onOpenDetail: onOpenDetail
            )
            .id(sequence)
            .transition(.asymmetric(
                insertion: .identity,
                removal: exitTransition.animation(.easeIn(duration: 0.18))
            ))
        }
    }
}

private struct MacHeroCopyContent: View {
    let model: AppModel
    let featured: Subject
    let ink: Color
    let scheme: ColorScheme
    let sequence: Int
    let direction: Int
    let onOpenDetail: () -> Void

    @Environment(\.dokiReduceMotion) private var reduceMotion
    @State private var revealed: Bool

    init(
        model: AppModel,
        featured: Subject,
        ink: Color,
        scheme: ColorScheme,
        sequence: Int,
        direction: Int,
        onOpenDetail: @escaping () -> Void
    ) {
        self.model = model
        self.featured = featured
        self.ink = ink
        self.scheme = scheme
        self.sequence = sequence
        self.direction = direction
        self.onOpenDetail = onOpenDetail
        _revealed = State(initialValue: sequence == 0)
    }

    var body: some View {
        let dir = CGFloat(direction >= 0 ? 1 : -1)
        let beat1Animation: Animation = reduceMotion
            ? .easeInOut(duration: 0.20)
            : .timingCurve(0.22, 1.0, 0.36, 1.0, duration: 0.38).delay(0.08)
        let beat2Animation: Animation = reduceMotion
            ? .easeInOut(duration: 0.20)
            : .timingCurve(0.22, 1.0, 0.36, 1.0, duration: 0.40).delay(0.14)
        let playIntent = model.externalPlayIntent(for: featured)
        let hasCollection = model.hasCollection(for: featured)
        let followTitle = hasCollection ? model.resolvedFollowState(for: featured.id).title : "追番"

        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 9) {
                if let badge = model.discoverHeroBadge(for: featured.id) {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(MacDesignTokens.accent(for: scheme))
                            .frame(width: 6, height: 6)
                        Text(badge)
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.primary)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(
                        scheme == .dark ? Color(white: 0.12).opacity(0.84) : Color.white.opacity(0.88),
                        in: Capsule()
                    )
                    .overlay(Capsule().strokeBorder(MacDesignTokens.hairline(for: scheme), lineWidth: 0.6))
                }

                DokiTitleArtwork(
                    subject: featured,
                    width: 360,
                    height: 76,
                    resolutionGraceMilliseconds: 0,
                    alignment: .bottomLeading,
                    fallbackFontSize: 36,
                    fallbackFontWeight: .heavy,
                    fallbackColor: ink
                )
            }
            .opacity(revealed ? 1 : 0)
            .offset(
                x: revealed ? 0 : (reduceMotion ? 0 : dir * 14),
                y: revealed ? 0 : (reduceMotion ? 0 : 4)
            )
            .animation(beat1Animation, value: revealed)

            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 10) {
                    if let rating = featured.rating, rating > 0 {
                        Label(String(format: "%.1f", rating), systemImage: "star.fill")
                            .foregroundStyle(MacDesignTokens.rating(for: scheme))
                    }
                    if featured.year > 0 {
                        Text(String(featured.year))
                    }
                    if featured.totalEpisodes > 0 {
                        Text("全 \(featured.totalEpisodes) 话")
                    }
                    if !featured.genres.isEmpty {
                        Text(featured.genres.prefix(3).joined(separator: " · "))
                    }
                }
                .font(.subheadline.weight(.medium).monospacedDigit())
                .foregroundStyle(ink.opacity(0.86))
                .shadow(color: scheme == .dark ? .black.opacity(0.35) : .clear, radius: 3, y: 1)

                Group {
                    if model.isSynopsisResolving(for: featured) {
                        DokiSynopsisSkeleton()
                            .frame(maxWidth: 480, alignment: .leading)
                            .transition(.opacity)
                    } else {
                        let synopsis = model.displaySynopsis(for: featured)
                        if !synopsis.isEmpty {
                            Text(synopsis)
                                .font(.callout)
                                .foregroundStyle(ink.opacity(0.76))
                                .lineLimit(2)
                                .frame(maxWidth: 480, alignment: .leading)
                                .shadow(color: scheme == .dark ? .black.opacity(0.35) : .clear, radius: 3, y: 1)
                                .transition(.opacity)
                        }
                    }
                }
                .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: model.isSynopsisResolving(for: featured))

                // Netflix-style Hero Cinema Action Row
                HStack(spacing: 10) {
                    if playIntent.isPlayable {
                        Button {
                            model.playSubjectExternally(featured)
                        } label: {
                            Label(playIntent.buttonTitle, systemImage: "play.fill")
                        }
                        .buttonStyle(MacPrimaryCTAButtonStyle(height: 36, horizontalPadding: 18))
                        .accessibilityIdentifier("hero-play-button")
                    } else {
                        Button(action: onOpenDetail) {
                            Label("查看详情", systemImage: "info.circle.fill")
                        }
                        .buttonStyle(MacPrimaryCTAButtonStyle(height: 36, horizontalPadding: 18))
                    }

                    Menu {
                        FollowStatusChoices(model: model, subject: featured)
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: hasCollection ? "checkmark" : "plus")
                                .font(.caption.weight(.bold))
                                .contentTransition(.symbolEffect(.replace))
                            Text(followTitle)
                                .font(.subheadline.weight(.medium))
                                .contentTransition(.opacity)
                        }
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 14)
                        .frame(height: 36)
                        .background(
                            scheme == .dark ? Color.white.opacity(0.14) : Color.white.opacity(0.82),
                            in: Capsule()
                        )
                        .overlay {
                            Capsule().strokeBorder(MacDesignTokens.hairline(for: scheme, hovering: true), lineWidth: 0.75)
                        }
                    }
                    .menuStyle(.button)
                    .buttonStyle(.plain)
                    .menuIndicator(.hidden)
                    .fixedSize()

                    if playIntent.isPlayable {
                        Button(action: onOpenDetail) {
                            Label("详情", systemImage: "info.circle")
                        }
                        .buttonStyle(MacGlassPillButtonStyle(height: 36, horizontalPadding: 14))
                    }
                }
                .padding(.top, 4)
            }
            .opacity(revealed ? 1 : 0)
            .offset(
                x: revealed ? 0 : (reduceMotion ? 0 : dir * 18),
                y: revealed ? 0 : (reduceMotion ? 0 : 6)
            )
            .animation(beat2Animation, value: revealed)
        }
        .frame(maxWidth: 500, alignment: .leading)
        .padding(.leading, MacDesignTokens.horizontalInset)
        .padding(.trailing, MacDesignTokens.horizontalInset)
        .padding(.bottom, 22)
        .padding(.top, 56)
        .task(id: sequence) {
            guard sequence > 0, !revealed else { return }
            await Task.yield()
            guard !Task.isCancelled else { return }
            revealed = true
        }
        .task(id: "\(featured.id)|\(model.tmdbLanguage)|\(model.serviceConfigurationRevision)") {
            guard model.needsChineseSynopsis(for: featured) else { return }
            await model.enrichSubjectMetadataIfNeeded(featured.id)
        }
    }
}

private struct MacHeroInputMonitor: NSViewRepresentable {
    let scrollEnabled: Bool
    let allowArrowKeys: Bool
    let onStep: (Int) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(scrollEnabled: scrollEnabled, allowArrowKeys: allowArrowKeys, onStep: onStep)
    }

    func makeNSView(context: Context) -> MonitorAnchorView {
        let view = MonitorAnchorView()
        context.coordinator.attach(to: view)
        return view
    }

    func updateNSView(_ nsView: MonitorAnchorView, context: Context) {
        context.coordinator.update(scrollEnabled: scrollEnabled, allowArrowKeys: allowArrowKeys, onStep: onStep)
    }

    static func dismantleNSView(_ nsView: MonitorAnchorView, coordinator: Coordinator) {
        coordinator.detach()
    }

    final class MonitorAnchorView: NSView {
        var onWindowChanged: ((NSWindow?) -> Void)?

        override func hitTest(_ point: NSPoint) -> NSView? {
            nil
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            onWindowChanged?(window)
        }
    }

    @MainActor
    final class Coordinator {
        private var scrollEnabled: Bool
        private var allowArrowKeys: Bool
        private var onStep: (Int) -> Void
        private weak var anchorView: MonitorAnchorView?
        private var scrollMonitor: Any?
        private var keyMonitor: Any?

        private var accumulatedX: CGFloat = 0
        private var accumulatedY: CGFloat = 0
        private var didTriggerInGesture = false
        private var lockedVertical = false
        private var lastDiscreteTriggerTime: TimeInterval = 0

        init(scrollEnabled: Bool, allowArrowKeys: Bool, onStep: @escaping (Int) -> Void) {
            self.scrollEnabled = scrollEnabled
            self.allowArrowKeys = allowArrowKeys
            self.onStep = onStep
        }

        func attach(to view: MonitorAnchorView) {
            anchorView = view
            view.onWindowChanged = { [weak self] window in
                guard let self else { return }
                if window == nil {
                    self.removeMonitors()
                } else {
                    self.syncMonitors()
                }
            }
            if view.window != nil {
                syncMonitors()
            }
        }

        func update(scrollEnabled: Bool, allowArrowKeys: Bool, onStep: @escaping (Int) -> Void) {
            self.scrollEnabled = scrollEnabled
            self.allowArrowKeys = allowArrowKeys
            self.onStep = onStep
            if anchorView?.window != nil {
                syncMonitors()
            } else {
                removeMonitors()
            }
        }

        func detach() {
            removeMonitors()
            anchorView?.onWindowChanged = nil
        }

        /// Scopes local NSEvent monitors strictly to when the pointer is over
        /// the Hero stage (`scrollEnabled`) or arrow keys apply (`allowArrowKeys`),
        /// avoiding 60–120 Hz global event interception while scrolling shelves below.
        private func syncMonitors() {
            if scrollEnabled {
                if scrollMonitor == nil {
                    scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                        guard let self else { return event }
                        nonisolated(unsafe) let rawEvent = event
                        let consume = MainActor.assumeIsolated {
                            self.shouldConsumeScrollWheel(rawEvent)
                        }
                        return consume ? nil : event
                    }
                }
            } else if let scrollMonitor {
                NSEvent.removeMonitor(scrollMonitor)
                self.scrollMonitor = nil
            }

            if allowArrowKeys {
                if keyMonitor == nil {
                    keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                        guard let self else { return event }
                        nonisolated(unsafe) let rawEvent = event
                        let consume = MainActor.assumeIsolated {
                            self.shouldConsumeKeyDown(rawEvent)
                        }
                        return consume ? nil : event
                    }
                }
            } else if let keyMonitor {
                NSEvent.removeMonitor(keyMonitor)
                self.keyMonitor = nil
            }
        }

        private func removeMonitors() {
            if let scrollMonitor {
                NSEvent.removeMonitor(scrollMonitor)
                self.scrollMonitor = nil
            }
            if let keyMonitor {
                NSEvent.removeMonitor(keyMonitor)
                self.keyMonitor = nil
            }
        }

        private func shouldConsumeScrollWheel(_ event: NSEvent) -> Bool {
            guard scrollEnabled,
                  let anchorView,
                  let window = anchorView.window,
                  event.window === window,
                  window.isVisible else {
                return false
            }

            let localPoint = anchorView.convert(event.locationInWindow, from: nil)
            guard anchorView.bounds.contains(localPoint) else {
                return false
            }

            if event.momentumPhase != [] {
                return false
            }

            if event.hasPreciseScrollingDeltas {
                switch event.phase {
                case .began:
                    accumulatedX = 0
                    accumulatedY = 0
                    didTriggerInGesture = false
                    lockedVertical = false
                case .ended, .cancelled:
                    accumulatedX = 0
                    accumulatedY = 0
                    didTriggerInGesture = false
                    lockedVertical = false
                    return false
                default:
                    break
                }

                accumulatedX += event.scrollingDeltaX
                accumulatedY += event.scrollingDeltaY

                if !didTriggerInGesture,
                   abs(accumulatedY) > 10,
                   abs(accumulatedX) < abs(accumulatedY) * 1.4 {
                    lockedVertical = true
                }
                if lockedVertical {
                    return false
                }

                if !didTriggerInGesture,
                   abs(accumulatedX) >= 34,
                   abs(accumulatedX) > abs(accumulatedY) * 1.4 {
                    didTriggerInGesture = true
                    let delta = accumulatedX < 0 ? 1 : -1
                    onStep(delta)
                    return true
                }

                if didTriggerInGesture, abs(event.scrollingDeltaX) >= abs(event.scrollingDeltaY) {
                    return true
                }
                return false
            } else if event.phase == [] && event.momentumPhase == [] {
                let dx = event.scrollingDeltaX
                let dy = event.scrollingDeltaY
                if abs(dx) > 0 && abs(dy) == 0 {
                    let now = ProcessInfo.processInfo.systemUptime
                    if now - lastDiscreteTriggerTime >= 0.35 {
                        lastDiscreteTriggerTime = now
                        onStep(dx < 0 ? 1 : -1)
                    }
                    return true
                }
            }
            return false
        }

        private func shouldConsumeKeyDown(_ event: NSEvent) -> Bool {
            guard allowArrowKeys,
                  let anchorView,
                  let window = anchorView.window,
                  event.window === window,
                  window.isKeyWindow else {
                return false
            }
            guard event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty else {
                return false
            }
            if let responder = window.firstResponder,
               responder is NSTextView || responder is NSTextField || responder is NSOutlineView || responder is NSTableView {
                return false
            }
            switch event.keyCode {
            case 123:
                onStep(-1)
                return true
            case 124:
                onStep(1)
                return true
            default:
                return false
            }
        }
    }
}

private struct MacHeroBackdropTransitionModifier: ViewModifier {
    let scale: CGFloat
    let offsetX: CGFloat
    let opacity: Double

    func body(content: Content) -> some View {
        content
            .scaleEffect(scale)
            .offset(x: offsetX)
            .opacity(opacity)
    }
}

private struct MacHeroArtworkStage: View {
    @Bindable var model: AppModel
    let stage: MacHeroStageState
    let subjects: [Subject]
    let heroHeight: CGFloat

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiPureBlackDark) private var pureBlack
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @State private var extractor = SubjectPosterColorExtractor.shared
    @State private var bitmaps: [String: PlatformImage] = [:]
    @State private var bitmapSources: [String: String] = [:]
    @State private var failedIDs: Set<String> = []

    private struct ArtworkWarmKey: Hashable {
        let ids: [String]
        let selected: Int
        let wides: [String]
    }

    var body: some View {
        let active = stage.activeSubject(in: subjects)
        let selected = stage.activeIndex(in: subjects)
        let sequence = stage.transitionSequence
        let dir = CGFloat(stage.transitionDirection >= 0 ? 1 : -1)
        let activeMelt = MacDesignTokens.canvas(for: scheme, pureBlack: pureBlack)

        let incomingTransition: AnyTransition = .modifier(
            active: MacHeroBackdropTransitionModifier(
                scale: reduceMotion ? 1.0 : 1.055,
                offsetX: reduceMotion ? 0 : dir * 18,
                opacity: 0
            ),
            identity: MacHeroBackdropTransitionModifier(
                scale: 1.0,
                offsetX: 0,
                opacity: 1
            )
        )
        let outgoingTransition: AnyTransition = .modifier(
            active: MacHeroBackdropTransitionModifier(
                scale: reduceMotion ? 1.0 : 1.025,
                offsetX: reduceMotion ? 0 : -dir * 8,
                opacity: 0.98
            ),
            identity: MacHeroBackdropTransitionModifier(
                scale: 1.0,
                offsetX: 0,
                opacity: 1.0
            )
        )

        ZStack(alignment: .bottom) {
            ZStack {
                if let active {
                    cover(for: active)
                        .id(sequence)
                        .zIndex(Double(sequence))
                        .transition(.asymmetric(insertion: incomingTransition, removal: outgoingTransition))
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: heroHeight)
            .macScrollParallaxHeader(baseHeight: heroHeight, maxPullScale: 0.16, parallaxFactor: 0.28)
            .clipped()

            // 1) Very light top edge scrim for transparent window toolbar legibility
            LinearGradient(
                colors: [
                    scheme == .dark ? .black.opacity(0.20) : .white.opacity(0.22),
                    .clear
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: 56)
            .frame(maxHeight: .infinity, alignment: .top)

            // 2) Seamless bottom melt into the page's cinema/gallery canvas
            bottomMeltGradient(meltColor: activeMelt)
                .frame(height: 260)
                .frame(maxHeight: .infinity, alignment: .bottom)
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.45), value: activeMelt)
        }
        .frame(maxWidth: .infinity)
        .frame(height: heroHeight)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .task(id: ArtworkWarmKey(
            ids: subjects.map(\.id),
            selected: selected,
            wides: subjects.map { model.wideArtworkState(for: $0).previewURL?.absoluteString ?? "" }
        )) {
            await warmBitmaps(selected: selected)
        }
    }

    @ViewBuilder
    private func cover(for featured: Subject) -> some View {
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
        let url: URL?
        if let preview = state.previewURL {
            url = preview
        } else if state == .unavailable {
            url = featured.preferredCardPosterURL
        } else {
            url = nil
        }
        if let url, let cached = DokiArtworkView.cachedImage(at: url, pixelLimit: 1600) {
            return cached
        }
        if let asset = featured.backdropAsset ?? featured.posterAsset,
           let bundled = PlatformImage.dokiNamed(asset) {
            return bundled
        }
        return nil
    }

    private func warmBitmaps(selected: Int) async {
        guard subjects.indices.contains(selected) else { return }
        let wanted = Set(subjects.map(\.id))
        bitmaps = bitmaps.filter { wanted.contains($0.key) }
        bitmapSources = bitmapSources.filter { wanted.contains($0.key) }
        failedIDs = failedIDs.filter { wanted.contains($0) }

        await loadBitmapAndColor(for: subjects[selected])

        guard subjects.count > 1 else { return }
        let neighborIndices = [
            (selected - 1 + subjects.count) % subjects.count,
            (selected + 1) % subjects.count
        ]
        var orderedOthers: [Int] = []
        var seen: Set<Int> = [selected]
        for idx in neighborIndices where seen.insert(idx).inserted {
            orderedOthers.append(idx)
        }
        for idx in subjects.indices where seen.insert(idx).inserted {
            orderedOthers.append(idx)
        }

        for idx in orderedOthers {
            guard !Task.isCancelled else { return }
            await loadBitmapAndColor(for: subjects[idx])
        }
    }

    private func loadBitmapAndColor(for subject: Subject) async {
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
        let sourceKey = resolvedURL?.absoluteString ?? ""
        if let existing = bitmaps[subject.id], bitmapSources[subject.id] == sourceKey {
            if let cg = existing.dokiCGImage,
               let color = await Task.detached(priority: .utility, operation: { SubjectPosterColorExtractor.extractHSB(from: cg) }).value {
                extractor.rememberHeroColor(color, for: subject.id)
            }
            return
        }

        if let url = resolvedURL {
            if let cached = DokiArtworkView.cachedImage(at: url, pixelLimit: 1600) {
                bitmaps[subject.id] = cached
                bitmapSources[subject.id] = sourceKey
                if let cg = cached.dokiCGImage,
                   let color = await Task.detached(priority: .utility, operation: { SubjectPosterColorExtractor.extractHSB(from: cg) }).value {
                    extractor.rememberHeroColor(color, for: subject.id)
                }
                return
            }
            if let loaded = try? await DokiArtworkView.loadImage(at: url, pixelLimit: 1600),
               !Task.isCancelled {
                bitmaps[subject.id] = loaded
                bitmapSources[subject.id] = sourceKey
                if let cg = loaded.dokiCGImage,
                   let color = await Task.detached(priority: .utility, operation: { SubjectPosterColorExtractor.extractHSB(from: cg) }).value {
                    extractor.rememberHeroColor(color, for: subject.id)
                }
                return
            }
        }

        if let asset = current.backdropAsset ?? current.posterAsset,
           let bundled = PlatformImage.dokiNamed(asset) {
            bitmaps[subject.id] = bundled
            bitmapSources[subject.id] = "asset:\(asset)"
            if let cg = bundled.dokiCGImage,
               let color = await Task.detached(priority: .utility, operation: { SubjectPosterColorExtractor.extractHSB(from: cg) }).value {
                extractor.rememberHeroColor(color, for: subject.id)
            }
            return
        }

        if !Task.isCancelled && bitmaps[subject.id] == nil {
            failedIDs.insert(subject.id)
        }
        await extractor.primeIfNeeded(
            for: current,
            preferBackdrop: true,
            wideURL: model.wideArtworkState(for: current).previewURL,
            allowLegacyBackdrop: false
        )
    }

    private func bottomMeltGradient(meltColor: Color) -> some View {
        LinearGradient(
            stops: [
                .init(color: .clear, location: 0.0),
                .init(color: meltColor.opacity(0.44), location: 0.38),
                .init(color: meltColor.opacity(0.88), location: 0.72),
                .init(color: meltColor, location: 1.0)
            ],
            startPoint: .top,
            endPoint: .bottom
        )
    }
}
