#if os(iOS)
import SwiftUI
import UIKit
import DokiCore
import DokiUI
import DokiAI
import DokiAppCore

// MARK: - Detail Studio Brand Card (iOS)

struct IOSDetailStudioCard: View {
    let studio: SubjectStudioEntry
    let route: AppRoute?
    let fallbackAccentHex: String

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiReduceTransparency) private var reduceTransparency

    private var brandTint: Color {
        Color(dokiHex: studio.accentHex ?? fallbackAccentHex)
    }

    var body: some View {
        Group {
            if let route {
                NavigationLink(value: route) {
                    cardBody
                }
                .buttonStyle(.plain)
            } else {
                cardBody
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(studio.displayName)，\(studio.roleLabel)")
        .accessibilityIdentifier("detail-studio-\(studio.id)")
    }

    private var cardBody: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)

        return VStack(spacing: 6) {
            artwork
                .frame(maxWidth: .infinity, minHeight: 46, maxHeight: .infinity)
                .padding(.horizontal, 18)
                .padding(.top, 14)

            Text(studio.displayName)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .truncationMode(.tail)
                .padding(.horizontal, 12)
                .padding(.bottom, 12)
        }
        .frame(width: 156, height: 104)
        .iosDetailGlassSurface(
            in: shape,
            interactive: route != nil,
            reduceTransparency: reduceTransparency,
            scheme: scheme,
            // The shelf sits over a bright poster/episode boundary; an
            // untinted regular glass can turn the whole card white and make a
            // cutout logo look like it still has the old white plate.
            tint: scheme == .dark ? .black.opacity(0.35) : nil
        )
    }

    @ViewBuilder
    private var artwork: some View {
        DokiStudioLogoView(
            remoteURLs: studio.logoURLs,
            pixelLimit: 480,
            maxLogoSize: CGSize(width: 118, height: 46),
            maxUpscale: 1.5
        )
        .frame(maxWidth: 118, maxHeight: 46)
    }
}

// MARK: - Studio Scroll Chrome (Leaf-Isolated)

@MainActor
@Observable
private final class IOSStudioScrollState {
    var showStickyTitle = false
    var showNavBarMaterial = false

    func update(offset: CGFloat) {
        let nextNav = offset > (showNavBarMaterial ? 154 : 176)
        if nextNav != showNavBarMaterial { showNavBarMaterial = nextNav }
        let nextSticky = offset > (showStickyTitle ? 206 : 228)
        if nextSticky != showStickyTitle { showStickyTitle = nextSticky }
    }
}

/// Ensures pushed dark-cinema studio screens keep crisp light-content status
/// bar typography even when the host iPhone is running in System Light Mode,
/// cleanly restoring `.unspecified` when popping back to light-mode tabs.
private struct IOSStudioDarkStatusBarHost: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> Controller {
        Controller()
    }

    func updateUIViewController(_ uiViewController: Controller, context: Context) {
        uiViewController.applyDarkChrome()
    }

    final class Controller: UIViewController {
        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            applyDarkChrome()
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            applyDarkChrome()
        }

        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            if isMovingFromParent || parent?.isMovingFromParent == true {
                navigationController?.overrideUserInterfaceStyle = .unspecified
                navigationController?.navigationBar.overrideUserInterfaceStyle = .unspecified
                navigationController?.setNeedsStatusBarAppearanceUpdate()
            }
        }

        func applyDarkChrome() {
            guard let nav = navigationController else { return }
            if nav.overrideUserInterfaceStyle != .dark {
                nav.overrideUserInterfaceStyle = .dark
            }
            if nav.navigationBar.overrideUserInterfaceStyle != .dark {
                nav.navigationBar.overrideUserInterfaceStyle = .dark
            }
            nav.setNeedsStatusBarAppearanceUpdate()
        }
    }
}

private struct IOSStudioTopScrollEdgeModifier: ViewModifier {
    let scrollState: IOSStudioScrollState

    func body(content: Content) -> some View {
        content
            .scrollEdgeEffectHidden(!scrollState.showNavBarMaterial, for: .top)
    }
}

private struct IOSStudioNavBarModifier: ViewModifier {
    let title: String
    let scrollState: IOSStudioScrollState

    func body(content: Content) -> some View {
        content
            .navigationTitle(scrollState.showStickyTitle ? title : "")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.visible, for: .navigationBar)
            .toolbar(.hidden, for: .tabBar)
            .toolbarBackground(scrollState.showNavBarMaterial ? .visible : .hidden, for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
    }
}

// MARK: - Studio / Producer Cinematic Brand Hub (iOS)

struct IOSStudioProfileView: View {
    @Bindable var model: AppModel
    let target: StudioProfileTarget
    var zoomNamespace: Namespace.ID? = nil
    var zoomCoordinator: IOSZoomCoordinator? = nil

    @Environment(\.dokiPureBlackDark) private var pureBlack
    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @Environment(\.dokiOpenAIContext) private var openAIContext
    @Environment(\.displayScale) private var displayScale

    @State private var browser: StudioProfileBrowseModel?
    @State private var scrollState = IOSStudioScrollState()
    @State private var viewMode: StudioWorksViewMode = .posterGrid
    @State private var activeSlideIndex = 0
    @State private var scrolledSlideID: String?
    @State private var slideCycleResetToken = 0
    @State private var logoState = StudioLogoPhaseTracker()
    @State private var showFullBio = false
    @State private var extractor = IOSPosterColorExtractor.shared
    #if DEBUG
    @State private var didAutoOpenBio = false
    @State private var didApplyDemoTimeline = false
    #endif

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

    private func syncShowcaseSelection(ids: [String]) {
        guard !ids.isEmpty else {
            scrolledSlideID = nil
            activeSlideIndex = 0
            return
        }
        if let current = scrolledSlideID, let index = ids.firstIndex(of: current), index == activeSlideIndex {
            // Same work still occupies the same slot (e.g. new works appended later).
            return
        }
        // The showcase list was reordered, shrunk, or just became available.
        // Reset to the leading card so the paged scroll offset, page dots and
        // dynamic theme palette never drift apart from the visible artwork.
        activeSlideIndex = 0
        scrolledSlideID = ids[0]
    }

    private func cinemaPalette(for activeSubject: Subject?) -> SubjectThemePalette {
        extractor.themePalette(for: activeSubject, scheme: .dark, pureBlack: pureBlack)
    }

    var body: some View {
        let slides = browser.map(showcaseSlides(for:)) ?? []
        let currentSlide = activeSlide(in: slides)
        let palette = cinemaPalette(for: currentSlide?.subject ?? browser?.heroBackdropSubject)
        let studioAccent = Color(dokiHex: browser?.facts.accentHex ?? "3B82F6")
        let tint = palette.badgeTint

        GeometryReader { geo in
            let isLandscape = geo.size.width > geo.size.height
            let horizontalInset: CGFloat = isLandscape ? 24 : IOSMetrics.horizontalPadding
            let brandStageHeight: CGFloat = isLandscape ? 300 : 430
            let crestTopPad: CGFloat = isLandscape ? 56 : 108

            ZStack(alignment: .top) {
                cinemaCanvas(palette: palette)

                ScrollView {
                    ZStack(alignment: .top) {
                        DokiStudioCinemaBackdrop(
                            slides: slides,
                            activeIndex: activeSlideIndex,
                            accentColor: studioAccent,
                            baseColor: pureBlack ? .black : palette.heroMelt,
                            style: .portraitBrandMist,
                            usesFixtures: model.usesFixtures,
                            darkCanvas: true,
                            animateMotion: false
                        )
                        .frame(height: brandStageHeight)
                        .visualEffect { content, proxy in
                            let minY = proxy.frame(in: .scrollView).minY
                            let pull = reduceMotion ? 0 : max(0, min(minY, 130))
                            let scale = brandStageHeight > 0 ? (1 + pull / brandStageHeight) : 1
                            return content.scaleEffect(scale, anchor: .bottom)
                        }

                        VStack(alignment: .leading, spacing: 20) {
                            if let browser {
                                topStage(
                                    browser,
                                    slides: slides,
                                    palette: palette,
                                    tint: tint,
                                    isLandscape: isLandscape,
                                    crestTopPad: crestTopPad,
                                    horizontalInset: horizontalInset,
                                    viewportWidth: geo.size.width
                                )

                                if !browser.topGenreTags.isEmpty {
                                    creativeDNARail(browser, tint: tint, horizontalInset: horizontalInset)
                                }

                                catalogSection(
                                    browser,
                                    tint: tint,
                                    horizontalInset: horizontalInset
                                )
                            } else {
                                ProgressView("正在加载厂牌殿堂…")
                                    .tint(.white)
                                    .foregroundStyle(.white.opacity(0.78))
                                    .frame(maxWidth: .infinity, minHeight: 320)
                                    .padding(.top, 180)
                            }
                        }
                        .padding(.bottom, 112)
                    }
                }
                .ignoresSafeArea(edges: .top)
                .accessibilityIdentifier("discovery-destination-root")
                .modifier(IOSStudioTopScrollEdgeModifier(scrollState: scrollState))
                .onScrollGeometryChange(for: Int.self) { scrollGeo in
                    let offset = scrollGeo.contentOffset.y + scrollGeo.contentInsets.top
                    if offset > 228 { return 3 }
                    if offset > 206 { return 2 }
                    if offset > 176 { return 1 }
                    if offset > 154 { return 0 }
                    return -1
                } action: { _, band in
                    let probeOffset: CGFloat = switch band {
                    case 3: 240
                    case 2: 215
                    case 1: 185
                    case 0: 165
                    default: 0
                    }
                    scrollState.update(offset: probeOffset)
                }
                .onChange(of: slides.map(\.id), initial: true) { _, ids in
                    syncShowcaseSelection(ids: ids)
                }
                .onChange(of: scrolledSlideID) { oldID, newID in
                    guard let newID, let index = slides.firstIndex(where: { $0.id == newID }) else { return }
                    if activeSlideIndex != index { activeSlideIndex = index }
                    if oldID != newID { slideCycleResetToken &+= 1 }
                }
            }
            .background {
                IOSStudioDarkStatusBarHost()
                    .frame(width: 0, height: 0)
                    .allowsHitTesting(false)
            }
            .overlay(alignment: .bottomTrailing) {
                if let browser {
                    floatingFilterMenu(browser, palette: palette, compact: isLandscape)
                        .padding(.trailing, isLandscape ? 20 : horizontalInset + 4)
                        .padding(.bottom, isLandscape ? 14 : 22)
                }
            }
        }
        .modifier(IOSStudioNavBarModifier(title: browser?.facts.displayName ?? "动画厂牌", scrollState: scrollState))
        .environment(\.colorScheme, .dark)
        .preferredColorScheme(.dark)
        .tint(.white)
        .toolbar {
            if let browser {
                let facts = browser.facts
                let pilgrimage = browser.pilgrimage
                ToolbarItem(placement: .topBarTrailing) {
                    IOSAIToolbarButton(
                        persona: model.ai.activePersona,
                        isStreaming: model.ai.isStreaming,
                        accessibilityLabel: "问 \(model.ai.activePersona.name)",
                        accessibilityIdentifier: "ios-studio-open-ai"
                    ) {
                        openAIContext?(.studio(
                            curatedID: facts.curatedID,
                            personID: facts.personID,
                            name: facts.displayName,
                            workCount: pilgrimage.totalCount
                        ))
                    }
                }
                .sharedBackgroundVisibility(.hidden)

                ToolbarSpacer(.fixed, placement: .topBarTrailing)

                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Section {
                            Button {} label: {
                                let ratingTail = pilgrimage.averageUserRating.map { String(format: " · 我评 %.1f", $0) } ?? ""
                                Label(
                                    "已看 \(pilgrimage.completedCount) · 在追 \(pilgrimage.watchingCount) / \(pilgrimage.totalCount)（\(pilgrimage.percentage)%）\(ratingTail)",
                                    systemImage: "sparkles"
                                )
                            }
                            .disabled(true)

                            ForEach(StudioPilgrimageFilter.allCases) { mode in
                                Button {
                                    browser.pilgrimageFilter = mode
                                } label: {
                                    if browser.pilgrimageFilter == mode {
                                        Label(mode.title, systemImage: "checkmark")
                                    } else {
                                        Text(mode.title)
                                    }
                                }
                            }
                        } header: {
                            Text("厂牌巡礼")
                        }

                        if !facts.cleanedSummary.isEmpty {
                            Section("厂牌档案") {
                                Button {
                                    showFullBio = true
                                } label: {
                                    Label("阅读社史与官方档案", systemImage: "text.book.closed")
                                }
                            }
                        }

                        if !facts.links.isEmpty {
                            Section("官方链接") {
                                ForEach(facts.links) { link in
                                    Link(destination: link.url) {
                                        Label(link.title, systemImage: link.systemImage)
                                    }
                                }
                            }
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 16, weight: .semibold))
                    }
                    .accessibilityLabel("厂牌巡礼与官方档案")
                    .accessibilityIdentifier("studio-info-menu")
                }
            }
        }
        .sheet(isPresented: $showFullBio) {
            if let facts = browser?.facts {
                IOSStudioBioSheet(
                    ai: model.ai,
                    facts: facts,
                    logoURLs: browser?.heroLogoURLs ?? []
                )
                    .preferredColorScheme(.dark)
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
            }
            await current.loadInitialIfNeeded()
        }
        .task(id: currentSlide?.subject.id ?? "none") {
            guard let subject = currentSlide?.subject else { return }
            async let colorPrime: Void = extractor.primeIfNeeded(for: subject)
            async let widePrime: Void = model.prepareWideArtwork(subject.id)
            _ = await (colorPrime, widePrime)
        }
        .task(id: "studio-showcase-\(slides.map(\.id).joined(separator: ","))-\(slideCycleResetToken)-\(reduceMotion)-\(model.usesFixtures)") {
            #if DEBUG
            let staticDeck = ProcessInfo.processInfo.arguments.contains("--demo-studio-static-deck")
            #else
            let staticDeck = false
            #endif
            guard slides.count > 1, !reduceMotion, !model.usesFixtures, !staticDeck else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(DokiStudioShowcaseMotion.slideDuration))
                guard !Task.isCancelled else { return }
                let nextIndex = (activeSlideIndex + 1) % slides.count
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.72)) {
                    scrolledSlideID = slides[nextIndex].id
                }
            }
        }
        #if DEBUG
        .task(id: "auto-open-studio-bio-\(target)") {
            if ProcessInfo.processInfo.arguments.contains("--demo-studio-timeline"), !didApplyDemoTimeline {
                didApplyDemoTimeline = true
                viewMode = .timeline
            }
            guard ProcessInfo.processInfo.arguments.contains("--demo-open-studio-bio"), !didAutoOpenBio else { return }
            didAutoOpenBio = true
            try? await Task.sleep(for: .seconds(2))
            showFullBio = true
        }
        #endif
    }

    // MARK: - Deep Jewel Cinema Canvas

    private func cinemaCanvas(palette: SubjectThemePalette) -> some View {
        Group {
            if pureBlack {
                Color.black
            } else {
                LinearGradient(
                    stops: [
                        .init(color: palette.heroMelt, location: 0.0),
                        .init(color: palette.pageMid, location: 0.44),
                        .init(color: palette.pageDeep, location: 1.0)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
        }
        .ignoresSafeArea()
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.55), value: palette)
    }

    // MARK: - Brand Plate + Native 16:9 Signature Works Deck

    @ViewBuilder
    private func topStage(
        _ browser: StudioProfileBrowseModel,
        slides: [DokiStudioShowcaseSlide],
        palette: SubjectThemePalette,
        tint: Color,
        isLandscape: Bool,
        crestTopPad: CGFloat,
        horizontalInset: CGFloat,
        viewportWidth: CGFloat
    ) -> some View {
        if isLandscape {
            let sideInset: CGFloat = 24
            let leftWidth = min(320, max(240, viewportWidth * 0.36))
            let gap: CGFloat = 28
            let availableDeckWidth = max(220, viewportWidth - sideInset * 2 - leftWidth - gap)
            let cardWidth = min(availableDeckWidth, 388)

            HStack(alignment: .top, spacing: gap) {
                VStack(alignment: .leading, spacing: 14) {
                    brandIdentityStage(
                        browser,
                        palette: palette,
                        isLandscape: true,
                        crestTopPad: crestTopPad
                    )
                    if !browser.facts.shortSummary.isEmpty {
                        editorialBioBlock(browser.facts, palette: palette)
                    }
                }
                .frame(width: leftWidth, alignment: .leading)

                if !slides.isEmpty {
                    VStack(alignment: .leading, spacing: 0) {
                        Color.clear.frame(height: crestTopPad)
                        signatureWorksDeck(
                            slides: slides,
                            tint: tint,
                            cardWidth: cardWidth,
                            horizontalInset: 0,
                            trailingInset: 0,
                            isLandscape: true
                        )
                    }
                    .frame(width: cardWidth, alignment: .leading)
                }
            }
            .padding(.horizontal, sideInset)
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            let deckSpacing: CGFloat = 16
            let peekWidth: CGFloat = 26
            let cardWidth = max(220, min(viewportWidth - horizontalInset - deckSpacing - peekWidth, 420))
            let trailingInset = max(0, viewportWidth - horizontalInset - cardWidth)

            VStack(alignment: .leading, spacing: 20) {
                brandIdentityStage(
                    browser,
                    palette: palette,
                    isLandscape: false,
                    crestTopPad: crestTopPad
                )
                .padding(.horizontal, horizontalInset)

                if !slides.isEmpty {
                    signatureWorksDeck(
                        slides: slides,
                        tint: tint,
                        cardWidth: cardWidth,
                        horizontalInset: horizontalInset,
                        trailingInset: trailingInset,
                        isLandscape: false
                    )
                }

                if !browser.facts.shortSummary.isEmpty {
                    editorialBioBlock(browser.facts, palette: palette)
                        .padding(.horizontal, horizontalInset)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func brandIdentityStage(
        _ browser: StudioProfileBrowseModel,
        palette: SubjectThemePalette,
        isLandscape: Bool,
        crestTopPad: CGFloat
    ) -> some View {
        let facts = browser.facts
        let logoURLs = browser.heroLogoURLs
        let logoKey = DokiStudioLogoView.candidateKey(logoURLs)
        let logoPhase = DokiStudioLogoView.resolvedPhase(
            state: logoState,
            urls: logoURLs,
            pixelLimit: 800,
            darkSurface: true,
            maxLogoSize: CGSize(width: 248, height: 68),
            displayScale: displayScale,
            maxUpscale: 1.35,
            minimumLongEdgePixels: 240,
            minimumShortEdgePixels: 40
        )
        let hasDisplayedLogo = logoPhase == .loaded
        let statsLine = editorialArchiveStats(browser)
        let alignment: Alignment = isLandscape ? .leading : .center
        let textAlignment: TextAlignment = isLandscape ? .leading : .center
        let identityLine = facts.editorialIdentityLine(hasRemoteLogo: hasDisplayedLogo)
        let tagline = facts.tagline?.isEmpty == false ? facts.tagline : nil

        return VStack(alignment: isLandscape ? .leading : .center, spacing: 12) {
            Color.clear
                .frame(height: crestTopPad)

            iosHeroLogoSlot(
                facts: facts,
                logoURLs: logoURLs,
                logoKey: logoKey,
                accent: palette.badgeTint,
                isLandscape: isLandscape,
                isShowingLogo: hasDisplayedLogo
            )
            .frame(maxWidth: .infinity, alignment: alignment)

            VStack(alignment: isLandscape ? .leading : .center, spacing: 6) {
                if let identityLine {
                    Text(identityLine)
                        .font(.system(size: hasDisplayedLogo ? 15 : 13.5, weight: hasDisplayedLogo ? .semibold : .medium))
                        .foregroundStyle(.white.opacity(hasDisplayedLogo ? 0.92 : 0.84))
                        .multilineTextAlignment(textAlignment)
                        .lineLimit(1)
                }

                if let tagline {
                    Text(tagline)
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(palette.badgeTint)
                        .multilineTextAlignment(textAlignment)
                        .lineLimit(2)
                }

                if !statsLine.isEmpty {
                    Text(statsLine)
                        .font(.system(size: 12.5, weight: .medium).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.70))
                        .multilineTextAlignment(textAlignment)
                        .lineLimit(1)
                        .minimumScaleFactor(0.82)
                        .padding(.top, (identityLine == nil && tagline == nil) ? 0 : 2)
                }
            }
            .frame(maxWidth: .infinity, alignment: alignment)
            .shadow(color: .black.opacity(0.26), radius: 8, y: 2)
        }
        .frame(maxWidth: .infinity, alignment: alignment)
    }

    private func editorialBioBlock(
        _ facts: StudioProfileFacts,
        palette: SubjectThemePalette
    ) -> some View {
        let fullBio = facts.cleanedParagraphs.isEmpty
            ? facts.cleanedSummary
            : facts.cleanedParagraphs.joined(separator: "\n\n")
        let entityKey = facts.curatedID ?? facts.personID.map { "studio-\($0)" } ?? facts.displayName
        let displayedShort: String = {
            guard !fullBio.isEmpty,
                  model.ai.isShowingTranslatedMetadata(entityType: .studioBio, entityID: entityKey, sourceText: fullBio),
                  let translated = model.ai.cachedTranslation(entityType: .studioBio, entityID: entityKey, sourceText: fullBio) else {
                return facts.shortSummary
            }
            return translated.components(separatedBy: "\n\n").first ?? translated
        }()

        return VStack(alignment: .leading, spacing: 7) {
            Button {
                showFullBio = true
            } label: {
                Text(displayedShort)
                    .font(.system(size: 14))
                    .lineSpacing(4.5)
                    .foregroundStyle(.white.opacity(0.82))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)

            HStack(spacing: 10) {
                Button {
                    showFullBio = true
                } label: {
                    HStack(spacing: 4) {
                        Text(facts.links.isEmpty ? "阅读完整社史与简介" : "阅读社史与官方档案")
                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.bold))
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.badgeTint)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("studio-read-full-bio")

                if !fullBio.isEmpty {
                    IOSAIMetadataTranslatePill(
                        ai: model.ai,
                        entityType: .studioBio,
                        entityID: entityKey,
                        sourceText: fullBio,
                        glossary: AITranslationGlossaryBuilder.forStudio(facts),
                        onDarkCinemaSurface: true,
                        compactLabel: "译社史",
                        inlineError: false
                    )
                }
            }

            if !fullBio.isEmpty,
               !model.ai.isTranslatingMetadata(entityType: .studioBio, entityID: entityKey, sourceText: fullBio),
               let err = model.ai.translationError(entityType: .studioBio, entityID: entityKey, sourceText: fullBio) {
                IOSAIMetadataTranslationErrorRow(
                    ai: model.ai,
                    entityType: .studioBio,
                    entityID: entityKey,
                    sourceText: fullBio,
                    glossary: AITranslationGlossaryBuilder.forStudio(facts),
                    errorText: err,
                    onDarkCinemaSurface: true
                )
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func iosHeroLogoSlot(
        facts: StudioProfileFacts,
        logoURLs: [URL],
        logoKey: String,
        accent: Color,
        isLandscape: Bool,
        isShowingLogo: Bool
    ) -> some View {
        DokiStudioLogoView(
            remoteURLs: logoURLs,
            pixelLimit: 800,
            maxLogoSize: CGSize(width: 248, height: 68),
            adaptForDarkSurface: true,
            maxUpscale: 1.35,
            minimumLongEdgePixels: 240,
            minimumShortEdgePixels: 40,
            onPhaseChange: { phase in
                logoState.record(key: logoKey, phase: phase)
            }
        ) {
            VStack(alignment: isLandscape ? .leading : .center, spacing: 5) {
                Text(facts.editorialEyebrowLabel)
                    .font(.system(size: 10, weight: .bold))
                    .tracking(1.5)
                    .foregroundStyle(accent.opacity(0.92))
                    .multilineTextAlignment(isLandscape ? .leading : .center)
                Text(facts.displayName)
                    .font(.system(size: 32, weight: .heavy))
                    .tracking(-0.6)
                    .foregroundStyle(.white)
                    .multilineTextAlignment(isLandscape ? .leading : .center)
                    .lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: isLandscape ? .leading : .center)
        }
        .shadow(
            color: isShowingLogo ? .black.opacity(0.48) : .clear,
            radius: isShowingLogo ? 16 : 0,
            y: isShowingLogo ? 4 : 0
        )
    }

    private func editorialArchiveStats(_ browser: StudioProfileBrowseModel) -> String {
        let stats = browser.stats
        let pilgrimage = browser.pilgrimage
        var parts: [String] = []
        if let total = browser.authoritativeTotalCount, total > 0 {
            parts.append("\(total) 部作品")
        }
        if let avg = stats.averageRating {
            parts.append(String(format: "均分 %.1f", avg))
        }
        if stats.masterpieceCount > 0 {
            parts.append("\(stats.masterpieceCount) 部 8.0+ 佳作")
        }
        if pilgrimage.engagedCount > 0 {
            parts.append("已看 \(pilgrimage.engagedCount) 部")
        } else if let span = stats.yearSpan, parts.count < 3 {
            parts.append(span)
        }
        return parts.joined(separator: " · ")
    }

    // MARK: - Borderless Creative DNA Genre Chips

    private func creativeDNARail(
        _ browser: StudioProfileBrowseModel,
        tint: Color,
        horizontalInset: CGFloat
    ) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(browser.topGenreTags) { stat in
                    let active = browser.selectedTag == stat.tag
                    Button {
                        browser.toggleTag(stat.tag)
                    } label: {
                        HStack(spacing: 4.5) {
                            Text(stat.tag)
                                .font(.system(size: 12.5, weight: active ? .bold : .medium))
                            Text("\(stat.count)")
                                .font(.system(size: 11, weight: .medium).monospacedDigit())
                                .opacity(active ? 0.88 : 0.56)
                        }
                        .foregroundStyle(active ? .white : .white.opacity(0.84))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6.5)
                        .background(
                            active
                                ? tint.opacity(0.32)
                                : (reduceTransparency ? Color(white: 0.15) : Color.white.opacity(0.08)),
                            in: Capsule()
                        )
                        .overlay {
                            Capsule().strokeBorder(
                                active ? tint.opacity(0.70) : Color.white.opacity(0.14),
                                lineWidth: 0.65
                            )
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, horizontalInset)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("studio-dna-tag-row")
    }

    // MARK: - Native 16:9 Signature Works Deck

    private func signatureWorksDeck(
        slides: [DokiStudioShowcaseSlide],
        tint: Color,
        cardWidth: CGFloat,
        horizontalInset: CGFloat,
        trailingInset: CGFloat,
        isLandscape: Bool
    ) -> some View {
        let cardHeight = cardWidth * 9 / 16
        let activeIndex = DokiStudioShowcaseMotion.wrappedIndex(activeSlideIndex, count: slides.count)

        return VStack(alignment: .leading, spacing: 11) {
            VStack(alignment: .leading, spacing: 2) {
                Text("SIGNATURE WORKS")
                    .font(.system(size: 10.5, weight: .bold))
                    .tracking(1.4)
                    .foregroundStyle(tint.opacity(0.88))
                Text("镇社代表作")
                    .font(.system(size: 20, weight: .bold))
                    .tracking(-0.2)
                    .foregroundStyle(.white)
            }
            .padding(.horizontal, horizontalInset)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 16) {
                    ForEach(Array(slides.enumerated()), id: \.element.id) { index, slide in
                        signatureWorkCard(
                            slide: slide,
                            isActive: index == activeIndex,
                            width: cardWidth,
                            height: cardHeight
                        )
                        .id(slide.id)
                        .task(id: [slide.subject.id, model.wideArtworkTriggerKey(for: slide.subject.id)]) {
                            await model.prepareWideArtwork(slide.subject.id)
                        }
                    }
                }
                .padding(.top, 8)
                .padding(.bottom, 24)
                .scrollTargetLayout()
            }
            .contentMargins(.leading, horizontalInset, for: .scrollContent)
            .contentMargins(.trailing, trailingInset, for: .scrollContent)
            .scrollTargetBehavior(.viewAligned)
            .scrollPosition(id: $scrolledSlideID)
            .onScrollPhaseChange { _, phase in
                if phase == .interacting {
                    slideCycleResetToken &+= 1
                }
            }
            .accessibilityIdentifier("studio-showcase-pager")

            if slides.count > 1 {
                HStack(spacing: 6) {
                    ForEach(slides.indices, id: \.self) { index in
                        let isActive = index == activeIndex
                        Button {
                            slideCycleResetToken &+= 1
                            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.65)) {
                                scrolledSlideID = slides[index].id
                            }
                        } label: {
                            Capsule(style: .continuous)
                                .fill(isActive ? tint.opacity(0.95) : Color.white.opacity(0.26))
                                .frame(width: isActive ? 18 : 6, height: 5)
                                .padding(.vertical, 6)
                                .padding(.horizontal, 1)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(
                            isActive
                                ? "第 \(index + 1) 部，\(slides[index].subject.title)，当前展示"
                                : "第 \(index + 1) 部，\(slides[index].subject.title)"
                        )
                        .accessibilityIdentifier("studio-showcase-dot-\(index)")
                        .accessibilityAddTraits(isActive ? .isSelected : [])
                    }
                }
                .frame(maxWidth: .infinity, alignment: isLandscape ? .leading : .center)
                .padding(.horizontal, isLandscape ? 0 : horizontalInset)
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: activeIndex)
                .accessibilityElement(children: .contain)
                .accessibilityLabel("代表作轮播")
                .accessibilityValue("第 \(activeIndex + 1) 部，共 \(slides.count) 部")
                .accessibilityIdentifier("studio-showcase-dots")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("studio-featured-masterpieces")
    }

    private func signatureWorkCard(
        slide: DokiStudioShowcaseSlide,
        isActive: Bool,
        width: CGFloat,
        height: CGFloat
    ) -> some View {
        let subject = slide.subject
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        let wideURL = slide.wideURL ?? model.wideArtworkState(for: subject).previewURL
        let sourceID = "studio-showcase-\(subject.id)"

        return NavigationLink(value: AppRoute.subject(subject.id)) {
            ZStack(alignment: .bottomLeading) {
                DokiArtworkView(
                    assetName: subject.backdropAsset ?? subject.posterAsset,
                    title: subject.title,
                    accentHex: subject.accentHex,
                    contentMode: .fill,
                    remoteURL: wideURL ?? subject.preferredHeroPosterURL ?? subject.preferredCardPosterURL,
                    retainWhileLoading: true,
                    imageAlignment: .center,
                    pixelLimit: 1280
                )
                .frame(width: width, height: height)
                .clipped()

                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0.40),
                        .init(color: .black.opacity(0.50), location: 0.70),
                        .init(color: .black.opacity(0.86), location: 1.0)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 7) {
                        if let rating = subject.rating, rating > 0 {
                            Text(String(format: "★ %.1f", rating))
                                .font(.system(size: 12.5, weight: .bold).monospacedDigit())
                                .foregroundStyle(Color(dokiHex: "FFB340"))
                        }
                        if subject.year > 0 {
                            Text(String(subject.year))
                                .font(.system(size: 12.5, weight: .medium).monospacedDigit())
                                .foregroundStyle(.white.opacity(0.80))
                        }
                    }
                    Text(subject.title)
                        .font(.system(size: 17, weight: .bold))
                        .tracking(-0.2)
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.84)
                }
                .padding(15)
            }
            .frame(width: width, height: height)
            .clipShape(shape)
            .overlay {
                shape.strokeBorder(.white.opacity(isActive ? 0.22 : 0.13), lineWidth: 0.8)
            }
            .background {
                shape.fill(Color.black.opacity(0.20))
            }
            .modifier(OptionalZoomSourceModifier(sourceID: sourceID, namespace: zoomNamespace))
            .shadow(color: .black.opacity(0.34), radius: 15, y: 8)
        }
        .buttonStyle(.plain)
        .simultaneousGesture(
            TapGesture().onEnded {
                zoomCoordinator?.register(sourceID: sourceID, for: subject.id)
            }
        )
        .accessibilityLabel("\(subject.title)，\(subject.year > 0 ? "\(subject.year) 年，" : "")评分 \(String(format: "%.1f", subject.rating ?? 0))")
        .accessibilityIdentifier("studio-showcase-card-\(subject.id)")
    }

    // MARK: - Filmography Grid / Editorial Decade Chronology

    @ViewBuilder
    private func catalogSection(
        _ browser: StudioProfileBrowseModel,
        tint: Color,
        horizontalInset: CGFloat
    ) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 8) {
                Text(viewMode == .timeline ? "编年史" : "全部作品")
                    .font(.system(size: 20, weight: .bold))
                    .tracking(-0.2)
                    .foregroundStyle(.white)
                if let countLabel = browser.catalogCountLabel {
                    Text(countLabel)
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.60))
                }
                if browser.isAutoDraining {
                    ProgressView()
                        .tint(.white)
                        .controlSize(.mini)
                }
                Spacer()
                if browser.isFiltered {
                    Button {
                        browser.selectedTag = nil
                        browser.pilgrimageFilter = .all
                        browser.roleFilter = .all
                    } label: {
                        Label("清除筛选", systemImage: "xmark.circle.fill")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4.5)
                            .background(tint.opacity(0.30), in: Capsule())
                            .overlay {
                                Capsule().strokeBorder(tint.opacity(0.55), lineWidth: 0.6)
                            }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, horizontalInset)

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
                .padding(.horizontal, horizontalInset)
            }

            if browser.displayedSubjects.isEmpty {
                SharedBrowseStateView(
                    isLoading: browser.isLoading,
                    error: browser.error,
                    isEmpty: true,
                    emptyTitle: browser.isFiltered ? "当前筛选下暂无作品" : "暂无作品",
                    emptySystemImage: "film.stack",
                    emptyDescription: browser.isFiltered ? "点击重试可恢复查看该厂牌全部作品。" : "内容会在后台自动更新，请稍后再看。",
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
                .padding(.horizontal, horizontalInset)
            } else if viewMode == .timeline {
                let entries = browser.timelineEntries
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(entries.enumerated()), id: \.element.id) { idx, entry in
                        IOSStudioTimelineRow(
                            entry: entry,
                            isFirst: idx == 0,
                            isLast: idx == entries.count - 1,
                            model: model,
                            reduceTransparency: reduceTransparency,
                            badgeTint: tint,
                            sourcePrefix: "studio-\(browser.facts.displayName)",
                            zoomNamespace: zoomNamespace,
                            zoomCoordinator: zoomCoordinator
                        )
                        .onAppear {
                            if idx >= max(0, entries.count - 6) {
                                browser.nearing(entry.subject.id, columns: 1)
                            }
                        }
                    }
                }
                .padding(.horizontal, horizontalInset)
            } else {
                posterGrid(for: browser.displayedSubjects, browser: browser, enablePagination: true)
                    .padding(.horizontal, horizontalInset)
            }

            if browser.isLoading && !browser.displayedSubjects.isEmpty {
                ProgressView()
                    .tint(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
            } else if let error = browser.error, !browser.displayedSubjects.isEmpty {
                HStack {
                    Text(error).font(.caption).foregroundStyle(.white.opacity(0.70))
                    Button("重试") { Task { await browser.loadMore() } }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            }
        }
    }

    private func posterGrid(
        for subjects: [Subject],
        browser: StudioProfileBrowseModel,
        enablePagination: Bool
    ) -> some View {
        IOSPosterGrid(
            subjects: subjects,
            model: model,
            ratingMeta: { subject in
                let tail = browser.staffLabelBySubjectID[subject.id] ?? (subject.year > 0 ? String(subject.year) : nil)
                return (subject.rating, tail)
            },
            overlayBadge: nil,
            topTrailingDotColor: { subject in
                model.resolvedFollowState(for: subject.id) == .watching
                    && (model.followOverrides[subject.id] != nil || model.accountCollectionIDs.contains(subject.id))
                    ? IOSPalette.accent : nil
            },
            sourcePrefix: "studio-\(browser.facts.displayName)",
            zoomNamespace: zoomNamespace,
            zoomCoordinator: zoomCoordinator,
            hasMore: enablePagination && browser.hasMore,
            showsLoadingSkeletonRow: enablePagination && browser.isLoading,
            onNearEnd: {
                if enablePagination, let last = subjects.last {
                    browser.nearing(last.id, columns: IOSMetrics.gridColumns)
                }
            }
        )
    }

    // MARK: - Floating Liquid Glass Filter & Sort Menu

    private func floatingFilterMenu(
        _ browser: StudioProfileBrowseModel,
        palette: SubjectThemePalette,
        compact: Bool
    ) -> some View {
        let buttonSide: CGFloat = compact ? 46 : 52
        let isTimeline = !viewMode.supportsSorting
        return Menu {
            Section("展示方式") {
                ForEach(StudioWorksViewMode.allCases) { mode in
                    Button {
                        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
                            viewMode = mode
                        }
                    } label: {
                        Label(mode.title, systemImage: viewMode == mode ? "checkmark" : mode.systemImage)
                    }
                }
            }

            if isTimeline {
                Section("编年史顺序") {
                    Label(StudioWorksViewMode.timelineOrderCaption, systemImage: "calendar.day.timeline.left")
                        .accessibilityIdentifier("studio-timeline-order-note")
                }
            } else {
                Section("排序方式") {
                    ForEach(StudioBrowseSort.allCases) { sort in
                        Button {
                            Task { await browser.updateSortMode(sort) }
                        } label: {
                            if browser.sortMode == sort {
                                Label(sort.title, systemImage: "checkmark")
                            } else {
                                Text(sort.title)
                            }
                        }
                    }
                }
            }

            Section("厂牌巡礼") {
                ForEach(StudioPilgrimageFilter.allCases) { mode in
                    Button {
                        browser.pilgrimageFilter = mode
                    } label: {
                        if browser.pilgrimageFilter == mode {
                            Label(mode.title, systemImage: "checkmark")
                        } else {
                            Text(mode.title)
                        }
                    }
                }
            }

            if browser.supportsRoleFilter {
                Section("参与职责") {
                    ForEach(StudioWorkRoleFilter.allCases) { role in
                        Button {
                            browser.roleFilter = role
                        } label: {
                            if browser.roleFilter == role {
                                Label(role.title, systemImage: "checkmark")
                            } else {
                                Text(role.title)
                            }
                        }
                    }
                }
            }

            if browser.isFiltered {
                Section {
                    Button(role: .destructive) {
                        browser.selectedTag = nil
                        browser.pilgrimageFilter = .all
                        browser.roleFilter = .all
                    } label: {
                        Label("重置全部筛选", systemImage: "arrow.counterclockwise")
                    }
                }
            }
        } label: {
            ZStack(alignment: .topTrailing) {
                Image(systemName: "line.3.horizontal.decrease")
                    .font(.system(size: compact ? 17 : 19, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: buttonSide, height: buttonSide)
                    .modifier(IOSStudioFloatingGlassCircle(reduceTransparency: reduceTransparency))

                if browser.isFiltered || browser.sortMode != .score || viewMode != .posterGrid {
                    Circle()
                        .fill(palette.badgeTint)
                        .frame(width: 9, height: 9)
                        .overlay {
                            Circle().strokeBorder(Color.black.opacity(0.45), lineWidth: 1.5)
                        }
                        .offset(x: -4, y: 4)
                }
            }
        }
        .accessibilityLabel(isTimeline ? "筛选厂牌作品" : "排序与筛选厂牌作品")
        .accessibilityIdentifier("studio-filter-menu")
    }
}

private struct IOSStudioFloatingGlassCircle: ViewModifier {
    let reduceTransparency: Bool

    func body(content: Content) -> some View {
        if !reduceTransparency, #available(iOS 26.0, *) {
            content
                .glassEffect(.regular.interactive(), in: Circle())
        } else {
            content
                .background(
                    reduceTransparency ? Color(white: 0.18) : Color.white.opacity(0.16),
                    in: Circle()
                )
                .overlay {
                    Circle().strokeBorder(Color.white.opacity(0.24), lineWidth: 0.8)
                }
                .shadow(color: .black.opacity(0.32), radius: 12, y: 6)
        }
    }
}

// MARK: - Studio Editorial Year Timeline Row (iOS)

private struct IOSStudioTimelineRow: View {
    let entry: StudioTimelineEntry
    let isFirst: Bool
    let isLast: Bool
    let model: AppModel
    let reduceTransparency: Bool
    let badgeTint: Color
    let sourcePrefix: String
    let zoomNamespace: Namespace.ID?
    let zoomCoordinator: IOSZoomCoordinator?

    private var trackedFollowState: Subject.FollowState? {
        let tracked = model.followOverrides[entry.subject.id] != nil
            || model.accountCollectionIDs.contains(entry.subject.id)
        guard tracked else { return nil }
        return model.resolvedFollowState(for: entry.subject.id)
    }

    var body: some View {
        let cardShape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        let posterShape = RoundedRectangle(cornerRadius: 9, style: .continuous)

        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                if entry.showYearLabel {
                    Text(entry.yearLabel)
                        .font(.system(size: 15.5, weight: .bold).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.95))
                        .lineLimit(1)
                }
            }
            .frame(width: 46, alignment: .leading)
            .padding(.top, 4)

            VStack(spacing: 0) {
                Rectangle()
                    .fill(Color.white.opacity(isFirst ? 0 : 0.20))
                    .frame(width: 1.5, height: 10)

                Circle()
                    .fill(entry.showYearLabel ? Color.white : Color.white.opacity(0.52))
                    .frame(width: entry.showYearLabel ? 8 : 6, height: entry.showYearLabel ? 8 : 6)
                    .shadow(color: entry.showYearLabel ? .white.opacity(0.45) : .clear, radius: 4)

                Rectangle()
                    .fill(Color.white.opacity(isLast ? 0 : 0.20))
                    .frame(width: 1.5)
                    .frame(maxHeight: .infinity)
            }
            .frame(width: 10)

            NavigationLink(value: AppRoute.subject(entry.subject.id)) {
                HStack(alignment: .top, spacing: 12) {
                    DokiArtworkView(
                        assetName: entry.subject.posterAsset,
                        title: entry.subject.title,
                        accentHex: entry.subject.accentHex,
                        contentMode: .fill,
                        remoteURL: model.usesFixtures ? nil : entry.subject.preferredCardPosterURL,
                        retainWhileLoading: true,
                        pixelLimit: 260
                    )
                    .frame(width: 66, height: 94)
                    .clipShape(posterShape)
                    .overlay {
                        posterShape.strokeBorder(Color.white.opacity(0.12), lineWidth: 0.5)
                    }
                    .modifier(
                        OptionalZoomSourceModifier(
                            sourceID: "\(sourcePrefix)-\(entry.subject.id)",
                            namespace: zoomNamespace
                        )
                    )

                    VStack(alignment: .leading, spacing: 4) {
                        Text(entry.subject.title)
                            .font(.system(size: 15.5, weight: .semibold))
                            .foregroundStyle(.white)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)

                        if let meta = entry.metadataSummary {
                            Text(meta)
                                .font(.system(size: 12, weight: .regular))
                                .foregroundStyle(.white.opacity(0.64))
                                .lineLimit(1)
                        }

                        if let role = entry.roleSummary {
                            Text(role)
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(.white.opacity(0.86))
                                .lineLimit(1)
                        }

                        Spacer(minLength: 2)

                        if entry.subject.rating != nil || trackedFollowState != nil {
                            HStack(spacing: 8) {
                                if let rating = entry.subject.rating, rating > 0 {
                                    HStack(spacing: 4) {
                                        Text("BGM")
                                            .font(.system(size: 9, weight: .heavy))
                                            .foregroundStyle(.white.opacity(0.86))
                                            .padding(.horizontal, 4.5)
                                            .padding(.vertical, 1.5)
                                            .background(Color.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                                        Text(String(format: "%.1f", rating))
                                            .font(.system(size: 12.5, weight: .bold).monospacedDigit())
                                            .foregroundStyle(IOSPalette.ratingGold)
                                    }
                                }

                                if let follow = trackedFollowState {
                                    HStack(spacing: 4) {
                                        Circle()
                                            .fill(followColor(for: follow))
                                            .frame(width: 6, height: 6)
                                        Text(follow.title)
                                            .font(.system(size: 11.5, weight: .semibold))
                                            .foregroundStyle(.white.opacity(0.82))
                                    }
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 94, alignment: .topLeading)
                }
                .padding(10)
                .background(
                    reduceTransparency ? Color(white: 0.14) : Color.white.opacity(0.085),
                    in: cardShape
                )
                .overlay {
                    cardShape.strokeBorder(Color.white.opacity(0.14), lineWidth: 0.6)
                }
            }
            .buttonStyle(.plain)
            .simultaneousGesture(
                TapGesture().onEnded {
                    zoomCoordinator?.register(sourceID: "\(sourcePrefix)-\(entry.subject.id)", for: entry.subject.id)
                }
            )
            .padding(.bottom, 12)
        }
        .accessibilityIdentifier("studio-timeline-work-\(entry.subject.id)")
    }

    private func followColor(for state: Subject.FollowState) -> Color {
        switch state {
        case .watching: return IOSPalette.accent
        case .completed: return Color(dokiHex: "30D158")
        case .planned: return badgeTint
        case .paused: return IOSPalette.ratingGold
        case .dropped: return .white.opacity(0.45)
        }
    }
}

// MARK: - Studio Monograph & Official Archive Sheet (iOS)

private struct IOSStudioBioSheet: View {
    @Bindable var ai: AICompanionModel
    let facts: StudioProfileFacts
    let logoURLs: [URL]

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    @Environment(\.displayScale) private var displayScale
    @State private var logoState = StudioLogoPhaseTracker()

    private var entityKey: String {
        facts.curatedID ?? facts.personID.map { "studio-\($0)" } ?? facts.displayName
    }

    private var fullBioText: String {
        facts.cleanedParagraphs.isEmpty
            ? facts.cleanedSummary
            : facts.cleanedParagraphs.joined(separator: "\n\n")
    }

    private var displayedParagraphs: [String] {
        guard !fullBioText.isEmpty,
              ai.isShowingTranslatedMetadata(entityType: .studioBio, entityID: entityKey, sourceText: fullBioText),
              let translated = ai.cachedTranslation(entityType: .studioBio, entityID: entityKey, sourceText: fullBioText) else {
            return facts.cleanedParagraphs
        }
        return translated
            .components(separatedBy: "\n\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    private var accent: Color {
        Color(dokiHex: facts.accentHex)
    }

    private var factEntries: [(label: String, value: String)] {
        var rows: [(String, String)] = []
        if let founded = facts.founded { rows.append(("创立时间", founded)) }
        if let hq = facts.headquarters { rows.append(("总部", hq)) }
        if let leader = facts.leader { rows.append(("代表人", leader)) }
        if let employees = facts.employeeCount { rows.append(("团队规模", employees)) }
        if let collects = facts.collectsCount, collects > 0 {
            rows.append(("收藏人数", "\(collects.formatted()) 人"))
        }
        return rows
    }

    var body: some View {
        let paragraphs = facts.cleanedParagraphs
        let resolvedLogoURLs = logoURLs
        let logoKey = DokiStudioLogoView.candidateKey(resolvedLogoURLs)
        let logoPhase = DokiStudioLogoView.resolvedPhase(
            state: logoState,
            urls: resolvedLogoURLs,
            pixelLimit: 800,
            darkSurface: true,
            maxLogoSize: CGSize(width: 228, height: 68),
            displayScale: displayScale,
            maxUpscale: 1.35,
            minimumLongEdgePixels: 220
        )

        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: logoPhase == .loaded ? 12 : 0) {
                        DokiStudioLogoView(
                            remoteURLs: resolvedLogoURLs,
                            pixelLimit: 800,
                            maxLogoSize: CGSize(width: 228, height: 68),
                            adaptForDarkSurface: true,
                            maxUpscale: 1.35,
                            minimumLongEdgePixels: 220,
                            onPhaseChange: { phase in
                                logoState.record(key: logoKey, phase: phase)
                            }
                        )

                        VStack(alignment: .leading, spacing: 4) {
                            Text(facts.displayName)
                                .font(.title2.weight(.bold))
                                .foregroundStyle(.white)
                            if let sub = facts.subtitleName, !sub.isEmpty {
                                Text(sub)
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(.white.opacity(0.66))
                            }
                            if let tagline = facts.tagline, !tagline.isEmpty {
                                Text(tagline)
                                    .font(.footnote.weight(.semibold))
                                    .foregroundStyle(accent)
                            }
                        }
                    }

                    if !factEntries.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            ForEach(factEntries, id: \.label) { entry in
                                HStack(alignment: .firstTextBaseline, spacing: 12) {
                                    Text(entry.label)
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.white.opacity(0.55))
                                        .frame(width: 64, alignment: .leading)
                                    Text(entry.value)
                                        .font(.subheadline)
                                        .foregroundStyle(.white.opacity(0.90))
                                    Spacer(minLength: 0)
                                }
                            }
                        }
                        .padding(14)
                        .background(
                            reduceTransparency ? Color(white: 0.14) : Color.white.opacity(0.07),
                            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                        )
                        .overlay {
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.12), lineWidth: 0.6)
                        }
                    }

                    if !facts.links.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 10) {
                                ForEach(facts.links) { link in
                                    Link(destination: link.url) {
                                        HStack(spacing: 5) {
                                            Image(systemName: link.systemImage)
                                                .font(.caption)
                                            Text(link.title)
                                                .font(.caption.weight(.semibold))
                                            Image(systemName: "arrow.up.right")
                                                .font(.system(size: 9, weight: .bold))
                                                .opacity(0.75)
                                        }
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 8)
                                        .background(
                                            reduceTransparency ? Color(white: 0.18) : Color.white.opacity(0.10),
                                            in: Capsule()
                                        )
                                        .overlay {
                                            Capsule().strokeBorder(Color.white.opacity(0.16), lineWidth: 0.6)
                                        }
                                    }
                                }
                            }
                        }
                    }

                    Divider().overlay(Color.white.opacity(0.14))

                    if !fullBioText.isEmpty {
                        IOSAIMetadataTranslatePill(
                            ai: ai,
                            entityType: .studioBio,
                            entityID: entityKey,
                            sourceText: fullBioText,
                            glossary: AITranslationGlossaryBuilder.forStudio(facts),
                            onDarkCinemaSurface: true,
                            compactLabel: "AI 翻译社史"
                        )
                    }

                    if paragraphs.isEmpty {
                        let fallbackText = (!fullBioText.isEmpty && ai.isShowingTranslatedMetadata(entityType: .studioBio, entityID: entityKey, sourceText: fullBioText))
                            ? (ai.cachedTranslation(entityType: .studioBio, entityID: entityKey, sourceText: fullBioText) ?? facts.cleanedSummary)
                            : facts.cleanedSummary
                        Text(fallbackText.isEmpty ? "暂无简介" : fallbackText)
                            .font(.system(size: 15.5))
                            .lineSpacing(6.5)
                            .foregroundStyle(.white.opacity(0.84))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        VStack(alignment: .leading, spacing: 14) {
                            ForEach(Array(displayedParagraphs.enumerated()), id: \.offset) { _, paragraph in
                                Text(paragraph)
                                    .font(.system(size: 15.5))
                                    .lineSpacing(6.5)
                                    .foregroundStyle(.white.opacity(0.84))
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(Color(dokiHex: "0D1017").ignoresSafeArea())
            .navigationTitle("\(facts.displayName) · 档案")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }
}
#endif
