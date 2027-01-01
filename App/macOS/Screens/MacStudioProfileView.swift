import AppKit
import SwiftUI
import DokiCore
import DokiUI
import DokiAI
import DokiAppCore

// MARK: - Detail Studio Brand Card (Mac)

struct MacDetailStudioCard: View {
    let studio: SubjectStudioEntry
    let route: AppRoute?
    let fallbackAccentHex: String

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @State private var hovering = false

    private var brandTint: Color {
        Color(dokiHex: studio.accentHex ?? fallbackAccentHex)
    }

    var body: some View {
        Group {
            if let route {
                NavigationLink(value: route) {
                    cardContent
                }
                .buttonStyle(MacCardTapButtonStyle(pressedScale: 0.985))
                .macDebouncedHover(isHovering: $hovering)
            } else {
                cardContent
            }
        }
        .help("\(studio.displayName) · \(studio.roleLabel)")
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(studio.displayName)，\(studio.roleLabel)")
        .accessibilityIdentifier("detail-studio-\(studio.id)")
    }

    private var cardContent: some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)

        return VStack(spacing: 8) {
            studioArtwork
                .frame(maxWidth: .infinity, minHeight: 58, maxHeight: .infinity)
                .padding(.horizontal, 22)
                .padding(.top, 16)

            Text(studio.displayName)
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .truncationMode(.tail)
                .padding(.horizontal, 14)
                .padding(.bottom, 14)
        }
        .frame(width: 194, height: 126)
        .background {
            if reduceTransparency {
                shape.fill(MacDesignTokens.surface1(for: scheme, reduceTransparency: true))
            } else {
                shape.fill(.ultraThinMaterial)
                shape.fill(
                    LinearGradient(
                        colors: scheme == .dark
                            ? [
                                Color.white.opacity(hovering ? 0.13 : 0.08),
                                Color.white.opacity(hovering ? 0.05 : 0.025)
                            ]
                            : [
                                Color.white.opacity(hovering ? 0.74 : 0.58),
                                Color.white.opacity(hovering ? 0.50 : 0.36)
                            ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
            }
        }
        .overlay {
            if reduceTransparency {
                shape.strokeBorder(
                    MacDesignTokens.hairline(for: scheme, hovering: hovering),
                    lineWidth: hovering ? 1.0 : 0.65
                )
            } else {
                shape.strokeBorder(
                    LinearGradient(
                        colors: scheme == .dark
                            ? [
                                Color.white.opacity(hovering ? 0.42 : 0.25),
                                Color.white.opacity(hovering ? 0.14 : 0.07),
                                Color.white.opacity(0.04)
                            ]
                            : [
                                Color.white.opacity(0.92),
                                Color.black.opacity(hovering ? 0.16 : 0.08)
                            ],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: hovering ? 1.0 : 0.75
                )
            }
        }
        .shadow(
            color: .black.opacity(hovering ? (scheme == .dark ? 0.32 : 0.11) : (scheme == .dark ? 0.18 : 0.05)),
            radius: hovering ? 12 : 6,
            y: hovering ? 5 : 2
        )
        .scaleEffect(hovering && !reduceMotion ? 1.022 : 1.0)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: hovering)
    }

    @ViewBuilder
    private var studioArtwork: some View {
        DokiStudioLogoView(
            remoteURLs: studio.logoURLs,
            pixelLimit: 480,
            maxLogoSize: CGSize(width: 146, height: 58),
            maxUpscale: 1.4
        )
        .frame(maxWidth: 146, maxHeight: 58)
    }
}

// MARK: - Studio / Producer Profile Gallery Page (Mac)

private enum MacStudioViewMode: String, CaseIterable, Identifiable {
    case grid
    case timeline
    case list

    var id: String { rawValue }

    /// Chronological timeline has a fixed year-descending order; only the
    /// poster wall and list honor the sort picker.
    var supportsSorting: Bool { self != .timeline }
}

struct MacStudioProfileView: View {
    @Bindable var model: AppModel
    let target: StudioProfileTarget

    @AppStorage("doki.mac.studio.viewMode") private var storedViewMode = MacStudioViewMode.grid.rawValue
    @Environment(\.dokiPureBlackDark) private var pureBlack
    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @Environment(\.displayScale) private var displayScale
    @Environment(\.dokiOpenAIContext) private var openAIContext

    @State private var browser: StudioProfileBrowseModel?
    @State private var measuredWidth: CGFloat = 1040
    @State private var showFullBio = false
    @State private var activeSlideIndex = 0
    @State private var extractor = SubjectPosterColorExtractor.shared
    @State private var logoState = StudioLogoPhaseTracker()

    private var viewMode: MacStudioViewMode {
        MacStudioViewMode(rawValue: storedViewMode) ?? .grid
    }

    private var viewModeBinding: Binding<MacStudioViewMode> {
        Binding(
            get: { viewMode },
            set: { storedViewMode = $0.rawValue }
        )
    }

    private var listMode: Bool {
        viewMode == .list
    }

    private var layoutMetrics: (columns: Int, width: CGFloat, height: CGFloat) {
        MacCatalogLogic.cardSize(for: measuredWidth)
    }

    private var heroHeight: CGFloat {
        min(480, max(400, measuredWidth * 0.40))
    }

    private func showcaseSlides(for browser: StudioProfileBrowseModel) -> [DokiStudioShowcaseSlide] {
        browser.showcaseSubjects.map { subject in
            DokiStudioShowcaseSlide(
                subject: subject,
                wideURL: model.wideArtworkState(for: subject).previewURL
            )
        }
    }

    private func activeSlide(in slides: [DokiStudioShowcaseSlide]) -> DokiStudioShowcaseSlide? {
        guard !slides.isEmpty else { return nil }
        return slides[DokiStudioShowcaseMotion.wrappedIndex(activeSlideIndex, count: slides.count)]
    }

    private func activeThemeSubject(for currentSlide: DokiStudioShowcaseSlide?) -> Subject? {
        currentSlide?.subject
            ?? browser?.showcaseSubjects.first
            ?? browser?.featuredMasterpieces.first
    }

    private func resolvedThemePalette(for currentSlide: DokiStudioShowcaseSlide?) -> SubjectThemePalette {
        extractor.themePalette(for: activeThemeSubject(for: currentSlide), scheme: .dark, pureBlack: pureBlack)
    }

    var body: some View {
        let metrics = layoutMetrics
        let slides = browser.map(showcaseSlides(for:)) ?? []
        let currentSlide = activeSlide(in: slides)
        let themeSubject = activeThemeSubject(for: currentSlide)
        let themePalette = resolvedThemePalette(for: currentSlide)

        ScrollView {
            LazyVStack(alignment: .leading, spacing: 26) {
                if let browser {
                    studioHeroGallery(browser, currentSlide: currentSlide, themePalette: themePalette)

                    if !browser.topGenreTags.isEmpty {
                        creativeDNARow(browser, themePalette: themePalette)
                            .padding(.top, -14)
                    }

                    if !browser.featuredMasterpieces.isEmpty && !browser.isFiltered {
                        featuredMasterpiecesSection(browser, themePalette: themePalette)
                    }

                    catalogSection(browser, metrics: metrics, themePalette: themePalette)
                } else {
                    ProgressView("正在加载厂牌殿堂…")
                        .tint(.white)
                        .foregroundStyle(.white.opacity(0.76))
                        .frame(maxWidth: .infinity, minHeight: 360)
                }
            }
            .padding(.bottom, 52)
        }
        .macPreserveScrollOffset()
        .dokiScrollActivity()
        .modifier(
            MacStudioScrollChrome(
                subject: themeSubject,
                title: browser?.facts.displayName ?? "动画厂牌",
                threshold: max(200, heroHeight - 96)
            )
        )
        .macDebouncedWidth(debounceMilliseconds: 120, threshold: 12) { width in
            measuredWidth = width
        }
        .background {
            SharedFullPageThemeBackground(
                subject: themeSubject,
                preferBackdrop: true,
                wideURL: currentSlide?.wideURL,
                allowLegacyBackdrop: false
            )
            .environment(\.colorScheme, .dark)
            .modifier(MacDetailBackgroundExtensionModifier())
        }
        .environment(\.colorScheme, .dark)
        .ignoresSafeArea(.container, edges: .top)
        .modifier(
            MacStudioToolbarChromeModifier(
                hasBrowser: browser != nil,
                viewModeBinding: viewModeBinding,
                persona: model.ai.activePersona,
                isAIStreaming: model.ai.isStreaming,
                onAskAI: {
                    guard let browser else { return }
                    let ctx: AIPageContext = .studio(
                        curatedID: browser.facts.curatedID,
                        personID: browser.facts.personID,
                        name: browser.facts.displayName,
                        workCount: browser.pilgrimage.totalCount
                    )
                    if let openAIContext {
                        openAIContext(ctx)
                    } else {
                        NotificationCenter.default.post(name: .dokiMacOpenAIContext, object: ctx)
                    }
                },
                filterMenu: {
                    if let browser {
                        studioFilterToolbarMenu(browser)
                    }
                },
                moreMenu: {
                    if let browser {
                        studioMoreToolbarMenu(browser)
                    }
                }
            )
        )
        .sheet(isPresented: $showFullBio) {
            if let browser {
                studioBioSheet(browser.facts, pilgrimage: browser.pilgrimage)
            }
        }
        .accessibilityIdentifier("studio-profile-root")
        .onAppear {
            if let browser {
                NotificationCenter.default.post(
                    name: .dokiMacSetVisibleAIContext,
                    object: AIPageContext.studio(
                        curatedID: browser.facts.curatedID,
                        personID: browser.facts.personID,
                        name: browser.facts.displayName,
                        workCount: browser.pilgrimage.totalCount
                    )
                )
            }
        }
        .onChange(of: browser?.facts.displayName) { _, _ in
            if let browser {
                NotificationCenter.default.post(
                    name: .dokiMacSetVisibleAIContext,
                    object: AIPageContext.studio(
                        curatedID: browser.facts.curatedID,
                        personID: browser.facts.personID,
                        name: browser.facts.displayName,
                        workCount: browser.pilgrimage.totalCount
                    )
                )
            }
        }
        .onDisappear {
            NotificationCenter.default.post(name: .dokiMacSetVisibleAIContext, object: nil)
        }
        .task(id: target) {
            let current: StudioProfileBrowseModel
            if let existing = browser, existing.target == target {
                current = existing
            } else {
                current = StudioProfileBrowseModel(app: model, target: target)
                browser = current
                activeSlideIndex = 0
            }
            await current.loadInitialIfNeeded()
        }
        .task(id: "\(currentSlide?.subject.id ?? "none")|\(currentSlide?.wideURL?.absoluteString ?? "")") {
            if let subject = currentSlide?.subject {
                await model.prepareWideArtwork(subject.id)
                let resolvedWideURL = model.wideArtworkState(for: subject).previewURL ?? currentSlide?.wideURL
                await extractor.primeIfNeeded(
                    for: subject,
                    preferBackdrop: true,
                    wideURL: resolvedWideURL,
                    allowLegacyBackdrop: true
                )
            }
        }
        .task(id: "mac-studio-showcase-\(slides.map(\.id).joined(separator: ","))-\(reduceMotion)") {
            guard slides.count > 1, !reduceMotion, !model.usesFixtures else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(DokiStudioShowcaseMotion.slideDuration))
                guard !Task.isCancelled else { return }
                withAnimation(.easeInOut(duration: DokiStudioShowcaseMotion.crossfadeDuration)) {
                    activeSlideIndex = (activeSlideIndex + 1) % slides.count
                }
            }
        }
    }

    // MARK: - Consolidated Native Toolbar Menus

    private func studioFilterToolbarMenu(_ browser: StudioProfileBrowseModel) -> some View {
        let hasActiveFilter = browser.isFiltered || browser.hideFollowed
        let pilgrimage = browser.pilgrimage
        let timelineMode = !viewMode.supportsSorting

        return Menu {
            if timelineMode {
                Section("编年史顺序") {
                    Text(StudioWorksViewMode.timelineOrderCaption)
                        .accessibilityIdentifier("studio-timeline-order-note")
                }
            } else {
                Section("排序方式") {
                    Picker("排序", selection: Binding(
                        get: { browser.sortMode },
                        set: { next in Task { await browser.updateSortMode(next) } }
                    )) {
                        ForEach(StudioBrowseSort.allCases) { sort in
                            Text(sort.title).tag(sort)
                        }
                    }
                }
            }

            Section("厂牌巡礼（\(pilgrimage.engagedCount)/\(pilgrimage.totalCount) · \(pilgrimage.percentage)%）") {
                Picker("巡礼筛选", selection: Binding(
                    get: { browser.pilgrimageFilter },
                    set: { browser.pilgrimageFilter = $0 }
                )) {
                    ForEach(StudioPilgrimageFilter.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }

                Toggle(isOn: Binding(
                    get: { browser.hideFollowed },
                    set: { browser.hideFollowed = $0 }
                )) {
                    Label("隐藏已追", systemImage: browser.hideFollowed ? "eye.slash.fill" : "eye.slash")
                }
            }

            if browser.supportsRoleFilter {
                Section("参与职责") {
                    Picker("参与职责", selection: Binding(
                        get: { browser.roleFilter },
                        set: { browser.roleFilter = $0 }
                    )) {
                        ForEach(StudioWorkRoleFilter.allCases) { role in
                            Text(role.title).tag(role)
                        }
                    }
                }
            }

            if hasActiveFilter {
                Divider()
                Button(role: .destructive) {
                    browser.selectedTag = nil
                    browser.pilgrimageFilter = .all
                    browser.roleFilter = .all
                    browser.hideFollowed = false
                } label: {
                    Label("重置全部筛选", systemImage: "arrow.counterclockwise")
                }
            }
        } label: {
            Label(
                timelineMode ? "筛选" : "筛选与排序",
                systemImage: hasActiveFilter
                    ? "line.3.horizontal.decrease.circle.fill"
                    : "line.3.horizontal.decrease.circle"
            )
        }
        .help(timelineMode ? "编年史按年份倒序排列；可调整巡礼与职责筛选" : "排序、巡礼筛选与隐藏已追")
        .accessibilityIdentifier("studio-filter-menu")
    }

    private func studioMoreToolbarMenu(_ browser: StudioProfileBrowseModel) -> some View {
        let pilgrimage = browser.pilgrimage
        let facts = browser.facts

        return Menu {
            Section("厂牌巡礼") {
                Text("已看 \(pilgrimage.completedCount) · 在追 \(pilgrimage.watchingCount) / \(pilgrimage.totalCount) 部（\(pilgrimage.percentage)%）")
                if let avg = pilgrimage.averageUserRating {
                    Text(String(format: "我的均分 %.1f", avg))
                }
            }

            Section("厂牌档案") {
                Button {
                    showFullBio = true
                } label: {
                    Label("阅读社史与官方档案", systemImage: "text.book.closed")
                }

                ForEach(facts.links.prefix(4)) { link in
                    Button {
                        NSWorkspace.shared.open(link.url)
                    } label: {
                        Label(link.title, systemImage: link.systemImage)
                    }
                }
            }
        } label: {
            Label("更多", systemImage: "ellipsis.circle")
        }
        .help("厂牌巡礼与官方档案")
        .accessibilityIdentifier("studio-info-menu")
    }

    // MARK: - Full-Bleed Widescreen Cinema Hero (Optical Bokeh + Zero-Seam Alpha Melt)

    @ViewBuilder
    private func studioHeroGallery(
        _ browser: StudioProfileBrowseModel,
        currentSlide: DokiStudioShowcaseSlide?,
        themePalette: SubjectThemePalette
    ) -> some View {
        let facts = browser.facts
        let accent = themePalette.badgeTint
        let meltBase = pureBlack ? Color.black : themePalette.heroMelt
        let stageHeight = heroHeight
        let wideState = currentSlide.map { model.wideArtworkState(for: $0.subject) }

        ZStack(alignment: .bottomLeading) {
            MacStudioHeroBackdropStage(
                subject: currentSlide?.subject,
                wideState: wideState,
                heroHeight: stageHeight,
                activeMelt: meltBase,
                accentColor: accent,
                usesFixtures: model.usesFixtures
            )

            identityStage(browser, facts: facts, accent: accent)
                .frame(maxWidth: min(640, max(380, measuredWidth - MacDesignTokens.horizontalInset * 2)), alignment: .leading)
                .padding(.horizontal, MacDesignTokens.horizontalInset)
                .padding(.bottom, 22)
        }
        .frame(maxWidth: .infinity)
        .frame(height: stageHeight, alignment: .bottomLeading)
    }

    private func identityStage(
        _ browser: StudioProfileBrowseModel,
        facts: StudioProfileFacts,
        accent: Color
    ) -> some View {
        let logoURLs = browser.heroLogoURLs
        let logoKey = DokiStudioLogoView.candidateKey(logoURLs)
        let logoPhase = DokiStudioLogoView.resolvedPhase(
            state: logoState,
            urls: logoURLs,
            pixelLimit: 800,
            darkSurface: true,
            maxLogoSize: CGSize(width: 280, height: 80),
            displayScale: displayScale,
            maxUpscale: 1.35,
            minimumLongEdgePixels: 240,
            minimumShortEdgePixels: 42
        )
        let hasDisplayedLogo = logoPhase == .loaded
        let statsSegments = editorialStatsSegments(browser)

        return VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: hasDisplayedLogo ? 9 : 6) {
                studioHeroLogoSlot(
                    facts: facts,
                    logoURLs: logoURLs,
                    logoKey: logoKey,
                    accent: accent,
                    showsShadow: hasDisplayedLogo
                )

                let identityLine = facts.editorialIdentityLine(hasRemoteLogo: hasDisplayedLogo)
                let tagline = facts.tagline?.isEmpty == false ? facts.tagline : nil
                if identityLine != nil || tagline != nil {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        if let identityLine {
                            Text(identityLine)
                                .font(.system(size: hasDisplayedLogo ? 15.5 : 14.5, weight: hasDisplayedLogo ? .semibold : .medium))
                                .foregroundStyle(.white.opacity(hasDisplayedLogo ? 0.90 : 0.78))
                                .lineLimit(1)
                        }

                        if let tagline {
                            Text(tagline)
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundStyle(accent)
                                .lineLimit(1)
                        }
                    }
                }
            }

            if !statsSegments.isEmpty {
                Text(statsSegments.joined(separator: "  ·  "))
                    .font(.system(size: 12.5, weight: .medium).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.72))
                    .lineLimit(1)
            }

            if !facts.shortSummary.isEmpty {
                let fullBio = facts.cleanedSummary.isEmpty ? facts.shortSummary : facts.cleanedSummary
                let entityKey = facts.curatedID ?? "person-\(facts.personID ?? 0)"
                let displayedBio = model.ai.isShowingTranslatedMetadata(
                    entityType: .studioBio,
                    entityID: entityKey,
                    sourceText: fullBio
                ) ? (model.ai.cachedTranslation(
                    entityType: .studioBio,
                    entityID: entityKey,
                    sourceText: fullBio
                ) ?? facts.shortSummary) : facts.shortSummary

                VStack(alignment: .leading, spacing: 6) {
                    Text(displayedBio)
                        .font(.system(size: 13.5))
                        .lineSpacing(4.5)
                        .foregroundStyle(.white.opacity(0.84))
                        .lineLimit(2)
                        .frame(maxWidth: 580, alignment: .leading)

                    HStack(spacing: 12) {
                        Button {
                            showFullBio = true
                        } label: {
                            HStack(spacing: 4) {
                                Text(facts.links.isEmpty ? "阅读完整社史与简介" : "阅读社史与官方档案")
                                Image(systemName: "chevron.right")
                                    .font(.caption2.weight(.bold))
                            }
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(accent)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("studio-read-full-bio")

                        SharedAIMetadataTranslatePill(
                            ai: model.ai,
                            entityType: .studioBio,
                            entityID: entityKey,
                            sourceText: fullBio,
                            glossary: AITranslationGlossaryBuilder.forStudio(facts),
                            compactLabel: "译社史",
                            inlineError: false
                        )
                    }

                    if !model.ai.isTranslatingMetadata(entityType: .studioBio, entityID: entityKey, sourceText: fullBio),
                       let err = model.ai.translationError(entityType: .studioBio, entityID: entityKey, sourceText: fullBio) {
                        SharedAIMetadataTranslationErrorRow(
                            ai: model.ai,
                            entityType: .studioBio,
                            entityID: entityKey,
                            sourceText: fullBio,
                            glossary: AITranslationGlossaryBuilder.forStudio(facts),
                            errorText: err
                        )
                    }
                }
            } else if browser.isProfileLoading {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.mini).tint(.white)
                    Text("正在读取厂牌简介与档案…")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.68))
                }
            }
        }
        .shadow(color: .black.opacity(0.32), radius: 10, y: 2)
    }

    private func studioHeroLogoSlot(
        facts: StudioProfileFacts,
        logoURLs: [URL],
        logoKey: String,
        accent: Color,
        showsShadow: Bool
    ) -> some View {
        DokiStudioLogoView(
            remoteURLs: logoURLs,
            pixelLimit: 800,
            maxLogoSize: CGSize(width: 280, height: 80),
            adaptForDarkSurface: true,
            maxUpscale: 1.35,
            minimumLongEdgePixels: 240,
            minimumShortEdgePixels: 42,
            onPhaseChange: { phase in
                logoState.record(key: logoKey, phase: phase)
            }
        ) {
            VStack(alignment: .leading, spacing: 5) {
                Text(facts.editorialEyebrowLabel)
                    .font(.system(size: 10.5, weight: .bold))
                    .tracking(1.6)
                    .foregroundStyle(accent.opacity(0.92))
                Text(facts.displayName)
                    .font(.system(size: 42, weight: .heavy))
                    .tracking(-0.8)
                    .foregroundStyle(.white)
                    .lineLimit(2)
            }
        }
        .shadow(
            color: .black.opacity(showsShadow ? 0.42 : 0),
            radius: showsShadow ? 14 : 0,
            y: showsShadow ? 4 : 0
        )
    }

    private func editorialStatsSegments(_ browser: StudioProfileBrowseModel) -> [String] {
        let stats = browser.stats
        let pilgrimage = browser.pilgrimage
        var parts: [String] = []
        if let total = browser.authoritativeTotalCount, total > 0 {
            parts.append("共 \(total) 部作品")
        }
        if let avg = stats.averageRating {
            parts.append(String(format: "均分 %.1f", avg))
        }
        if stats.masterpieceCount > 0 {
            parts.append("\(stats.masterpieceCount) 部 8.0+ 佳作")
        }
        if let span = stats.yearSpan {
            parts.append(span)
        }
        if pilgrimage.totalCount > 0 {
            parts.append("巡礼 \(pilgrimage.engagedCount)/\(pilgrimage.totalCount)")
        }
        return parts
    }

    // MARK: - Single-Row Borderless Creative DNA Strip

    private func creativeDNARow(
        _ browser: StudioProfileBrowseModel,
        themePalette: SubjectThemePalette
    ) -> some View {
        let tags = browser.topGenreTags
        let accent = themePalette.badgeTint

        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(tags) { stat in
                    let active = browser.selectedTag == stat.tag
                    Button {
                        browser.toggleTag(stat.tag)
                    } label: {
                        HStack(spacing: 4.5) {
                            Text(stat.tag)
                                .font(.caption.weight(active ? .bold : .medium))
                            Text("\(stat.count)")
                                .font(.caption2.monospacedDigit())
                                .opacity(active ? 0.90 : 0.60)
                        }
                        .foregroundStyle(active ? .white : .white.opacity(0.88))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(
                            active
                                ? AnyShapeStyle(accent)
                                : AnyShapeStyle(
                                    reduceTransparency
                                        ? MacDesignTokens.surface2(for: .dark, reduceTransparency: true)
                                        : Color.white.opacity(0.085)
                                ),
                            in: Capsule()
                        )
                        .overlay {
                            Capsule().strokeBorder(
                                active ? accent.opacity(0.6) : Color.white.opacity(0.14),
                                lineWidth: 0.6
                            )
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("studio-dna-tag-\(stat.tag)")
                }

                if browser.selectedTag != nil {
                    Button("清除筛选") { browser.selectedTag = nil }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(accent)
                        .buttonStyle(.plain)
                        .padding(.leading, 4)
                }
            }
            .padding(.horizontal, MacDesignTokens.horizontalInset)
        }
        .accessibilityIdentifier("studio-dna-tag-row")
    }

    // MARK: - Featured Masterpieces Rail (16:9 Showcase)

    private func featuredMasterpiecesSection(
        _ browser: StudioProfileBrowseModel,
        themePalette: SubjectThemePalette
    ) -> some View {
        let accent = themePalette.badgeTint
        return VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text("SIGNATURE WORKS")
                    .font(.system(size: 10.5, weight: .bold))
                    .tracking(1.4)
                    .foregroundStyle(accent.opacity(0.86))
                Text("镇社代表作")
                    .font(.system(size: 21, weight: .bold))
                    .tracking(-0.2)
            }
            .padding(.horizontal, MacDesignTokens.horizontalInset)

            MacHorizontalRail {
                LazyHStack(alignment: .top, spacing: 16) {
                    ForEach(browser.featuredMasterpieces) { subject in
                        MacStudioMasterpieceCard(
                            subject: subject,
                            accent: accent,
                            isFollowed: isFollowed(subject),
                            model: model
                        )
                    }
                }
                .padding(.vertical, 4)
            }
        }
        .accessibilityIdentifier("studio-featured-masterpieces")
    }

    // MARK: - Works Catalog Section (Grid / List / Chronological Decades)

    @ViewBuilder
    private func catalogSection(
        _ browser: StudioProfileBrowseModel,
        metrics: (columns: Int, width: CGFloat, height: CGFloat),
        themePalette: SubjectThemePalette
    ) -> some View {
        let accent = themePalette.badgeTint
        let subjects = browser.displayedSubjects

        // Flattened directly into the outer LazyVStack (no nested lazy container).
        // The outer stack uses 26pt spacing; negative top padding restores this
        // section's original 16pt rhythm without changing any visual padding.
        // Section bar + role filter / active filters
        HStack(alignment: .center, spacing: 12) {
                Text(viewMode == .timeline ? "编年史" : "全部作品")
                    .font(.system(size: 20, weight: .bold))
                    .tracking(-0.2)

                if let countLabel = browser.catalogCountLabel {
                    Text(countLabel)
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(
                            MacDesignTokens.surface2(for: .dark, reduceTransparency: reduceTransparency),
                            in: Capsule()
                        )
                }

                if browser.isAutoDraining {
                    ProgressView()
                        .controlSize(.mini)
                }

                if let selectedTag = browser.selectedTag {
                    Button {
                        browser.selectedTag = nil
                    } label: {
                        HStack(spacing: 4) {
                            Text("题材：\(selectedTag)")
                            Image(systemName: "xmark.circle.fill")
                                .font(.caption2)
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3.5)
                        .background(accent, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }

                if browser.pilgrimageFilter != .all {
                    Button {
                        browser.pilgrimageFilter = .all
                    } label: {
                        HStack(spacing: 4) {
                            Text(browser.pilgrimageFilter.title)
                            Image(systemName: "xmark.circle.fill")
                                .font(.caption2)
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3.5)
                        .background(accent, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }

                if browser.hideFollowed {
                    Button {
                        browser.hideFollowed = false
                    } label: {
                        HStack(spacing: 4) {
                            Text("已隐藏在追")
                            Image(systemName: "xmark.circle.fill")
                                .font(.caption2)
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3.5)
                        .background(
                            MacDesignTokens.surface2(for: .dark, reduceTransparency: reduceTransparency),
                            in: Capsule()
                        )
                    }
                    .buttonStyle(.plain)
                }

                Spacer()

                if browser.supportsRoleFilter {
                    Picker("参与职责", selection: Binding(
                        get: { browser.roleFilter },
                        set: { browser.roleFilter = $0 }
                    )) {
                        ForEach(StudioWorkRoleFilter.allCases) { role in
                            Text(role.title).tag(role)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 240)
                }
            }
            .padding(.horizontal, MacDesignTokens.horizontalInset)

            if subjects.isEmpty {
                SharedBrowseStateView(
                    isLoading: browser.isLoading,
                    error: browser.error,
                    isEmpty: true,
                    emptyTitle: browser.isFiltered ? "当前筛选下暂无作品" : "暂无作品",
                    emptySystemImage: "film.stack",
                    emptyDescription: browser.isFiltered
                        ? "可以清除题材标签或巡礼筛选，恢复查看该厂牌的全部作品。"
                        : "内容会在后台自动更新，请稍后再看。",
                    retry: {
                        if browser.isFiltered {
                            browser.selectedTag = nil
                            browser.pilgrimageFilter = .all
                            browser.roleFilter = .all
                        } else {
                            Task { await browser.loadMore() }
                        }
                    }
                )
                .padding(.horizontal, MacDesignTokens.horizontalInset)
                .padding(.top, -10)
            } else if viewMode == .timeline {
                timelineBody(browser, accent: accent)
            } else {
                standardSubjectsGrid(
                    subjects,
                    browser: browser,
                    metrics: metrics,
                    enablePagination: true,
                    topPadding: -10
                )
            }

            if browser.isLoading && !subjects.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    if listMode {
                        MacRichCardSkeletonRow(columns: MacCatalogLogic.listColumns(for: measuredWidth))
                    } else {
                        MacPosterSkeletonRow(
                            columns: metrics.columns,
                            cardWidth: metrics.width,
                            cardHeight: metrics.height
                        )
                    }
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("正在加载更多作品…")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 4)
                }
                .padding(.horizontal, MacDesignTokens.horizontalInset)
                .padding(.top, -10)
            } else if let error = browser.error, !subjects.isEmpty {
                HStack {
                    Text(error).font(.caption).foregroundStyle(.secondary)
                    Button("重试") { Task { await browser.loadMore() } }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .padding(.top, -10)
            }
    }

    @ViewBuilder
    private func timelineBody(
        _ browser: StudioProfileBrowseModel,
        accent: Color
    ) -> some View {
        let groups = browser.timelineYearGroups
        let twoColumns = measuredWidth >= 1140
        ForEach(Array(groups.enumerated()), id: \.element.id) { idx, group in
            MacStudioTimelineYearSection(
                group: group,
                isFirst: idx == 0,
                isLast: idx == groups.count - 1,
                twoColumns: twoColumns,
                accent: accent,
                model: model,
                scheme: .dark,
                reduceTransparency: reduceTransparency
            )
            .padding(.horizontal, MacDesignTokens.horizontalInset)
            .padding(.top, idx == 0 ? -8 : -26)
            .onAppear {
                if idx >= max(0, groups.count - 2), let last = group.entries.last {
                    browser.nearing(last.subject.id, columns: twoColumns ? 2 : 1)
                }
            }
        }
    }

    @ViewBuilder
    private func standardSubjectsGrid(
        _ subjectsSource: [Subject],
        browser: StudioProfileBrowseModel,
        metrics: (columns: Int, width: CGFloat, height: CGFloat),
        enablePagination: Bool,
        topPadding: CGFloat = -10
    ) -> some View {
        if listMode {
            let listCols = MacCatalogLogic.listColumns(for: measuredWidth)
            let subjects = enablePagination
                ? GridRowAlignment.visibleItems(subjectsSource, columns: listCols, hasMore: browser.hasMore)
                : subjectsSource
            let rows = MacGridRows.chunk(subjects, columns: listCols)
            let nearEndIDs = enablePagination
                ? GridRowAlignment.nearEndIDs(in: subjects, columns: listCols, preloadRows: 2)
                : Set<String>()
            ForEach(rows) { row in
                HStack(alignment: .top, spacing: 16) {
                    ForEach(row.items) { subject in
                        MacCatalogRichCard(
                            subject: subject,
                            model: model,
                            followBadgeTitle: followTitle(for: subject),
                            synopsis: MacCatalogLogic.normalizedSynopsis(model.displaySynopsis(for: subject))
                        )
                    }
                    if row.items.count < listCols {
                        ForEach(0..<(listCols - row.items.count), id: \.self) { _ in
                            Color.clear.frame(maxWidth: .infinity)
                        }
                    }
                }
                .padding(.horizontal, MacDesignTokens.horizontalInset)
                .padding(.top, topPadding)
                .onAppear {
                    if enablePagination, let last = row.items.last, nearEndIDs.contains(last.id) {
                        browser.nearing(last.id, columns: listCols)
                    }
                }
            }
        } else {
            let subjects = enablePagination
                ? GridRowAlignment.visibleItems(subjectsSource, columns: metrics.columns, hasMore: browser.hasMore)
                : subjectsSource
            let rows = MacGridRows.chunk(subjects, columns: metrics.columns)
            let nearEndIDs = enablePagination
                ? GridRowAlignment.nearEndIDs(in: subjects, columns: metrics.columns, preloadRows: 2)
                : Set<String>()
            ForEach(rows) { row in
                HStack(alignment: .top, spacing: 18) {
                    ForEach(row.items) { subject in
                        MacPosterCard(
                            subject: subject,
                            width: metrics.width,
                            height: metrics.height,
                            model: model,
                            subtitle: browser.staffLabelBySubjectID[subject.id],
                            isFollowed: isFollowed(subject)
                        )
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, MacDesignTokens.horizontalInset)
                .padding(.top, topPadding)
                .padding(.bottom, 4)
                .onAppear {
                    if enablePagination, let last = row.items.last, nearEndIDs.contains(last.id) {
                        browser.nearing(last.id, columns: metrics.columns)
                    }
                }
            }
        }
    }

    // MARK: - Full Bio Sheet

    private func studioBioSheet(_ facts: StudioProfileFacts, pilgrimage: StudioPilgrimageProgress) -> some View {
        let logoURLs = browser?.heroLogoURLs ?? (facts.logoURL.map { [$0] } ?? [])
        return MacStudioBioSheet(facts: facts, logoURLs: logoURLs, pilgrimage: pilgrimage, ai: model.ai) { showFullBio = false }
    }

    private func isFollowed(_ subject: Subject) -> Bool {
        if model.followOverrides[subject.id] != nil || model.accountCollectionIDs.contains(subject.id) {
            return model.resolvedFollowState(for: subject.id) == .watching
        }
        return false
    }

    private func followTitle(for subject: Subject) -> String? {
        guard model.followOverrides[subject.id] != nil || model.accountCollectionIDs.contains(subject.id) else {
            return nil
        }
        return model.resolvedFollowState(for: subject.id).title
    }
}

// MARK: - Optical Bokeh Studio Hero Backdrop (Zero-Seam CoreImage Stage)

/// Widescreen cinema hero backdrop for `MacStudioProfileView`, reusing
/// `MacHeroBackdropRenderer` (off-main-thread progressive CoreImage bokeh) and
/// a single outer pure-alpha bottom feather `.mask` so the hero melts seamlessly
/// into `SharedFullPageThemeBackground` with zero horizontal seam. Never crops a
/// vertical 2:3 poster into an empty sky; falls back cleanly to a subtle radial
/// aura when no widescreen still is available.
private struct MacStudioHeroBackdropStage: View {
    let subject: Subject?
    let wideState: WideArtworkState?
    let heroHeight: CGFloat
    let activeMelt: Color
    let accentColor: Color
    let usesFixtures: Bool

    @Environment(\.dokiReduceMotion) private var reduceMotion
    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    @State private var extractor = SubjectPosterColorExtractor.shared
    @State private var renderedBitmap: PlatformImage?
    @State private var renderedSourceKey: String?

    private struct ArtworkLoadKey: Equatable {
        let subjectID: String
        let stateKey: String
        let soften: Bool
    }

    private var stateKey: String {
        guard let wideState else { return "none" }
        switch wideState {
        case .resolving: return "resolving"
        case let .ready(wide): return "ready:\(wide.fullURL.absoluteString)"
        case let .mapFallback(url): return "map:\(url.absoluteString)"
        case .unavailable: return "unavailable"
        }
    }

    var body: some View {
        let soften = !reduceTransparency

        ZStack(alignment: .bottom) {
            if let renderedBitmap, !reduceTransparency {
                GeometryReader { geometry in
                    Image(platformImage: renderedBitmap)
                        .resizable()
                        .scaledToFill()
                        .frame(width: geometry.size.width, height: geometry.size.height, alignment: .center)
                }
                .id(renderedSourceKey ?? "none")
                .transition(.opacity)
                .frame(maxWidth: .infinity)
                .frame(height: heroHeight)
                .macScrollParallaxHeader(baseHeight: heroHeight, maxPullScale: 0.14, parallaxFactor: 0.22)
                .clipped()

                // Subtle top scrim for floating Liquid Glass toolbar legibility
                LinearGradient(
                    colors: [Color.black.opacity(0.30), .clear],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 80)
                .frame(maxHeight: .infinity, alignment: .top)

                // Soft bottom reading vignette keeping upper artwork luminous
                LinearGradient(
                    stops: [
                        .init(color: activeMelt.opacity(0.86), location: 0.00),
                        .init(color: Color.black.opacity(0.38), location: 0.32),
                        .init(color: Color.black.opacity(0.10), location: 0.58),
                        .init(color: .clear, location: 0.80)
                    ],
                    startPoint: .bottom,
                    endPoint: .top
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.45), value: activeMelt)
            } else {
                // Luminous ambient studio aura when no widescreen still exists or
                // under Reduce Transparency — never draws an opaque slab.
                RadialGradient(
                    stops: [
                        .init(color: accentColor.opacity(0.26), location: 0.00),
                        .init(color: accentColor.opacity(0.08), location: 0.48),
                        .init(color: .clear, location: 0.86)
                    ],
                    center: UnitPoint(x: 0.68, y: 0.24),
                    startRadius: 20,
                    endRadius: max(420, heroHeight * 1.15)
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .mask {
            LinearGradient(
                stops: [
                    .init(color: .black, location: 0.00),
                    .init(color: .black, location: 0.58),
                    .init(color: .black.opacity(0.76), location: 0.76),
                    .init(color: .black.opacity(0.24), location: 0.90),
                    .init(color: .clear, location: 0.99),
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
        .task(id: ArtworkLoadKey(subjectID: subject?.id ?? "none", stateKey: stateKey, soften: soften)) {
            await loadAndRender(soften: soften)
        }
    }

    private func applyRendered(_ source: PlatformImage, subject: Subject, sourceKey: String, soften: Bool) async {
        guard let cg = source.dokiCGImage else {
            renderedBitmap = source
            renderedSourceKey = sourceKey
            return
        }
        if let prepared = await MacHeroBackdropRenderer.shared.render(cg, soften: soften) {
            guard !Task.isCancelled else { return }
            let image = PlatformImage.dokiFromCGImage(prepared.image)
            if reduceMotion {
                renderedBitmap = image
            } else {
                withAnimation(.easeInOut(duration: 0.55)) {
                    renderedBitmap = image
                }
            }
            renderedSourceKey = sourceKey
            if let color = prepared.color {
                extractor.rememberHeroColor(color, for: subject.id)
            }
        } else {
            renderedBitmap = source
            renderedSourceKey = sourceKey
        }
    }

    private func loadAndRender(soften: Bool) async {
        guard let subject else {
            renderedBitmap = nil
            renderedSourceKey = nil
            return
        }
        let targetKey = "\(subject.id)|\(stateKey)|\(soften)"
        if renderedBitmap != nil, renderedSourceKey == targetKey {
            return
        }

        if usesFixtures {
            if let asset = subject.backdropAsset, let bundled = PlatformImage.dokiNamed(asset) {
                await applyRendered(bundled, subject: subject, sourceKey: targetKey, soften: soften)
            }
            return
        }

        guard let wideState else {
            if let backdropURL = subject.backdropURL,
               let loaded = try? await DokiArtworkView.loadImage(at: backdropURL, pixelLimit: 1_920),
               !Task.isCancelled {
                await applyRendered(loaded, subject: subject, sourceKey: targetKey, soften: soften)
            }
            return
        }

        switch wideState {
        case .resolving:
            if let asset = subject.backdropAsset, let bundled = PlatformImage.dokiNamed(asset) {
                await applyRendered(bundled, subject: subject, sourceKey: "\(targetKey)|bundled", soften: soften)
            }
        case let .ready(wide):
            if let preview = DokiArtworkView.cachedImage(at: wide.previewURL, pixelLimit: 1_600)
                ?? DokiArtworkView.cachedImage(at: wide.previewURL) {
                await applyRendered(preview, subject: subject, sourceKey: "\(targetKey)|preview", soften: soften)
            } else if let loadedPreview = try? await DokiArtworkView.loadImage(at: wide.previewURL, pixelLimit: 1_600),
                      !Task.isCancelled {
                await applyRendered(loadedPreview, subject: subject, sourceKey: "\(targetKey)|preview", soften: soften)
            }
            if let full = try? await DokiArtworkView.loadImage(at: wide.fullURL, pixelLimit: 2_560),
               !Task.isCancelled {
                await applyRendered(full, subject: subject, sourceKey: targetKey, soften: soften)
            }
        case let .mapFallback(url):
            if let cached = DokiArtworkView.cachedImage(at: url, pixelLimit: 1_920)
                ?? DokiArtworkView.cachedImage(at: url) {
                await applyRendered(cached, subject: subject, sourceKey: targetKey, soften: soften)
            } else if let loaded = try? await DokiArtworkView.loadImage(at: url, pixelLimit: 1_920),
                      !Task.isCancelled {
                await applyRendered(loaded, subject: subject, sourceKey: targetKey, soften: soften)
            }
        case .unavailable:
            if let backdropURL = subject.backdropURL,
               let loaded = try? await DokiArtworkView.loadImage(at: backdropURL, pixelLimit: 1_920),
               !Task.isCancelled {
                await applyRendered(loaded, subject: subject, sourceKey: targetKey, soften: soften)
            } else if let asset = subject.backdropAsset, let bundled = PlatformImage.dokiNamed(asset) {
                await applyRendered(bundled, subject: subject, sourceKey: targetKey, soften: soften)
            }
        }
    }
}

// MARK: - Scroll Chrome (Leaf-Isolated)

private struct MacStudioScrolledTopFade: View {
    let subject: Subject?
    let visible: Bool

    @Environment(\.dokiPureBlackDark) private var pureBlack
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @State private var extractor = SubjectPosterColorExtractor.shared

    var body: some View {
        let melt = extractor.themePalette(for: subject, scheme: .dark, pureBlack: pureBlack).heroMelt

        LinearGradient(
            stops: [
                .init(color: melt.opacity(0.94), location: 0.00),
                .init(color: melt.opacity(0.76), location: 0.44),
                .init(color: melt.opacity(0.26), location: 0.80),
                .init(color: .clear, location: 1.00)
            ],
            startPoint: .top,
            endPoint: .bottom
        )
        .frame(height: 76)
        .ignoresSafeArea(edges: .top)
        .opacity(visible ? 1.0 : 0.0)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.24), value: visible)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.45), value: melt)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Keeps `isScrolledPastHeader` out of `MacStudioProfileView.body`. Crossing
/// the hero threshold must only update the window toolbar, never re-evaluate
/// the 583-item catalog wall.
private struct MacStudioScrollChrome: ViewModifier {
    let subject: Subject?
    let title: String
    var threshold: CGFloat = 180

    @Environment(\.dokiReduceMotion) private var reduceMotion
    @State private var isScrolledPastHeader = false

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .top) {
                MacStudioScrolledTopFade(subject: subject, visible: isScrolledPastHeader)
            }
            .onScrollGeometryChange(for: Bool.self) { geo in
                let offsetY = geo.contentOffset.y + geo.contentInsets.top
                return offsetY > threshold
            } action: { _, scrolled in
                guard isScrolledPastHeader != scrolled else { return }
                DispatchQueue.main.async {
                    guard isScrolledPastHeader != scrolled else { return }
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
                        isScrolledPastHeader = scrolled
                    }
                }
            }
            .navigationTitle(isScrolledPastHeader ? title : "")
            .toolbarBackground(.hidden, for: .windowToolbar)
            .scrollEdgeEffectStyle(.soft, for: .top)
            .scrollEdgeEffectHidden(!isScrolledPastHeader, for: .top)
    }
}

// MARK: - Editorial Studio Bio Sheet

private struct MacStudioTimelineYearSection: View {
    let group: StudioTimelineYearGroup
    let isFirst: Bool
    let isLast: Bool
    let twoColumns: Bool
    let accent: Color
    let model: AppModel
    let scheme: ColorScheme
    let reduceTransparency: Bool

    private var railStroke: Color {
        scheme == .dark ? Color.white.opacity(0.16) : Color.black.opacity(0.15)
    }

    var body: some View {
        HStack(alignment: .top, spacing: 20) {
            HStack(alignment: .top, spacing: 10) {
                Text(group.yearLabel)
                    .font(.system(size: 20, weight: .bold).monospacedDigit())
                    .foregroundStyle(.primary)
                    .frame(width: 58, alignment: .trailing)

                VStack(spacing: 0) {
                    Rectangle()
                        .fill(isFirst ? Color.clear : railStroke)
                        .frame(width: 1.5, height: 8)
                    Circle()
                        .fill(accent)
                        .frame(width: 8, height: 8)
                    Rectangle()
                        .fill(isLast ? Color.clear : railStroke)
                        .frame(width: 1.5)
                        .frame(maxHeight: .infinity)
                }
                .frame(width: 10)
            }

            Group {
                if twoColumns {
                    LazyVGrid(
                        columns: [
                            GridItem(.flexible(minimum: 320), spacing: 14, alignment: .top),
                            GridItem(.flexible(minimum: 320), spacing: 14, alignment: .top)
                        ],
                        alignment: .leading,
                        spacing: 14
                    ) {
                        ForEach(group.entries) { entry in
                            MacStudioTimelineCard(
                                entry: entry,
                                model: model,
                                scheme: scheme,
                                reduceTransparency: reduceTransparency
                            )
                        }
                    }
                } else {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        ForEach(group.entries) { entry in
                            MacStudioTimelineCard(
                                entry: entry,
                                model: model,
                                scheme: scheme,
                                reduceTransparency: reduceTransparency
                            )
                        }
                    }
                    .frame(maxWidth: 780, alignment: .leading)
                }
            }
            .padding(.bottom, isLast ? 0 : 24)
        }
    }
}

private struct MacStudioTimelineCard: View {
    let entry: StudioTimelineEntry
    let model: AppModel
    let scheme: ColorScheme
    let reduceTransparency: Bool

    @State private var hovering = false

    private var trackedFollowState: Subject.FollowState? {
        let tracked = model.followOverrides[entry.subject.id] != nil
            || model.accountCollectionIDs.contains(entry.subject.id)
        guard tracked else { return nil }
        return model.resolvedFollowState(for: entry.subject.id)
    }

    var body: some View {
        let cardShape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        let posterShape = RoundedRectangle(cornerRadius: 8, style: .continuous)

        NavigationLink(value: AppRoute.subject(entry.subject.id)) {
            HStack(alignment: .top, spacing: 14) {
                DokiArtworkView(
                    assetName: entry.subject.posterAsset,
                    title: entry.subject.title,
                    accentHex: entry.subject.accentHex,
                    contentMode: .fill,
                    remoteURL: model.usesFixtures ? nil : entry.subject.preferredCardPosterURL,
                    retainWhileLoading: true,
                    pixelLimit: 240
                )
                .frame(width: 64, height: 92)
                .clipShape(posterShape)
                .overlay {
                    posterShape.strokeBorder(MacDesignTokens.hairline(for: scheme, hovering: false), lineWidth: 0.5)
                }

                VStack(alignment: .leading, spacing: 5) {
                    Text(entry.subject.title)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)

                    if let meta = entry.metadataSummary {
                        Text(meta)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    if let role = entry.roleSummary {
                        Text(role)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.primary.opacity(0.84))
                            .lineLimit(1)
                    }

                    Spacer(minLength: 2)

                    if entry.subject.rating != nil || trackedFollowState != nil {
                        HStack(spacing: 10) {
                            if let rating = entry.subject.rating, rating > 0 {
                                HStack(spacing: 4) {
                                    Text("BGM")
                                        .font(.system(size: 9, weight: .heavy))
                                        .foregroundStyle(.secondary)
                                        .padding(.horizontal, 4.5)
                                        .padding(.vertical, 1.5)
                                        .background(
                                            scheme == .dark ? Color.white.opacity(0.12) : Color.black.opacity(0.06),
                                            in: RoundedRectangle(cornerRadius: 4, style: .continuous)
                                        )
                                    Text(String(format: "%.1f", rating))
                                        .font(.system(size: 12.5, weight: .bold).monospacedDigit())
                                        .foregroundStyle(scheme == .dark ? Color(dokiHex: "FFB340") : Color(dokiHex: "B26A00"))
                                }
                            }

                            if let follow = trackedFollowState {
                                HStack(spacing: 4) {
                                    Circle()
                                        .fill(follow == .completed ? Color.green : MacDesignTokens.accent(for: scheme))
                                        .frame(width: 6, height: 6)
                                    Text(follow.title)
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 92, alignment: .topLeading)
            }
            .padding(11)
            .background(
                reduceTransparency
                    ? MacDesignTokens.surface1(for: scheme, reduceTransparency: true)
                    : (scheme == .dark ? Color.white.opacity(hovering ? 0.10 : 0.065) : Color.black.opacity(hovering ? 0.055 : 0.032)),
                in: cardShape
            )
            .overlay {
                cardShape.strokeBorder(MacDesignTokens.hairline(for: scheme, hovering: hovering), lineWidth: 0.7)
            }
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityIdentifier("studio-timeline-work-\(entry.subject.id)")
    }
}

// MARK: - Editorial Studio Bio Sheet

struct MacStudioBioSheet: View {
    let facts: StudioProfileFacts
    var logoURLs: [URL] = []
    var pilgrimage: StudioPilgrimageProgress? = nil
    var ai: AICompanionModel? = nil
    let onClose: () -> Void

    @Environment(\.colorScheme) private var scheme
    @Environment(\.displayScale) private var displayScale
    @State private var logoState = StudioLogoPhaseTracker()

    private var resolvedLogoURLs: [URL] {
        logoURLs.isEmpty ? (facts.logoURL.map { [$0] } ?? []) : logoURLs
    }

    private var resolvedLogoPhase: StudioLogoLoadPhase {
        DokiStudioLogoView.resolvedPhase(
            state: logoState,
            urls: resolvedLogoURLs,
            pixelLimit: 640,
            darkSurface: scheme == .dark,
            maxLogoSize: CGSize(width: 256, height: 84),
            displayScale: displayScale,
            maxUpscale: 1.35,
            minimumLongEdgePixels: 220
        )
    }

    private var chips: [String] {
        var values: [String] = []
        if let tagline = facts.tagline, !tagline.isEmpty { values.append(tagline) }
        if let founded = facts.founded, !founded.isEmpty { values.append("成立 \(founded)") }
        if let headquarters = facts.headquarters, !headquarters.isEmpty { values.append(headquarters) }
        if let collects = facts.collectsCount, collects > 0 { values.append("Bangumi 收藏 \(collects)") }
        return values
    }

    private var factsList: [MacSheetFact] {
        var values: [MacSheetFact] = []
        if let founded = facts.founded, !founded.isEmpty {
            values.append(MacSheetFact(label: "成立", value: founded))
        }
        if let headquarters = facts.headquarters, !headquarters.isEmpty {
            values.append(MacSheetFact(label: "总部", value: headquarters))
        }
        if let leader = facts.leader, !leader.isEmpty {
            values.append(MacSheetFact(label: "代表", value: leader))
        }
        if let employeeCount = facts.employeeCount, !employeeCount.isEmpty {
            values.append(MacSheetFact(label: "员工", value: employeeCount))
        }
        if let collects = facts.collectsCount, collects > 0 {
            values.append(MacSheetFact(label: "Bangumi 收藏", value: "\(collects)"))
        }
        return values
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    MacSheetIdentityHeader(
                        title: facts.displayName,
                        subtitle: facts.subtitleName,
                        chips: chips,
                        titleSize: 28,
                        leadingSpacing: resolvedLogoPhase == .loaded ? 18 : 0
                    ) {
                        logoLockup
                    }

                    if let pilgrimage, pilgrimage.totalCount > 0 {
                        let accent = Color(dokiHex: facts.accentHex)
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 8) {
                                Label("厂牌巡礼", systemImage: "sparkles")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(accent)
                                Text("已看 \(pilgrimage.completedCount) · 在追 \(pilgrimage.watchingCount) / \(pilgrimage.totalCount) 部")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                                if let avg = pilgrimage.averageUserRating {
                                    Text(String(format: "· 我评 %.1f", avg))
                                        .font(.caption.weight(.semibold).monospacedDigit())
                                        .foregroundStyle(.orange)
                                }
                                Spacer()
                                Text("\(pilgrimage.percentage)%")
                                    .font(.caption.weight(.bold).monospacedDigit())
                            }
                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(Color.primary.opacity(0.10))
                                    Capsule()
                                        .fill(LinearGradient(colors: [accent, accent.opacity(0.75)], startPoint: .leading, endPoint: .trailing))
                                        .frame(width: max(pilgrimage.engagedCount > 0 ? 8 : 0, geo.size.width * pilgrimage.fraction))
                                }
                            }
                            .frame(height: 5)
                        }
                        .padding(14)
                        .background(
                            Color.primary.opacity(scheme == .dark ? 0.06 : 0.04),
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                        )
                    }

                    Divider().opacity(scheme == .dark ? 0.24 : 0.40)

                    if facts.cleanedSummary.isEmpty {
                        Text("暂无简介")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    } else {
                        let entityKey = facts.curatedID ?? "person-\(facts.personID ?? 0)"
                        let displayedSummary: String = {
                            guard let ai,
                                  ai.isShowingTranslatedMetadata(
                                      entityType: .studioBio,
                                      entityID: entityKey,
                                      sourceText: facts.cleanedSummary
                                  ),
                                  let translated = ai.cachedTranslation(
                                      entityType: .studioBio,
                                      entityID: entityKey,
                                      sourceText: facts.cleanedSummary
                                  ) else {
                                return facts.cleanedSummary
                            }
                            return translated
                        }()
                        if let ai {
                            SharedAIMetadataTranslatePill(
                                ai: ai,
                                entityType: .studioBio,
                                entityID: entityKey,
                                sourceText: facts.cleanedSummary,
                                glossary: AITranslationGlossaryBuilder.forStudio(facts),
                                compactLabel: "译社史"
                            )
                        }
                        MacSheetProse(paragraphs: BangumiBBCodeCleaner.paragraphs(displayedSummary))
                    }

                    if !factsList.isEmpty {
                        Divider().opacity(scheme == .dark ? 0.24 : 0.40)
                        VStack(alignment: .leading, spacing: 12) {
                            MacSheetSectionLabel(title: "档案")
                            MacSheetFactGrid(facts: factsList)
                        }
                    }

                    if !facts.links.isEmpty {
                        Divider().opacity(scheme == .dark ? 0.24 : 0.40)
                        VStack(alignment: .leading, spacing: 10) {
                            MacSheetSectionLabel(title: "链接")
                            StudioFlowLayout(horizontalSpacing: 8, verticalSpacing: 8) {
                                ForEach(facts.links.prefix(4)) { link in
                                    MacSheetLinkChip(link: link)
                                }
                            }
                        }
                    }
                }
                .frame(maxWidth: 700, alignment: .leading)
                .padding(.horizontal, 28)
                .padding(.top, 24)
                .padding(.bottom, 30)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(MacEditorialSheetBackground(accentHex: facts.accentHex))
            .navigationTitle("\(facts.displayName) · 厂牌简介")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { onClose() }
                        .keyboardShortcut(.cancelAction)
                }
            }
            .macSheetNeutralActions()
        }
        .frame(minWidth: 600, idealWidth: 720, maxWidth: 780, minHeight: 480, idealHeight: 600)
    }

    private var logoLockup: some View {
        DokiStudioLogoView(
            remoteURLs: resolvedLogoURLs,
            pixelLimit: 640,
            maxLogoSize: CGSize(width: 256, height: 84),
            maxUpscale: 1.35,
            minimumLongEdgePixels: 220,
            onPhaseChange: { phase in
                logoState.record(key: DokiStudioLogoView.candidateKey(resolvedLogoURLs), phase: phase)
            }
        )
        .scaleEffect(0.86, anchor: .leading)
        .frame(
            width: resolvedLogoPhase == .loaded ? 150 : 0,
            height: resolvedLogoPhase == .loaded ? 58 : 0,
            alignment: .leading
        )
        .opacity(resolvedLogoPhase == .loaded ? 1 : 0)
        .shadow(
            color: .black.opacity(scheme == .dark ? 0.30 : 0.08),
            radius: scheme == .dark ? 12 : 8,
            y: 3
        )
    }
}

// MARK: - Widescreen Featured Masterpiece Card (Mac)

private struct MacStudioMasterpieceCard: View {
    let subject: Subject
    let accent: Color
    let isFollowed: Bool
    let model: AppModel

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @State private var hovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        let wideURL = model.wideArtworkState(for: subject).previewURL
        NavigationLink(value: AppRoute.subject(subject.id)) {
            ZStack(alignment: .bottomLeading) {
                DokiArtworkView(
                    assetName: subject.backdropAsset ?? subject.posterAsset,
                    title: subject.title,
                    accentHex: subject.accentHex,
                    contentMode: .fill,
                    remoteURL: wideURL ?? subject.preferredHeroPosterURL ?? subject.preferredCardPosterURL,
                    retainWhileLoading: true,
                    imageAlignment: .top,
                    pixelLimit: 720,
                    animateTransition: true
                )
                .frame(width: 312, height: 176)
                .clipped()

                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0.25),
                        .init(color: .black.opacity(0.68), location: 0.72),
                        .init(color: .black.opacity(0.90), location: 1.0)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )

                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        if let rating = subject.rating, rating > 0 {
                            HStack(spacing: 3) {
                                Image(systemName: "star.fill")
                                    .font(.system(size: 10))
                                    .foregroundStyle(.orange)
                                Text(String(format: "%.1f", rating))
                                    .font(.caption.weight(.bold).monospacedDigit())
                                    .foregroundStyle(.white)
                            }
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2.5)
                            .background(.black.opacity(0.55), in: Capsule())
                        }
                        if subject.year > 0 {
                            Text(String(subject.year))
                                .font(.caption2.weight(.semibold).monospacedDigit())
                                .foregroundStyle(.white.opacity(0.88))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2.5)
                                .background(.white.opacity(0.18), in: Capsule())
                        }
                        if isFollowed {
                            Circle()
                                .fill(DokiTheme.accent)
                                .frame(width: 7, height: 7)
                        }
                    }

                    Text(subject.title)
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(.white)
                        .lineLimit(1)

                    if !subject.genres.isEmpty {
                        Text(subject.genres.prefix(3).joined(separator: " · "))
                            .font(.caption2)
                            .foregroundStyle(.white.opacity(0.78))
                            .lineLimit(1)
                    }
                }
                .padding(14)
            }
            .frame(width: 312, height: 176)
            .clipShape(shape)
            .overlay {
                shape.strokeBorder(
                    hovering ? accent.opacity(0.8) : .white.opacity(0.16),
                    lineWidth: hovering ? 1.5 : 0.75
                )
            }
            .shadow(color: .black.opacity(hovering ? 0.30 : 0.16), radius: hovering ? 14 : 8, y: hovering ? 7 : 4)
            .scaleEffect(hovering && !reduceMotion ? 1.02 : 1.0)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: hovering)
        }
        .buttonStyle(MacCardTapButtonStyle(pressedScale: 0.985))
        .macDebouncedHover(isHovering: $hovering)
        .task(id: [subject.id, model.wideArtworkTriggerKey(for: subject.id)]) {
            await model.prepareWideArtwork(subject.id)
        }
    }
}

// MARK: - Lightweight Wrapping Flow Layout

struct StudioFlowLayout: Layout {
    var horizontalSpacing: CGFloat = 8
    var verticalSpacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var lineHeight: CGFloat = 0
        var maxUsedWidth: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > maxWidth {
                x = 0
                y += lineHeight + verticalSpacing
                lineHeight = 0
            }
            maxUsedWidth = max(maxUsedWidth, x + size.width)
            x += size.width + horizontalSpacing
            lineHeight = max(lineHeight, size.height)
        }
        return CGSize(width: maxWidth.isFinite ? maxWidth : maxUsedWidth, height: y + lineHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var rows: [[(LayoutSubview, CGSize)]] = []
        var currentRow: [(LayoutSubview, CGSize)] = []
        var currentX: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if !currentRow.isEmpty && currentX + size.width > bounds.width {
                rows.append(currentRow)
                currentRow = []
                currentX = 0
            }
            currentRow.append((subview, size))
            currentX += size.width + horizontalSpacing
        }
        if !currentRow.isEmpty {
            rows.append(currentRow)
        }

        var y = bounds.minY
        for row in rows {
            let rowHeight = row.map(\.1.height).max() ?? 0
            var x = bounds.minX
            for (subview, size) in row {
                let offsetY = (rowHeight - size.height) / 2
                subview.place(
                    at: CGPoint(x: x, y: y + offsetY),
                    anchor: .topLeading,
                    proposal: ProposedViewSize(size)
                )
                x += size.width + horizontalSpacing
            }
            y += rowHeight + verticalSpacing
        }
    }
}

/// Isolates `MacAICompanionHostState.isContextDrawerVisible` inside a leaf
/// modifier so opening/closing the trailing AI inspector never rebuilds the
/// studio hero gallery, poster grid, or theme backdrop on the open frame.
private struct MacStudioToolbarChromeModifier<FilterMenu: View, MoreMenu: View>: ViewModifier {
    let hasBrowser: Bool
    let viewModeBinding: Binding<MacStudioViewMode>
    let persona: AIPersona
    let isAIStreaming: Bool
    let onAskAI: () -> Void
    @ViewBuilder let filterMenu: () -> FilterMenu
    @ViewBuilder let moreMenu: () -> MoreMenu

    func body(content: Content) -> some View {
        content
            .toolbar {
                if hasBrowser {
                    ToolbarItemGroup(placement: .primaryAction) {
                        filterMenu()

                        Picker("视图", selection: viewModeBinding) {
                            Label("海报墙", systemImage: "square.grid.2x2").tag(MacStudioViewMode.grid)
                            Label("编年史", systemImage: "calendar.day.timeline.left").tag(MacStudioViewMode.timeline)
                            Label("列表", systemImage: "list.bullet.rectangle").tag(MacStudioViewMode.list)
                        }
                        .pickerStyle(.segmented)
                        .frame(width: 128)

                        moreMenu()
                    }
                    ToolbarItem(placement: .primaryAction) {
                        MacAIToolbarButton(
                            persona: persona,
                            isStreaming: isAIStreaming,
                            helpText: "结合当前厂牌向 \(persona.name) 提问 (⌘J)",
                            accessibilityIdentifier: "studio-ask-ai",
                            action: onAskAI
                        )
                    }
                    .sharedBackgroundVisibility(.hidden)
                }
            }
    }
}
