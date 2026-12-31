import SwiftUI
import DokiCore
import DokiUI
import DokiAI
import DokiAppCore

struct MacSubjectDetailView: View {
    enum ScrollTarget: String, Hashable {
        case episodes = "detail-episodes-anchor"
    }

    @Bindable var model: AppModel
    let subjectID: String
    var viewportSize: CGSize = CGSize(width: 1200, height: 780)
    var initialEpisodeListMode: Bool? = nil
    var initialScrollTarget: ScrollTarget? = nil

    @Environment(\.dokiPureBlackDark) private var pureBlack
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    @Environment(\.dokiOpenAIContext) private var openAIContext

    @State private var extractor = SubjectPosterColorExtractor.shared
    @State private var measuredViewport: CGSize?
    @State private var viewportDebounceTask: Task<Void, Never>?
    @State private var synopsisExpanded = false
    @State private var expandedCommentIDs: Set<Int> = []
    #if os(macOS) && DEBUG
    @State private var showCollectionEditor = ProcessInfo.processInfo.arguments.contains("--demo-review-capture")
    #else
    @State private var showCollectionEditor = false
    #endif
    @State private var showAllEpisodesSheet = false
    @State private var showPosterViewer = false
    @State private var danmakuSheetEpisode: Episode?
    @State private var stillViewer: SubjectStillViewerSelection?
    @State private var confirmBatchCache = false
    @State private var toastMessage: String?
    @State private var toastTask: Task<Void, Never>?
    @State private var didApplyInitialScrollTarget = false
    @State private var didAutoScrollEpisodeRail = false

    private var effectiveViewport: CGSize {
        measuredViewport ?? viewportSize
    }

    private var effectiveWidth: CGFloat {
        effectiveViewport.width
    }

    private var heroHeight: CGFloat {
        MacSubjectDetailLogic.heroHeight(for: effectiveViewport)
    }

    private var usesInlineHeroActions: Bool {
        MacSubjectDetailLogic.usesInlineHeroActions(for: effectiveWidth)
    }

    private var usesSideBySideBento: Bool {
        MacSubjectDetailLogic.usesSideBySideBento(for: effectiveWidth)
    }

    private var episodeRailCardWidth: CGFloat {
        MacSubjectDetailLogic.episodeRailCardWidth(for: effectiveWidth)
    }

    private var inlineListMode: Bool {
        initialEpisodeListMode == true
    }

    private var subtleFill: Color {
        reduceTransparency ? Color(white: 0.14) : Color.white.opacity(0.085)
    }

    private var subtleStroke: Color {
        Color.white.opacity(0.14)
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
        MacSubjectDetailLogic.sortedEpisodes(episodesState.episodes, reversed: false)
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
                .environment(\.colorScheme, .dark)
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
        .sheet(isPresented: $showAllEpisodesSheet) {
            if let subject {
                let focusID = model.subjectWatchAction(for: subject).episode?.id
                    ?? model.latestPosition(for: subject.id)?.episodeID
                MacDetailAllEpisodesSheet(
                    model: model,
                    subject: subject,
                    episodes: sortedEpisodes,
                    focusEpisodeID: focusID,
                    onSelectDanmaku: { ep in
                        showAllEpisodesSheet = false
                        danmakuSheetEpisode = ep
                    }
                )
            }
        }
        .sheet(isPresented: $showPosterViewer) {
            if let subject {
                MacSubjectPosterViewer(subject: subject)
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
            didAutoScrollEpisodeRail = false
            if let subject {
                NotificationCenter.default.post(
                    name: .dokiMacSetVisibleAIContext,
                    object: model.aiPageContext(for: subject)
                )
            }
        }
        .onDisappear {
            viewportDebounceTask?.cancel()
            viewportDebounceTask = nil
            NotificationCenter.default.post(name: .dokiMacSetVisibleAIContext, object: nil)
        }
    }

    @ViewBuilder
    private func detailScroll(_ subject: Subject) -> some View {
        let watchAction = model.subjectWatchAction(for: subject)
        let primaryEpisode = watchAction.episode
            ?? model.latestPosition(for: subject.id).flatMap { model.episode(id: $0.episodeID) }
            ?? sortedEpisodes.first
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
                LazyVStack(alignment: .leading, spacing: 26) {
                    // 1. Full-Width Optical-Bokeh Cinema Hero Stage + Breath-Line Identity & Actions
                    VStack(alignment: .leading, spacing: 18) {
                        cinemaHeroStage(
                            subject,
                            watchAction: watchAction,
                            primaryEpisode: primaryEpisode,
                            primaryStudio: studios.first,
                            proxy: proxy
                        )

                        if let error = model.detailErrors[subjectID], !episodesState.isDegraded {
                            errorBanner(error)
                                .padding(.horizontal, MacDiscoverPalette.horizontalInset)
                        }

                        // 2. Editorial Synopsis & Tagline (comfortable reading measure)
                        if tagline != nil || !synopsis.isEmpty {
                            editorialSynopsisSection(
                                subject,
                                tagline: tagline,
                                synopsis: synopsis
                            )
                            .padding(.horizontal, MacDiscoverPalette.horizontalInset)
                        }
                    }

                    // 3. Full-Width Horizontal Episode Rail + "全部选集"
                    episodesSection(
                        subject,
                        watchAction: watchAction,
                        seasonSeries: seasonSeries,
                        allSeries: series
                    )
                    .id(ScrollTarget.episodes.rawValue)

                    // 4. Official Stills (when loaded)
                    if lowerState.showsLowerSections, !model.subjectStills(for: subjectID).isEmpty {
                        MacSubjectStillsSection(model: model, subjectID: subjectID) { index in
                            stillViewer = SubjectStillViewerSelection(subjectID: subjectID, index: index)
                        }
                        .transition(reduceMotion ? .identity : .opacity)
                    }

                    // 5. Dual-Card Dark-Glass Bento Archive & Interactive Reputation Board
                    MacDetailBentoArchiveSection(
                        model: model,
                        subject: subject,
                        primaryEpisode: primaryEpisode,
                        sideBySide: usesSideBySideBento,
                        onInspectPoster: { showPosterViewer = true },
                        onEditReview: { showCollectionEditor = true },
                        onDanmakuMatch: { ep in danmakuSheetEpisode = ep }
                    )

                    // 6. Lower Curated Cinema Shelves
                    if lowerState.showsLowerSections {
                        Group {
                            if !studios.isEmpty {
                                studiosSection(studios, accentHex: subject.accentHex)
                            }

                            if !characters.isEmpty {
                                creditSection(
                                    title: "角色与声优",
                                    credits: characters,
                                    isCharacter: true
                                )
                            }

                            if !staff.isEmpty {
                                creditSection(
                                    title: "制作人员",
                                    credits: staff,
                                    isCharacter: false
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
                    } else {
                        macLowerLoadingStrip(
                            message: "正在加载剧照、演职员、短评与相关作品…",
                            identifier: "detail-lower-loading"
                        )
                        .transition(reduceMotion ? .identity : .opacity)
                    }
                }
                .animation(reduceMotion ? nil : MacMotion.smooth, value: lowerState.showsLowerSections)
                .padding(.bottom, 56)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .macPreserveScrollOffset()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onGeometryChange(for: CGSize.self) { geo in
                CGSize(
                    width: geo.size.width,
                    height: geo.size.height + geo.safeAreaInsets.top
                )
            } action: { newSize in
                guard newSize.width > 120, newSize.height > 120 else { return }
                if measuredViewport == nil {
                    measuredViewport = newSize
                    return
                }
                let prev = measuredViewport ?? viewportSize
                guard abs(prev.width - newSize.width) >= 16 || abs(prev.height - newSize.height) >= 16 else {
                    return
                }
                viewportDebounceTask?.cancel()
                viewportDebounceTask = Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(120))
                    guard !Task.isCancelled else { return }
                    measuredViewport = newSize
                }
            }
            .dokiScrollActivity()
            .background {
                SharedFullPageThemeBackground(
                    subject: subject,
                    preferBackdrop: true,
                    wideURL: wideState?.previewURL,
                    allowLegacyBackdrop: false
                )
                .environment(\.colorScheme, .dark)
                .modifier(MacDetailBackgroundExtensionModifier())
            }
            .environment(\.colorScheme, .dark)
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
                    subject: subject,
                    title: subject.title,
                    threshold: max(160, heroHeight - 96),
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

    // MARK: - 1. Cinema Hero Stage (Optical Bokeh + Giant Logo + Breath-Line Controls)

    @ViewBuilder
    private func cinemaHeroStage(
        _ subject: Subject,
        watchAction: SubjectWatchAction,
        primaryEpisode: Episode?,
        primaryStudio: SubjectStudioEntry?,
        proxy: ScrollViewProxy
    ) -> some View {
        let h = heroHeight
        let logoMaxHeight: CGFloat = effectiveWidth >= 900 ? 108 : 82
        let logoMaxWidth: CGFloat = min(520, max(240, effectiveWidth - MacDiscoverPalette.horizontalInset * 2))

        ZStack(alignment: .bottomLeading) {
            MacDetailHeroArtworkStage(
                model: model,
                subject: subject,
                heroHeight: h
            )

            VStack(alignment: .leading, spacing: 14) {
                DokiTitleArtwork(
                    subject: subject,
                    width: logoMaxWidth,
                    height: logoMaxHeight,
                    resolutionGraceMilliseconds: subject.isRealCatalog ? 200 : 0,
                    alignment: .bottomLeading,
                    fallbackFontSize: effectiveWidth >= 900 ? 44 : 34,
                    fallbackFontWeight: .heavy,
                    fallbackColor: .white
                )
                .shadow(color: .black.opacity(0.38), radius: 14, y: 4)

                if usesInlineHeroActions {
                    HStack(alignment: .bottom, spacing: 20) {
                        VStack(alignment: .leading, spacing: 9) {
                            detailMetadataRow(subject, primaryStudio: primaryStudio)
                            reputationBadgeStrip(subject)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)

                        heroActionCluster(
                            subject,
                            watchAction: watchAction,
                            primaryEpisode: primaryEpisode,
                            proxy: proxy
                        )
                        .fixedSize(horizontal: true, vertical: false)
                    }
                } else {
                    VStack(alignment: .leading, spacing: 12) {
                        VStack(alignment: .leading, spacing: 8) {
                            detailMetadataRow(subject, primaryStudio: primaryStudio)
                            reputationBadgeStrip(subject)
                        }
                        heroActionCluster(
                            subject,
                            watchAction: watchAction,
                            primaryEpisode: primaryEpisode,
                            proxy: proxy
                        )
                    }
                }
            }
            .padding(.horizontal, MacDiscoverPalette.horizontalInset)
            .padding(.bottom, 16)
            .padding(.top, 76)
            .macPageEntrance(offsetY: 10)
        }
        .frame(maxWidth: .infinity)
        .frame(minHeight: h, alignment: .bottomLeading)
    }

    @ViewBuilder
    private func detailMetadataRow(_ subject: Subject, primaryStudio: SubjectStudioEntry?) -> some View {
        let genres = Array(subject.genres.prefix(3))
        let airing = model.activeCalendarAiring(for: subject)

        HStack(spacing: 8) {
            if let air = subject.airDate, !air.isEmpty {
                metadataYearBadge(air)
            } else if subject.year > 0 {
                metadataYearBadge(String(subject.year))
            }

            if !genres.isEmpty {
                HStack(spacing: 5) {
                    ForEach(Array(genres.enumerated()), id: \.offset) { idx, genre in
                        if idx > 0 {
                            Text("·")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(.white.opacity(0.38))
                        }
                        Text(genre)
                            .font(.system(size: 13, weight: .medium))
                            .tracking(0.25)
                            .foregroundStyle(.white.opacity(0.90))
                    }
                }
                .lineLimit(1)
            }

            Rectangle()
                .fill(Color.white.opacity(0.28))
                .frame(width: 1, height: 10)

            Text(subject.totalEpisodes > 0 ? "全 \(subject.totalEpisodes) 话" : "连载中")
                .font(.system(size: 13, weight: .medium).monospacedDigit())
                .foregroundStyle(.white.opacity(0.80))
                .lineLimit(1)

            if let primaryStudio {
                Rectangle()
                    .fill(Color.white.opacity(0.28))
                    .frame(width: 1, height: 10)

                if let route = model.studioRoute(for: primaryStudio) {
                    NavigationLink(value: route) {
                        HStack(spacing: 3) {
                            Text(primaryStudio.displayName)
                                .font(.system(size: 13, weight: .semibold))
                            Image(systemName: "chevron.right")
                                .font(.system(size: 9, weight: .bold))
                                .opacity(0.70)
                        }
                        .foregroundStyle(.white.opacity(0.92))
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("detail-header-primary-studio")
                } else {
                    Text(primaryStudio.displayName)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.white.opacity(0.82))
                }
            }

            if let airing {
                Rectangle()
                    .fill(Color.white.opacity(0.28))
                    .frame(width: 1, height: 10)

                HStack(spacing: 5) {
                    Circle()
                        .fill(MacDesignTokens.accent(for: .dark))
                        .frame(width: 6, height: 6)
                        .shadow(color: MacDesignTokens.accent(for: .dark).opacity(0.8), radius: 4)
                    Text("\(airing.weekdayName) \(airing.clockTime)")
                        .font(.system(size: 12.5, weight: .semibold).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.90))
                }
                .lineLimit(1)
            }
        }
        .shadow(color: .black.opacity(0.36), radius: 6, y: 1.5)
    }

    private func metadataYearBadge(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold, design: .rounded).monospacedDigit())
            .tracking(0.3)
            .foregroundStyle(.white.opacity(0.94))
            .padding(.horizontal, 7)
            .padding(.vertical, 2.5)
            .background(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(Color.white.opacity(0.12))
            )
            .overlay {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.30), lineWidth: 0.65)
            }
    }

    @ViewBuilder
    private func reputationBadgeStrip(_ subject: Subject) -> some View {
        let rating = subject.rating ?? 0
        let rank = subject.statistics?.rank ?? 0
        let ratingCount = subject.statistics?.ratingCount ?? 0
        let myRate = model.accountCollectionRates[subject.id] ?? 0
        let palette = extractor.themePalette(for: subject, scheme: .dark, pureBlack: pureBlack)

        if rating > 0 || myRate > 0 || rank > 0 {
            HStack(spacing: 10) {
                if rating > 0 {
                    HStack(spacing: 5) {
                        Text("BGM")
                            .font(.system(size: 9.5, weight: .black, design: .rounded))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(palette.badgeTint, in: RoundedRectangle(cornerRadius: 4, style: .continuous))

                        Image(systemName: "star.fill")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(MacDesignTokens.rating(for: .dark))

                        Text(String(format: "%.1f", rating))
                            .font(.system(size: 14, weight: .heavy, design: .rounded).monospacedDigit())
                            .foregroundStyle(.white)
                    }
                }

                if rank > 0 {
                    Text("#\(rank.formatted())")
                        .font(.system(size: 12.5, weight: .semibold).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.76))
                }

                if ratingCount > 0 {
                    Text("\(ratingCount.formatted()) 人评分")
                        .font(.system(size: 12, weight: .medium).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.58))
                }

                if myRate > 0 {
                    Button {
                        showCollectionEditor = true
                    } label: {
                        HStack(spacing: 3.5) {
                            Image(systemName: "star.fill")
                                .font(.system(size: 9.5, weight: .bold))
                            Text("我评 \(myRate)")
                                .font(.system(size: 11.5, weight: .bold).monospacedDigit())
                        }
                        .foregroundStyle(MacDesignTokens.rating(for: .dark))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(MacDesignTokens.rating(for: .dark).opacity(0.16), in: Capsule())
                        .overlay {
                            Capsule().strokeBorder(MacDesignTokens.rating(for: .dark).opacity(0.36), lineWidth: 0.65)
                        }
                    }
                    .buttonStyle(MacCardTapButtonStyle(pressedScale: 0.96))
                }
            }
            .shadow(color: .black.opacity(0.32), radius: 6, y: 1.5)
        }
    }

    @ViewBuilder
    private func heroActionCluster(
        _ subject: Subject,
        watchAction: SubjectWatchAction,
        primaryEpisode: Episode?,
        proxy: ScrollViewProxy
    ) -> some View {
        let sequel = watchAction == .completed ? model.directSequel(for: subject) : nil

        HStack(spacing: 10) {
            if let ep = primaryEpisode {
                sourceDanmakuGlassCapsule(subject: subject, episode: ep)
            } else if subject.isRealCatalog {
                Button {
                    model.openEmergencySourceSearch(for: subject)
                } label: {
                    Label("手动选源", systemImage: "antenna.radiowaves.left.and.right")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.92))
                        .padding(.horizontal, 14)
                        .frame(height: 42)
                        .modifier(MacCinemaCapsuleGlassModifier(reduceTransparency: reduceTransparency))
                }
                .buttonStyle(MacCardTapButtonStyle(pressedScale: 0.96))
                .accessibilityIdentifier("detail-source-button")
            }

            followCircleGlassButton(subject)
            reviewCircleGlassButton(subject)

            if let sequel {
                Button {
                    model.pushSubjectRoute(.subject(sequel.id))
                } label: {
                    Label("续篇", systemImage: "arrow.right")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .frame(height: 42)
                        .modifier(MacCinemaCapsuleGlassModifier(reduceTransparency: reduceTransparency))
                }
                .buttonStyle(MacCardTapButtonStyle(pressedScale: 0.96))
            }

            primaryPlayButton(subject, watchAction: watchAction, proxy: proxy)
        }
    }

    private func sourceDanmakuGlassCapsule(subject: Subject, episode: Episode) -> some View {
        let matched = model.danmakuMappings[episode.id]?.title != nil
        return HStack(spacing: 0) {
            Button {
                model.sourceSelection = DirectSourceSelection(
                    subject: subject,
                    episode: episode,
                    startAt: nil,
                    autoStart: false
                )
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "antenna.radiowaves.left.and.right")
                        .font(.system(size: 11.5, weight: .semibold))
                    Text("选源")
                        .font(.system(size: 12.5, weight: .semibold))
                }
                .foregroundStyle(.white.opacity(0.92))
                .padding(.leading, 14)
                .padding(.trailing, 10)
                .frame(height: 42)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("手动选源")
            .accessibilityIdentifier("detail-source-button")

            Rectangle()
                .fill(Color.white.opacity(0.18))
                .frame(width: 0.8, height: 16)

            Button {
                danmakuSheetEpisode = episode
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "captions.bubble")
                        .font(.system(size: 11.5, weight: .semibold))
                    Text(matched ? "弹幕" : "弹幕库")
                        .font(.system(size: 12.5, weight: .semibold))
                    if matched {
                        Circle()
                            .fill(Color.green)
                            .frame(width: 6, height: 6)
                            .shadow(color: Color.green.opacity(0.65), radius: 3)
                    }
                }
                .foregroundStyle(.white.opacity(0.92))
                .padding(.leading, 10)
                .padding(.trailing, 14)
                .frame(height: 42)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(matched ? "已匹配弹幕（点击更改）" : "弹幕库匹配")
        }
        .modifier(MacCinemaCapsuleGlassModifier(reduceTransparency: reduceTransparency))
    }

    private func followCircleGlassButton(_ subject: Subject) -> some View {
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
            Image(systemName: hasCollection ? "checkmark" : "plus")
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(hasCollection ? MacDesignTokens.accent(for: .dark) : .white)
                .frame(width: 42, height: 42)
                .modifier(MacCinemaCircleGlassModifier(reduceTransparency: reduceTransparency))
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .help(hasCollection ? "追番状态：\(followTitle)" : "加入追番")
        .accessibilityLabel(hasCollection ? "追番状态，当前\(followTitle)" : "追番")
        .accessibilityIdentifier("detail-follow-picker")
    }

    private func reviewCircleGlassButton(_ subject: Subject) -> some View {
        let myRate = model.accountCollectionRates[subject.id] ?? 0
        let rated = myRate > 0
        return Button {
            showCollectionEditor = true
        } label: {
            Image(systemName: rated ? "star.fill" : "star")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(rated ? MacDesignTokens.rating(for: .dark) : .white)
                .frame(width: 42, height: 42)
                .modifier(MacCinemaCircleGlassModifier(reduceTransparency: reduceTransparency))
        }
        .buttonStyle(MacCardTapButtonStyle(pressedScale: 0.92))
        .help(rated ? "我的评价：\(myRate) 分" : "评分与短评")
        .accessibilityLabel(rated ? "我的评价，已评 \(myRate) 分" : "我的评价")
        .accessibilityIdentifier("detail-collection-editor-button")
    }

    @ViewBuilder
    private func primaryPlayButton(
        _ subject: Subject,
        watchAction: SubjectWatchAction,
        proxy: ScrollViewProxy
    ) -> some View {
        let epState = episodesState
        if let ep = watchAction.episode {
            Button {
                model.presentPlayer(for: subject, episode: ep)
            } label: {
                Label(watchAction.title, systemImage: "play.fill")
                    .font(.system(size: 14, weight: .bold))
                    .lineLimit(1)
            }
            .buttonStyle(MacPrimaryCTAButtonStyle(height: 42, horizontalPadding: 20))
            .keyboardShortcut(.space, modifiers: [])
            .accessibilityIdentifier("detail-primary-play")
        } else if watchAction == .completed {
            Button {
                if !sortedEpisodes.isEmpty {
                    showAllEpisodesSheet = true
                } else {
                    proxy.scrollTo(ScrollTarget.episodes.rawValue, anchor: .top)
                }
            } label: {
                Label(watchAction.title, systemImage: "checkmark.circle.fill")
                    .font(.system(size: 14, weight: .bold))
                    .lineLimit(1)
            }
            .buttonStyle(MacPrimaryCTAButtonStyle(height: 42, horizontalPadding: 20))
            .accessibilityIdentifier("detail-primary-play")
        } else if epState.isLoadingInitial {
            HStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                    .tint(.black)
                Text("加载分集…")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(.black.opacity(0.85))
            }
            .padding(.horizontal, 18)
            .frame(height: 42)
            .background(Color.white.opacity(0.82), in: Capsule())
            .accessibilityIdentifier("detail-primary-play")
        } else if case let .degradedSourceDirect(provisional, _) = epState {
            Button {
                if let first = provisional.first {
                    model.presentPlayer(for: subject, episode: first)
                } else {
                    model.openEmergencySourceSearch(for: subject)
                }
            } label: {
                Label(
                    provisional.first.map { "播放第 \($0.sort.formatted()) 话" } ?? "搜源选集播放",
                    systemImage: provisional.isEmpty ? "antenna.radiowaves.left.and.right" : "play.fill"
                )
                .font(.system(size: 14, weight: .bold))
                .lineLimit(1)
            }
            .buttonStyle(MacPrimaryCTAButtonStyle(height: 42, horizontalPadding: 20))
            .keyboardShortcut(.space, modifiers: [])
            .accessibilityIdentifier("detail-primary-play")
        } else {
            Label(watchAction.title, systemImage: "calendar")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white.opacity(0.70))
                .padding(.horizontal, 18)
                .frame(height: 42)
                .modifier(MacCinemaCapsuleGlassModifier(reduceTransparency: reduceTransparency))
                .accessibilityIdentifier("detail-primary-play")
        }
    }

    // MARK: - 2. Editorial Synopsis & Tagline

    @ViewBuilder
    private func editorialSynopsisSection(
        _ subject: Subject,
        tagline: String?,
        synopsis: String
    ) -> some View {
        let glossary = AITranslationGlossaryBuilder.forSubject(subject)

        VStack(alignment: .leading, spacing: 10) {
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

                HStack(alignment: .center, spacing: 10) {
                    DokiDetailTaglineView(
                        tagline: displayedTagline,
                        accentColor: MacDesignTokens.accent(for: .dark),
                        font: .system(size: 14, weight: .medium),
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
            }

            if !synopsis.isEmpty {
                let displayedSynopsis = model.ai.isShowingTranslatedMetadata(
                    entityType: .subjectSynopsis,
                    entityID: subject.id,
                    sourceText: synopsis
                ) ? (model.ai.cachedTranslation(
                    entityType: .subjectSynopsis,
                    entityID: subject.id,
                    sourceText: synopsis
                ) ?? synopsis) : synopsis

                let previewSynopsis = synopsisExpanded
                    ? displayedSynopsis
                    : MacSubjectDetailLogic.compactSynopsisPreview(displayedSynopsis)

                VStack(alignment: .leading, spacing: 7) {
                    Text(previewSynopsis)
                        .font(.system(size: 14.5, weight: .regular))
                        .tracking(0.15)
                        .lineSpacing(5.5)
                        .foregroundStyle(.white.opacity(0.84))
                        .lineLimit(synopsisExpanded ? nil : 3)
                        .textSelection(.enabled)
                        .frame(maxWidth: 740, alignment: .leading)
                        .accessibilityIdentifier("detail-synopsis")

                    HStack(spacing: 12) {
                        if displayedSynopsis.count > 110 {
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
                                .foregroundStyle(.white.opacity(0.76))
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
        }
    }

    // MARK: - 3. Full-Width Horizontal Episode Rail + "全部选集" Sheet

    @ViewBuilder
    private func episodesSection(
        _ subject: Subject,
        watchAction: SubjectWatchAction,
        seasonSeries: [Subject],
        allSeries: [Subject]
    ) -> some View {
        let seriesPresentation = SubjectSeriesPresentation(
            subject: subject,
            seasonSeries: seasonSeries,
            allSeries: allSeries
        )
        let allEpisodes = sortedEpisodes
        let watchedCount = allEpisodes.filter { model.isWatched($0) }.count
        let focusEpisodeID = watchAction.episode?.id ?? model.latestPosition(for: subject.id)?.episodeID

        VStack(alignment: .leading, spacing: 14) {
            // Section Header: Season pill (Yingxia style) + progress on left; AI translate + 全部选集 on right
            HStack(alignment: .center, spacing: 12) {
                if let menuTitle = seriesPresentation.menuTitle {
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
                        HStack(spacing: 5) {
                            Text(menuTitle)
                                .font(.system(size: 14, weight: .semibold))
                            Image(systemName: "chevron.down")
                                .font(.system(size: 10, weight: .bold))
                                .opacity(0.75)
                        }
                        .foregroundStyle(.white.opacity(0.94))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(.white.opacity(0.11), in: Capsule())
                        .overlay {
                            Capsule().strokeBorder(.white.opacity(0.16), lineWidth: 0.65)
                        }
                    }
                    .menuStyle(.button)
                    .buttonStyle(.plain)
                    .menuIndicator(.hidden)
                    .accessibilityLabel("切换季或系列，当前\(menuTitle)")
                    .accessibilityIdentifier("detail-season-menu")
                } else {
                    Text(seriesPresentation.sectionTitle)
                        .font(.system(size: 21, weight: .bold))
                        .tracking(-0.25)
                        .foregroundStyle(.white)
                }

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
                        .foregroundStyle(.white.opacity(0.58))
                        .lineLimit(1)
                }

                Spacer(minLength: 12)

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

                    Button {
                        showAllEpisodesSheet = true
                    } label: {
                        HStack(spacing: 4) {
                            Text("全部选集")
                            Image(systemName: "chevron.right")
                                .font(.system(size: 10, weight: .bold))
                        }
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.90))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(.white.opacity(0.10), in: Capsule())
                        .overlay {
                            Capsule().strokeBorder(.white.opacity(0.15), lineWidth: 0.65)
                        }
                    }
                    .buttonStyle(MacCardTapButtonStyle(pressedScale: 0.96))
                    .accessibilityIdentifier("detail-all-episodes-button")
                }
            }
            .padding(.horizontal, MacDiscoverPalette.horizontalInset)

            let epState = episodesState
            if case .ready(_, _, let staleNotice) = epState, let staleNotice {
                Text(staleNotice)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.58))
                    .padding(.horizontal, MacDiscoverPalette.horizontalInset)
            } else if case let .degradedSourceDirect(_, reason) = epState {
                HStack(spacing: 10) {
                    Image(systemName: "antenna.radiowaves.left.and.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(MacDesignTokens.accent(for: .dark))
                    Text(reason.isEmpty ? "Bangumi 暂不可达 · 已开启片源直选" : reason)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.white.opacity(0.75))
                    Spacer()
                    Button("重试同步") {
                        Task { await model.loadDetailPage(subjectID, force: true) }
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(subtleFill, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .padding(.horizontal, MacDiscoverPalette.horizontalInset)
            }

            if allEpisodes.isEmpty {
                switch epState {
                case .loadingInitial:
                    MacHorizontalRail {
                        HStack(alignment: .top, spacing: 14) {
                            ForEach(0..<4, id: \.self) { _ in
                                VStack(alignment: .leading, spacing: 9) {
                                    RoundedRectangle(cornerRadius: MacDesignTokens.discoverStillRadius, style: .continuous)
                                        .fill(subtleFill)
                                        .frame(width: episodeRailCardWidth, height: (episodeRailCardWidth * 9 / 16).rounded())
                                        .overlay { ProgressView().controlSize(.small) }
                                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                                        .fill(subtleFill)
                                        .frame(width: 140, height: 13)
                                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                                        .fill(subtleFill.opacity(0.65))
                                        .frame(width: 96, height: 10)
                                }
                            }
                        }
                        .padding(.vertical, 4)
                    }
                    .macSkeletonPulse()
                    .accessibilityIdentifier("detail-episodes-skeleton")
                case .degradedSourceDirect:
                    HStack(spacing: 14) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Bangumi 分集服务暂不可用")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.white)
                            Text("可直接从在线片源站选集观看，本机自动记录观看进度。")
                                .font(.caption)
                                .foregroundStyle(.white.opacity(0.65))
                        }
                        Spacer()
                        Button {
                            model.openEmergencySourceSearch(for: subject)
                        } label: {
                            Label("立即搜源选集", systemImage: "antenna.radiowaves.left.and.right")
                                .font(.caption.weight(.semibold))
                        }
                        .buttonStyle(MacPrimaryCTAButtonStyle(height: 34, horizontalPadding: 14))

                        Button("重试同步") {
                            Task { await model.loadDetailPage(subjectID, force: true) }
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .frame(height: 34)
                        .modifier(MacCinemaCapsuleGlassModifier(reduceTransparency: reduceTransparency))
                        .buttonStyle(.plain)
                    }
                    .padding(16)
                    .background(subtleFill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(subtleStroke, lineWidth: 0.7)
                    }
                    .padding(.horizontal, MacDiscoverPalette.horizontalInset)
                    .accessibilityIdentifier("detail-episodes-emergency")
                case .emptyConfirmed, .ready:
                    Text("暂未公布分集信息")
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.55))
                        .padding(.horizontal, MacDiscoverPalette.horizontalInset)
                        .padding(.vertical, 16)
                }
            } else if inlineListMode {
                LazyVStack(spacing: 0) {
                    ForEach(Array(allEpisodes.enumerated()), id: \.element.id) { index, episode in
                        MacDetailEpisodeRowCard(
                            model: model,
                            subject: subject,
                            episode: episode,
                            isCurrentFocus: episode.id == focusEpisodeID,
                            hoverFill: subtleFill,
                            onPlay: { model.presentPlayer(for: subject, episode: episode) },
                            onDanmakuMatch: { danmakuSheetEpisode = episode }
                        )
                        .id(episode.id)

                        if index < allEpisodes.count - 1 {
                            Divider()
                                .overlay(Color.white.opacity(0.08))
                                .padding(.leading, 196)
                        }
                    }
                }
                .padding(.horizontal, MacDiscoverPalette.horizontalInset)
            } else {
                ScrollViewReader { railProxy in
                    MacHorizontalRail {
                        LazyHStack(alignment: .top, spacing: 14) {
                            ForEach(allEpisodes) { episode in
                                MacDetailEpisodeRailCard(
                                    model: model,
                                    subject: subject,
                                    episode: episode,
                                    isCurrentFocus: episode.id == focusEpisodeID,
                                    fixedWidth: episodeRailCardWidth,
                                    onPlay: { model.presentPlayer(for: subject, episode: episode) },
                                    onDanmakuMatch: { danmakuSheetEpisode = episode }
                                )
                                .id(episode.id)
                            }
                        }
                        .padding(.vertical, 6)
                    }
                    .accessibilityIdentifier("detail-episodes-rail")
                    .onAppear {
                        guard !didAutoScrollEpisodeRail, let focusEpisodeID else { return }
                        didAutoScrollEpisodeRail = true
                        railProxy.scrollTo(focusEpisodeID, anchor: .leading)
                    }
                    .onChange(of: allEpisodes.count) { _, _ in
                        if let focusEpisodeID {
                            railProxy.scrollTo(focusEpisodeID, anchor: .leading)
                        }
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

    // MARK: - 6. Full-Width Lower Cinema Shelves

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
        isCharacter: Bool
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
        let cardWidth: CGFloat = effectiveWidth >= 1200 ? 156 : 142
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
                            isFollowed: model.hasCollection(for: item),
                            cinemaStyle: true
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
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("Bangumi 吐槽箱")
                    .font(.system(size: 21, weight: .bold))
                    .tracking(-0.25)
                    .foregroundStyle(.white)
                Text(countLabel)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.58))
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
                    .foregroundStyle(.white.opacity(0.90))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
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
                        fill: Color.white.opacity(0.065),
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

            Button {
                showPosterViewer = true
            } label: {
                Label("赏析典藏封面", systemImage: "photo")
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
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay {
                Capsule().strokeBorder(Color.white.opacity(0.20), lineWidth: 0.8)
            }
            .shadow(color: .black.opacity(0.32), radius: 12, y: 5)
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
                .foregroundStyle(.white.opacity(0.58))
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
                .foregroundStyle(.white)
            Spacer()
            Button("重试") {
                Task { await model.loadDetailPage(subjectID, force: true) }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
        .background(.orange.opacity(0.16), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(.orange.opacity(0.30), lineWidth: 0.7)
        }
    }
}

// MARK: - Optical-Bokeh Detail Hero Artwork Stage

/// Renders the widescreen detail backdrop with CoreImage progressive bottom-edge
/// optical bokeh (shared with `MacDiscoverView`), directional bottom-left cinema
/// reading vignette, scroll pull-stretch parallax, and pure-alpha bottom feather
/// so the artwork melts seamlessly into the full-page jewel-tone canvas.
private struct MacDetailHeroArtworkStage: View {
    @Bindable var model: AppModel
    let subject: Subject
    let heroHeight: CGFloat

    @Environment(\.dokiPureBlackDark) private var pureBlack
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    @State private var extractor = SubjectPosterColorExtractor.shared
    @State private var renderedBitmap: PlatformImage?
    @State private var renderedSourceKey: String?
    @State private var loadFailed = false

    private struct ArtworkLoadKey: Hashable {
        let subjectID: String
        let stateKey: String
        let soften: Bool
    }

    private var wideState: WideArtworkState {
        model.wideArtworkState(for: subject)
    }

    private var stateKey: String {
        switch wideState {
        case let .ready(wide):
            return "ready|\(wide.fullURL.absoluteString)"
        case let .mapFallback(url):
            return "fallback|\(url.absoluteString)"
        case .resolving:
            return "resolving"
        case .unavailable:
            return "unavailable|\(subject.preferredHeroPosterURL?.absoluteString ?? subject.posterAsset ?? "")"
        }
    }

    private func synchronousArtwork() -> PlatformImage? {
        switch wideState {
        case let .ready(wide):
            return DokiArtworkView.cachedImage(at: wide.fullURL, pixelLimit: 2_560)
                ?? DokiArtworkView.cachedImage(at: wide.previewURL, pixelLimit: 1_600)
                ?? DokiArtworkView.cachedImage(at: wide.previewURL)
        case let .mapFallback(url):
            if let cached = DokiArtworkView.cachedImage(at: url, pixelLimit: 2_560)
                ?? DokiArtworkView.cachedImage(at: url) {
                return cached
            }
            if let asset = subject.backdropAsset ?? subject.posterAsset {
                return PlatformImage.dokiNamed(asset)
            }
            return nil
        case .resolving:
            return nil
        case .unavailable:
            if let url = subject.preferredHeroPosterURL ?? subject.preferredCardPosterURL,
               let cached = DokiArtworkView.cachedImage(at: url) {
                return cached
            }
            if let asset = subject.backdropAsset ?? subject.posterAsset {
                return PlatformImage.dokiNamed(asset)
            }
            return nil
        }
    }

    var body: some View {
        let soften = !reduceTransparency
        let activeImage = renderedBitmap ?? synchronousArtwork()
        let isFailed = activeImage == nil && (
            loadFailed || (wideState == .resolving && model.isDetailHeroTransientlyFailed(subject.id))
        )
        let activeMelt = extractor.themePalette(for: subject, scheme: .dark, pureBlack: pureBlack).heroMelt

        ZStack(alignment: .bottom) {
            GeometryReader { geometry in
                DokiCelHeroStage(
                    isReady: activeImage != nil,
                    failed: isFailed,
                    accentHex: subject.accentHex,
                    graceDuration: 0.28
                ) {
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
            .frame(maxWidth: .infinity)
            .frame(height: heroHeight)
            .macScrollParallaxHeader(baseHeight: heroHeight, maxPullScale: 0.16, parallaxFactor: 0.26)
            .clipped()

            // 1. Subtle top scrim for floating Liquid Glass toolbar legibility
            LinearGradient(
                colors: [Color.black.opacity(0.30), .clear],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: 80)
            .frame(maxHeight: .infinity, alignment: .top)

            // 2. Bottom reading vignette preserving bright upper-right artwork
            LinearGradient(
                stops: [
                    .init(color: activeMelt.opacity(0.84), location: 0.00),
                    .init(color: Color.black.opacity(0.42), location: 0.30),
                    .init(color: Color.black.opacity(0.14), location: 0.56),
                    .init(color: .clear, location: 0.78)
                ],
                startPoint: .bottom,
                endPoint: .top
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.45), value: activeMelt)
        }
        .mask {
            LinearGradient(
                stops: [
                    .init(color: .black, location: 0.00),
                    .init(color: .black, location: 0.62),
                    .init(color: .black.opacity(0.80), location: 0.78),
                    .init(color: .black.opacity(0.30), location: 0.91),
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
        .task(id: ArtworkLoadKey(subjectID: subject.id, stateKey: stateKey, soften: soften)) {
            await loadAndRender(soften: soften)
        }
    }

    private func applyRendered(_ source: PlatformImage, sourceKey: String, soften: Bool) async {
        guard let cg = source.dokiCGImage else {
            renderedBitmap = source
            renderedSourceKey = sourceKey
            return
        }
        if let prepared = await MacHeroBackdropRenderer.shared.render(cg, soften: soften) {
            guard !Task.isCancelled else { return }
            let image = PlatformImage.dokiFromCGImage(prepared.image)
            if reduceMotion || renderedBitmap != nil {
                renderedBitmap = image
            } else {
                withAnimation(.easeOut(duration: 0.28)) {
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
        let targetKey = "\(subject.id)|\(stateKey)|\(soften)"
        if renderedBitmap != nil, renderedSourceKey == targetKey {
            return
        }
        loadFailed = false

        switch wideState {
        case .resolving:
            return
        case let .ready(wide):
            // Render fast preview immediately if available while upgrading to full resolution.
            if renderedBitmap == nil,
               let preview = DokiArtworkView.cachedImage(at: wide.previewURL, pixelLimit: 1_600)
                ?? DokiArtworkView.cachedImage(at: wide.previewURL) {
                await applyRendered(preview, sourceKey: "\(targetKey)|preview", soften: soften)
            } else if renderedBitmap == nil,
                      let loadedPreview = try? await DokiArtworkView.loadImage(at: wide.previewURL, pixelLimit: 1_600),
                      !Task.isCancelled {
                await applyRendered(loadedPreview, sourceKey: "\(targetKey)|preview", soften: soften)
            }
            if let full = try? await DokiArtworkView.loadImage(at: wide.fullURL, pixelLimit: 2_560),
               !Task.isCancelled {
                await applyRendered(full, sourceKey: targetKey, soften: soften)
                return
            }
            if renderedBitmap == nil && !Task.isCancelled {
                loadFailed = true
            }
        case let .mapFallback(url):
            if let cached = DokiArtworkView.cachedImage(at: url, pixelLimit: 2_560)
                ?? DokiArtworkView.cachedImage(at: url) {
                await applyRendered(cached, sourceKey: targetKey, soften: soften)
                return
            }
            if let loaded = try? await DokiArtworkView.loadImage(at: url, pixelLimit: 2_560),
               !Task.isCancelled {
                await applyRendered(loaded, sourceKey: targetKey, soften: soften)
                return
            }
            if let asset = subject.backdropAsset ?? subject.posterAsset,
               let bundled = PlatformImage.dokiNamed(asset) {
                await applyRendered(bundled, sourceKey: targetKey, soften: soften)
                return
            }
            if !Task.isCancelled { loadFailed = true }
        case .unavailable:
            if let url = subject.preferredHeroPosterURL ?? subject.preferredCardPosterURL {
                if let cached = DokiArtworkView.cachedImage(at: url) {
                    await applyRendered(cached, sourceKey: targetKey, soften: soften)
                    return
                }
                if let loaded = try? await DokiArtworkView.loadImage(at: url, pixelLimit: 1_440),
                   !Task.isCancelled {
                    await applyRendered(loaded, sourceKey: targetKey, soften: soften)
                    return
                }
            }
            if let asset = subject.backdropAsset ?? subject.posterAsset,
               let bundled = PlatformImage.dokiNamed(asset) {
                await applyRendered(bundled, sourceKey: targetKey, soften: soften)
                return
            }
            if !Task.isCancelled { loadFailed = true }
        }
    }
}
