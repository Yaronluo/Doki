import SwiftUI
import DokiCore
import DokiUI
import DokiAI
import DokiAppCore

// MARK: - tvOS Detail Studio Card

struct TVDetailStudioCard: View {
    static let size = CGSize(width: 340, height: 214)

    let studio: SubjectStudioEntry
    let accentHex: String
    let focused: Bool

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    @Environment(\.dokiReduceMotion) private var reduceMotion

    private var brandTint: Color {
        Color(dokiHex: studio.accentHex ?? accentHex)
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)

        VStack(spacing: 12) {
            artwork
                .frame(maxWidth: .infinity, minHeight: 102, maxHeight: .infinity)
                .padding(.horizontal, 34)
                .padding(.top, 26)

            Text(studio.displayName)
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .truncationMode(.tail)
                .padding(.horizontal, 22)
                .padding(.bottom, 22)
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .background {
            if reduceTransparency {
                shape.fill(
                    focused
                        ? TVDesignTokens.surface2(for: scheme, reduceTransparency: true)
                        : TVDesignTokens.surface1(for: scheme, reduceTransparency: true)
                )
            } else {
                shape.fill(.ultraThinMaterial)
                shape.fill(
                    focused
                        ? (scheme == .dark ? Color.white.opacity(0.16) : Color.white.opacity(0.72))
                        : (scheme == .dark ? Color.white.opacity(0.06) : Color.white.opacity(0.46))
                )
            }
        }
        .overlay {
            if focused {
                shape.strokeBorder(TVDesignTokens.focusRing(for: scheme), lineWidth: 3)
            } else {
                shape.strokeBorder(TVDesignTokens.specularRim(for: scheme), lineWidth: 1)
            }
        }
        .shadow(
            color: TVDesignTokens.focusShadow(for: scheme, focused: focused),
            radius: focused ? 20 : 10,
            y: focused ? 10 : 5
        )
        .scaleEffect(focused ? 1.03 : 1)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: focused)
    }

    @ViewBuilder
    private var artwork: some View {
        DokiStudioLogoView(
            remoteURLs: studio.logoURLs,
            pixelLimit: 480,
            maxLogoSize: CGSize(width: 260, height: 102),
            maxUpscale: 1.4
        )
        .frame(maxWidth: 260, maxHeight: 102)
    }
}

// MARK: - tvOS Studio / Producer Profile View

struct TVStudioProfileView: View {
    @Bindable var model: AppModel
    let target: StudioProfileTarget
    let route: AppRoute

    @State private var browser: StudioProfileBrowseModel?
    @State private var focusID: String?
    @State private var previewID: String?
    @State private var heroVisible = true
    @State private var timelineMode = false
    @State private var activeSlideIndex = 0
    @State private var logoState = StudioLogoPhaseTracker()
    @State private var showFilterSheet = false
    @State private var showFullBio = false
    @State private var extractor = SubjectPosterColorExtractor.shared
    #if DEBUG
    @State private var didAutoOpenBio = false
    #endif

    @Environment(\.dokiReduceMotion) private var reduceMotion
    @Environment(\.dokiPureBlackDark) private var pureBlack
    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var scheme
    @Environment(\.displayScale) private var displayScale

    private var active: Bool {
        model.selectedNavigationPath.last == route && model.playerRoute == nil && !showFullBio && !showFilterSheet
    }

    private var themeAnchorSubject: Subject? {
        activeShowcaseSubject ?? browser?.featuredMasterpieces.first ?? browser?.rawSubjects.first
    }

    private var themePalette: SubjectThemePalette {
        extractor.themePalette(for: themeAnchorSubject, scheme: scheme, pureBlack: pureBlack)
    }

    private var ambientTint: Color {
        if themeAnchorSubject != nil {
            return themePalette.badgeTint
        }
        if let hex = browser?.facts.accentHex {
            return Color(dokiHex: hex)
        }
        return TVDesignTokens.accent(for: scheme)
    }

    private var showcaseSlides: [DokiStudioShowcaseSlide] {
        (browser?.showcaseSubjects ?? []).map { subject in
            DokiStudioShowcaseSlide(
                subject: subject,
                wideURL: model.wideArtworkState(for: subject).previewURL
            )
        }
    }

    private var activeShowcaseSubject: Subject? {
        let slides = showcaseSlides
        guard !slides.isEmpty else { return nil }
        return slides[DokiStudioShowcaseMotion.wrappedIndex(activeSlideIndex, count: slides.count)].subject
    }

    var body: some View {
        let slides = showcaseSlides
        let baseBG = DokiTheme.pageBackground(for: scheme, pureBlack: pureBlack)

        GeometryReader { geometry in
            ZStack(alignment: .top) {
                DokiBackground().ignoresSafeArea()
                if previewID == nil {
                    if !slides.isEmpty {
                        DokiStudioCinemaBackdrop(
                            slides: slides,
                            activeIndex: activeSlideIndex,
                            accentColor: ambientTint,
                            baseColor: baseBG,
                            style: .tvFullBleedCinema,
                            usesFixtures: model.usesFixtures,
                            darkCanvas: scheme == .dark,
                            animateMotion: active && heroVisible && !reduceMotion,
                            contentScrolled: !heroVisible,
                            allowPosterFallback: false
                        )
                        .ignoresSafeArea()
                    } else {
                        TVAmbientHeaderBackdrop(tint: ambientTint)
                    }
                }

                PosterPreviewWall(
                    model: model,
                    tab: model.selectedTab,
                    sections: sections(viewportHeight: geometry.size.height),
                    active: active,
                    focusID: focusID,
                    normalTopInset: 0,
                    localPreview: $previewID,
                    drawsBackdrop: previewID != nil,
                    onFocus: { id in
                        focusID = id
                        if id.hasPrefix("studio-item-") {
                            let subjectID = String(id.dropFirst("studio-item-".count))
                            browser?.nearing(subjectID)
                        }
                    },
                    onBoundary: { direction in
                        if direction == .down, browser?.error == nil {
                            Task { await browser?.loadMore() }
                        }
                    },
                    onViewport: { heroVisible = $0 }
                )
            }
        }
        .ignoresSafeArea()
        .accessibilityIdentifier("studio-profile-root")
        .sheet(isPresented: $showFilterSheet) {
            if let browser {
                TVStudioFilterSheet(browser: browser, isTimeline: timelineMode) {
                    showFilterSheet = false
                }
            }
        }
        .sheet(isPresented: $showFullBio) {
            if let browser {
                TVStudioBioSheet(
                    facts: browser.facts,
                    logoURLs: browser.heroLogoURLs,
                    pilgrimage: browser.pilgrimage,
                    ai: model.ai
                )
            }
        }
        .task(id: target) {
            let current: StudioProfileBrowseModel
            if let existing = browser, existing.target == target {
                current = existing
            } else {
                current = StudioProfileBrowseModel(app: model, target: target)
                browser = current
                activeSlideIndex = 0
                heroVisible = true
            }
            await current.loadInitialIfNeeded()
            if focusID == nil {
                focusID = "studio-filter-button"
            }
        }
        .task(id: "\(activeShowcaseSubject?.id ?? "none")|\(model.wideArtworkTriggerKey(for: activeShowcaseSubject?.id ?? ""))") {
            if let subject = activeShowcaseSubject {
                await model.prepareWideArtwork(subject.id)
                let resolvedWideURL = model.wideArtworkState(for: subject).previewURL
                await extractor.primeIfNeeded(
                    for: subject,
                    preferBackdrop: true,
                    wideURL: resolvedWideURL,
                    allowLegacyBackdrop: true
                )
            }
        }
        .task(id: "tv-studio-showcase-\(slides.map(\.id).joined(separator: ","))-\(active)-\(heroVisible)-\(reduceMotion)") {
            guard active, heroVisible, slides.count > 1, !reduceMotion, !model.usesFixtures else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(DokiStudioShowcaseMotion.slideDuration))
                guard !Task.isCancelled else { return }
                withAnimation(.easeInOut(duration: DokiStudioShowcaseMotion.crossfadeDuration)) {
                    activeSlideIndex = (activeSlideIndex + 1) % slides.count
                }
            }
        }
        #if DEBUG
        .task(id: "auto-open-studio-bio-\(target)") {
            guard ProcessInfo.processInfo.arguments.contains("--demo-open-studio-bio"), !didAutoOpenBio else { return }
            didAutoOpenBio = true
            try? await Task.sleep(for: .seconds(3))
            showFullBio = true
        }
        #endif
    }

    private func filterControlTitle(for browser: StudioProfileBrowseModel) -> String {
        var activeParts: [String] = []
        if let tag = browser.selectedTag {
            activeParts.append(tag)
        }
        if browser.pilgrimageFilter != .all {
            activeParts.append(browser.pilgrimageFilter.title)
        }
        if browser.roleFilter != .all {
            activeParts.append(browser.roleFilter.title)
        }
        if browser.hideFollowed {
            activeParts.append("隐藏已追")
        }
        if activeParts.isEmpty {
            if timelineMode { return "筛选" }
            return browser.sortMode == .score ? "排序与筛选" : browser.sortMode.title
        }
        if activeParts.count == 1 {
            return timelineMode ? "筛选 · \(activeParts[0])" : "\(browser.sortMode.title) · \(activeParts[0])"
        }
        return "已筛选 · \(activeParts.count) 项"
    }

    private func heroGlassControl(
        _ id: String,
        title: String,
        symbol: String,
        width: CGFloat,
        accented: Bool = false,
        action: @escaping () -> Void
    ) -> TVWallItem {
        TVWallItem(
            id: id,
            label: title,
            revision: AnyHashable("\(id)|\(title)|\(symbol)|\(accented)|\(reduceTransparency)"),
            focusScale: 1.04,
            width: width,
            content: { focused in
                AnyView(
                    HStack(spacing: 12) {
                        Image(systemName: symbol)
                            .font(.system(size: 22, weight: .semibold))
                        Text(title)
                            .font(.system(size: 22, weight: .semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.82)
                    }
                    .padding(.horizontal, 22)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .foregroundStyle(focused ? Color.black : Color.white)
                    .background {
                        if focused {
                            Capsule().fill(.white)
                        } else if reduceTransparency {
                            Capsule().fill(accented ? ambientTint.opacity(0.86) : Color.black.opacity(0.62))
                        } else {
                            Capsule().fill(.ultraThinMaterial)
                            Capsule().fill(accented ? ambientTint.opacity(0.42) : Color.black.opacity(0.32))
                        }
                    }
                    .overlay {
                        if !focused {
                            Capsule().strokeBorder(
                                LinearGradient(
                                    colors: [
                                        Color.white.opacity(accented ? 0.48 : 0.34),
                                        Color.white.opacity(0.10)
                                    ],
                                    startPoint: .top,
                                    endPoint: .bottom
                                ),
                                lineWidth: 1
                            )
                        }
                    }
                    .shadow(
                        color: .black.opacity(focused ? 0.42 : 0.22),
                        radius: focused ? 20 : 10,
                        y: focused ? 8 : 4
                    )
                )
            },
            select: action
        )
    }

    private func sections(viewportHeight: CGFloat) -> [TVWallSection] {
        guard let browser else {
            return [
                TVWallSection(
                    id: "studio-loading",
                    header: AnyView(ProgressView("正在加载厂牌档案…").tint(DokiTheme.accent).controlSize(.large).frame(maxWidth: .infinity)),
                    headerHeight: 360
                )
            ]
        }

        let facts = browser.facts
        let accent = ambientTint
        let stats = browser.stats
        let pilgrimage = browser.pilgrimage
        let hasActiveFilters = browser.isFiltered || browser.hideFollowed || (!timelineMode && browser.sortMode != .score)
        var result: [TVWallSection] = []

        // 1. Full-Bleed Cinema Hero + 3 Primary Frosted Controls (Apple TV+ Style)
        let heroActions: [TVWallItem] = [
            heroGlassControl(
                "studio-filter-button",
                title: filterControlTitle(for: browser),
                symbol: hasActiveFilters
                    ? "line.3.horizontal.decrease.circle.fill"
                    : "line.3.horizontal.decrease.circle",
                width: hasActiveFilters ? 320 : 272,
                accented: browser.isFiltered || browser.hideFollowed
            ) {
                showFilterSheet = true
            },
            heroGlassControl(
                "studio-view-timeline",
                title: timelineMode ? "返回海报墙" : "编年史",
                symbol: timelineMode ? "square.grid.2x2" : "calendar.day.timeline.left",
                width: timelineMode ? 240 : 210,
                accented: timelineMode
            ) {
                timelineMode.toggle()
            },
            heroGlassControl(
                "studio-bio-button",
                title: "社史与巡礼",
                symbol: "text.book.closed",
                width: 230
            ) {
                showFullBio = true
            }
        ]

        let effectiveViewport = viewportHeight > 400 ? viewportHeight : 1080
        let heroHeaderHeight = max(500, effectiveViewport - 300)

        result.append(
            TVWallSection(
                id: "studio-hero",
                header: AnyView(studioHeaderView(browser, facts: facts, stats: stats, pilgrimage: pilgrimage, accent: accent)),
                headerHeight: heroHeaderHeight,
                size: CGSize(width: 260, height: 70),
                gap: 22,
                spacing: 48,
                items: heroActions
            )
        )

        // 2. Featured Masterpieces Showcase Shelf ("The Peek" at bottom edge of hero)
        if !browser.featuredMasterpieces.isEmpty && !browser.isFiltered {
            let featuredItems = browser.featuredMasterpieces.map { subject in
                TVWallItem(
                    id: "studio-featured-\(subject.id)",
                    label: "镇社代表作，\(subject.title)",
                    poster: true,
                    previewSubjectID: subject.id,
                    revision: AnyHashable("feat|\(subject.id)|\(model.wideArtworkState(for: subject).previewURL?.absoluteString ?? "")|\(subject.rating ?? 0)"),
                    focusScale: 1.055,
                    content: { focused in
                        AnyView(tvMasterpieceTile(subject: subject, accent: accent, focused: focused))
                    },
                    select: {
                        focusID = "studio-featured-\(subject.id)"
                        if previewID == nil {
                            withAnimation(PosterPreviewMotion.animation(reduced: reduceMotion)) {
                                previewID = subject.id
                            }
                        } else {
                            model.pushSubjectRoute(.subject(subject.id))
                        }
                    }
                )
            }
            let lightOnDarkPeek = heroVisible && !showcaseSlides.isEmpty
            result.append(
                TVWallSection(
                    id: "studio-masterpieces",
                    header: AnyView(
                        VStack(alignment: .leading, spacing: 3) {
                            Text("SIGNATURE WORKS")
                                .font(.system(size: 15, weight: .bold))
                                .tracking(2.0)
                                .foregroundStyle(lightOnDarkPeek ? Color.white.opacity(0.72) : accent.opacity(0.90))
                            Text("镇社代表作")
                                .font(DokiType.sectionTitle)
                                .foregroundStyle(lightOnDarkPeek ? Color.white : Color.primary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 64)
                    ),
                    headerHeight: 80,
                    size: CGSize(width: 400, height: 225),
                    gap: 32,
                    spacing: 38,
                    items: featuredItems
                )
            )
        }

        // 3. Works Grid (Poster Wall or Year-by-Year Chronological Timeline)
        if !browser.displayedSubjects.isEmpty {
            if timelineMode {
                for group in browser.timelineYearGroups {
                    let items = group.entries.map { posterWallItem($0.subject, browser: browser) }
                    result.append(
                        TVWallSection(
                            id: "studio-year-\(group.id)",
                            header: AnyView(
                                HStack(spacing: 14) {
                                    Circle().fill(accent).frame(width: 12, height: 12)
                                    Text(group.yearLabel).font(DokiType.sectionTitle)
                                    Text("\(group.entries.count) 部")
                                        .font(DokiType.caption)
                                        .foregroundStyle(.secondary)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 64)
                            ),
                            headerHeight: 62,
                            size: CGSize(width: 230, height: 411),
                            gap: 28,
                            spacing: 42,
                            grid: true,
                            items: items
                        )
                    )
                }
            } else {
                let items = browser.displayedSubjects.map { posterWallItem($0, browser: browser) }
                result.append(
                    TVWallSection(
                        id: "studio-works-grid",
                        header: AnyView(
                            HStack(spacing: 14) {
                                Text("全部作品").font(DokiType.sectionTitle)
                                if let countLabel = browser.catalogCountLabel {
                                    Text(countLabel)
                                        .font(DokiType.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 64)
                        ),
                        headerHeight: 62,
                        size: CGSize(width: 230, height: 411),
                        gap: 28,
                        spacing: 42,
                        grid: true,
                        items: items
                    )
                )
            }
        } else if browser.isLoading {
            result.append(
                TVWallSection(
                    id: "studio-grid-loading",
                    header: AnyView(ProgressView("正在加载作品…").tint(DokiTheme.accent).frame(maxWidth: .infinity)),
                    headerHeight: 200
                )
            )
        } else {
            let message = browser.isFiltered ? "当前筛选下暂无作品" : (browser.error ?? "暂无可展示的作品")
            result.append(
                TVWallSection(
                    id: "studio-empty",
                    header: AnyView(
                        Text(message)
                            .font(DokiType.body)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 64)
                    ),
                    headerHeight: 110,
                    size: CGSize(width: 240, height: 64),
                    items: [
                        TVWallItem.control("studio-reset", title: browser.isFiltered ? "重置筛选" : "重试", symbol: "arrow.clockwise") {
                            if browser.isFiltered {
                                browser.selectedTag = nil
                                browser.pilgrimageFilter = .all
                                browser.roleFilter = .all
                            } else {
                                Task { await browser.loadMore() }
                            }
                        }
                    ]
                )
            )
        }

        return result
    }

    private func posterWallItem(_ subject: Subject, browser: StudioProfileBrowseModel) -> TVWallItem {
        TVWallItem(
            id: "studio-item-\(subject.id)",
            label: subject.title,
            poster: true,
            previewSubjectID: subject.id,
            revision: AnyHashable("item|\(subject.id)|\(subject.title)|\(subject.preferredCardPosterURL?.absoluteString ?? "")|\(subject.rating ?? 0)"),
            content: { _ in
                AnyView(
                    DokiPosterTile(
                        subject: subject,
                        watched: model.resolvedFollowState(for: subject.id) == .completed,
                        width: 230,
                        detail: browser.staffLabelBySubjectID[subject.id] ?? (subject.year > 0 ? String(subject.year) : nil),
                        rating: subject.rating,
                        focusRing: TVDesignTokens.adaptivePosterFocusRing
                    )
                )
            },
            select: {
                focusID = "studio-item-\(subject.id)"
                if previewID == nil {
                    withAnimation(PosterPreviewMotion.animation(reduced: reduceMotion)) {
                        previewID = subject.id
                    }
                } else {
                    model.pushSubjectRoute(.subject(subject.id))
                }
            }
        )
    }

    private func studioHeaderView(
        _ browser: StudioProfileBrowseModel,
        facts: StudioProfileFacts,
        stats: StudioStatsSummary,
        pilgrimage: StudioPilgrimageProgress,
        accent: Color
    ) -> some View {
        let onDarkCinema = !showcaseSlides.isEmpty || scheme == .dark
        let logoURLs = browser.heroLogoURLs
        let logoKey = DokiStudioLogoView.candidateKey(logoURLs)
        let logoPhase = DokiStudioLogoView.resolvedPhase(
            state: logoState,
            urls: logoURLs,
            pixelLimit: 800,
            darkSurface: onDarkCinema,
            maxLogoSize: CGSize(width: 340, height: 96),
            displayScale: displayScale,
            maxUpscale: 1.35,
            minimumLongEdgePixels: 260,
            minimumShortEdgePixels: 46
        )
        let hasDisplayedLogo = logoPhase == .loaded
        let identityLine = facts.editorialIdentityLine(hasRemoteLogo: hasDisplayedLogo)
        let tagline = facts.tagline?.isEmpty == false ? facts.tagline : nil

        return VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: hasDisplayedLogo ? 10 : 8) {
                DokiStudioLogoView(
                    remoteURLs: logoURLs,
                    pixelLimit: 800,
                    maxLogoSize: CGSize(width: 340, height: 96),
                    adaptForDarkSurface: onDarkCinema,
                    maxUpscale: 1.35,
                    minimumLongEdgePixels: 260,
                    minimumShortEdgePixels: 46,
                    onPhaseChange: { phase in
                        logoState.record(key: logoKey, phase: phase)
                    }
                ) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(facts.editorialEyebrowLabel)
                            .font(.system(size: 14, weight: .bold))
                            .tracking(2.0)
                            .foregroundStyle(accent.opacity(0.92))
                        Text(facts.displayName)
                            .font(.system(size: 56, weight: .heavy))
                            .tracking(-0.8)
                            .foregroundStyle(onDarkCinema ? Color.white : Color.primary)
                            .lineLimit(2)
                    }
                }
                .shadow(
                    color: .black.opacity(hasDisplayedLogo ? (onDarkCinema ? 0.50 : 0.10) : 0),
                    radius: hasDisplayedLogo ? (onDarkCinema ? 18 : 8) : 0,
                    y: hasDisplayedLogo ? 4 : 0
                )

                if identityLine != nil || tagline != nil {
                    HStack(alignment: .firstTextBaseline, spacing: 16) {
                        if let identityLine {
                            Text(identityLine)
                                .font(.system(size: hasDisplayedLogo ? 27 : 22, weight: hasDisplayedLogo ? .bold : .medium))
                                .foregroundStyle(
                                    onDarkCinema
                                        ? (hasDisplayedLogo ? Color.white : Color.white.opacity(0.80))
                                        : (hasDisplayedLogo ? Color.primary : Color.secondary)
                                )
                                .lineLimit(1)
                        }
                        if let tagline {
                            Text(tagline)
                                .font(.system(size: hasDisplayedLogo ? 22 : 20, weight: hasDisplayedLogo ? .medium : .semibold))
                                .foregroundStyle(
                                    onDarkCinema
                                        ? (hasDisplayedLogo ? Color.white.opacity(0.78) : accent)
                                        : (hasDisplayedLogo ? Color.secondary : accent)
                                )
                                .lineLimit(1)
                        }
                    }
                }
            }

            let metaParts: [String] = [
                browser.authoritativeTotalCount.map { "共 \($0) 部作品" },
                stats.averageRating.map { String(format: "均分 %.1f", $0) },
                stats.masterpieceCount > 0 ? "8.0+ 佳作 \(stats.masterpieceCount) 部" : nil,
                stats.yearSpan,
                pilgrimage.totalCount > 0 ? "巡礼 \(pilgrimage.engagedCount)/\(pilgrimage.totalCount)（\(pilgrimage.percentage)%）" : nil
            ].compactMap { $0 }.filter { !$0.isEmpty }

            if !metaParts.isEmpty {
                Text(metaParts.joined(separator: "  ·  "))
                    .font(.system(size: 21, weight: .medium).monospacedDigit())
                    .foregroundStyle(onDarkCinema ? Color.white.opacity(0.76) : Color.secondary)
                    .lineLimit(1)
            }

            if !facts.shortSummary.isEmpty {
                Text(facts.shortSummary)
                    .font(.system(size: 21))
                    .foregroundStyle(onDarkCinema ? Color.white.opacity(0.86) : Color.primary.opacity(0.84))
                    .lineLimit(2)
                    .frame(maxWidth: 1080, alignment: .leading)
            }
        }
        .shadow(color: onDarkCinema ? .black.opacity(0.42) : .clear, radius: 12, y: 3)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        .padding(.horizontal, 64)
        .padding(.bottom, 22)
    }

    private func tvMasterpieceTile(subject: Subject, accent: Color, focused: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        let wideURL = model.wideArtworkState(for: subject).previewURL
        return ZStack(alignment: .bottomLeading) {
            DokiArtworkView(
                assetName: subject.backdropAsset ?? subject.posterAsset,
                title: subject.title,
                accentHex: subject.accentHex,
                contentMode: .fill,
                remoteURL: wideURL ?? subject.preferredHeroPosterURL ?? subject.preferredCardPosterURL,
                retainWhileLoading: true,
                imageAlignment: .top,
                pixelLimit: 800
            )
            .frame(width: 400, height: 225)
            .clipped()

            LinearGradient(
                stops: [
                    .init(color: .clear, location: 0.32),
                    .init(color: .black.opacity(0.56), location: 0.68),
                    .init(color: .black.opacity(0.90), location: 1.0)
                ],
                startPoint: .top,
                endPoint: .bottom
            )

            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 10) {
                    if let rating = subject.rating, rating > 0 {
                        Text(String(format: "★ %.1f", rating))
                            .font(.system(size: 18, weight: .bold).monospacedDigit())
                            .foregroundStyle(.orange)
                    }
                    if subject.year > 0 {
                        Text(String(subject.year))
                            .font(.system(size: 17, weight: .medium).monospacedDigit())
                            .foregroundStyle(.white.opacity(0.85))
                    }
                }
                Text(subject.title)
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
            }
            .padding(18)
        }
        .frame(width: 400, height: 225)
        .clipShape(shape)
        .overlay {
            shape.strokeBorder(focused ? Color.white : .white.opacity(0.16), lineWidth: focused ? 4 : 1)
        }
        .task(id: [subject.id, model.wideArtworkTriggerKey(for: subject.id)]) {
            await model.prepareWideArtwork(subject.id)
        }
    }
}


private struct TVStudioFilterSheet: View {
    @Bindable var browser: StudioProfileBrowseModel
    let isTimeline: Bool
    let onClose: () -> Void

    private var accent: Color {
        Color(dokiHex: browser.facts.accentHex)
    }

    private var hasActiveFilter: Bool {
        browser.isFiltered || browser.hideFollowed || (!isTimeline && browser.sortMode != .score)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 34) {
                    HStack(alignment: .center, spacing: 20) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(isTimeline ? "筛选" : "排序与筛选")
                                .font(.system(size: 40, weight: .bold))
                            Text(browser.facts.displayName)
                                .font(DokiType.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if hasActiveFilter {
                            Button {
                                browser.selectedTag = nil
                                browser.pilgrimageFilter = .all
                                browser.roleFilter = .all
                                browser.hideFollowed = false
                                if !isTimeline {
                                    Task { await browser.updateSortMode(.score) }
                                }
                            } label: {
                                Label("重置全部", systemImage: "arrow.counterclockwise")
                                    .padding(.horizontal, 20)
                                    .padding(.vertical, 12)
                            }
                            .buttonStyle(DokiButtonStyle())
                            .accessibilityIdentifier("studio-filter-reset")
                        }
                        Button {
                            onClose()
                        } label: {
                            Label("完成", systemImage: "checkmark")
                                .padding(.horizontal, 22)
                                .padding(.vertical, 12)
                        }
                        .buttonStyle(DokiButtonStyle(prominent: true))
                        .accessibilityIdentifier("studio-filter-done")
                    }

                    // 1. Sort Mode (poster wall only) or fixed chronological order note
                    if isTimeline {
                        filterSection("编年史顺序") {
                            Label(StudioWorksViewMode.timelineOrderCaption, systemImage: "calendar.day.timeline.left")
                                .font(.system(size: 22, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .accessibilityIdentifier("studio-timeline-order-note")
                        }
                    } else {
                        filterSection("排序方式") {
                            HStack(spacing: 18) {
                                ForEach(StudioBrowseSort.allCases) { sort in
                                    let selected = browser.sortMode == sort
                                    Button {
                                        Task { await browser.updateSortMode(sort) }
                                    } label: {
                                        HStack(spacing: 10) {
                                            if selected {
                                                Image(systemName: "checkmark")
                                                    .font(.system(size: 20, weight: .bold))
                                            }
                                            Text(sort.title)
                                                .font(.system(size: 22, weight: .semibold))
                                        }
                                        .padding(.horizontal, 26)
                                        .padding(.vertical, 15)
                                    }
                                    .buttonStyle(DokiButtonStyle(prominent: selected))
                                    .accessibilityIdentifier("studio-sort-\(sort.rawValue)")
                                }
                            }
                        }
                    }

                    // 2. Pilgrimage & Hide Followed
                    let pilgrimage = browser.pilgrimage
                    filterSection("厂牌巡礼（已看 \(pilgrimage.completedCount) · 在追 \(pilgrimage.watchingCount) / \(pilgrimage.totalCount) 部 · \(pilgrimage.percentage)%）") {
                        HStack(spacing: 18) {
                            ForEach(StudioPilgrimageFilter.allCases) { mode in
                                let selected = browser.pilgrimageFilter == mode
                                Button {
                                    browser.pilgrimageFilter = mode
                                } label: {
                                    HStack(spacing: 10) {
                                        if selected {
                                            Image(systemName: "checkmark")
                                                .font(.system(size: 20, weight: .bold))
                                        }
                                        Text(mode.title)
                                            .font(.system(size: 22, weight: .semibold))
                                    }
                                    .padding(.horizontal, 24)
                                    .padding(.vertical, 15)
                                }
                                .buttonStyle(DokiButtonStyle(prominent: selected))
                                .accessibilityIdentifier("studio-pilgrimage-\(mode.rawValue)")
                            }

                            Button {
                                browser.hideFollowed.toggle()
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: browser.hideFollowed ? "eye.slash.fill" : "eye")
                                        .font(.system(size: 20, weight: .semibold))
                                    Text("隐藏已追")
                                        .font(.system(size: 22, weight: .semibold))
                                }
                                .padding(.horizontal, 24)
                                .padding(.vertical, 15)
                            }
                            .buttonStyle(DokiButtonStyle(prominent: browser.hideFollowed))
                            .accessibilityIdentifier("dest-hide-followed")
                        }
                    }

                    // 3. Staff Role Filter (if supported)
                    if browser.supportsRoleFilter {
                        filterSection("参与职责") {
                            HStack(spacing: 18) {
                                ForEach(StudioWorkRoleFilter.allCases) { role in
                                    let selected = browser.roleFilter == role
                                    Button {
                                        browser.roleFilter = role
                                    } label: {
                                        HStack(spacing: 10) {
                                            if selected {
                                                Image(systemName: "checkmark")
                                                    .font(.system(size: 20, weight: .bold))
                                            }
                                            Text(role.title)
                                                .font(.system(size: 22, weight: .semibold))
                                        }
                                        .padding(.horizontal, 24)
                                        .padding(.vertical, 15)
                                    }
                                    .buttonStyle(DokiButtonStyle(prominent: selected))
                                    .accessibilityIdentifier("studio-role-\(role.rawValue)")
                                }
                            }
                        }
                    }

                    // 4. Creative DNA Tags
                    if !browser.topGenreTags.isEmpty {
                        filterSection("创作基因") {
                            LazyVGrid(
                                columns: [GridItem(.adaptive(minimum: 210), spacing: 18)],
                                alignment: .leading,
                                spacing: 18
                            ) {
                                ForEach(browser.topGenreTags) { stat in
                                    let selected = browser.selectedTag == stat.tag
                                    Button {
                                        browser.toggleTag(stat.tag)
                                    } label: {
                                        HStack(spacing: 10) {
                                            Image(systemName: selected ? "checkmark" : "tag")
                                                .font(.system(size: 18, weight: .semibold))
                                            Text(stat.tag)
                                                .font(.system(size: 21, weight: .semibold))
                                            Spacer(minLength: 4)
                                            Text("\(stat.count)")
                                                .font(.system(size: 19, weight: .medium).monospacedDigit())
                                                .opacity(0.75)
                                        }
                                        .padding(.horizontal, 22)
                                        .padding(.vertical, 14)
                                        .frame(maxWidth: .infinity)
                                    }
                                    .buttonStyle(DokiButtonStyle(prominent: selected))
                                    .accessibilityIdentifier("studio-tag-\(stat.tag)")
                                }
                            }
                        }
                    }
                }
                .padding(56)
            }
            .background(DokiBackground())
        }
        .dokiFormPresentation()
    }

    private func filterSection<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(title)
                .font(.system(size: 24, weight: .semibold))
                .foregroundStyle(.secondary)
            content()
        }
    }
}

private struct TVStudioBioSheet: View {
    let facts: StudioProfileFacts
    let logoURLs: [URL]
    var pilgrimage: StudioPilgrimageProgress? = nil
    var ai: AICompanionModel? = nil

    @Environment(\.colorScheme) private var scheme
    @Environment(\.displayScale) private var displayScale
    @State private var logoState = StudioLogoPhaseTracker()

    private var resolvedLogoURLs: [URL] {
        logoURLs
    }

    private var resolvedLogoPhase: StudioLogoLoadPhase {
        DokiStudioLogoView.resolvedPhase(
            state: logoState,
            urls: resolvedLogoURLs,
            pixelLimit: 640,
            darkSurface: scheme == .dark,
            maxLogoSize: CGSize(width: 280, height: 104),
            displayScale: displayScale,
            maxUpscale: 1.35,
            minimumLongEdgePixels: 220
        )
    }

    private var accent: Color {
        Color(dokiHex: facts.accentHex)
    }

    private var metaParts: [String] {
        var parts: [String] = []
        if let founded = facts.founded { parts.append("创立 \(founded)") }
        if let hq = facts.headquarters { parts.append(hq) }
        if let employees = facts.employeeCount { parts.append(employees) }
        if let collects = facts.collectsCount, collects > 0 { parts.append("\(collects.formatted()) 人收藏") }
        return parts
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    HStack(alignment: .center, spacing: resolvedLogoPhase == .loaded ? 30 : 0) {
                        DokiStudioLogoView(
                            remoteURLs: resolvedLogoURLs,
                            pixelLimit: 640,
                            maxLogoSize: CGSize(width: 280, height: 104),
                            maxUpscale: 1.35,
                            minimumLongEdgePixels: 220,
                            onPhaseChange: { phase in
                                logoState.record(key: DokiStudioLogoView.candidateKey(resolvedLogoURLs), phase: phase)
                            }
                        )
                        .frame(
                            width: resolvedLogoPhase == .loaded ? nil : 0,
                            height: resolvedLogoPhase == .loaded ? nil : 0
                        )
                        .opacity(resolvedLogoPhase == .loaded ? 1 : 0)

                        VStack(alignment: .leading, spacing: 8) {
                            Text(facts.displayName)
                                .font(DokiType.pageTitle)
                                .lineLimit(2)
                            if let sub = facts.subtitleName, !sub.isEmpty {
                                Text(sub)
                                    .font(.system(size: 24, weight: .medium))
                                    .foregroundStyle(.secondary)
                            }
                            if let tagline = facts.tagline, !tagline.isEmpty {
                                Text(tagline)
                                    .font(.system(size: 20, weight: .semibold))
                                    .foregroundStyle(accent)
                            }
                        }
                    }

                    if !metaParts.isEmpty {
                        Text(metaParts.joined(separator: "  ·  "))
                            .font(.system(size: 20, weight: .medium))
                            .foregroundStyle(.secondary)
                    }

                    if let pilgrimage, pilgrimage.totalCount > 0 {
                        VStack(alignment: .leading, spacing: 12) {
                            HStack(spacing: 14) {
                                Label("厂牌巡礼", systemImage: "sparkles")
                                    .font(.system(size: 22, weight: .bold))
                                    .foregroundStyle(accent)
                                Text("已看 \(pilgrimage.completedCount) · 在追 \(pilgrimage.watchingCount) / \(pilgrimage.totalCount) 部")
                                    .font(.system(size: 21, weight: .medium).monospacedDigit())
                                    .foregroundStyle(.secondary)
                                if let avg = pilgrimage.averageUserRating {
                                    Text(String(format: "· 我评 %.1f", avg))
                                        .font(.system(size: 21, weight: .semibold).monospacedDigit())
                                        .foregroundStyle(.orange)
                                }
                                Spacer()
                                Text("\(pilgrimage.percentage)%")
                                    .font(.system(size: 24, weight: .bold).monospacedDigit())
                            }
                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(Color.primary.opacity(0.14))
                                    Capsule()
                                        .fill(LinearGradient(colors: [accent, accent.opacity(0.75)], startPoint: .leading, endPoint: .trailing))
                                        .frame(width: max(pilgrimage.engagedCount > 0 ? 12 : 0, geo.size.width * pilgrimage.fraction))
                                }
                            }
                            .frame(height: 8)
                        }
                        .padding(24)
                        .background(
                            Color.primary.opacity(scheme == .dark ? 0.08 : 0.05),
                            in: RoundedRectangle(cornerRadius: 18, style: .continuous)
                        )
                    }

                    Divider().opacity(0.4)

                    if let ai, !facts.cleanedSummary.isEmpty {
                        TVAIMetadataTranslateButton(
                            ai: ai,
                            entityType: .studioBio,
                            entityID: facts.curatedID ?? "person-\(facts.personID ?? 0)",
                            sourceText: facts.cleanedSummary,
                            glossary: TVAITranslationHelper.glossary(for: facts),
                            label: "AI 翻译社史"
                        )
                    }

                    let displayedBio: String = {
                        guard let ai, !facts.cleanedSummary.isEmpty else {
                            return facts.cleanedSummary
                        }
                        return TVAITranslationHelper.displayedText(
                            ai: ai,
                            entityType: .studioBio,
                            entityID: facts.curatedID ?? "person-\(facts.personID ?? 0)",
                            sourceText: facts.cleanedSummary
                        )
                    }()

                    Text(displayedBio.isEmpty ? "暂无简介" : displayedBio)
                        .font(DokiType.body)
                        .lineSpacing(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .focusable()
                }
                .padding(64)
            }
            .background(DokiBackground())
        }
        .dokiReadingPresentation(text: facts.cleanedSummary, minimumHeight: 520)
    }
}
