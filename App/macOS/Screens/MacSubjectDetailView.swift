import SwiftUI
import DokiCore
import DokiUI
import DokiAI
import DokiAppCore


private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}

struct MacSubjectDetailView: View {
    enum ScrollTarget: String, Hashable {
        case episodes = "detail-episodes-anchor"
    }

    @Bindable var model: AppModel
    let subjectID: String
    var viewportSize: CGSize = CGSize(width: 1200, height: 780)
    var initialEpisodeListMode: Bool? = nil
    var initialScrollTarget: ScrollTarget? = nil

    @AppStorage("doki.mac.detail.episodeListMode") private var storedEpisodeListMode = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiPureBlackDark) private var pureBlack
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @Environment(\.dokiOpenAIContext) private var openAIContext

    @State private var extractor = SubjectPosterColorExtractor.shared
    @State private var measuredWidth: CGFloat?
    @State private var synopsisExpanded = false
    @State private var episodesReversed = false
    @State private var selectedSegmentStart: Int?
    @State private var expandedCommentIDs: Set<Int> = []
    #if os(macOS) && DEBUG
    @State private var showCollectionEditor = ProcessInfo.processInfo.arguments.contains("--demo-review-capture")
    #else
    @State private var showCollectionEditor = false
    #endif
    @State private var danmakuSheetEpisode: Episode?
    @State private var stillViewer: SubjectStillViewerSelection?
    @State private var confirmBatchCache = false
    @State private var toastMessage: String?
    @State private var toastTask: Task<Void, Never>?
    @State private var wideFullRequested = false
    @State private var bannerLoadedKey: String?
    @State private var didApplyInitialScrollTarget = false

    private var episodeListMode: Bool {
        initialEpisodeListMode ?? storedEpisodeListMode
    }

    private var effectiveWidth: CGFloat {
        measuredWidth ?? viewportSize.width
    }

    private var usesSidebarGallery: Bool {
        MacSubjectDetailLogic.usesGallerySidebar(for: effectiveWidth)
    }

    private var sidebarWidth: CGFloat {
        if effectiveWidth >= 1100 { return 244 }
        if effectiveWidth >= 920 { return 220 }
        return 196
    }

    private var galleryColumnSpacing: CGFloat {
        effectiveWidth >= 960 ? 32 : 24
    }

    private var rightStageWidth: CGFloat {
        guard usesSidebarGallery else {
            return max(320, effectiveWidth - MacDiscoverPalette.horizontalInset * 2)
        }
        return max(360, effectiveWidth - MacDiscoverPalette.horizontalInset * 2 - sidebarWidth - galleryColumnSpacing)
    }

    private var bannerHeight: CGFloat {
        MacSubjectDetailLogic.topBannerHeight(for: effectiveWidth)
    }

    private var subtleFill: Color {
        scheme == .dark ? Color.white.opacity(0.085) : Color.black.opacity(0.06)
    }

    private var subtleStroke: Color {
        scheme == .dark ? Color.white.opacity(0.14) : Color.black.opacity(0.10)
    }

    private var controlFill: Color {
        scheme == .dark ? Color.white.opacity(0.11) : Color.black.opacity(0.065)
    }

    private var subject: Subject? {
        model.subject(id: subjectID) ?? model.catalogSubjects[subjectID]
    }

    private var wideState: WideArtworkState? {
        guard let subject else { return nil }
        return model.wideArtworkState(for: subject)
    }

    private var episodesState: SubjectEpisodesState {
        model.episodesState(for: subjectID)
    }

    private var sortedEpisodes: [Episode] {
        MacSubjectDetailLogic.sortedEpisodes(episodesState.episodes, reversed: episodesReversed)
    }

    private var batchCacheTargets: [Episode] {
        guard let subject else { return [] }
        return model.episodes(for: subject).filter {
            !model.isWatched($0) && !model.isEpisodeOfflineDownloaded($0.id)
        }
    }

    var body: some View {
        Group {
            if let subject {
                detailScroll(subject)
            } else {
                SharedBrowseStateView(
                    isLoading: model.isResourceRefreshing(.detail, detailID: subjectID),
                    error: model.detailErrors[subjectID],
                    isEmpty: true,
                    emptyTitle: "未找到作品",
                    emptySystemImage: "film",
                    emptyDescription: "条目可能已失效。",
                    retry: { Task { await model.loadDetailPage(subjectID, force: true) } }
                )
            }
        }
        .accessibilityIdentifier("detail-root")
        .task(id: subjectID) {
            await model.loadDetailPage(subjectID)
        }
        .task(id: [subjectID, model.wideArtworkTriggerKey(for: subjectID)]) {
            await model.prepareWideArtwork(subjectID)
        }
        .sheet(isPresented: $showCollectionEditor) {
            if let subject {
                SharedCollectionEditorSheet(model: model, subject: subject)
            }
        }
        .sheet(item: $danmakuSheetEpisode) { ep in
            SharedDanmakuMatchSheet(model: model, subject: subject, episode: ep)
        }
        .sheet(item: $stillViewer) { selection in
            MacSubjectStillViewer(model: model, selection: selection)
        }
        .confirmationDialog("缓存全部未看分集？", isPresented: $confirmBatchCache, titleVisibility: .visible) {
            Button("开始缓存 \(batchCacheTargets.count) 话") {
                if let subject { model.startOfflineDownloadsForUnwatched(for: subject) }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("将逐集下载未看分集和弹幕快照；可在「离线缓存」页查看进度并取消。")
        }
        .userActivity(DokiHandoffActivity.browseActivityType, isActive: subject != nil) { activity in
            guard let subject else { return }
            let built = DokiHandoffActivity.makeBrowseActivity(subjectID: subject.id, title: subject.title)
            activity.title = built.title
            activity.userInfo = built.userInfo
            activity.requiredUserInfoKeys = built.requiredUserInfoKeys
            activity.isEligibleForHandoff = true
            activity.isEligibleForSearch = false
            activity.targetContentIdentifier = "subject:\(subject.id)"
        }
        .onAppear {
            if let subject {
                NotificationCenter.default.post(
                    name: .dokiMacSetVisibleAIContext,
                    object: model.aiPageContext(for: subject)
                )
            }
        }
        .onChange(of: subject?.id) { _, _ in
            if let subject {
                NotificationCenter.default.post(
                    name: .dokiMacSetVisibleAIContext,
                    object: model.aiPageContext(for: subject)
                )
            }
        }
        .onDisappear {
            NotificationCenter.default.post(name: .dokiMacSetVisibleAIContext, object: nil)
        }
    }

    @ViewBuilder
    private func detailScroll(_ subject: Subject) -> some View {
        let watchAction = model.subjectWatchAction(for: subject)
        let primaryEpisode = watchAction.episode ?? sortedEpisodes.first
        let characters = model.characterCredits[subjectID] ?? []
        let studios = model.subjectStudios(for: subjectID)
        let staff = model.subjectPersonalStaff(for: subjectID)
        let series = model.series(for: subjectID)
        let seasonSeries = model.seasonSeries(for: subjectID)
        let recommendations = model.recommendations(for: subjectID)
        let comments = model.comments(for: subjectID)
        let tagline = model.rawDisplayTagline(for: subject)
        let synopsis = model.rawDisplaySynopsis(for: subject)
        let lowerState = model.detailLowerSectionsState(for: subjectID)

        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 30) {
                    // Top Widescreen Banner + Overlapping Two-Column Blu-ray Collector Gallery
                    VStack(alignment: .leading, spacing: 0) {
                        topWidescreenBanner(subject)

                        Group {
                            if usesSidebarGallery {
                                // Wide Desktop: Left Blu-ray Poster & Reputation Column + Right Editorial Stage
                                HStack(alignment: .top, spacing: galleryColumnSpacing) {
                                    leftGallerySidebar(
                                        subject,
                                        watchAction: watchAction,
                                        primaryEpisode: primaryEpisode,
                                        proxy: proxy
                                    )
                                    .frame(width: sidebarWidth, alignment: .leading)

                                    VStack(alignment: .leading, spacing: 22) {
                                        editorialHeaderBlock(
                                            subject,
                                            tagline: tagline,
                                            synopsis: synopsis,
                                            maxTitleWidth: rightStageWidth
                                        )
                                        .padding(.top, 58)

                                        if let error = model.detailErrors[subjectID], !episodesState.isDegraded {
                                            errorBanner(error)
                                        }

                                        Divider().opacity(scheme == .dark ? 0.24 : 0.42)

                                        episodesSection(
                                            subject,
                                            watchAction: watchAction,
                                            seasonSeries: seasonSeries,
                                            allSeries: series,
                                            stageWidth: rightStageWidth,
                                            proxy: proxy
                                        )
                                        .id(ScrollTarget.episodes.rawValue)

                                        if !lowerState.showsLowerSections {
                                            macLowerLoadingStrip(
                                                message: "正在加载剧照、演职员、短评与相关作品…",
                                                identifier: "detail-lower-loading",
                                                horizontalPadding: 0
                                            )
                                            .transition(reduceMotion ? .identity : .opacity)
                                        }
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                }
                                .padding(.horizontal, MacDiscoverPalette.horizontalInset)
                            } else {
                                // Compact Window (< 820pt): Top Poster + Title/Actions row, then Synopsis, Reputation & Episodes
                                VStack(alignment: .leading, spacing: 22) {
                                    compactGalleryHeader(
                                        subject,
                                        watchAction: watchAction,
                                        primaryEpisode: primaryEpisode,
                                        proxy: proxy
                                    )

                                    if let error = model.detailErrors[subjectID], !episodesState.isDegraded {
                                        errorBanner(error)
                                    }

                                    if let tagline {
                                        DokiDetailTaglineView(
                                            tagline: tagline,
                                            accentColor: DokiTheme.accent,
                                            font: .subheadline.weight(.medium),
                                            lineLimit: 2,
                                            textSelectionEnabled: true
                                        )
                                    }

                                    if !synopsis.isEmpty {
                                        synopsisBlock(subject, synopsis: synopsis)
                                    }

                                    compactArchiveStrip(subject, primaryEpisode: primaryEpisode)

                                    Divider().opacity(scheme == .dark ? 0.24 : 0.42)

                                    episodesSection(
                                        subject,
                                        watchAction: watchAction,
                                        seasonSeries: seasonSeries,
                                        allSeries: series,
                                        stageWidth: rightStageWidth,
                                        proxy: proxy
                                    )
                                    .id(ScrollTarget.episodes.rawValue)

                                    if !lowerState.showsLowerSections {
                                        macLowerLoadingStrip(
                                            message: "正在加载剧照、演职员、短评与相关作品…",
                                            identifier: "detail-lower-loading",
                                            horizontalPadding: 0
                                        )
                                        .transition(reduceMotion ? .identity : .opacity)
                                    }
                                }
                                .padding(.horizontal, MacDiscoverPalette.horizontalInset)
                            }
                        }
                        .padding(.top, usesSidebarGallery ? -54 : -40)
                        .zIndex(1)
                        .macPageEntrance(offsetY: 12)
                    }

                    if lowerState.showsLowerSections {
                        Group {
                            if !model.subjectStills(for: subjectID).isEmpty {
                                MacSubjectStillsSection(model: model, subjectID: subjectID) { index in
                                    stillViewer = SubjectStillViewerSelection(subjectID: subjectID, index: index)
                                }
                                .padding(.top, 6)
                            }

                            // Full-width bottom shelves beneath the two-column gallery
                            if !studios.isEmpty || !characters.isEmpty {
                                Divider()
                                    .opacity(scheme == .dark ? 0.22 : 0.38)
                                    .padding(.horizontal, MacDiscoverPalette.horizontalInset)
                            }

                            if !studios.isEmpty {
                                studiosSection(studios, accentHex: subject.accentHex)
                            }

                            if !characters.isEmpty {
                                creditSection(
                                    title: "角色与声优",
                                    credits: characters,
                                    isCharacter: true,
                                    accentHex: subject.accentHex
                                )
                            }

                            if !staff.isEmpty {
                                creditSection(
                                    title: "制作人员",
                                    credits: staff,
                                    isCharacter: false,
                                    accentHex: subject.accentHex
                                )
                            }

                            if series.count > 1 {
                                relatedSubjectSection(
                                    title: "系列关联",
                                    items: series,
                                    identifier: "detail-series-shelf"
                                )
                            }

                            if !recommendations.isEmpty {
                                relatedSubjectSection(
                                    title: "同类推荐",
                                    items: recommendations,
                                    identifier: "detail-recommendations-shelf"
                                )
                            }

                            if !comments.isEmpty {
                                commentsSection(comments, subject: subject)
                                    .padding(.horizontal, MacDiscoverPalette.horizontalInset)
                            }

                            if lowerState.isLoadingMore {
                                macLowerLoadingStrip(
                                    message: "正在继续加载其余关联资料…",
                                    identifier: "detail-lower-loading-more"
                                )
                            }
                        }
                        .transition(reduceMotion ? .identity : .opacity)
                    }
                }
                .animation(reduceMotion ? nil : MacMotion.smooth, value: lowerState.showsLowerSections)
                .padding(.bottom, 52)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .macPreserveScrollOffset()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .macDebouncedWidth(debounceMilliseconds: 120, threshold: 16) { newWidth in
                measuredWidth = newWidth
            }
            .dokiScrollActivity()
            .background {
                SharedFullPageThemeBackground(
                    subject: subject,
                    preferBackdrop: true,
                    wideURL: wideState?.previewURL,
                    allowLegacyBackdrop: false
                )
            }
            .ignoresSafeArea(.container, edges: .top)
            .task(id: initialScrollTarget) {
                guard let target = initialScrollTarget, !didApplyInitialScrollTarget else { return }
                didApplyInitialScrollTarget = true
                try? await Task.sleep(for: .milliseconds(80))
                proxy.scrollTo(target.rawValue, anchor: UnitPoint(x: 0.5, y: 0.12))
            }
            .overlay(alignment: .top) {
                if let toastMessage {
                    toastBanner(toastMessage)
                        .padding(.top, 56)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .modifier(
                MacSubjectDetailScrollChromeModifier(
                    title: subject.title,
                    threshold: max(140, bannerHeight - 72),
                    quickPlayLabel: watchAction.episode.map { "继续\(model.episodeShortLabel(for: $0, in: subject))" },
                    onQuickPlay: watchAction.episode.map { ep in
                        { model.presentPlayer(for: subject, episode: ep) }
                    },
                    aiButton: {
                        MacAIToolbarButton(
                            persona: model.ai.activePersona,
                            isStreaming: model.ai.isStreaming,
                            helpText: "结合当前作品向 \(model.ai.activePersona.name) 提问 (⌘J)",
                            accessibilityIdentifier: "detail-ask-ai"
                        ) {
                            let ctx = model.aiPageContext(for: subject)
                            if let openAIContext {
                                openAIContext(ctx)
                            } else {
                                NotificationCenter.default.post(name: .dokiMacOpenAIContext, object: ctx)
                            }
                        }
                    }
                ) {
                    if !sortedEpisodes.isEmpty {
                        Menu {
                            if let ep = primaryEpisode {
                                let epLabel = model.episodeShortLabel(for: ep, in: subject)
                                Button("缓存\(epLabel)") {
                                    model.startOfflineDownload(subject: subject, episode: ep)
                                    showToast("已加入离线缓存队列：\(epLabel)")
                                }
                            }
                            if !batchCacheTargets.isEmpty {
                                Button("缓存全部未看分集（\(batchCacheTargets.count) 话）") {
                                    confirmBatchCache = true
                                }
                            }
                        } label: {
                            Label("缓存", systemImage: "arrow.down.circle")
                        }
                        .help("离线缓存")
                        .accessibilityIdentifier("detail-offline-menu")
                    }

                    moreMenu(subject: subject, primaryEpisode: primaryEpisode)
                }
            )
        }
    }

    // MARK: - Top Widescreen Backdrop Banner (Seamless Theme Melt)

    @ViewBuilder
    private func topWidescreenBanner(_ subject: Subject) -> some View {
        let melt = extractor.themePalette(for: subject, scheme: scheme, pureBlack: pureBlack).heroMelt
        let bannerH = bannerHeight

        GeometryReader { geo in
            ZStack(alignment: .bottom) {
                bannerArtwork(subject)
                    .frame(width: geo.size.width, height: bannerH, alignment: .top)
                    .macScrollParallaxHeader(baseHeight: bannerH, maxPullScale: 0.16, parallaxFactor: 0.28)
                    .clipped()

                LinearGradient(
                    colors: [
                        scheme == .dark ? .black.opacity(0.24) : .white.opacity(0.18),
                        .clear
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 56)
                .frame(maxHeight: .infinity, alignment: .top)

                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0.0),
                        .init(color: melt.opacity(0.42), location: 0.45),
                        .init(color: melt.opacity(0.88), location: 0.78),
                        .init(color: melt, location: 1.0)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(width: geo.size.width, height: bannerH * 0.30)
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.45), value: melt)
            }
            .frame(width: geo.size.width, height: bannerH)
        }
        .frame(maxWidth: .infinity)
        .frame(height: bannerH)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func bannerArtwork(_ subject: Subject) -> some View {
        DokiCelHeroStage(
            isReady: isBannerArtworkReady(subject),
            failed: wideState == .unavailable
                || (wideState == .resolving && model.isDetailHeroTransientlyFailed(subject.id)),
            accentHex: subject.accentHex,
            graceDuration: 0.28
        ) {
            bannerArtworkContent(subject)
        }
        .task(id: bannerLoadTaskID(subject)) {
            await loadBannerArtworkIfNeeded(subject)
        }
    }

    @ViewBuilder
    private func bannerArtworkContent(_ subject: Subject) -> some View {
        if case let .ready(wide)? = wideState {
            DokiArtworkView(
                assetName: nil,
                title: subject.title,
                accentHex: subject.accentHex,
                contentMode: .fill,
                remoteURL: wideFullRequested ? wide.fullURL : wide.previewURL,
                retainWhileLoading: true,
                imageAlignment: .top,
                pixelLimit: 2_560,
                animateTransition: true
            )
            .task(id: wide.fullURL) {
                wideFullRequested = false
                await Task.yield()
                guard !Task.isCancelled else { return }
                wideFullRequested = true
            }
        } else if case let .mapFallback(url)? = wideState {
            DokiArtworkView(
                assetName: subject.backdropAsset ?? subject.posterAsset,
                title: subject.title,
                accentHex: subject.accentHex,
                contentMode: .fill,
                remoteURL: url,
                retainWhileLoading: true,
                imageAlignment: .top,
                pixelLimit: 2_560,
                animateTransition: true
            )
        } else {
            posterLedSolidField(subject)
        }
    }

    private func bannerReadyKey(for subject: Subject) -> String? {
        switch wideState {
        case let .ready(wide)?:
            return "\(subject.id)|ready|\(wide.previewURL.absoluteString)"
        case let .mapFallback(url)?:
            return "\(subject.id)|fallback|\(url.absoluteString)"
        case .resolving?, .unavailable?, nil:
            return nil
        }
    }

    private func bannerLoadTaskID(_ subject: Subject) -> String {
        switch wideState {
        case let .ready(wide)?:
            return "\(subject.id)|ready|\(wide.previewURL.absoluteString)"
        case let .mapFallback(url)?:
            return "\(subject.id)|fallback|\(url.absoluteString)"
        case .resolving?:
            return "\(subject.id)|resolving"
        case .unavailable?:
            return "\(subject.id)|unavailable"
        case nil:
            return "\(subject.id)|none"
        }
    }

    private func hasCachedBannerImage(at url: URL) -> Bool {
        DokiArtworkView.cachedImage(at: url, pixelLimit: 2_560) != nil
            || DokiArtworkView.cachedImage(at: url) != nil
    }

    private func isBannerArtworkReady(_ subject: Subject) -> Bool {
        guard let readyKey = bannerReadyKey(for: subject) else { return false }
        if bannerLoadedKey == readyKey { return true }
        switch wideState {
        case let .ready(wide)?:
            return hasCachedBannerImage(at: wide.previewURL)
                || hasCachedBannerImage(at: wide.fullURL)
        case let .mapFallback(url)?:
            if hasCachedBannerImage(at: url) { return true }
            if let asset = subject.backdropAsset ?? subject.posterAsset,
               PlatformImage.dokiNamed(asset) != nil {
                return true
            }
            return false
        case .resolving?, .unavailable?, nil:
            return false
        }
    }

    private func loadBannerArtworkIfNeeded(_ subject: Subject) async {
        guard let readyKey = bannerReadyKey(for: subject), bannerLoadedKey != readyKey else { return }
        switch wideState {
        case let .ready(wide)?:
            if isBannerArtworkReady(subject) { return }
            do {
                _ = try await DokiArtworkView.loadImage(at: wide.previewURL, pixelLimit: 2_560)
                guard !Task.isCancelled else { return }
                bannerLoadedKey = readyKey
            } catch {
                guard !Task.isCancelled else { return }
                // Let DokiArtworkView's own failure surface show instead of waiting forever.
                bannerLoadedKey = readyKey
            }
        case let .mapFallback(url)?:
            if isBannerArtworkReady(subject) { return }
            do {
                _ = try await DokiArtworkView.loadImage(at: url, pixelLimit: 2_560)
                guard !Task.isCancelled else { return }
                bannerLoadedKey = readyKey
            } catch {
                guard !Task.isCancelled else { return }
                bannerLoadedKey = readyKey
            }
        case .resolving?, .unavailable?, nil:
            return
        }
    }

    private func posterLedSolidField(_ subject: Subject) -> some View {
        LinearGradient(
            colors: [
                DokiTheme.accent(hex: subject.accentHex).opacity(0.20),
                DokiTheme.pageBackground(for: scheme, pureBlack: pureBlack)
            ],
            startPoint: .topLeading,
            endPoint: .bottom
        )
    }

    // MARK: - Left Blu-ray Gallery Sidebar (Wide Desktop)

    @ViewBuilder
    private func leftGallerySidebar(
        _ subject: Subject,
        watchAction: SubjectWatchAction,
        primaryEpisode: Episode?,
        proxy: ScrollViewProxy
    ) -> some View {
        let posterW = sidebarWidth
        let posterH = (posterW * 1.5).rounded()
        let distribution = subject.statistics?.distribution ?? [:]
        let danmakuTitle = primaryEpisode.flatMap { model.danmakuMappings[$0.id]?.title }
        let facts = MacSubjectDetailLogic.metadataFacts(for: subject, danmakuTitle: danmakuTitle)
        let sequel = watchAction == .completed ? model.directSequel(for: subject) : nil

        VStack(alignment: .leading, spacing: 16) {
            // High-res 2:3 Blu-ray cover artwork overlapping melted banner edge
            posterArtwork(subject, width: posterW, height: posterH)

            // Action stack matching poster width
            VStack(spacing: 8) {
                primaryPlayButton(subject, watchAction: watchAction, proxy: proxy, fullWidth: true, height: 40)

                if let sequel {
                    sequelButton(sequel, fullWidth: true, height: 36)
                }

                HStack(spacing: 8) {
                    followMenuButton(subject, fullWidth: true, height: 36)
                    reviewButton(subject, fullWidth: true, height: 36)
                }

                if let ep = primaryEpisode {
                    HStack(spacing: 8) {
                        sourceButton(subject, episode: ep, fullWidth: true, height: 34)
                        danmakuButton(episode: ep, fullWidth: true, height: 34)
                    }
                } else if subject.isRealCatalog {
                    Button {
                        model.openEmergencySourceSearch(for: subject)
                    } label: {
                        Label("手动选源", systemImage: "antenna.radiowaves.left.and.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 10)
                            .frame(maxWidth: .infinity)
                            .frame(height: 34)
                            .background(controlFill, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                            .overlay {
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .strokeBorder(subtleStroke, lineWidth: 0.75)
                            }
                    }
                    .buttonStyle(.plain)
                }
            }

            if !distribution.isEmpty || (subject.rating ?? 0) > 0 {
                Divider().opacity(scheme == .dark ? 0.24 : 0.42)
                reputationBlock(subject, distribution: distribution)
            }

            if !facts.isEmpty || !model.subjectStudios(for: subject.id).isEmpty {
                let primaryStudio = model.subjectStudios(for: subject.id).first
                Divider().opacity(scheme == .dark ? 0.24 : 0.42)
                VStack(alignment: .leading, spacing: 10) {
                    Text("作品档案")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)

                    if let primaryStudio {
                        if let route = model.studioRoute(for: primaryStudio) {
                            NavigationLink(value: route) {
                                sidebarFactRow(label: primaryStudio.isPrimaryProduction ? "动画制作" : "出品方", value: primaryStudio.displayName, interactive: true)
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("detail-sidebar-primary-studio")
                        } else {
                            sidebarFactRow(label: primaryStudio.isPrimaryProduction ? "动画制作" : "出品方", value: primaryStudio.displayName, interactive: false)
                        }
                    }

                    ForEach(facts, id: \.label) { item in
                        if item.interactiveDanmaku, let ep = primaryEpisode {
                            Button {
                                danmakuSheetEpisode = ep
                            } label: {
                                sidebarFactRow(label: item.label, value: item.value, interactive: true)
                            }
                            .buttonStyle(.plain)
                        } else {
                            sidebarFactRow(label: item.label, value: item.value, interactive: false)
                        }
                    }
                }
            }
        }
    }

    private func posterArtwork(_ subject: Subject, width: CGFloat, height: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return DokiArtworkView(
            assetName: subject.posterAsset,
            title: subject.title,
            accentHex: subject.accentHex,
            remoteURL: subject.preferredHeroPosterURL ?? subject.preferredCardPosterURL,
            retainWhileLoading: true,
            pixelLimit: 720
        )
        .frame(width: width, height: height)
        .clipShape(shape)
        .overlay {
            shape.strokeBorder(
                scheme == .dark ? Color.white.opacity(0.22) : Color.black.opacity(0.10),
                lineWidth: 0.9
            )
        }
        .shadow(
            color: .black.opacity(scheme == .dark ? 0.50 : 0.18),
            radius: scheme == .dark ? 18 : 14,
            y: 8
        )
    }

    @ViewBuilder
    private func primaryPlayButton(
        _ subject: Subject,
        watchAction: SubjectWatchAction,
        proxy: ScrollViewProxy,
        fullWidth: Bool,
        height: CGFloat
    ) -> some View {
        let epState = episodesState
        if let ep = watchAction.episode {
            Button {
                model.presentPlayer(for: subject, episode: ep)
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: "play.fill")
                        .font(.subheadline.weight(.bold))
                    Text(watchAction.title)
                        .font(.subheadline.weight(.bold))
                        .lineLimit(1)
                }
                .foregroundStyle(MacDesignTokens.ctaText(for: scheme))
                .padding(.horizontal, fullWidth ? 12 : 16)
                .frame(maxWidth: fullWidth ? .infinity : nil)
                .frame(height: height)
                .background(MacDesignTokens.ctaFill(for: scheme), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .shadow(color: .black.opacity(scheme == .dark ? 0.34 : 0.14), radius: 8, y: 3)
            }
            .buttonStyle(.plain)
            .fixedSize(horizontal: !fullWidth, vertical: false)
            .keyboardShortcut(.space, modifiers: [])
            .accessibilityIdentifier("detail-primary-play")
        } else if watchAction == .completed {
            Button {
                scrollToFocusEpisode(proxy: proxy, subject: subject)
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.subheadline.weight(.bold))
                    Text(watchAction.title)
                        .font(.subheadline.weight(.bold))
                        .lineLimit(1)
                }
                .foregroundStyle(MacDesignTokens.ctaText(for: scheme))
                .padding(.horizontal, fullWidth ? 12 : 16)
                .frame(maxWidth: fullWidth ? .infinity : nil)
                .frame(height: height)
                .background(MacDesignTokens.ctaFill(for: scheme), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .shadow(color: .black.opacity(scheme == .dark ? 0.30 : 0.14), radius: 8, y: 3)
            }
            .buttonStyle(.plain)
            .fixedSize(horizontal: !fullWidth, vertical: false)
            .accessibilityIdentifier("detail-primary-play")
        } else if epState.isLoadingInitial {
            HStack(spacing: 7) {
                ProgressView().controlSize(.small)
                Text("加载分集…")
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(MacDesignTokens.ctaText(for: scheme).opacity(0.9))
            .padding(.horizontal, fullWidth ? 12 : 16)
            .frame(maxWidth: fullWidth ? .infinity : nil)
            .frame(height: height)
            .background(MacDesignTokens.ctaFill(for: scheme).opacity(0.75), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .fixedSize(horizontal: !fullWidth, vertical: false)
            .accessibilityIdentifier("detail-primary-play")
        } else if case let .degradedSourceDirect(provisional, _) = epState {
            Button {
                if let first = provisional.first {
                    model.presentPlayer(for: subject, episode: first)
                } else {
                    model.openEmergencySourceSearch(for: subject)
                }
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: provisional.isEmpty ? "antenna.radiowaves.left.and.right" : "play.fill")
                        .font(.subheadline.weight(.bold))
                    Text(provisional.first.map { "播放第 \($0.sort.formatted()) 话" } ?? "搜源选集播放")
                        .font(.subheadline.weight(.bold))
                        .lineLimit(1)
                }
                .foregroundStyle(MacDesignTokens.ctaText(for: scheme))
                .padding(.horizontal, fullWidth ? 12 : 16)
                .frame(maxWidth: fullWidth ? .infinity : nil)
                .frame(height: height)
                .background(MacDesignTokens.ctaFill(for: scheme), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .shadow(color: .black.opacity(scheme == .dark ? 0.34 : 0.14), radius: 8, y: 3)
            }
            .buttonStyle(.plain)
            .fixedSize(horizontal: !fullWidth, vertical: false)
            .keyboardShortcut(.space, modifiers: [])
            .accessibilityIdentifier("detail-primary-play")
        } else {
            Label(watchAction.title, systemImage: "calendar")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, fullWidth ? 12 : 14)
                .frame(maxWidth: fullWidth ? .infinity : nil)
                .frame(height: height)
                .background(controlFill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(subtleStroke, lineWidth: 0.75)
                }
                .fixedSize(horizontal: !fullWidth, vertical: false)
        }
    }

    private func sequelButton(_ sequel: Subject, fullWidth: Bool, height: CGFloat) -> some View {
        Button {
            model.pushSubjectRoute(.subject(sequel.id))
        } label: {
            Label("前往续篇", systemImage: "arrow.right.circle.fill")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.primary)
                .padding(.horizontal, fullWidth ? 12 : 14)
                .frame(maxWidth: fullWidth ? .infinity : nil)
                .frame(height: height)
                .background(controlFill, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(subtleStroke, lineWidth: 0.75)
                }
        }
        .buttonStyle(.plain)
        .fixedSize(horizontal: !fullWidth, vertical: false)
    }

    private func followMenuButton(_ subject: Subject, fullWidth: Bool, height: CGFloat) -> some View {
        let hasCollection = model.hasCollection(for: subject)
        let followTitle = hasCollection ? model.resolvedFollowState(for: subject.id).title : "追番"
        return Menu {
            FollowStatusChoices(model: model, subject: subject)
            if hasCollection,
               let url = model.bangumiSubjectWebURL(for: subject.bgmSubjectId) {
                Divider()
                Link("在 Bangumi 管理收藏", destination: url)
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: hasCollection ? "checkmark.circle.fill" : "plus")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(hasCollection ? DokiTheme.accent : .primary)
                Text(followTitle)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.secondary)
            }
            .foregroundStyle(.primary)
            .padding(.horizontal, fullWidth ? 10 : 12)
            .frame(maxWidth: fullWidth ? .infinity : nil)
            .frame(height: height)
            .background(controlFill, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(subtleStroke, lineWidth: 0.75)
            }
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize(horizontal: !fullWidth, vertical: false)
        .accessibilityIdentifier("detail-follow-picker")
    }

    private func reviewButton(_ subject: Subject, fullWidth: Bool, height: CGFloat) -> some View {
        let myRate = model.accountCollectionRates[subject.id] ?? 0
        return Button {
            showCollectionEditor = true
        } label: {
            HStack(spacing: 4) {
                Image(systemName: myRate > 0 ? "star.fill" : "star.bubble")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(myRate > 0 ? .orange : .primary)
                Text(myRate > 0 ? "我评 \(myRate)" : "我的评价")
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(.primary)
            .padding(.horizontal, fullWidth ? 10 : 12)
            .frame(maxWidth: fullWidth ? .infinity : nil)
            .frame(height: height)
            .background(controlFill, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(subtleStroke, lineWidth: 0.75)
            }
        }
        .buttonStyle(.plain)
        .fixedSize(horizontal: !fullWidth, vertical: false)
        .accessibilityIdentifier("detail-collection-editor-button")
    }

    private func sourceButton(_ subject: Subject, episode: Episode, fullWidth: Bool, height: CGFloat) -> some View {
        Button {
            model.sourceSelection = DirectSourceSelection(
                subject: subject,
                episode: episode,
                startAt: nil,
                autoStart: false
            )
        } label: {
            Label("选源", systemImage: "antenna.radiowaves.left.and.right")
                .font(.caption.weight(.medium))
                .foregroundStyle(.primary)
                .padding(.horizontal, fullWidth ? 10 : 12)
                .frame(maxWidth: fullWidth ? .infinity : nil)
                .frame(height: height)
                .background(controlFill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(subtleStroke, lineWidth: 0.65)
                }
        }
        .buttonStyle(.plain)
        .fixedSize(horizontal: !fullWidth, vertical: false)
        .help("手动选源")
        .accessibilityIdentifier("detail-source-button")
    }

    private func danmakuButton(episode: Episode, fullWidth: Bool, height: CGFloat) -> some View {
        let matched = model.danmakuMappings[episode.id]?.title != nil
        return Button {
            danmakuSheetEpisode = episode
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "captions.bubble")
                    .font(.caption)
                Text(matched ? "已匹配" : "弹幕库")
                    .font(.caption.weight(.medium))
                if matched {
                    Circle()
                        .fill(Color.green)
                        .frame(width: 6, height: 6)
                }
            }
            .foregroundStyle(.primary)
            .padding(.horizontal, fullWidth ? 10 : 12)
            .frame(maxWidth: fullWidth ? .infinity : nil)
            .frame(height: height)
            .background(controlFill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(subtleStroke, lineWidth: 0.65)
            }
        }
        .buttonStyle(.plain)
        .fixedSize(horizontal: !fullWidth, vertical: false)
        .help(matched ? "已匹配弹幕（点击更改）" : "弹幕库匹配")
    }

    private func reputationBlock(_ subject: Subject, distribution: [String: Int]) -> some View {
        let rating = subject.rating ?? 0
        let totalCount = subject.statistics?.ratingCount
        let rank = subject.statistics?.rank
        let pairs = (1...10).map { score in
            (score: score, count: distribution[String(score)] ?? 0)
        }
        let maxVal = max(1, pairs.map(\.count).max() ?? 1)

        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("Bangumi 口碑")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if let rank, rank > 0 {
                    Text("#\(rank.formatted())")
                        .font(.caption.weight(.bold).monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }

            if rating > 0 {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: "star.fill")
                        .font(.subheadline)
                        .foregroundStyle(.orange)
                    Text(String(format: "%.1f", rating))
                        .font(.system(size: 24, weight: .bold).monospacedDigit())
                    if let totalCount, totalCount > 0 {
                        Text("\(totalCount.formatted()) 人评分")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            }

            if !distribution.isEmpty {
                HStack(alignment: .bottom, spacing: 4) {
                    ForEach(pairs, id: \.score) { item in
                        let ratio = CGFloat(item.count) / CGFloat(maxVal)
                        VStack(spacing: 3) {
                            ZStack(alignment: .bottom) {
                                RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                                    .fill(subtleFill)
                                    .frame(height: 40)
                                RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                                    .fill(item.score >= 8 ? Color.orange : Color.orange.opacity(0.65))
                                    .frame(height: item.count > 0 ? max(3, 40 * ratio) : 0)
                            }
                            Text("\(item.score)")
                                .font(.system(size: 9, weight: .medium).monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
            }
        }
    }

    private func sidebarFactRow(label: String, value: String, interactive: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 66, alignment: .leading)
            Text(value)
                .font(.caption.weight(interactive ? .semibold : .medium))
                .foregroundStyle(interactive ? DokiTheme.accent : .primary)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
            if interactive {
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(DokiTheme.accent)
            }
        }
    }

    // MARK: - Right Editorial Stage Header & Synopsis

    @ViewBuilder
    private func editorialHeaderBlock(
        _ subject: Subject,
        tagline: String?,
        synopsis: String,
        maxTitleWidth: CGFloat
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            DokiTitleArtwork(
                subject: subject,
                width: max(180, min(520, maxTitleWidth)),
                height: 52,
                resolutionGraceMilliseconds: subject.isRealCatalog ? 200 : 0,
                alignment: .leading,
                fallbackFontSize: 32,
                fallbackFontWeight: .bold,
                fallbackColor: .primary
            )

            HStack(spacing: 8) {
                if !subject.originalTitle.isEmpty && subject.originalTitle != subject.title {
                    Text(subject.originalTitle)
                        .foregroundStyle(.secondary)
                    Text("·")
                        .foregroundStyle(.tertiary)
                }

                if let air = subject.airDate, !air.isEmpty {
                    Text("首播 \(air)")
                } else if subject.year > 0 {
                    Text(String(subject.year))
                }

                Text("·")
                    .foregroundStyle(.tertiary)
                Text(subject.totalEpisodes > 0 ? "全 \(subject.totalEpisodes) 话" : "连载中")

                if let primaryStudio = model.subjectStudios(for: subject.id).first {
                    Text("·")
                        .foregroundStyle(.tertiary)
                    if let route = model.studioRoute(for: primaryStudio) {
                        NavigationLink(value: route) {
                            HStack(spacing: 3) {
                                Text(primaryStudio.displayName)
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 9, weight: .bold))
                            }
                            .foregroundStyle(DokiTheme.accent)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("detail-header-primary-studio")
                    } else {
                        Text(primaryStudio.displayName)
                    }
                }

                if let airing = model.calendarAirings[subject.bgmSubjectId], !airing.isEnded {
                    Text("·")
                        .foregroundStyle(.tertiary)
                    Label("\(airing.weekdayName) \(airing.clockTime)", systemImage: "calendar.badge.clock")
                        .foregroundStyle(DokiTheme.accent)
                }
            }
            .font(.subheadline.weight(.medium))
            .foregroundStyle(.secondary)
            .lineLimit(1)

            if !subject.genres.isEmpty {
                HStack(spacing: 7) {
                    ForEach(subject.genres.prefix(8), id: \.self) { tag in
                        MacDetailTagChip(
                            tag: tag,
                            compact: false,
                            subtleFill: subtleFill,
                            reduceMotion: reduceMotion
                        ) {
                            model.openTagSearch(tag)
                        }
                    }
                }
                .accessibilityIdentifier("detail-tag-row")
            }

            let glossary = AITranslationGlossaryBuilder.forSubject(subject)

            if let tagline {
                let displayedTagline = model.ai.isShowingTranslatedMetadata(
                    entityType: .subjectTagline,
                    entityID: subject.id,
                    sourceText: tagline
                ) ? (model.ai.cachedTranslation(
                    entityType: .subjectTagline,
                    entityID: subject.id,
                    sourceText: tagline
                ) ?? tagline) : tagline

                VStack(alignment: .leading, spacing: 6) {
                    DokiDetailTaglineView(
                        tagline: displayedTagline,
                        accentColor: DokiTheme.accent,
                        font: .subheadline.weight(.medium),
                        lineLimit: 2,
                        textSelectionEnabled: true
                    )

                    SharedAIMetadataTranslatePill(
                        ai: model.ai,
                        entityType: .subjectTagline,
                        entityID: subject.id,
                        sourceText: tagline,
                        glossary: glossary,
                        shortTitleMode: true,
                        compactLabel: "译标语"
                    )
                }
                .padding(.top, 2)
            }

            if !synopsis.isEmpty {
                synopsisBlock(subject, synopsis: synopsis)
                    .padding(.top, 2)
            }
        }
    }

    private func synopsisBlock(_ subject: Subject, synopsis: String) -> some View {
        let glossary = AITranslationGlossaryBuilder.forSubject(subject)
        let displayedSynopsis = model.ai.isShowingTranslatedMetadata(
            entityType: .subjectSynopsis,
            entityID: subject.id,
            sourceText: synopsis
        ) ? (model.ai.cachedTranslation(
            entityType: .subjectSynopsis,
            entityID: subject.id,
            sourceText: synopsis
        ) ?? synopsis) : synopsis

        return VStack(alignment: .leading, spacing: 6) {
            Text(displayedSynopsis)
                .font(.body)
                .lineSpacing(5.5)
                .foregroundStyle(.primary.opacity(0.88))
                .lineLimit(synopsisExpanded ? nil : 4)
                .textSelection(.enabled)
                .accessibilityIdentifier("detail-synopsis")

            HStack(spacing: 12) {
                if displayedSynopsis.count > 120 {
                    Button {
                        if reduceMotion {
                            synopsisExpanded.toggle()
                        } else {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                synopsisExpanded.toggle()
                            }
                        }
                    } label: {
                        HStack(spacing: 3) {
                            Text(synopsisExpanded ? "收起简介" : "展开全部")
                            Image(systemName: synopsisExpanded ? "chevron.up" : "chevron.down")
                                .font(.caption2.weight(.bold))
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(DokiTheme.accent)
                    }
                    .buttonStyle(.plain)
                }

                SharedAIMetadataTranslatePill(
                    ai: model.ai,
                    entityType: .subjectSynopsis,
                    entityID: subject.id,
                    sourceText: synopsis,
                    glossary: glossary,
                    compactLabel: "译简介",
                    inlineError: false
                )
            }

            if !model.ai.isTranslatingMetadata(entityType: .subjectSynopsis, entityID: subject.id, sourceText: synopsis),
               let err = model.ai.translationError(entityType: .subjectSynopsis, entityID: subject.id, sourceText: synopsis) {
                SharedAIMetadataTranslationErrorRow(
                    ai: model.ai,
                    entityType: .subjectSynopsis,
                    entityID: subject.id,
                    sourceText: synopsis,
                    glossary: glossary,
                    errorText: err
                )
            }
        }
    }

    // MARK: - Compact Window Header (< 820pt)

    @ViewBuilder
    private func compactGalleryHeader(
        _ subject: Subject,
        watchAction: SubjectWatchAction,
        primaryEpisode: Episode?,
        proxy: ScrollViewProxy
    ) -> some View {
        let sequel = watchAction == .completed ? model.directSequel(for: subject) : nil

        HStack(alignment: .top, spacing: 20) {
            posterArtwork(subject, width: 148, height: 222)

            VStack(alignment: .leading, spacing: 9) {
                DokiTitleArtwork(
                    subject: subject,
                    width: max(180, min(420, rightStageWidth - 168)),
                    height: 44,
                    resolutionGraceMilliseconds: subject.isRealCatalog ? 200 : 0,
                    alignment: .leading,
                    fallbackFontSize: 25,
                    fallbackFontWeight: .bold,
                    fallbackColor: .primary
                )

                HStack(spacing: 7) {
                    if let rating = subject.rating, rating > 0 {
                        HStack(spacing: 3) {
                            Image(systemName: "star.fill")
                                .font(.caption2)
                                .foregroundStyle(.orange)
                            Text(String(format: "%.1f", rating))
                                .font(.subheadline.weight(.bold).monospacedDigit())
                        }
                        if let rank = subject.statistics?.rank, rank > 0 {
                            Text("#\(rank.formatted())")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        Text("·")
                            .foregroundStyle(.tertiary)
                    }
                    if let air = subject.airDate, !air.isEmpty {
                        Text(air)
                    } else if subject.year > 0 {
                        Text(String(subject.year))
                    }
                    Text("·")
                        .foregroundStyle(.tertiary)
                    Text(subject.totalEpisodes > 0 ? "全 \(subject.totalEpisodes) 话" : "连载中")
                }
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)

                if !subject.genres.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(subject.genres.prefix(6), id: \.self) { tag in
                                MacDetailTagChip(
                                    tag: tag,
                                    compact: true,
                                    subtleFill: subtleFill,
                                    reduceMotion: reduceMotion
                                ) {
                                    model.openTagSearch(tag)
                                }
                            }
                        }
                    }
                    .accessibilityIdentifier("detail-tag-row")
                }

                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        primaryPlayButton(subject, watchAction: watchAction, proxy: proxy, fullWidth: false, height: 36)
                        followMenuButton(subject, fullWidth: false, height: 36)
                        if let sequel {
                            sequelButton(sequel, fullWidth: false, height: 36)
                        }
                    }

                    HStack(spacing: 7) {
                        reviewButton(subject, fullWidth: false, height: 30)
                        if let ep = primaryEpisode {
                            sourceButton(subject, episode: ep, fullWidth: false, height: 30)
                            danmakuButton(episode: ep, fullWidth: false, height: 30)
                        }
                    }
                }
                .padding(.top, 4)
            }
            .padding(.top, 36)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private func compactArchiveStrip(_ subject: Subject, primaryEpisode: Episode?) -> some View {
        let distribution = subject.statistics?.distribution ?? [:]
        let danmakuTitle = primaryEpisode.flatMap { model.danmakuMappings[$0.id]?.title }
        let facts = MacSubjectDetailLogic.metadataFacts(for: subject, danmakuTitle: danmakuTitle)
        let primaryStudio = model.subjectStudios(for: subject.id).first
        let hasFacts = !facts.isEmpty || primaryStudio != nil

        if !distribution.isEmpty || hasFacts {
            let sideBySide = MacSubjectDetailLogic.usesSideBySideCompactArchive(for: effectiveWidth)
                && !distribution.isEmpty && hasFacts
            let cardShape = RoundedRectangle(cornerRadius: 14, style: .continuous)
            let cardFill = scheme == .dark ? Color.white.opacity(0.055) : Color.white.opacity(0.46)

            Group {
                if sideBySide {
                    HStack(alignment: .top, spacing: 18) {
                        reputationBlock(subject, distribution: distribution)
                            .frame(width: min(236, max(196, (effectiveWidth - 104) * 0.42)), alignment: .leading)

                        Rectangle()
                            .fill(subtleStroke)
                            .frame(width: 0.75)

                        compactFactsBlock(primaryStudio: primaryStudio, facts: facts, primaryEpisode: primaryEpisode)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                } else {
                    VStack(alignment: .leading, spacing: 14) {
                        if !distribution.isEmpty {
                            reputationBlock(subject, distribution: distribution)
                        }
                        if !distribution.isEmpty && hasFacts {
                            Divider().opacity(scheme == .dark ? 0.24 : 0.42)
                        }
                        if hasFacts {
                            compactFactsBlock(primaryStudio: primaryStudio, facts: facts, primaryEpisode: primaryEpisode)
                        }
                    }
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(cardFill, in: cardShape)
            .overlay {
                cardShape.strokeBorder(subtleStroke, lineWidth: 0.65)
            }
        }
    }

    private func compactFactsBlock(
        primaryStudio: SubjectStudioEntry?,
        facts: [(label: String, value: String, interactiveDanmaku: Bool)],
        primaryEpisode: Episode?
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("作品档案")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            if let primaryStudio {
                if let route = model.studioRoute(for: primaryStudio) {
                    NavigationLink(value: route) {
                        sidebarFactRow(label: primaryStudio.isPrimaryProduction ? "动画制作" : "出品方", value: primaryStudio.displayName, interactive: true)
                    }
                    .buttonStyle(.plain)
                } else {
                    sidebarFactRow(label: primaryStudio.isPrimaryProduction ? "动画制作" : "出品方", value: primaryStudio.displayName, interactive: false)
                }
            }
            ForEach(facts, id: \.label) { item in
                if item.interactiveDanmaku, let ep = primaryEpisode {
                    Button {
                        danmakuSheetEpisode = ep
                    } label: {
                        sidebarFactRow(label: item.label, value: item.value, interactive: true)
                    }
                    .buttonStyle(.plain)
                } else {
                    sidebarFactRow(label: item.label, value: item.value, interactive: false)
                }
            }
        }
    }

    // MARK: - Episodes Stage (Frameless Grid / Hairline Row List)

    @ViewBuilder
    private func episodesSection(
        _ subject: Subject,
        watchAction: SubjectWatchAction,
        seasonSeries: [Subject],
        allSeries: [Subject],
        stageWidth: CGFloat,
        proxy: ScrollViewProxy
    ) -> some View {
        let seriesPresentation = SubjectSeriesPresentation(
            subject: subject,
            seasonSeries: seasonSeries,
            allSeries: allSeries
        )
        let allEpisodes = sortedEpisodes
        let watchedCount = allEpisodes.filter { model.isWatched($0) }.count
        let segments = MacSubjectDetailLogic.episodeSegments(totalCount: allEpisodes.count)
        let activeSegment: Range<Int>? = {
            guard !segments.isEmpty else { return nil }
            if let selectedSegmentStart,
               let matched = segments.first(where: { $0.lowerBound == selectedSegmentStart }) {
                return matched
            }
            return segments.first
        }()
        let displayedEpisodes: [Episode] = {
            if let activeSegment {
                return Array(allEpisodes[activeSegment])
            }
            return allEpisodes
        }()
        let focusEpisodeID = watchAction.episode?.id ?? model.latestPosition(for: subject.id)?.episodeID

        let compactEpisodeHeader = stageWidth < 540
        let episodeLeadingInfo = HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("分集")
                .font(.system(size: 19, weight: .bold))
                .tracking(-0.2)

            if !allEpisodes.isEmpty {
                let span = SeasonNumberingSpan.from(episodes: allEpisodes, declaredTotalEpisodes: subject.totalEpisodes)
                let baseCount = watchedCount > 0 ? "已看 \(watchedCount) / \(allEpisodes.count) 话" : "共 \(allEpisodes.count) 话"
                let rangeSuffix: String = {
                    guard span?.isContinuationSeason == true,
                          let rangeText = EpisodeDisplayFormatter.rangeSummary(for: allEpisodes) else { return "" }
                    return " · \(rangeText)"
                }()
                Text(baseCount + rangeSuffix)
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            if seriesPresentation.showsMenu {
                Menu {
                    ForEach(Array(seriesPresentation.menuSections.enumerated()), id: \.offset) { _, section in
                        if let headerTitle = section.title {
                            Section(headerTitle) {
                                macSeriesMenuItems(
                                    for: section.items,
                                    currentSubject: subject,
                                    includeSubtitle: section.isExtraGroup
                                )
                            }
                        } else {
                            macSeriesMenuItems(
                                for: section.items,
                                currentSubject: subject,
                                includeSubtitle: section.isExtraGroup
                            )
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text("相关季")
                        Image(systemName: "chevron.down")
                            .font(.caption2.weight(.bold))
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(subtleFill, in: Capsule())
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
            }
        }

        let episodeTrailingControls = HStack(spacing: 8) {
            if !allEpisodes.isEmpty {
                SharedAISeasonEpisodesTranslatePill(
                    ai: model.ai,
                    subject: subject,
                    episodes: allEpisodes,
                    glossary: AITranslationGlossaryBuilder.forSubject(subject),
                    episodeNumberLabel: { ep in model.episodeShortLabel(for: ep, in: subject) },
                    localizedTitle: { ep in model.rawDisplayEpisodeTitle(for: ep, subjectID: subject.id) },
                    localizedSynopsis: { ep in
                        let syn = model.rawDisplayEpisodeSynopsis(for: ep, subjectID: subject.id)
                        return syn.isEmpty ? nil : syn
                    }
                )
            }

            if focusEpisodeID != nil {
                Button {
                    scrollToFocusEpisode(proxy: proxy, subject: subject, in: segments, allEpisodes: allEpisodes)
                } label: {
                    Label("定位当前", systemImage: "scope")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(subtleFill, in: Capsule())
                }
                .buttonStyle(.plain)
            }

            Button {
                if reduceMotion {
                    episodesReversed.toggle()
                    selectedSegmentStart = nil
                } else {
                    withAnimation(MacMotion.snappy) {
                        episodesReversed.toggle()
                        selectedSegmentStart = nil
                    }
                }
            } label: {
                Label(episodesReversed ? "倒序" : "正序", systemImage: "arrow.up.arrow.down")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(subtleFill, in: Capsule())
            }
            .buttonStyle(MacCardTapButtonStyle(pressedScale: 0.96))

            Picker("分集视图", selection: Binding(
                get: { episodeListMode },
                set: { newValue in
                    if reduceMotion {
                        storedEpisodeListMode = newValue
                    } else {
                        withAnimation(MacMotion.snappy) {
                            storedEpisodeListMode = newValue
                        }
                    }
                }
            )) {
                Image(systemName: "square.grid.2x2")
                    .accessibilityLabel("剧照网格")
                    .tag(false)
                Image(systemName: "list.bullet.below.rectangle")
                    .accessibilityLabel("宽行列表")
                    .tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .help(episodeListMode ? "切换为剧照网格" : "切换为宽行列表")
        }

        VStack(alignment: .leading, spacing: 14) {
            if compactEpisodeHeader {
                VStack(alignment: .leading, spacing: 8) {
                    episodeLeadingInfo
                    HStack(spacing: 0) {
                        episodeTrailingControls
                        Spacer(minLength: 0)
                    }
                }
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    episodeLeadingInfo
                    Spacer(minLength: 10)
                    episodeTrailingControls
                }
            }

            if !segments.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(segments, id: \.lowerBound) { range in
                            let selected = activeSegment?.lowerBound == range.lowerBound
                            Button {
                                if reduceMotion {
                                    selectedSegmentStart = range.lowerBound
                                } else {
                                    withAnimation(MacMotion.snappy) {
                                        selectedSegmentStart = range.lowerBound
                                    }
                                }
                            } label: {
                                Text(MacSubjectDetailLogic.segmentTitle(for: range, in: allEpisodes))
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(selected ? .white : .secondary)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 5)
                                    .background(selected ? DokiTheme.accent : subtleFill, in: Capsule())
                            }
                            .buttonStyle(MacCardTapButtonStyle(pressedScale: 0.96))
                        }
                    }
                }
            }

            let epState = episodesState
            if case .ready(_, _, let staleNotice) = epState, let staleNotice {
                Text(staleNotice)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if case let .degradedSourceDirect(_, reason) = epState {
                HStack(spacing: 10) {
                    Image(systemName: "antenna.radiowaves.left.and.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(DokiTheme.accent)
                    Text(reason.isEmpty ? "Bangumi 暂不可达 · 已开启片源直选" : reason)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("重试同步") {
                        Task { await model.loadDetailPage(subjectID, force: true) }
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(DokiTheme.accent)
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(subtleFill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }

            if allEpisodes.isEmpty {
                switch epState {
                case .loadingInitial:
                    let cols = MacSubjectDetailLogic.episodeGridColumns(forRightStageWidth: stageWidth)
                    let skeletonCols = Array(repeating: GridItem(.flexible(), spacing: 16, alignment: .top), count: cols)
                    LazyVGrid(columns: skeletonCols, alignment: .leading, spacing: 20) {
                        ForEach(0..<max(3, cols), id: \.self) { _ in
                            VStack(alignment: .leading, spacing: 8) {
                                RoundedRectangle(cornerRadius: 11, style: .continuous)
                                    .fill(subtleFill)
                                    .aspectRatio(16 / 9, contentMode: .fit)
                                    .overlay { ProgressView().controlSize(.small) }
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .fill(subtleFill)
                                    .frame(width: 120, height: 13)
                            }
                        }
                    }
                    .macSkeletonPulse()
                    .accessibilityIdentifier("detail-episodes-skeleton")
                case .degradedSourceDirect:
                    HStack(spacing: 14) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Bangumi 分集服务暂不可用")
                                .font(.subheadline.weight(.semibold))
                            Text("可直接从在线片源站选集观看，本机自动记录观看进度。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button {
                            model.openEmergencySourceSearch(for: subject)
                        } label: {
                            Label("立即搜源选集", systemImage: "antenna.radiowaves.left.and.right")
                                .font(.caption.weight(.semibold))
                        }
                        .buttonStyle(MacPrimaryCTAButtonStyle(height: 32, horizontalPadding: 14))
                        Button("重试同步") {
                            Task { await model.loadDetailPage(subjectID, force: true) }
                        }
                        .buttonStyle(MacGlassPillButtonStyle(height: 32, horizontalPadding: 12))
                    }
                    .padding(16)
                    .background(subtleFill, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .accessibilityIdentifier("detail-episodes-emergency")
                case .emptyConfirmed, .ready:
                    Text("暂未公布分集信息")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 16)
                }
            } else if episodeListMode {
                LazyVStack(spacing: 0) {
                    ForEach(Array(displayedEpisodes.enumerated()), id: \.element.id) { index, episode in
                        MacDetailEpisodeRowCard(
                            model: model,
                            subject: subject,
                            episode: episode,
                            isCurrentFocus: episode.id == focusEpisodeID,
                            hoverFill: subtleFill,
                            onDanmakuMatch: { danmakuSheetEpisode = episode }
                        )
                        .id(episode.id)

                        if index < displayedEpisodes.count - 1 {
                            Divider()
                                .opacity(scheme == .dark ? 0.25 : 0.35)
                                .padding(.leading, 188)
                        }
                    }
                }
            } else {
                let cols = MacSubjectDetailLogic.episodeGridColumns(forRightStageWidth: stageWidth)
                let gridColumns = Array(repeating: GridItem(.flexible(), spacing: 16, alignment: .top), count: cols)
                LazyVGrid(columns: gridColumns, alignment: .leading, spacing: 20) {
                    ForEach(displayedEpisodes) { episode in
                        MacDetailEpisodeGridCard(
                            model: model,
                            subject: subject,
                            episode: episode,
                            isCurrentFocus: episode.id == focusEpisodeID,
                            onDanmakuMatch: { danmakuSheetEpisode = episode }
                        )
                        .id(episode.id)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func macSeriesMenuItems(
        for items: [Subject],
        currentSubject: Subject,
        includeSubtitle: Bool
    ) -> some View {
        ForEach(items) { item in
            let labelText: String = {
                if includeSubtitle, let subtitle = SubjectSeriesPresentation.extraMenuSubtitle(for: item) {
                    return "\(item.title)（\(subtitle)）"
                }
                return item.title
            }()
            Toggle(
                labelText,
                isOn: Binding(
                    get: { item.id == currentSubject.id },
                    set: { _ in
                        if item.id != currentSubject.id {
                            model.pushSubjectRoute(.subject(item.id))
                        }
                    }
                )
            )
        }
    }

    private func scrollToFocusEpisode(
        proxy: ScrollViewProxy,
        subject: Subject,
        in segments: [Range<Int>] = [],
        allEpisodes: [Episode] = []
    ) {
        let targetID = model.subjectWatchAction(for: subject).episode?.id
            ?? model.latestPosition(for: subject.id)?.episodeID
            ?? sortedEpisodes.first?.id
        guard let targetID else { return }
        if !segments.isEmpty,
           let idx = allEpisodes.firstIndex(where: { $0.id == targetID }),
           let range = segments.first(where: { $0.contains(idx) }) {
            selectedSegmentStart = range.lowerBound
        }
        DispatchQueue.main.async {
            if reduceMotion {
                proxy.scrollTo(targetID, anchor: .center)
            } else {
                withAnimation(.easeInOut(duration: 0.3)) {
                    proxy.scrollTo(targetID, anchor: .center)
                }
            }
        }
    }

    // MARK: - Full-width Bottom Shelves (Studios, Credits, Related, Comments)

    private func studiosSection(_ studios: [SubjectStudioEntry], accentHex: String) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            MacShelfHeader(title: "出品与制作方", badge: "\(studios.count)")

            MacHorizontalRail {
                LazyHStack(alignment: .center, spacing: 14) {
                    ForEach(studios) { studio in
                        MacDetailStudioCard(
                            studio: studio,
                            route: model.studioRoute(for: studio),
                            fallbackAccentHex: accentHex
                        )
                    }
                }
                .padding(.vertical, 3)
            }
        }
        .accessibilityIdentifier("detail-studios-section")
    }

    private func creditSection(
        title: String,
        credits: [CatalogCredit],
        isCharacter: Bool,
        accentHex: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            MacShelfHeader(title: title)

            MacHorizontalRail {
                LazyHStack(alignment: .top, spacing: 18) {
                    ForEach(credits.prefix(18)) { credit in
                        let avatarURL = credit.imageURL.flatMap {
                            model.bangumiRoutePolicy.imageURL($0.absoluteString) ?? $0
                        }
                        MacDetailCreditItem(
                            credit: credit,
                            avatarURL: model.usesFixtures ? nil : avatarURL,
                            isCharacter: isCharacter
                        )
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }

    private func relatedSubjectSection(
        title: String,
        items: [Subject],
        identifier: String
    ) -> some View {
        let cardWidth: CGFloat = effectiveWidth >= 1200 ? 152 : 138
        let cardHeight: CGFloat = (cardWidth * 1.5).rounded()
        return VStack(alignment: .leading, spacing: 14) {
            MacShelfHeader(title: title)

            MacHorizontalRail {
                LazyHStack(alignment: .top, spacing: 14) {
                    ForEach(items) { item in
                        MacPosterCard(
                            subject: item,
                            width: cardWidth,
                            height: cardHeight,
                            model: model,
                            isFollowed: model.hasCollection(for: item)
                        )
                    }
                }
                .padding(.vertical, 4)
            }
            .accessibilityIdentifier(identifier)
        }
    }

    @ViewBuilder
    private func commentsSection(_ comments: [CatalogComment], subject: Subject) -> some View {
        let cols = MacSubjectDetailLogic.commentColumns(for: effectiveWidth)
        let gridColumns = Array(repeating: GridItem(.flexible(), spacing: 16, alignment: .top), count: cols)
        let previewComments = Array(comments.prefix(MacSubjectDetailLogic.detailPreviewCommentLimit))
        let totalCount = model.subjectComments[subject.id]?.total
        let countLabel = totalCount.map { "共 \($0.formatted()) 条短评" } ?? "\(comments.count) 条短评"

        VStack(alignment: .leading, spacing: 16) {
            Divider().opacity(scheme == .dark ? 0.24 : 0.42)

            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("Bangumi 吐槽箱")
                    .font(.system(size: 20, weight: .bold))
                    .tracking(-0.2)
                Text(countLabel)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()

                NavigationLink {
                    MacSubjectCommentsView(model: model, subject: subject)
                } label: {
                    HStack(spacing: 4) {
                        Text("查看更多")
                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.bold))
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .background(subtleFill, in: Capsule())
                    .overlay {
                        Capsule().strokeBorder(subtleStroke, lineWidth: 0.65)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("detail-comments-more-button")
            }

            LazyVGrid(columns: gridColumns, alignment: .leading, spacing: 14) {
                ForEach(previewComments) { item in
                    MacDetailCommentCard(
                        item: item,
                        avatarURL: SharedCommentAvatarView.resolvedURL(for: item, in: model),
                        isExpanded: expandedCommentIDs.contains(item.id),
                        fill: subtleFill,
                        stroke: subtleStroke,
                        onToggleExpand: {
                            if expandedCommentIDs.contains(item.id) {
                                expandedCommentIDs.remove(item.id)
                            } else {
                                expandedCommentIDs.insert(item.id)
                            }
                        }
                    )
                }
            }
        }
        .accessibilityIdentifier("detail-comments-section")
    }

    // MARK: - Toolbar Actions & Helpers

    private func moreMenu(subject: Subject, primaryEpisode: Episode?) -> some View {
        Menu {
            if let ep = primaryEpisode {
                Button {
                    model.sourceSelection = DirectSourceSelection(
                        subject: subject,
                        episode: ep,
                        startAt: nil,
                        autoStart: false
                    )
                } label: {
                    Label("手动选源播放", systemImage: "antenna.radiowaves.left.and.right")
                }

                Button {
                    danmakuSheetEpisode = ep
                } label: {
                    Label("弹幕库匹配", systemImage: "captions.bubble")
                }
            }

            if let url = model.bangumiSubjectWebURL(for: subject.bgmSubjectId) {
                Divider()
                Link(destination: url) {
                    Label("在 Bangumi 打开", systemImage: "safari")
                }
            }
        } label: {
            Label("更多", systemImage: "ellipsis.circle")
        }
        .help("更多操作")
    }

    private func showToast(_ message: String) {
        toastTask?.cancel()
        if reduceMotion {
            toastMessage = message
        } else {
            withAnimation(.easeOut(duration: 0.2)) {
                toastMessage = message
            }
        }
        toastTask = Task {
            try? await Task.sleep(for: .seconds(2.4))
            guard !Task.isCancelled else { return }
            if reduceMotion {
                toastMessage = nil
            } else {
                withAnimation(.easeOut(duration: 0.25)) {
                    toastMessage = nil
                }
            }
        }
    }

    private func toastBanner(_ text: String) -> some View {
        Text(text)
            .font(.subheadline.weight(.medium))
            .foregroundStyle(.primary)
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
            .background(.regularMaterial, in: Capsule())
            .overlay {
                Capsule().strokeBorder(subtleStroke, lineWidth: 0.8)
            }
            .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
    }

    private func macLowerLoadingStrip(
        message: String,
        identifier: String,
        horizontalPadding: CGFloat = MacDiscoverPalette.horizontalInset
    ) -> some View {
        HStack(spacing: 10) {
            ProgressView()
                .controlSize(.small)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 26)
        .padding(.horizontal, horizontalPadding)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(identifier)
    }

    private func errorBanner(_ error: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            Text(error)
                .font(.subheadline)
                .foregroundStyle(.primary)
            Spacer()
            Button("重试") {
                Task { await model.loadDetailPage(subjectID, force: true) }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
        .background(.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

// MARK: - Frameless Episode Grid Card
