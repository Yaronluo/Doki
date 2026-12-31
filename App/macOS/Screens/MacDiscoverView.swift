import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins
import SwiftUI
import DokiCore
import DokiUI
import DokiAI
import DokiAppCore

/// Pure layout & formatting metrics for macOS Cinema Discover so viewport
/// proportions and Hero copy lines stay deterministic and unit-testable.
enum MacDiscoverMetrics {
    static func heroHeight(for viewportHeight: CGFloat) -> CGFloat {
        min(max((viewportHeight * 0.72).rounded(), 480), 760)
    }

    static func posterCardWidth(for viewportWidth: CGFloat) -> CGFloat {
        if viewportWidth >= 1420 { return 164 }
        if viewportWidth >= 1140 { return 154 }
        return 142
    }

    static func continueCardWidth(for viewportWidth: CGFloat) -> CGFloat {
        viewportWidth >= 1360 ? 292 : 272
    }

    static func heroMetadataLine(for subject: Subject) -> String {
        var segments: [String] = []
        let genres = subject.genres.prefix(3).joined(separator: " / ")
        if !genres.isEmpty {
            segments.append(genres)
        }
        if subject.year > 0 {
            segments.append(String(subject.year))
        }
        if subject.totalEpisodes > 0 {
            segments.append("全 \(subject.totalEpisodes) 话")
        }
        return segments.joined(separator: " · ")
    }
}

/// Off-main-thread progressive optical soft-focus renderer for macOS Hero
/// backdrops (adapted from `IOSHeroPosterRenderer` for 16:9 widescreen stages).
/// Keeps the upper & trailing artwork sharp while feathering a silky bokeh halo
/// behind the bottom-left editorial copy zone and bottom melt edge.
actor MacHeroBackdropRenderer {
    static let shared = MacHeroBackdropRenderer()
    private let context = CIContext(options: [.cacheIntermediates: false])
    private var cache: [String: MacPreparedHeroBackdrop] = [:]
    private var order: [String] = []
    private let maxCached = 14

    struct MacPreparedHeroBackdrop: Sendable {
        let image: CGImage
        let color: SubjectHSVColor?
        let soften: Bool
    }

    func render(_ source: CGImage, soften: Bool) -> MacPreparedHeroBackdrop? {
        let key = "\(ObjectIdentifier(source).hashValue)|\(soften)"
        if let hit = cache[key] {
            return hit
        }
        let extractedColor = SubjectPosterColorExtractor.extractHSB(from: source)
        guard soften else {
            let prepared = MacPreparedHeroBackdrop(image: source, color: extractedColor, soften: false)
            store(prepared, for: key)
            return prepared
        }

        let base = CIImage(cgImage: source)
        let bounds = base.extent.integral
        guard bounds.width > 16, bounds.height > 16 else {
            let prepared = MacPreparedHeroBackdrop(image: source, color: extractedColor, soften: false)
            store(prepared, for: key)
            return prepared
        }

        let downscale: CGFloat = 0.25
        let small = base.transformed(by: CGAffineTransform(scaleX: downscale, y: downscale))
        let smallBounds = small.extent
        let sigma = max(6, min(20, bounds.width * downscale * 0.032))
        let blurredSmall = small
            .clampedToExtent()
            .applyingGaussianBlur(sigma: sigma)
            .cropped(to: smallBounds)
        let blurred = blurredSmall
            .transformed(by: CGAffineTransform(scaleX: 1 / downscale, y: 1 / downscale))
            .cropped(to: bounds)

        // CoreImage origin is bottom-left. Keep top & right crisp (white mask =
        // sharp foreground), feather softly into bokeh across the bottom 36%
        // and bottom-left editorial copy zone (black mask = blurred backdrop).
        let verticalMask = linearMask(
            in: bounds,
            point0: CGPoint(x: bounds.midX, y: bounds.minY + bounds.height * 0.36),
            point1: CGPoint(x: bounds.midX, y: bounds.minY + bounds.height * 0.10)
        )
        let cornerMask = radialMask(
            in: bounds,
            center: CGPoint(x: bounds.minX + bounds.width * 0.16, y: bounds.minY + bounds.height * 0.20),
            innerRadius: bounds.width * 0.11,
            outerRadius: bounds.width * 0.44
        )
        let combinedMask = multiply(verticalMask, cornerMask, in: bounds)
        let composite = blend(base, over: blurred, mask: combinedMask)

        guard let outCG = context.createCGImage(
            composite,
            from: bounds,
            format: .RGBA8,
            colorSpace: CGColorSpace(name: CGColorSpace.sRGB)
        ) else {
            let fallback = MacPreparedHeroBackdrop(image: source, color: extractedColor, soften: false)
            store(fallback, for: key)
            return fallback
        }

        let prepared = MacPreparedHeroBackdrop(image: outCG, color: extractedColor, soften: true)
        store(prepared, for: key)
        return prepared
    }

    private func store(_ prepared: MacPreparedHeroBackdrop, for key: String) {
        cache[key] = prepared
        order.removeAll { $0 == key }
        order.append(key)
        if order.count > maxCached {
            let evicted = order.removeFirst()
            cache.removeValue(forKey: evicted)
        }
    }

    private func linearMask(in bounds: CGRect, point0: CGPoint, point1: CGPoint) -> CIImage {
        let filter = CIFilter.linearGradient()
        filter.point0 = point0
        filter.point1 = point1
        filter.color0 = .white
        filter.color1 = .black
        return filter.outputImage?.cropped(to: bounds) ?? CIImage(color: .white).cropped(to: bounds)
    }

    private func radialMask(
        in bounds: CGRect,
        center: CGPoint,
        innerRadius: CGFloat,
        outerRadius: CGFloat
    ) -> CIImage {
        let filter = CIFilter.radialGradient()
        filter.center = center
        filter.radius0 = Float(innerRadius)
        filter.radius1 = Float(outerRadius)
        filter.color0 = CIColor(red: 0.24, green: 0.24, blue: 0.24, alpha: 1.0)
        filter.color1 = .white
        return filter.outputImage?.cropped(to: bounds) ?? CIImage(color: .white).cropped(to: bounds)
    }

    private func multiply(_ a: CIImage, _ b: CIImage, in bounds: CGRect) -> CIImage {
        let filter = CIFilter.multiplyCompositing()
        filter.inputImage = a
        filter.backgroundImage = b
        return filter.outputImage?.cropped(to: bounds) ?? a
    }

    private func blend(_ image: CIImage, over background: CIImage, mask: CIImage) -> CIImage {
        let filter = CIFilter.blendWithMask()
        filter.inputImage = image
        filter.backgroundImage = background
        filter.maskImage = mask
        return filter.outputImage ?? image
    }
}

/// Flagship macOS Discover view: always-immersive jewel-tone cinema canvas
/// aligned with iPhone Discover, macOS 26 `.backgroundExtensionEffect()` sidebar
/// light bleed, 72% full-viewport optical-bokeh Hero stage with hover peek pager
/// and Liquid Glass controls, and clean large-radius shelves.
struct MacDiscoverView: View {
    @Bindable var model: AppModel
    var viewportSize: CGSize = CGSize(width: 1200, height: 780)
    var initialScrollTarget: DiscoverySectionID? = nil
    private var externalHeroStage: MacHeroStageState?

    @Environment(\.dokiPureBlackDark) private var pureBlack
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    @Environment(\.dokiOpenAIContext) private var openAIContext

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

    private var activeHeroSubject: Subject? {
        heroStage.activeSubject(in: heroSubjects)
    }

    private var heroHeight: CGFloat {
        MacDiscoverMetrics.heroHeight(for: viewportSize.height)
    }

    private var cardWidth: CGFloat {
        MacDiscoverMetrics.posterCardWidth(for: viewportSize.width)
    }

    private var cardHeight: CGFloat {
        (cardWidth * 1.5).rounded()
    }

    private var continueWidth: CGFloat {
        MacDiscoverMetrics.continueCardWidth(for: viewportSize.width)
    }

    private func sectionVisible(_ id: DiscoverySectionID) -> Bool {
        model.discoverySectionLayout.isVisible(id)
    }

    private func syncVisibleAIContext() {
        let context = activeHeroSubject.map { model.aiPageContext(for: $0) }
        NotificationCenter.default.post(name: .dokiMacSetVisibleAIContext, object: context)
    }

    private func openAIForDiscover() {
        if let activeHero = activeHeroSubject {
            let ctx = model.aiPageContext(for: activeHero)
            if let openAIContext {
                openAIContext(ctx)
            } else {
                NotificationCenter.default.post(name: .dokiMacOpenAIContext, object: ctx)
            }
        } else {
            NotificationCenter.default.post(name: .dokiMacOpenAIChat, object: nil)
        }
    }

    var body: some View {
        Group {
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
        .sheet(isPresented: $showRandomBox) {
            SharedRandomBoxSheet(model: model, initialPick: randomBoxPick) { subject in
                model.discoverPath.append(.subject(subject.id))
            }
        }
        .sheet(isPresented: $showLayoutEditor) {
            SharedDiscoverLayoutSheet(model: model)
        }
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
            VStack(alignment: .leading, spacing: 14) {
                heroSection

                LazyVStack(alignment: .leading, spacing: 32) {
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

                    discoverFooterSection
                }
            }
            .padding(.bottom, 52)
        }
        .macPreserveScrollOffset()
        .dokiScrollActivity()
        .background {
            MacDiscoverThemeBackdrop(stage: heroStage, subjects: heroSubjects, model: model)
                .modifier(MacDiscoverBackgroundExtensionModifier())
        }
        .overlay(alignment: .top) {
            MacDiscoverScrolledTopFade(stage: heroStage, subjects: heroSubjects)
        }
        .modifier(MacCinemaDiscoverScrollChromeModifier(threshold: heroHeight - 96) { scrolled in
            if heroStage.isScrolledPastHero != scrolled {
                heroStage.isScrolledPastHero = scrolled
            }
        })
        .environment(\.colorScheme, .dark)
        .toolbar {
            ToolbarSpacer(.flexible)
            ToolbarItem(placement: .primaryAction) {
                MacAIToolbarButton(
                    persona: model.ai.activePersona,
                    isStreaming: model.ai.isStreaming,
                    helpText: "和 \(model.ai.activePersona.name) 聊聊首页新番 (⌘J)",
                    accessibilityIdentifier: "discover-ask-ai",
                    action: openAIForDiscover
                )
            }
            .sharedBackgroundVisibility(.hidden)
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
        .onAppear {
            syncVisibleAIContext()
        }
        .onChange(of: activeHeroSubject?.id) { _, _ in
            syncVisibleAIContext()
        }
        .onDisappear {
            NotificationCenter.default.post(name: .dokiMacSetVisibleAIContext, object: nil)
        }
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
    }

    private var discoverFooterSection: some View {
        HStack(spacing: 12) {
            Button {
                randomBoxPick = model.pickDiscoveryRandomBox()
                showRandomBox = true
            } label: {
                Label("手气不错 · 随机盲盒", systemImage: "dice.fill")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.white.opacity(0.92))
                    .padding(.horizontal, 18)
                    .frame(height: 38)
                    .modifier(MacCinemaCapsuleGlassModifier(reduceTransparency: reduceTransparency))
            }
            .buttonStyle(MacCardTapButtonStyle(pressedScale: 0.96))
            .accessibilityIdentifier("discover-footer-random-button")

            Button {
                showLayoutEditor = true
            } label: {
                Label("自定义首页栏目", systemImage: "slider.horizontal.3")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.white.opacity(0.92))
                    .padding(.horizontal, 18)
                    .frame(height: 38)
                    .modifier(MacCinemaCapsuleGlassModifier(reduceTransparency: reduceTransparency))
            }
            .buttonStyle(MacCardTapButtonStyle(pressedScale: 0.96))
            .accessibilityIdentifier("discover-footer-layout-button")
        }
        .frame(maxWidth: .infinity, alignment: .center)
        .padding(.top, 14)
        .padding(.horizontal, MacDiscoverPalette.horizontalInset)
    }

    @ViewBuilder
    private var heroSection: some View {
        if heroSubjects.isEmpty {
            if model.popularError == nil || model.isDiscoverFreshnessGating {
                let meltColor = SubjectPosterColorExtractor.shared.themePalette(
                    for: nil,
                    scheme: .dark,
                    pureBlack: pureBlack
                ).heroMelt
                DokiCelHeroStage(isReady: false, failed: false, graceDuration: 0) {
                    Color.clear
                }
                .frame(maxWidth: .infinity)
                .frame(height: heroHeight)
                .overlay(alignment: .bottom) {
                    LinearGradient(
                        stops: [
                            .init(color: .clear, location: 0.0),
                            .init(color: meltColor.opacity(0.42), location: 0.40),
                            .init(color: meltColor.opacity(0.88), location: 0.74),
                            .init(color: meltColor, location: 1.0)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: 220)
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
                    LazyHStack(alignment: .top, spacing: 16) {
                        ForEach(items) { item in
                            MacContinueStillCard(
                                model: model,
                                item: item,
                                width: continueWidth,
                                cinemaStyle: true
                            ) {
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
                accentBadge: true,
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
                                    .frame(width: 148, height: 222)
                                    .clipShape(RoundedRectangle(cornerRadius: MacDesignTokens.discoverPosterRadius, style: .continuous))
                                    .overlay {
                                        RoundedRectangle(cornerRadius: MacDesignTokens.discoverPosterRadius, style: .continuous)
                                            .strokeBorder(MacDiscoverPalette.specularRimGradient(hovering: false), lineWidth: 0.75)
                                    }
                            }
                        }
                        .padding(.vertical, 8)
                    }
                    .accessibilityIdentifier("discover-popular-loading")
                }
            } else {
                MacHorizontalRail {
                    LazyHStack(alignment: .top, spacing: 14) {
                        ForEach(Array(subjects.prefix(10).enumerated()), id: \.element.id) { index, subject in
                            MacTopTenCard(
                                rank: index + 1,
                                subject: subject,
                                model: model,
                                showsRatingBadge: false,
                                cinemaStyle: true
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
                        MacShelfTrailingLabel(title: "完整周历", compactArrowOnly: true)
                    }
                    .buttonStyle(.plain)
                }
                MacHorizontalRail {
                    LazyHStack(alignment: .top, spacing: 16) {
                        ForEach(schedule.items) { item in
                            SharedScheduleStripCard(item: item, width: 148, height: 222)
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
                    badge: "\(alerts.count) 部可关注",
                    accentBadge: true
                )
                MacHorizontalRail {
                    LazyHStack(alignment: .top, spacing: 16) {
                        ForEach(alerts) { alert in
                            SharedWishAlertCard(alert: alert, width: 148, height: 222)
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
                        MacShelfTrailingLabel(title: "查看全部", compactArrowOnly: true)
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
                                    MacShelfTrailingLabel(title: "查看全部", compactArrowOnly: true)
                                }
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("shelf-more-\(shelf.id)")
                            }
                        }
                        MacHorizontalRail {
                            LazyHStack(alignment: .top, spacing: 16) {
                                ForEach(subjects) { subject in
                                    MacPosterCard(
                                        subject: subject,
                                        width: cardWidth,
                                        height: cardHeight,
                                        model: model,
                                        showsRatingBadge: false,
                                        cinemaStyle: true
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
                        MacShelfTrailingLabel(title: "全部特辑", compactArrowOnly: true)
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
                    LazyHStack(alignment: .top, spacing: 16) {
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
                                MacShelfTrailingLabel(title: "查看全部", compactArrowOnly: true)
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("shelf-more-\(shelf.id)")
                        }
                    }
                    MacHorizontalRail {
                        LazyHStack(alignment: .top, spacing: 16) {
                            ForEach(subjects) { subject in
                                MacPosterCard(
                                    subject: subject,
                                    width: cardWidth,
                                    height: cardHeight,
                                    model: model,
                                    showsRatingBadge: false,
                                    cinemaStyle: true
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

private struct MacDiscoverBackgroundExtensionModifier: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content.backgroundExtensionEffect()
        } else {
            content
        }
    }
}

/// Always-transparent cinema toolbar chrome for Discover: avoids an opaque white
/// toolbar slab when scrolling in system Light Mode while preserving macOS 26
/// soft top scroll-edge feathering and native adaptive Liquid Glass controls.
private struct MacCinemaDiscoverScrollChromeModifier: ViewModifier {
    let threshold: CGFloat
    let onChange: (Bool) -> Void
    @State private var isScrolledPastHero = false

    func body(content: Content) -> some View {
        content
            .ignoresSafeArea(.container, edges: .top)
            .onScrollGeometryChange(for: Bool.self) { geo in
                (geo.contentOffset.y + geo.contentInsets.top) > threshold
            } action: { _, scrolled in
                guard isScrolledPastHero != scrolled else { return }
                DispatchQueue.main.async {
                    guard isScrolledPastHero != scrolled else { return }
                    isScrolledPastHero = scrolled
                    onChange(scrolled)
                }
            }
            .navigationTitle("")
            .toolbarBackground(.hidden, for: .windowToolbar)
            .scrollEdgeEffectStyle(.soft, for: .top)
            .scrollEdgeEffectHidden(!isScrolledPastHero, for: .top)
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
    @Environment(\.dokiPureBlackDark) private var pureBlack
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @State private var extractor = SubjectPosterColorExtractor.shared

    var body: some View {
        let active = stage.activeSubject(in: subjects)
        let color = extractor.themePalette(for: active, scheme: .dark, pureBlack: pureBlack).pageMid
        Rectangle()
            .fill(color)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.45), value: color)
    }
}

private struct MacDiscoverThemeBackdrop: View {
    let stage: MacHeroStageState
    let subjects: [Subject]
    let model: AppModel
    @Environment(\.dokiReduceMotion) private var reduceMotion

    var body: some View {
        let active = stage.activeSubject(in: subjects)
        let wideURL = active.flatMap { model.wideArtworkState(for: $0).previewURL }
        SharedFullPageThemeBackground(
            subject: active,
            incomingSubject: nil,
            transitionProgress: 0,
            pullDown: 0,
            preferBackdrop: true,
            wideURL: wideURL,
            allowLegacyBackdrop: false
        )
        .environment(\.colorScheme, .dark)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.55), value: active?.id)
    }
}

/// Soft jewel-tone top edge veil that fades in only once scrolled past the Hero
/// so scrolling shelves dissolve cleanly beneath the floating Liquid Glass
/// toolbar without an opaque white bar or visual clutter behind toolbar orbs.
private struct MacDiscoverScrolledTopFade: View {
    let stage: MacHeroStageState
    let subjects: [Subject]

    @Environment(\.dokiPureBlackDark) private var pureBlack
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @State private var extractor = SubjectPosterColorExtractor.shared

    var body: some View {
        let active = stage.activeSubject(in: subjects)
        let melt = extractor.themePalette(for: active, scheme: .dark, pureBlack: pureBlack).heroMelt
        let visible = stage.isScrolledPastHero

        LinearGradient(
            stops: [
                .init(color: melt.opacity(0.94), location: 0.00),
                .init(color: melt.opacity(0.76), location: 0.42),
                .init(color: melt.opacity(0.28), location: 0.78),
                .init(color: .clear, location: 1.00)
            ],
            startPoint: .top,
            endPoint: .bottom
        )
        .frame(height: 74)
        .ignoresSafeArea(edges: .top)
        .opacity(visible ? 1.0 : 0.0)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.24), value: visible)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.45), value: melt)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Centered minimalist dot/progress pager with debounced desktop Hover Peek card.
private struct MacHeroPageIndicator: View {
    let model: AppModel
    let activeIndex: Int
    let subjects: [Subject]
    let progress: CGFloat
    let staticFull: Bool
    let onSelect: (Int) -> Void

    @Environment(\.dokiReduceMotion) private var reduceMotion
    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    @State private var hoveredIndex: Int?
    @State private var peekIndex: Int?
    @State private var peekTask: Task<Void, Never>?

    private func schedulePeek(for idx: Int) {
        peekTask?.cancel()
        guard idx != activeIndex else {
            peekIndex = nil
            return
        }
        if reduceMotion {
            peekIndex = idx
            return
        }
        peekTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(90))
            guard !Task.isCancelled, hoveredIndex == idx, idx != activeIndex else { return }
            peekIndex = idx
        }
    }

    private func clearPeek(for idx: Int) {
        peekTask?.cancel()
        peekTask = nil
        if peekIndex == idx {
            peekIndex = nil
        }
    }

    var body: some View {
        let clampedProgress = staticFull ? 1.0 : min(max(progress, 0), 1)
        HStack(spacing: 7) {
            ForEach(Array(subjects.enumerated()), id: \.element.id) { idx, subject in
                let isActive = idx == activeIndex
                let isHovered = hoveredIndex == idx
                let showsPeek = peekIndex == idx && !isActive
                Button {
                    clearPeek(for: idx)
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
                                .fill(Color.white.opacity(isHovered ? 0.82 : 0.36))
                                .frame(width: isHovered ? 10 : 6.5, height: 6)
                        }
                    }
                    .padding(.vertical, 8)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .overlay(alignment: .top) {
                    if showsPeek {
                        MacHeroDotPeekCard(
                            model: model,
                            subject: subject,
                            reduceTransparency: reduceTransparency
                        )
                        .offset(y: -116)
                        .allowsHitTesting(false)
                        .transition(.opacity.combined(with: .scale(scale: 0.92, anchor: .bottom)))
                    }
                }
                .onHover { hovering in
                    if hovering {
                        hoveredIndex = idx
                        schedulePeek(for: idx)
                    } else if hoveredIndex == idx {
                        hoveredIndex = nil
                        clearPeek(for: idx)
                    }
                }
                .accessibilityLabel("切换到 \(subject.title)")
                .accessibilityAddTraits(isActive ? .isSelected : [])
            }
        }
        .animation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.84), value: activeIndex)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: hoveredIndex)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: peekIndex)
        .padding(.bottom, 6)
        .onDisappear {
            peekTask?.cancel()
            peekTask = nil
        }
    }
}

private struct MacHeroDotPeekCard: View {
    let model: AppModel
    let subject: Subject
    let reduceTransparency: Bool

    private var previewURL: URL? {
        model.wideArtworkState(for: subject).previewURL ?? subject.preferredCardPosterURL
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        VStack(alignment: .leading, spacing: 5) {
            DokiArtworkView(
                assetName: subject.backdropAsset ?? subject.posterAsset,
                title: subject.title,
                accentHex: subject.accentHex,
                remoteURL: previewURL,
                retainWhileLoading: true,
                pixelLimit: 320,
                animateTransition: false
            )
            .frame(width: 148, height: 74)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

            HStack(spacing: 5) {
                Text(subject.title)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Spacer(minLength: 2)
                if let rating = subject.rating, rating > 0 {
                    Text(String(format: "%.1f", rating))
                        .font(.caption2.weight(.bold).monospacedDigit())
                        .foregroundStyle(MacDesignTokens.rating(for: .dark))
                }
            }
            .padding(.horizontal, 2)
        }
        .padding(6)
        .frame(width: 160)
        .background {
            if reduceTransparency {
                shape.fill(Color(white: 0.10).opacity(0.95))
            } else {
                shape
                    .fill(.ultraThinMaterial)
                    .overlay(shape.fill(Color.black.opacity(0.45)))
            }
        }
        .overlay {
            shape.strokeBorder(Color.white.opacity(0.24), lineWidth: 0.7)
        }
        .shadow(color: .black.opacity(0.42), radius: 14, y: 6)
    }
}

/// Desktop cinema Hero stage: dip-less optical-bokeh backdrop dissolve,
/// jewel-tone directional vignette, centered Hover Peek pager, and
/// trackpad/keyboard step control.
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
        let active = stage.activeSubject(in: subjects)
        let activeIndex = stage.activeIndex(in: subjects)

        ZStack(alignment: .bottom) {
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
                        heroHeight: heroHeight,
                        sequence: stage.transitionSequence,
                        direction: stage.transitionDirection,
                        onOpenDetail: { model.discoverPath.append(.subject(active.id)) }
                    )
                }
            }

            if subjects.count > 1 {
                MacHeroPageIndicator(
                    model: model,
                    activeIndex: activeIndex,
                    subjects: subjects,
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
    let heroHeight: CGFloat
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
                heroHeight: heroHeight,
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
    let heroHeight: CGFloat
    let sequence: Int
    let direction: Int
    let onOpenDetail: () -> Void

    @Environment(\.dokiReduceMotion) private var reduceMotion
    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    @Environment(\.dokiPureBlackDark) private var pureBlack
    @State private var extractor = SubjectPosterColorExtractor.shared
    @State private var revealed: Bool

    init(
        model: AppModel,
        featured: Subject,
        heroHeight: CGFloat,
        sequence: Int,
        direction: Int,
        onOpenDetail: @escaping () -> Void
    ) {
        self.model = model
        self.featured = featured
        self.heroHeight = heroHeight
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
        let palette = extractor.themePalette(for: featured, scheme: .dark, pureBlack: pureBlack)
        let playIntent = model.externalPlayIntent(for: featured)
        let hasCollection = model.hasCollection(for: featured)
        let followState = model.resolvedFollowState(for: featured.id)
        let followTitle = hasCollection ? followState.title : "追番"
        let metadataLine = MacDiscoverMetrics.heroMetadataLine(for: featured)

        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 8) {
                if let badge = model.discoverHeroBadge(for: featured.id) {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(MacDesignTokens.accent(for: .dark))
                            .frame(width: 6, height: 6)
                            .shadow(color: MacDesignTokens.accent(for: .dark).opacity(0.8), radius: 4)
                        Text(badge)
                            .font(.system(size: 11.5, weight: .bold))
                            .tracking(0.6)
                            .foregroundStyle(.white.opacity(0.92))
                    }
                    .shadow(color: .black.opacity(0.42), radius: 6, y: 1)
                }

                DokiTitleArtwork(
                    subject: featured,
                    width: 440,
                    height: heroHeight < 520 ? 74 : 92,
                    resolutionGraceMilliseconds: 0,
                    alignment: .bottomLeading,
                    fallbackFontSize: heroHeight < 520 ? 36 : 44,
                    fallbackFontWeight: .heavy,
                    fallbackColor: .white
                )
                .shadow(color: .black.opacity(0.32), radius: 10, y: 3)
            }
            .opacity(revealed ? 1 : 0)
            .offset(
                x: revealed ? 0 : (reduceMotion ? 0 : dir * 14),
                y: revealed ? 0 : (reduceMotion ? 0 : 4)
            )
            .animation(beat1Animation, value: revealed)

            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 8) {
                    if !metadataLine.isEmpty {
                        MacHeroMetadataRow(subject: featured, accessibilityText: metadataLine)
                    }

                    Group {
                        if model.isSynopsisResolving(for: featured) {
                            DokiSynopsisSkeleton()
                                .frame(maxWidth: 440, alignment: .leading)
                                .transition(.opacity)
                        } else {
                            let synopsis = model.displaySynopsis(for: featured)
                            if !synopsis.isEmpty {
                                Text(synopsis)
                                    .font(.system(size: 13.5, weight: .regular))
                                    .tracking(0.25)
                                    .foregroundStyle(.white.opacity(0.84))
                                    .lineSpacing(4.5)
                                    .lineLimit(2)
                                    .frame(maxWidth: 440, alignment: .leading)
                                    .shadow(color: .black.opacity(0.36), radius: 8, y: 2)
                                    .transition(.opacity)
                            }
                        }
                    }
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: model.isSynopsisResolving(for: featured))
                }

                // Compact cinema rating & status capsule (inspired by Yingxia)
                let subjectRank = featured.statistics?.rank
                if (featured.rating ?? 0) > 0 || (subjectRank ?? 0) > 0 || hasCollection {
                    HStack(spacing: 10) {
                        if let rating = featured.rating, rating > 0 {
                            HStack(spacing: 4) {
                                Image(systemName: "star.fill")
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundStyle(MacDesignTokens.rating(for: .dark))
                                Text("Bangumi")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(palette.badgeTint)
                                Text(String(format: "%.1f", rating))
                                    .font(.caption.weight(.heavy).monospacedDigit())
                                    .foregroundStyle(.white)
                            }
                        }

                        if let rank = subjectRank, rank > 0 {
                            if (featured.rating ?? 0) > 0 {
                                Circle()
                                    .fill(.white.opacity(0.28))
                                    .frame(width: 3, height: 3)
                            }
                            Text("排名 #\(rank)")
                                .font(.caption.weight(.semibold).monospacedDigit())
                                .foregroundStyle(.white.opacity(0.86))
                        }

                        if hasCollection {
                            if (featured.rating ?? 0) > 0 || (subjectRank ?? 0) > 0 {
                                Circle()
                                    .fill(.white.opacity(0.28))
                                    .frame(width: 3, height: 3)
                            }
                            HStack(spacing: 4) {
                                Circle()
                                    .fill(followState == .watching ? MacDesignTokens.accent(for: .dark) : MacDesignTokens.live(for: .dark))
                                    .frame(width: 6, height: 6)
                                Text(followState.title)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.white.opacity(0.92))
                            }
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Color.black.opacity(0.46), in: Capsule())
                    .overlay {
                        Capsule().strokeBorder(Color.white.opacity(0.16), lineWidth: 0.6)
                    }
                }

                // Streamlined 1-primary + Liquid Glass action bar
                HStack(spacing: 10) {
                    if playIntent.isPlayable {
                        Button {
                            model.playSubjectExternally(featured)
                        } label: {
                            Label(playIntent.buttonTitle, systemImage: "play.fill")
                        }
                        .buttonStyle(MacPrimaryCTAButtonStyle(height: 38, horizontalPadding: 20))
                        .accessibilityIdentifier("hero-play-button")
                    } else {
                        Button(action: onOpenDetail) {
                            Label("查看详情", systemImage: "info.circle.fill")
                        }
                        .buttonStyle(MacPrimaryCTAButtonStyle(height: 38, horizontalPadding: 20))
                    }

                    Menu {
                        FollowStatusChoices(model: model, subject: featured)
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: hasCollection ? "checkmark" : "plus")
                                .font(.caption.weight(.bold))
                                .contentTransition(.symbolEffect(.replace))
                            Text(followTitle)
                                .font(.subheadline.weight(.semibold))
                                .contentTransition(.opacity)
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .frame(height: 38)
                        .modifier(MacCinemaCapsuleGlassModifier(reduceTransparency: reduceTransparency))
                    }
                    .menuStyle(.button)
                    .buttonStyle(.plain)
                    .menuIndicator(.hidden)
                    .fixedSize()

                    if playIntent.isPlayable {
                        Button(action: onOpenDetail) {
                            Image(systemName: "info")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 38, height: 38)
                                .modifier(MacCinemaCircleGlassModifier(reduceTransparency: reduceTransparency))
                        }
                        .buttonStyle(MacCardTapButtonStyle(pressedScale: 0.92))
                        .help("查看番剧详情")
                        .accessibilityLabel("查看番剧详情")
                    }
                }
                .padding(.top, 2)
            }
            .opacity(revealed ? 1 : 0)
            .offset(
                x: revealed ? 0 : (reduceMotion ? 0 : dir * 18),
                y: revealed ? 0 : (reduceMotion ? 0 : 6)
            )
            .animation(beat2Animation, value: revealed)
        }
        .frame(maxWidth: 520, alignment: .leading)
        .padding(.leading, MacDesignTokens.horizontalInset)
        .padding(.trailing, MacDesignTokens.horizontalInset)
        .padding(.bottom, 36)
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

/// Editorial cinema metadata row: refined hairline year badge + dot-spaced genres
/// + subtle vertical divider + monospaced episode count, replacing raw slash text.
private struct MacHeroMetadataRow: View {
    let subject: Subject
    let accessibilityText: String

    private var genres: [String] {
        Array(subject.genres.prefix(3))
    }

    var body: some View {
        HStack(spacing: 8) {
            if subject.year > 0 {
                Text(String(subject.year))
                    .font(.system(size: 11, weight: .semibold, design: .rounded).monospacedDigit())
                    .tracking(0.3)
                    .foregroundStyle(.white.opacity(0.92))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(
                        RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                            .fill(Color.white.opacity(0.11))
                    )
                    .overlay {
                        RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.30), lineWidth: 0.65)
                    }
            }

            if !genres.isEmpty {
                HStack(spacing: 5) {
                    ForEach(Array(genres.enumerated()), id: \.offset) { idx, genre in
                        if idx > 0 {
                            Text("·")
                                .font(.system(size: 12.5, weight: .bold))
                                .foregroundStyle(.white.opacity(0.38))
                        }
                        Text(genre)
                            .font(.system(size: 12.5, weight: .medium))
                            .tracking(0.35)
                            .foregroundStyle(.white.opacity(0.90))
                    }
                }
                .lineLimit(1)
            }

            if subject.totalEpisodes > 0 {
                if subject.year > 0 || !genres.isEmpty {
                    Rectangle()
                        .fill(Color.white.opacity(0.28))
                        .frame(width: 1, height: 10)
                }
                Text("全 \(subject.totalEpisodes) 话")
                    .font(.system(size: 12.5, weight: .medium).monospacedDigit())
                    .tracking(0.25)
                    .foregroundStyle(.white.opacity(0.76))
                    .lineLimit(1)
            }
        }
        .shadow(color: .black.opacity(0.34), radius: 6, y: 1.5)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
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

    @Environment(\.dokiPureBlackDark) private var pureBlack
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    @State private var extractor = SubjectPosterColorExtractor.shared
    @State private var bitmaps: [String: PlatformImage] = [:]
    @State private var bitmapSources: [String: String] = [:]
    @State private var failedIDs: Set<String> = []

    private struct ArtworkWarmKey: Hashable {
        let ids: [String]
        let selected: Int
        let wides: [String]
        let soften: Bool
    }

    var body: some View {
        let active = stage.activeSubject(in: subjects)
        let selected = stage.activeIndex(in: subjects)
        let sequence = stage.transitionSequence
        let dir = CGFloat(stage.transitionDirection >= 0 ? 1 : -1)
        let palette = extractor.themePalette(for: active, scheme: .dark, pureBlack: pureBlack)
        let activeMelt = palette.heroMelt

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

            // 1) Top edge scrim for Liquid Glass toolbar legibility
            LinearGradient(
                colors: [Color.black.opacity(0.32), .clear],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: 82)
            .frame(maxHeight: .infinity, alignment: .top)

            // 2) Directional bottom-left cinema reading vignette (preserves crisp right artwork)
            LinearGradient(
                stops: [
                    .init(color: activeMelt.opacity(0.76), location: 0.0),
                    .init(color: Color.black.opacity(0.46), location: 0.28),
                    .init(color: Color.black.opacity(0.16), location: 0.56),
                    .init(color: .clear, location: 0.80)
                ],
                startPoint: .bottomLeading,
                endPoint: .topTrailing
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.50), value: activeMelt)
        }
        // Alpha-feather the entire Hero artwork + vignette cleanly into whatever
        // jewel-tone gradient `MacDiscoverThemeBackdrop` paints beneath, eliminating
        // any brightness step or horizontal seam at any viewport height.
        .mask {
            LinearGradient(
                stops: [
                    .init(color: .black, location: 0.00),
                    .init(color: .black, location: 0.66),
                    .init(color: .black.opacity(0.82), location: 0.80),
                    .init(color: .black.opacity(0.32), location: 0.92),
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
        .task(id: ArtworkWarmKey(
            ids: subjects.map(\.id),
            selected: selected,
            wides: subjects.map { model.wideArtworkState(for: $0).previewURL?.absoluteString ?? "" },
            soften: !reduceTransparency
        )) {
            await warmBitmaps(selected: selected, soften: !reduceTransparency)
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

    private func warmBitmaps(selected: Int, soften: Bool) async {
        guard subjects.indices.contains(selected) else { return }
        let wanted = Set(subjects.map(\.id))
        bitmaps = bitmaps.filter { wanted.contains($0.key) }
        bitmapSources = bitmapSources.filter { wanted.contains($0.key) }
        failedIDs = failedIDs.filter { wanted.contains($0) }

        await loadBitmapAndColor(for: subjects[selected], soften: soften)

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
}
