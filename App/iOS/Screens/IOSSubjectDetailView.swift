#if os(iOS)
import SwiftUI
import DokiCore
import DokiUI
import DokiAI
import DokiAppCore

@MainActor
@Observable
private final class IOSDetailScrollState {
    var showStickyTitle = false
    var showNavBarMaterial = false

    func update(_ offset: CGFloat, coverHeight: CGFloat) {
        // Make scrolling back a few points near either threshold a no-op.
        let nextSticky = offset > coverHeight * (showStickyTitle ? 0.45 : 0.49)
        if nextSticky != showStickyTitle { showStickyTitle = nextSticky }
        let nextNav = offset > coverHeight * (showNavBarMaterial ? 0.36 : 0.42)
        if nextNav != showNavBarMaterial { showNavBarMaterial = nextNav }
    }
}

private struct IOSDetailBackdropOverlay: View {
    let subject: Subject?

    var body: some View {
        IOSFullPageThemeBackground(subject: subject)
    }
}

private struct IOSDetailTopScrollEdgeModifier: ViewModifier {
    let scrollState: IOSDetailScrollState

    func body(content: Content) -> some View {
        // Hide the iOS 26+ soft scroll edge pocket while the top hero is
        // full-bleed behind the transparent nav bar so the status-bar /
        // Dynamic Island band is never hollowed out during prism loading.
        content
            .scrollEdgeEffectHidden(!scrollState.showNavBarMaterial, for: .top)
    }
}

private struct IOSDetailNavBarModifier: ViewModifier {
    let title: String
    let scrollState: IOSDetailScrollState

    func body(content: Content) -> some View {
        content
            .navigationTitle(scrollState.showStickyTitle ? title : "")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.visible, for: .navigationBar)
            .toolbar(.hidden, for: .tabBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbarBackground(scrollState.showNavBarMaterial ? .visible : .hidden, for: .navigationBar)
    }
}

struct IOSSubjectDetailView: View {
    @Bindable var model: AppModel
    let subjectID: String

    // Detail always uses the immersive jewel-tone dark poster stage so
    // vibrant anime artwork and logos never wash out under Light Mode.
    private var scheme: ColorScheme { .dark }
    @Environment(\.dokiPureBlackDark) private var pureBlack
    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @Environment(\.dokiOpenAIContext) private var openAIContext
    @Environment(\.dokiPushRoute) private var pushRoute

    @State private var showCollectionEditor = false
    @State private var showOverviewSheet = false
    @State private var showAllEpisodesSheet = false
    @State private var showAllCommentsSheet = false
    @State private var showPosterViewer = false
    @State private var selectedScore: Int?
    @State private var danmakuSheetEpisode: Episode?
    @State private var stillViewer: SubjectStillViewerSelection?
    @State private var confirmBatchCache = false
    @State private var scrollState = IOSDetailScrollState()
    @State private var followTick = 0
    @State private var reminderTick = 0
    @State private var didAutoScrollEpisodeRail = false

    private var subject: Subject? {
        model.subject(id: subjectID) ?? model.catalogSubjects[subjectID]
    }

    private var episodesState: SubjectEpisodesState {
        model.episodesState(for: subjectID)
    }

    private var episodes: [Episode] {
        episodesState.episodes.sorted { $0.sort < $1.sort }
    }

    private var batchCacheTargets: [Episode] {
        episodes.filter { !model.isWatched($0) && !model.isEpisodeOfflineDownloaded($0.id) }
    }

    static func normalizedSynopsis(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != "暂无简介" else { return nil }
        return trimmed
    }

    static func backdropParallaxOffset(scrollOffset: CGFloat, reduceMotion: Bool) -> CGFloat {
        let scrollDown = max(0, scrollOffset)
        return reduceMotion ? -scrollDown : -scrollDown * 0.78
    }

    static func backdropOpacity(scrollOffset: CGFloat, coverHeight: CGFloat) -> Double {
        guard coverHeight > 0 else { return 1 }
        let scrollDown = max(0, scrollOffset)
        let fadeStart = coverHeight * 0.32
        let fadeSpan = max(1, coverHeight * 0.56)
        return min(1, max(0, 1 - Double(max(0, scrollDown - fadeStart) / fadeSpan)))
    }

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let coverHeight = IOSHeroArtworkMetrics.heroHeight(forWidth: width)
            detailBody(width: width, coverHeight: coverHeight)
        }
        .task(id: subjectID) {
            if subject == nil && !model.usesFixtures {
                // A card from an older chat may reference a subject that is no
                // longer in the in-memory catalog after relaunch; hydrate it
                // before the detail loader (which requires an existing subject).
                _ = await model.ensureSubjectLoadedForAI(subjectID)
            }
            await model.loadDetailPage(subjectID, includeCalendar: true)
        }
        .sheet(isPresented: $showCollectionEditor) {
            if let subject {
                SharedCollectionEditorSheet(model: model, subject: subject)
            }
        }
        .fullScreenCover(item: $stillViewer) { selection in
            IOSSubjectStillViewer(model: model, selection: selection)
        }
        .fullScreenCover(isPresented: $showPosterViewer) {
            if let subject {
                DokiSubjectPosterViewer(subject: subject)
            }
        }
        .sheet(isPresented: $showOverviewSheet) {
            if let subject {
                IOSDetailOverviewSheet(
                    model: model,
                    subject: subject,
                    tagline: model.rawDisplayTagline(for: subject),
                    synopsis: Self.normalizedSynopsis(model.rawDisplaySynopsis(for: subject)) ?? "",
                    characters: model.characterCredits[subjectID] ?? [],
                    staff: model.staffCredits[subjectID] ?? []
                )
                .task(id: subjectID) { await model.loadCredits(subjectID) }
            }
        }
        .sheet(isPresented: $showAllEpisodesSheet) {
            if let subject {
                IOSDetailAllEpisodesSheet(
                    model: model,
                    subject: subject,
                    episodes: episodes,
                    danmakuSheetEpisode: $danmakuSheetEpisode
                )
            }
        }
        .sheet(isPresented: $showAllCommentsSheet) {
            if let subject {
                IOSDetailCommentsSheet(
                    model: model,
                    subject: subject
                )
            }
        }
        .sheet(item: $danmakuSheetEpisode) { ep in
            SharedDanmakuMatchSheet(model: model, subject: subject, episode: ep)
        }
        .confirmationDialog("缓存全部未看分集？", isPresented: $confirmBatchCache, titleVisibility: .visible) {
            Button("开始缓存 \(batchCacheTargets.count) 集") {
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
    }

    @ViewBuilder
    private func detailBody(width: CGFloat, coverHeight: CGFloat) -> some View {
        let sortedEpisodes = episodes
        let watchAction = subject.map { model.subjectWatchAction(for: $0) } ?? .unavailable
        let primaryEpisode = watchAction.episode

        ZStack(alignment: .top) {
            IOSDetailBackdropOverlay(subject: subject)

            if let subject {
                scrollContent(
                    subject,
                    width: width,
                    sortedEpisodes: sortedEpisodes,
                    watchAction: watchAction
                )
            } else {
                SharedBrowseStateView(
                    isLoading: model.isResourceRefreshing(.detail, detailID: subjectID),
                    error: model.detailErrors[subjectID],
                    isEmpty: true,
                    emptyTitle: "未找到作品",
                    emptySystemImage: "film",
                    emptyDescription: "条目可能已失效。",
                    retry: { Task { await model.loadDetailPage(subjectID, includeCalendar: true, force: true) } }
                )
            }
        }
        .modifier(IOSDetailNavBarModifier(title: subject?.title ?? "详情", scrollState: scrollState))
        .environment(\.colorScheme, .dark)
        .preferredColorScheme(.dark)
        .tint(.white)
        .accessibilityIdentifier("detail-root")
        .toolbar {
            if let subject {
                ToolbarItem(placement: .topBarTrailing) {
                    IOSAIToolbarButton(
                        persona: model.ai.activePersona,
                        isStreaming: model.ai.isStreaming,
                        accessibilityLabel: "问 \(model.ai.activePersona.name)",
                        accessibilityIdentifier: "ios-detail-open-ai"
                    ) {
                        openAIContext?(model.aiPageContext(for: subject))
                    }
                }
                .sharedBackgroundVisibility(.hidden)

                ToolbarSpacer(.fixed, placement: .topBarTrailing)

                ToolbarItem(placement: .topBarTrailing) {
                    moreToolbarMenu(subject: subject, primaryEpisode: primaryEpisode, sortedEpisodes: sortedEpisodes)
                }
            }
        }
    }

    @ViewBuilder
    private func moreToolbarMenu(subject: Subject, primaryEpisode: Episode?, sortedEpisodes: [Episode]) -> some View {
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
                    Label("手动选源", systemImage: "antenna.radiowaves.left.and.right")
                }

                Button {
                    danmakuSheetEpisode = ep
                } label: {
                    Label(
                        model.danmakuMappings[ep.id]?.title ?? "弹幕库匹配",
                        systemImage: "captions.bubble"
                    )
                }

                Divider()

                if !ep.isProvisional {
                    Button {
                        Task { await model.downloadEpisodeOfflinePack(subject: subject, episode: ep) }
                    } label: {
                        Label("离线缓存 \(model.episodeShortLabel(for: ep, in: subject))", systemImage: "arrow.down.circle")
                    }
                }
            } else if subject.isRealCatalog {
                Button {
                    model.openEmergencySourceSearch(for: subject)
                } label: {
                    Label("手动选源", systemImage: "antenna.radiowaves.left.and.right")
                }
            }

            if !sortedEpisodes.isEmpty {
                Button {
                    confirmBatchCache = true
                } label: {
                    Label("缓存全部未看分集", systemImage: "square.and.arrow.down.on.square")
                }
            }

            Divider()

            Button {
                showPosterViewer = true
            } label: {
                Label("查看典藏竖版封面", systemImage: "photo.artframe")
            }

            if let shareURL = DokiDeepLink.subjectURL(subjectID: subjectID) {
                ShareLink(item: shareURL) {
                    Label("分享作品", systemImage: "square.and.arrow.up")
                }
            }

            if subject.isRealCatalog,
               let bgmURL = model.bangumiSubjectWebURL(for: subject.bgmSubjectId) {
                Link(destination: bgmURL) {
                    Label("在 Bangumi 查看", systemImage: "arrow.up.right.square")
                }
            }
        } label: {
            Image(systemName: "ellipsis")
        }
        .accessibilityLabel("更多操作")
        .accessibilityIdentifier("detail-more-menu")
    }

    @ViewBuilder
    private func scrollContent(
        _ subject: Subject,
        width: CGFloat,
        sortedEpisodes: [Episode],
        watchAction: SubjectWatchAction
    ) -> some View {
        let characters = model.characterCredits[subjectID] ?? []
        let studios = model.subjectStudios(for: subjectID)
        let staff = model.subjectPersonalStaff(for: subjectID)
        let series = model.series(for: subjectID)
        let seasonSeries = model.seasonSeries(for: subjectID)
        let recommendations = model.recommendations(for: subjectID)
        let comments = model.comments(for: subjectID)
        let tagline = model.rawDisplayTagline(for: subject)
        let synopsis = Self.normalizedSynopsis(model.rawDisplaySynopsis(for: subject))
        let detailPortrait = model.detailPortrait(for: subjectID)
        let awaitingPortrait = detailPortrait == nil
            && subject.detailPortraitURL == nil
            && subject.heroPortraitURL == nil
            && subject.isRealCatalog
            && !model.usesFixtures
            && !model.detailPortraitAttemptedSubjectIDs.contains(subjectID)

        let coverHeight = IOSHeroArtworkMetrics.heroHeight(forWidth: width)

        let lowerState = model.detailLowerSectionsState(for: subjectID)

        ScrollView {
            LazyVStack(alignment: .leading, spacing: 28) {
                ZStack(alignment: .top) {
                    IOSDetailPosterBackdrop(
                        subject: subject,
                        detailPortrait: detailPortrait,
                        awaitingPortrait: awaitingPortrait
                    )
                        .frame(width: width, height: coverHeight)
                        .visualEffect { content, proxy in
                            let minY = proxy.frame(in: .scrollView).minY
                            let pull = reduceMotion ? 0 : max(0, minY)
                            let scale = coverHeight > 0 ? (1 + pull / coverHeight) : 1
                            let scrollDown = max(0, -minY)
                            let parallaxY = reduceMotion ? 0 : scrollDown * 0.22
                            let opacity = IOSSubjectDetailView.backdropOpacity(
                                scrollOffset: scrollDown,
                                coverHeight: coverHeight
                            )
                            return content
                                .scaleEffect(scale, anchor: .bottom)
                                .offset(y: parallaxY)
                                .opacity(opacity)
                        }
                        .allowsHitTesting(false)

                    identitySection(
                        subject,
                        width: width,
                        watchAction: watchAction,
                        tagline: tagline,
                        synopsis: synopsis
                    )
                }

                if let error = model.detailErrors[subjectID], !episodesState.isDegraded {
                    errorBanner(error)
                }

                airingBannerSection(subject)

                episodesSection(
                    subject,
                    sortedEpisodes: sortedEpisodes,
                    primaryEpisode: watchAction.episode ?? model.latestPosition(for: subject.id).flatMap { model.episode(id: $0.episodeID) },
                    seasonSeries: seasonSeries,
                    allSeries: series
                )

                LazyVStack(alignment: .leading, spacing: 28) {
                    if lowerState.showsLowerSections {
                        Group {
                            IOSSubjectStillsRail(model: model, subjectID: subjectID) { index in
                                stillViewer = SubjectStillViewerSelection(subjectID: subjectID, index: index)
                            }

                            if !studios.isEmpty {
                                studioRail(studios, accentHex: subject.accentHex)
                            }

                            if !characters.isEmpty {
                                creditRail(characters, character: true, accentHex: subject.accentHex)
                            }

                            if !staff.isEmpty {
                                creditRail(staff, character: false, accentHex: subject.accentHex)
                            }

                            infoAndScoreSection(
                                subject,
                                studios: studios,
                                characters: characters,
                                staff: staff,
                                primaryEpisode: watchAction.episode ?? sortedEpisodes.first
                            )

                            if !comments.isEmpty {
                                commentsSection(comments)
                            }

                            if series.count > 1 {
                                relatedRail(title: "系列关联", subjects: series, identifier: "detail-series-shelf")
                            }

                            if !recommendations.isEmpty {
                                relatedRail(title: "同类推荐", subjects: recommendations, identifier: "detail-recommendations-shelf")
                            }

                            if lowerState.isLoadingMore {
                                lowerLoadingRow(
                                    message: "正在继续加载其余关联资料…",
                                    identifier: "detail-lower-loading-more"
                                )
                            } else {
                                bangumiFooterLink(subject)
                            }
                        }
                        .transition(reduceMotion ? .identity : .opacity)
                    } else {
                        lowerLoadingRow(
                            message: "正在加载演职员、短评与相关作品…",
                            identifier: "detail-lower-loading"
                        )
                        .transition(reduceMotion ? .identity : .opacity)
                    }
                }
                .animation(reduceMotion ? nil : .easeOut(duration: 0.22), value: lowerState.showsLowerSections)
            }
            .padding(.bottom, IOSMetrics.bottomScrollPadding)
        }
        .scrollIndicators(.hidden)
        .ignoresSafeArea(edges: .top)
        .modifier(IOSDetailTopScrollEdgeModifier(scrollState: scrollState))
        .onScrollGeometryChange(for: Int.self) { geo in
            let offset = geo.contentOffset.y + geo.contentInsets.top
            let coverHeight = IOSHeroArtworkMetrics.heroHeight(forWidth: width)
            if offset > coverHeight * 0.49 { return 3 }
            if offset > coverHeight * 0.45 { return 2 }
            if offset > coverHeight * 0.42 { return 1 }
            if offset > coverHeight * 0.36 { return 0 }
            return -1
        } action: { _, band in
            let coverHeight = IOSHeroArtworkMetrics.heroHeight(forWidth: width)
            let probeOffset: CGFloat = switch band {
            case 3: coverHeight * 0.55
            case 2: coverHeight * 0.47
            case 1: coverHeight * 0.43
            case 0: coverHeight * 0.39
            default: 0
            }
            scrollState.update(probeOffset, coverHeight: coverHeight)
        }
    }

    @ViewBuilder
    private func identitySection(
        _ subject: Subject,
        width: CGFloat,
        watchAction: SubjectWatchAction,
        tagline: String?,
        synopsis: String?
    ) -> some View {
        let topClearance = IOSHeroArtworkMetrics.detailTitleTopClearance(forWidth: width)
        let followState = model.resolvedFollowState(for: subject.id)
        let isFollowed = model.hasCollection(for: subject)
        let myRate = model.collectionEditorDraft(for: subject).rate

        VStack(spacing: 14) {
            Color.clear.frame(height: topClearance)

            DokiTitleArtwork(
                subject: subject,
                width: min(width * 0.82, 340),
                height: 96,
                resolutionGraceMilliseconds: 200,
                alignment: .center,
                fallbackFontSize: 30,
                fallbackFontWeight: .bold,
                fallbackColor: .white
            )

            let metaLine = metadataLine(for: subject)
            if !metaLine.isEmpty {
                DokiCinemaMetadataRow(
                    subject: subject,
                    scale: .compact,
                    maxGenres: 2,
                    showOngoingFallback: true,
                    isFilm: SubjectSeriesPresentation.isFilm(subject),
                    seasonBadge: subject.seasonBadge,
                    accessibilityText: metaLine
                )
            }

            HStack(spacing: 12) {
                primaryPlayCapsule(subject, action: watchAction)
                followStatusCapsule(subject, followState: followState, isFollowed: isFollowed)
                ratingCircleButton(myRate: myRate)
            }
            .padding(.top, 2)
            if watchAction == .completed, let sequel = model.directSequel(for: subject) {
                Button { pushStackRoute(.subject(sequel.id)) } label: { Label("前往续篇", systemImage: "arrow.right") }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("detail-next-season")
            }

            let glossary = AITranslationGlossaryBuilder.forSubject(
                subject,
                characters: model.characterCredits[subject.id] ?? []
            )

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
                        accentColor: IOSPalette.accent,
                        font: .subheadline,
                        lineLimit: 2
                    )
                    .frame(maxWidth: .infinity, alignment: .leading)

                    IOSAIMetadataTranslatePill(
                        ai: model.ai,
                        entityType: .subjectTagline,
                        entityID: subject.id,
                        sourceText: tagline,
                        glossary: glossary,
                        shortTitleMode: true,
                        onDarkCinemaSurface: true,
                        compactLabel: "译标语"
                    )
                }
            }

            if let synopsis {
                let displayedSynopsis = model.ai.isShowingTranslatedMetadata(
                    entityType: .subjectSynopsis,
                    entityID: subject.id,
                    sourceText: synopsis
                ) ? (model.ai.cachedTranslation(
                    entityType: .subjectSynopsis,
                    entityID: subject.id,
                    sourceText: synopsis
                ) ?? synopsis) : synopsis

                VStack(alignment: .leading, spacing: 7) {
                    Button {
                        showOverviewSheet = true
                    } label: {
                        Text(displayedSynopsis)
                            .font(.subheadline)
                            .lineSpacing(3.5)
                            .foregroundStyle(.white.opacity(0.86))
                            .lineLimit(3)
                            .multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("detail-synopsis")

                    IOSAIMetadataTranslatePill(
                        ai: model.ai,
                        entityType: .subjectSynopsis,
                        entityID: subject.id,
                        sourceText: synopsis,
                        glossary: glossary,
                        onDarkCinemaSurface: true,
                        compactLabel: "译简介"
                    )
                }
            }

            bangumiRatingBadgeRow(subject, myRate: myRate)

            if !subject.genres.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 7) {
                        ForEach(subject.genres.prefix(10), id: \.self) { tag in
                            NavigationLink(value: AppRoute.tagBrowse(tag)) {
                                HStack(spacing: 2) {
                                    Text("#")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.white.opacity(0.52))
                                    Text(tag)
                                        .font(.caption.weight(.medium))
                                        .foregroundStyle(.white.opacity(0.84))
                                }
                                .padding(.horizontal, 11)
                                .padding(.vertical, 5.5)
                                .background(.white.opacity(0.10), in: Capsule())
                                .overlay {
                                    Capsule()
                                        .strokeBorder(.white.opacity(0.12), lineWidth: 0.5)
                                }
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("标签 \(tag)")
                            .accessibilityIdentifier("detail-tag-\(tag)")
                        }
                    }
                    .padding(.horizontal, 20)
                }
                .padding(.horizontal, -20)
                .accessibilityIdentifier("detail-tag-row")
            }
        }
        .padding(.horizontal, 20)
        .frame(maxWidth: .infinity)
    }

    private func pushStackRoute(_ route: AppRoute) {
        if let pushRoute {
            pushRoute(route)
        } else {
            model.pushSubjectRoute(route)
        }
    }

    private func metadataLine(for subject: Subject) -> String {
        var parts: [String] = []
        if subject.year > 0 { parts.append(String(subject.year)) }
        let genresPart = subject.genres.prefix(2).joined(separator: " / ")
        if !genresPart.isEmpty { parts.append(genresPart) }
        let isFilm = SubjectSeriesPresentation.isFilm(subject)
        if subject.totalEpisodes > 0 {
            parts.append("全 \(subject.totalEpisodes) \(isFilm ? "部" : "话")")
        } else {
            parts.append(isFilm ? "正片" : "连载中")
        }
        if let badge = subject.seasonBadge { parts.append(badge) }
        return parts.joined(separator: " · ")
    }

    private func displayActionTitle(_ action: SubjectWatchAction, subject: Subject) -> String {
        guard SubjectSeriesPresentation.isFilm(subject) else { return action.title }
        switch action {
        case let .resume(_, seconds):
            return "继续播放 · \(PlaybackProgressPolicy.displayTime(seconds))"
        case .play:
            return "播放正片"
        case .completed:
            return "重看正片"
        case .upcoming:
            return action.title
        case .unavailable:
            return "暂无正片"
        }
    }

    @ViewBuilder
    private func primaryPlayCapsule(_ subject: Subject, action: SubjectWatchAction) -> some View {
        let epState = episodesState
        if action.episode != nil || action == .completed {
            Button {
                if let episode = action.episode { model.presentPlayer(for: subject, episode: episode) }
                else { showAllEpisodesSheet = true }
            } label: {
                Label(displayActionTitle(action, subject: subject), systemImage: action == .completed ? "list.bullet" : "play.fill")
                .font(.system(size: 16, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .frame(maxWidth: .infinity)
                .frame(height: 54)
                .foregroundStyle(IOSPalette.primaryCTAForeground(for: scheme))
                .background(IOSPalette.primaryCTABackground(for: scheme), in: Capsule())
                .shadow(color: .black.opacity(0.20), radius: 12, y: 4)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("detail-primary-play")
        } else if epState.isLoadingInitial {
            HStack(spacing: 8) {
                ProgressView()
                    .tint(IOSPalette.primaryCTAForeground(for: scheme))
                Text("加载分集…")
            }
            .font(.system(size: 15, weight: .semibold))
            .frame(maxWidth: .infinity)
            .frame(height: 54)
            .foregroundStyle(IOSPalette.primaryCTAForeground(for: scheme))
            .background(IOSPalette.primaryCTABackground(for: scheme).opacity(0.75), in: Capsule())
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
                .font(.system(size: 16, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .frame(maxWidth: .infinity)
                .frame(height: 54)
                .foregroundStyle(IOSPalette.primaryCTAForeground(for: scheme))
                .background(IOSPalette.primaryCTABackground(for: scheme), in: Capsule())
                .shadow(color: .black.opacity(0.20), radius: 12, y: 4)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("detail-primary-play")
        } else {
            Label(displayActionTitle(action, subject: subject), systemImage: action == .unavailable ? "film" : "calendar")
                .font(.system(size: 15, weight: .semibold))
                .frame(maxWidth: .infinity)
                .frame(height: 54)
                .foregroundStyle(.secondary)
                .background(.primary.opacity(0.08), in: Capsule())
                .accessibilityIdentifier("detail-primary-play")
        }
    }

    @ViewBuilder
    private func followStatusCapsule(
        _ subject: Subject,
        followState: Subject.FollowState,
        isFollowed: Bool
    ) -> some View {
        Menu {
            FollowStatusChoices(model: model, subject: subject) { followTick &+= 1 }
        } label: {
            Image(systemName: isFollowed ? "checkmark" : "plus")
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 54, height: 54)
                .iosDetailGlassSurface(
                    in: Circle(),
                    reduceTransparency: reduceTransparency,
                    scheme: scheme,
                    tint: isFollowed ? .white.opacity(0.22) : nil
                )
        }
        .sensoryFeedback(.selection, trigger: followTick)
        .accessibilityLabel(isFollowed ? "追番状态，当前\(followState.title)" : "追番")
        .accessibilityIdentifier("detail-follow-picker")
    }

    @ViewBuilder
    private func ratingCircleButton(myRate: Int) -> some View {
        let rated = myRate > 0
        Button {
            showCollectionEditor = true
        } label: {
            Image(systemName: rated ? "star.fill" : "star")
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(rated ? IOSPalette.ratingGold : .primary)
                .frame(width: 54, height: 54)
                .iosDetailGlassSurface(
                    in: Circle(),
                    reduceTransparency: reduceTransparency,
                    scheme: scheme
                )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(rated ? "我的评价，已评 \(myRate) 分" : "我的评价")
        .accessibilityIdentifier("detail-collection-editor-button")
    }

    @ViewBuilder
    private func bangumiRatingBadgeRow(_ subject: Subject, myRate: Int?) -> some View {
        let palette = IOSPosterColorExtractor.shared.themePalette(
            for: subject,
            scheme: scheme,
            pureBlack: pureBlack
        )
        DokiDetailReputationStrip(
            subject: subject,
            badgeTint: palette.badgeTint,
            myRate: myRate ?? 0,
            scale: .compact,
            onEditRate: { showCollectionEditor = true }
        )
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private func errorBanner(_ error: String) -> some View {
        HStack(spacing: 10) {
            Text(error)
                .font(.caption)
                .foregroundStyle(.orange)
            Spacer()
            Button("重试") {
                Task { await model.loadDetailPage(subjectID, includeCalendar: true, force: true) }
            }
            .font(.caption.weight(.semibold))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .padding(.horizontal, 20)
    }

    @ViewBuilder
    private func airingBannerSection(_ subject: Subject) -> some View {
        if let airing = model.activeCalendarAiring(for: subject) {
            let reminderOn = model.isAiringReminderEnabled(for: subject)
            Button {
                let next = !reminderOn
                Task { @MainActor in
                    if next {
                        let granted = await AiringReminderScheduler.shared.requestAuthorizationIfNeeded()
                        guard granted else {
                            model.airingRemindersAuthorized = false
                            model.showToast("通知权限未开启，未开启提醒；请到系统设置允许 Doki 通知")
                            return
                        }
                        model.setAiringReminder(true, for: subject)
                        reminderTick &+= 1
                        model.showToast("已开启开播提醒（\(airing.weekdayName) \(airing.clockTime)）")
                    } else {
                        model.setAiringReminder(false, for: subject)
                        reminderTick &+= 1
                        model.showToast("已关闭开播提醒（收藏状态不变）")
                        await AiringReminderScheduler.shared.cancelReminders(for: subject)
                    }
                    await AiringReminderScheduler.shared.refresh(from: model)
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "calendar.badge.clock")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(IOSPalette.accent)
                    Text("\(airing.weekdayName) \(airing.clockTime) 更新")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.white.opacity(0.92))
                        .lineLimit(1)
                    Text("·")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.42))
                    Label(reminderOn ? "已开提醒" : "开启提醒", systemImage: reminderOn ? "bell.fill" : "bell")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(reminderOn ? IOSPalette.accent : .white.opacity(0.86))
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.55))
                }
                .padding(.horizontal, 16)
                .frame(height: 40)
                .iosDetailGlassSurface(
                    in: Capsule(),
                    reduceTransparency: reduceTransparency,
                    scheme: scheme
                )
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .sensoryFeedback(.impact(weight: .light), trigger: reminderTick)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 20)
            .accessibilityIdentifier("detail-airing-row")
        }
    }

    @ViewBuilder
    private func episodesSection(
        _ subject: Subject,
        sortedEpisodes: [Episode],
        primaryEpisode: Episode?,
        seasonSeries: [Subject],
        allSeries: [Subject]
    ) -> some View {
        let seriesPresentation = SubjectSeriesPresentation(
            subject: subject,
            seasonSeries: seasonSeries,
            allSeries: allSeries
        )
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 10) {
                if let menuTitle = seriesPresentation.menuTitle {
                    Menu {
                        ForEach(Array(seriesPresentation.menuSections.enumerated()), id: \.offset) { _, section in
                            if let headerTitle = section.title {
                                Section(headerTitle) {
                                    seriesMenuButtons(
                                        for: section.items,
                                        currentSubject: subject,
                                        includeSubtitle: section.isExtraGroup
                                    )
                                }
                            } else {
                                seriesMenuButtons(
                                    for: section.items,
                                    currentSubject: subject,
                                    includeSubtitle: section.isExtraGroup
                                )
                            }
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Text(menuTitle)
                                .font(.system(size: 19, weight: .semibold))
                            Image(systemName: "chevron.down")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.secondary)
                        }
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(.primary.opacity(0.08), in: Capsule())
                    }
                    .tint(.white)
                    .accessibilityLabel("切换季或系列，当前\(menuTitle)")
                    .accessibilityIdentifier("detail-season-menu")
                } else {
                    Text(seriesPresentation.sectionTitle)
                        .font(.system(size: 19, weight: .semibold))
                }

                Spacer()

                if !sortedEpisodes.isEmpty {
                    IOSAISeasonEpisodesTranslatePill(
                        ai: model.ai,
                        subject: subject,
                        episodes: sortedEpisodes,
                        glossary: AITranslationGlossaryBuilder.forSubject(
                            subject,
                            characters: model.characterCredits[subject.id] ?? []
                        ),
                        episodeNumberLabel: { ep in
                            model.episodeShortLabel(for: ep, in: subject)
                        },
                        localizedTitle: { ep in
                            model.rawDisplayEpisodeTitle(for: ep, subjectID: subject.id)
                        },
                        localizedSynopsis: { ep in
                            let syn = model.rawDisplayEpisodeSynopsis(for: ep, subjectID: subject.id)
                            return syn.isEmpty ? nil : syn
                        }
                    )
                }

                if sortedEpisodes.count > 1 {
                    Button {
                        showAllEpisodesSheet = true
                    } label: {
                        HStack(spacing: 4) {
                            let span = SeasonNumberingSpan.from(episodes: sortedEpisodes, declaredTotalEpisodes: subject.totalEpisodes)
                            let rangeSuffix: String = {
                                guard span?.isContinuationSeason == true,
                                      let rangeText = EpisodeDisplayFormatter.rangeSummary(for: sortedEpisodes) else { return "" }
                                return "（\(rangeText)）"
                            }()
                            Text("共 \(sortedEpisodes.count) 话\(rangeSuffix) · 全部选集")
                            Image(systemName: "chevron.right")
                                .font(.caption2.weight(.bold))
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("detail-all-episodes-button")
                }
            }
            .padding(.horizontal, 20)

            let seasonStatus = model.ai.seasonEpisodeTranslationStatus(
                subjectID: subject.id,
                episodes: sortedEpisodes.map { ep in
                    let t = model.rawDisplayEpisodeTitle(for: ep, subjectID: subject.id)
                    let s = model.rawDisplayEpisodeSynopsis(for: ep, subjectID: subject.id)
                    return (id: ep.id, title: t, synopsis: s.isEmpty ? nil : s)
                }
            )
            if let batchError = seasonStatus.error, !seasonStatus.isTranslating {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                    Text(batchError)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                    Spacer(minLength: 4)
                    Button("重试") {
                        let inputs = sortedEpisodes.map { ep in
                            let t = model.rawDisplayEpisodeTitle(for: ep, subjectID: subject.id)
                            let s = model.rawDisplayEpisodeSynopsis(for: ep, subjectID: subject.id)
                            return AITranslationEpisodeInput(
                                id: ep.id,
                                numberLabel: model.episodeShortLabel(for: ep, in: subject),
                                title: t,
                                synopsis: s.isEmpty ? nil : s
                            )
                        }
                        Task {
                            await model.ai.translateSeasonEpisodes(
                                subjectID: subject.id,
                                subjectTitle: subject.title,
                                episodes: inputs,
                                glossary: AITranslationGlossaryBuilder.forSubject(
                                    subject,
                                    characters: model.characterCredits[subject.id] ?? []
                                )
                            )
                        }
                    }
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(IOSPalette.accent)
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 20)
            }

            let epState = episodesState
            if case .ready(_, _, let staleNotice) = epState, let staleNotice {
                Text(staleNotice)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 20)
            } else if case let .degradedSourceDirect(_, reason) = epState {
                HStack(spacing: 8) {
                    Image(systemName: "antenna.radiowaves.left.and.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(IOSPalette.accent)
                    Text(reason.isEmpty ? "Bangumi 暂不可达 · 已开启片源直选" : reason)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("重试") {
                        Task { await model.loadDetailPage(subjectID, includeCalendar: true, force: true) }
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(IOSPalette.accent)
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .padding(.horizontal, 20)
            }

            if sortedEpisodes.isEmpty {
                switch epState {
                case .loadingInitial:
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(alignment: .top, spacing: 14) {
                            ForEach(0..<3, id: \.self) { _ in
                                VStack(alignment: .leading, spacing: 8) {
                                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                                        .fill(.primary.opacity(0.07))
                                        .frame(width: 260, height: 146)
                                        .overlay {
                                            ProgressView().controlSize(.small)
                                        }
                                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                                        .fill(.primary.opacity(0.08))
                                        .frame(width: 140, height: 14)
                                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                                        .fill(.primary.opacity(0.05))
                                        .frame(width: 88, height: 11)
                                }
                            }
                        }
                        .padding(.horizontal, 20)
                    }
                    .accessibilityIdentifier("detail-episodes-skeleton")
                case .degradedSourceDirect:
                    VStack(spacing: 12) {
                        Text("Bangumi 分集服务暂不可用，可直接从在线片源选集观看。")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                        HStack(spacing: 10) {
                            Button {
                                model.openEmergencySourceSearch(for: subject)
                            } label: {
                                Label("立即搜源选集", systemImage: "antenna.radiowaves.left.and.right")
                                    .font(.subheadline.weight(.semibold))
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(IOSPalette.accent)

                            Button("重试同步") {
                                Task { await model.loadDetailPage(subjectID, includeCalendar: true, force: true) }
                            }
                            .font(.subheadline.weight(.medium))
                            .buttonStyle(.bordered)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 18)
                    .padding(.horizontal, 16)
                    .background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                    .padding(.horizontal, 20)
                    .accessibilityIdentifier("detail-episodes-emergency")
                case .emptyConfirmed, .ready:
                    Text("暂未公布分集信息")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 96)
                        .background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                        .padding(.horizontal, 20)
                }
            } else {
                ScrollViewReader { proxy in
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(alignment: .top, spacing: 14) {
                            ForEach(sortedEpisodes) { episode in
                                episodeCard(
                                    subject: subject,
                                    episode: episode,
                                    isCurrentFocus: episode.id == primaryEpisode?.id
                                )
                                .id(episode.id)
                            }
                        }
                        .padding(.horizontal, 20)
                    }
                    .accessibilityIdentifier("detail-episodes-rail")
                    .onAppear {
                        guard !didAutoScrollEpisodeRail else { return }
                        didAutoScrollEpisodeRail = true
                        if let targetID = primaryEpisode?.id {
                            proxy.scrollTo(targetID, anchor: .leading)
                        }
                    }
                    .onChange(of: sortedEpisodes.count) { _, _ in
                        if let targetID = primaryEpisode?.id {
                            proxy.scrollTo(targetID, anchor: .leading)
                        }
                    }
                }
            }
        }
    }

    private func displayedEpisodeFullLine(for episode: Episode, in subject: Subject) -> String {
        model.episodeFullLine(for: episode, in: subject)
    }

    @ViewBuilder
    private func episodeCard(subject: Subject, episode: Episode, isCurrentFocus: Bool) -> some View {
        let watched = model.isWatched(episode)
        let downloaded = model.isEpisodeOfflineDownloaded(episode.id)
        let downloading = model.activeOfflineDownloads.contains(episode.id)
        let dlProgress = model.offlineDownloadProgress[episode.id] ?? 0
        let playbackProgress = model.progress(for: episode.id)
        let stillURL = model.episodeStillURL(subjectID: subject.id, episode: episode)
        let mins = Int((episode.durationSeconds / 60).rounded())
        let cardShape = RoundedRectangle(cornerRadius: 14, style: .continuous)

        VStack(alignment: .leading, spacing: 7) {
            Button {
                model.presentPlayer(for: subject, episode: episode)
            } label: {
                ZStack {
                    if let stillURL {
                        DokiArtworkView(
                            assetName: nil,
                            title: model.episodeShortLabel(for: episode, in: subject),
                            accentHex: subject.accentHex,
                            remoteURL: stillURL,
                            retainWhileLoading: true,
                            pixelLimit: DirectTMDBClient.episodeStillPixelLimit
                        )
                    } else {
                        episodeFallbackStill(subject: subject, episode: episode)
                    }

                    VStack {
                        HStack {
                            Spacer()
                            episodeStatusBadge(
                                watched: watched,
                                downloaded: downloaded,
                                downloading: downloading,
                                dlProgress: dlProgress
                            )
                        }
                        Spacer()
                        HStack {
                            Spacer()
                            if mins > 0 {
                                Text("\(mins) 分钟")
                                    .font(.caption2.weight(.medium).monospacedDigit())
                                    .foregroundStyle(.white.opacity(0.92))
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2.5)
                                    .background(.black.opacity(0.50), in: Capsule())
                            }
                        }
                    }
                    .padding(8)

                    if let playbackProgress, playbackProgress.positionSeconds > 1, !watched {
                        VStack {
                            Spacer()
                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    Rectangle().fill(.white.opacity(0.24))
                                    Rectangle()
                                        .fill(IOSPalette.accent)
                                        .frame(width: geo.size.width * min(1, max(0, playbackProgress.fraction)))
                                        .shadow(color: IOSPalette.accent.opacity(0.70), radius: 4)
                                }
                            }
                            .frame(height: 3.5)
                        }
                    }
                }
                .frame(width: 260, height: 146)
                .clipShape(cardShape)
                .overlay {
                    if isCurrentFocus {
                        cardShape.strokeBorder(
                            LinearGradient(
                                colors: [IOSPalette.accent.opacity(0.74), Color.white.opacity(0.28)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 1.2
                        )
                    } else {
                        cardShape.strokeBorder(DokiCinemaSurfaces.specularRimGradient(hovering: false), lineWidth: 0.75)
                    }
                }
                .shadow(color: .black.opacity(0.24), radius: 8, y: 4)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("detail-episode-\(episode.id)")

            HStack(alignment: .center, spacing: 6) {
                Button {
                    model.presentPlayer(for: subject, episode: episode)
                } label: {
                    HStack(spacing: 6) {
                        if isCurrentFocus {
                            Circle()
                                .fill(IOSPalette.accent)
                                .frame(width: 6, height: 6)
                                .shadow(color: IOSPalette.accent.opacity(0.8), radius: 4)
                        }
                        Text(displayedEpisodeFullLine(for: episode, in: subject))
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)

                Menu {
                    Button(watched ? "标为未看" : "标为已看") {
                        model.markWatched(episode, watched: !watched)
                    }
                    Button(downloaded ? "重新缓存离线" : "离线缓存本集") {
                        Task { await model.downloadEpisodeOfflinePack(subject: subject, episode: episode) }
                    }
                    Button("手动选源播放") {
                        model.sourceSelection = DirectSourceSelection(
                            subject: subject,
                            episode: episode,
                            startAt: nil,
                            autoStart: false
                        )
                    }
                    Button("弹幕库匹配") {
                        danmakuSheetEpisode = episode
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 28, height: 24)
                        .contentShape(Rectangle())
                }
                .tint(.secondary)
                .accessibilityLabel("\(model.episodeShortLabel(for: episode, in: subject))更多操作")
            }

            if let playbackProgress, playbackProgress.positionSeconds > 1, !watched {
                HStack(spacing: 5) {
                    Text(DokiCinemaMetadataFormatter.episodeWatchedText(seconds: playbackProgress.positionSeconds))
                        .foregroundStyle(IOSPalette.accent)
                        .fontWeight(.medium)
                    if downloading {
                        Text("· 缓存 \(Int(dlProgress * 100))%")
                            .foregroundStyle(.secondary)
                    } else if downloaded {
                        Text("· 已离线")
                            .foregroundStyle(.green)
                    }
                }
                .font(.caption)
                .lineLimit(1)
            } else {
                let episodeSynopsis = model.displayEpisodeSynopsis(for: episode, subjectID: subject.id)
                if !episodeSynopsis.isEmpty {
                    Text(episodeSynopsis)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
        }
        .frame(width: 260, alignment: .leading)
        .contextMenu {
            Button(watched ? "标为未看" : "标为已看") {
                model.markWatched(episode, watched: !watched)
            }
            Button("离线缓存本集") {
                Task { await model.downloadEpisodeOfflinePack(subject: subject, episode: episode) }
            }
            Button("手动选源播放") {
                model.sourceSelection = DirectSourceSelection(
                    subject: subject,
                    episode: episode,
                    startAt: nil,
                    autoStart: false
                )
            }
            Button("弹幕库匹配") {
                danmakuSheetEpisode = episode
            }
        }
    }

    @ViewBuilder
    private func seriesMenuButtons(
        for items: [Subject],
        currentSubject: Subject,
        includeSubtitle: Bool
    ) -> some View {
        ForEach(items) { item in
            Button {
                pushStackRoute(.subject(item.id))
            } label: {
                if item.id == currentSubject.id {
                    Label(item.title, systemImage: "checkmark")
                } else if includeSubtitle,
                          let subtitle = SubjectSeriesPresentation.extraMenuSubtitle(for: item) {
                    Text(item.title)
                    Text(subtitle)
                } else {
                    Text(item.title)
                }
            }
        }
    }

    @ViewBuilder
    private func episodeFallbackStill(subject: Subject, episode: Episode) -> some View {
        let palette = IOSPosterColorExtractor.shared.themePalette(
            for: subject,
            scheme: scheme,
            pureBlack: pureBlack
        )
        ZStack {
            LinearGradient(
                colors: [
                    palette.heroMelt.opacity(scheme == .dark ? 0.95 : 0.85),
                    palette.pageDeep.opacity(scheme == .dark ? 0.95 : 0.92)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            LinearGradient(
                colors: [.white.opacity(scheme == .dark ? 0.08 : 0.35), .clear],
                startPoint: .top,
                endPoint: .bottom
            )
            VStack {
                HStack {
                    Spacer()
                    Text(String(format: "%02.0f", episode.sort))
                        .font(.system(size: 52, weight: .black, design: .rounded))
                        .foregroundStyle(.primary.opacity(0.14))
                        .padding(.trailing, 14)
                        .padding(.top, 4)
                }
                Spacer()
                HStack {
                    Text(model.episodeBadge(for: episode, in: subject))
                        .font(.caption.weight(.bold).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .padding(.leading, 12)
                        .padding(.bottom, 10)
                    Spacer()
                }
            }
        }
    }

    @ViewBuilder
    private func episodeStatusBadge(
        watched: Bool,
        downloaded: Bool,
        downloading: Bool,
        dlProgress: Double
    ) -> some View {
        if downloading {
            ProgressView(value: max(0.05, dlProgress))
                .progressViewStyle(.circular)
                .tint(.white)
                .frame(width: 24, height: 24)
                .padding(4)
                .background(.black.opacity(0.55), in: Circle())
        } else if downloaded {
            Image(systemName: "arrow.down.circle.fill")
                .font(.caption.weight(.bold))
                .foregroundStyle(.green)
                .padding(5)
                .background(.black.opacity(0.55), in: Circle())
                .accessibilityLabel("已离线")
        } else if watched {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white.opacity(0.92))
                .padding(3)
                .background(.black.opacity(0.46), in: Circle())
                .accessibilityLabel("已看完")
        }
    }

    private func studioRail(_ studios: [SubjectStudioEntry], accentHex: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("出品与制作方")
                    .font(.system(size: 19, weight: .semibold))
                Text("\(studios.count)")
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 20)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .center, spacing: 12) {
                    ForEach(studios) { studio in
                        IOSDetailStudioCard(
                            studio: studio,
                            route: model.studioRoute(for: studio),
                            fallbackAccentHex: accentHex
                        )
                    }
                }
                .padding(.horizontal, 20)
            }
        }
        .accessibilityIdentifier("detail-studios-section")
    }

    func creditRail(_ credits: [CatalogCredit], character: Bool, accentHex: String) -> some View {
        let shelf: SubjectShelfKind = character ? .characters : .staff
        return VStack(alignment: .leading, spacing: 14) {
            Text(shelf.title)
                .font(.system(size: 19, weight: .semibold))
                .padding(.horizontal, 20)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 14) {
                    ForEach(credits.prefix(16)) { credit in
                        let subtitle = character ? characterActorSubtitle(credit) : (credit.actors?.first?.name ?? credit.relation ?? "")
                        let avatarURL = credit.imageURL.flatMap {
                            model.bangumiRoutePolicy.imageURL($0.absoluteString) ?? $0
                        }
                        NavigationLink(value: AppRoute.credit(credit.id, character)) {
                            VStack(spacing: 7) {
                                DokiPersonAvatarView(
                                    title: credit.name,
                                    remoteURL: model.usesFixtures ? nil : avatarURL,
                                    minimumShortEdge: 280,
                                    pixelLimit: 400
                                )
                                .frame(width: 84, height: 84)
                                .clipShape(Circle())
                                .overlay {
                                    Circle().strokeBorder(.primary.opacity(0.10), lineWidth: 0.6)
                                }

                                VStack(spacing: 2) {
                                    Text(credit.name)
                                        .font(.system(size: 13, weight: .medium))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)

                                    if !subtitle.isEmpty {
                                        Text(subtitle)
                                            .font(.system(size: 11))
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                }
                            }
                            .frame(width: 94)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(credit.name)
                        .accessibilityValue(subtitle)
                        .accessibilityIdentifier("detail-\(character ? "character" : "staff")-\(credit.id)")
                    }
                }
                .padding(.horizontal, 20)
            }
        }
    }

    private func characterActorSubtitle(_ credit: CatalogCredit) -> String {
        let names = credit.actors?.map(\.name) ?? []
        guard !names.isEmpty else { return credit.relation ?? "" }
        let shown = names.prefix(2).joined(separator: " / ")
        return names.count > 2 ? shown + " 等" : shown
    }

    @ViewBuilder
    func infoAndScoreSection(
        _ subject: Subject,
        studios: [SubjectStudioEntry],
        characters: [CatalogCredit],
        staff: [CatalogCredit],
        primaryEpisode: Episode? = nil
    ) -> some View {
        let distribution = subject.statistics?.distribution ?? [:]
        let factItems = buildFactItems(subject, studios: studios, characters: characters, staff: staff)
        let primaryStudio = studios.first
        let danmakuTitle = primaryEpisode.flatMap { model.danmakuMappings[$0.id]?.title }
        let cardShape = RoundedRectangle(cornerRadius: 20, style: .continuous)

        if !distribution.isEmpty || !factItems.isEmpty || !subject.genres.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                Text("典藏档案与口碑")
                    .font(.system(size: 19, weight: .semibold))
                    .padding(.horizontal, 20)

                VStack(alignment: .leading, spacing: 16) {
                    HStack(alignment: .top, spacing: 16) {
                        Button {
                            showPosterViewer = true
                        } label: {
                            let coverShape = RoundedRectangle(cornerRadius: 10, style: .continuous)
                            ZStack(alignment: .bottomTrailing) {
                                DokiArtworkView(
                                    assetName: subject.posterAsset,
                                    title: subject.title,
                                    accentHex: subject.accentHex,
                                    remoteURL: subject.preferredHeroPosterURL ?? subject.preferredCardPosterURL,
                                    retainWhileLoading: true,
                                    pixelLimit: 480
                                )
                                .frame(width: 82, height: 123)

                                Image(systemName: "arrow.up.left.and.arrow.down.right")
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundStyle(.white)
                                    .padding(5)
                                    .background(.black.opacity(0.58), in: Circle())
                                    .overlay {
                                        Circle().strokeBorder(.white.opacity(0.24), lineWidth: 0.5)
                                    }
                                    .padding(5)
                            }
                            .clipShape(coverShape)
                            .overlay {
                                coverShape.strokeBorder(DokiCinemaSurfaces.specularRimGradient(hovering: false), lineWidth: 0.75)
                            }
                            .shadow(color: .black.opacity(0.36), radius: 10, y: 4)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("查看典藏竖版封面")
                        .accessibilityIdentifier("detail-bento-poster-button")

                        LazyVGrid(
                            columns: [GridItem(.flexible(), alignment: .topLeading), GridItem(.flexible(), alignment: .topLeading)],
                            alignment: .leading,
                            spacing: 12
                        ) {
                            if let primaryStudio {
                                let studioLabel = primaryStudio.isPrimaryProduction ? "动画制作" : "出品方"
                                if let route = model.studioRoute(for: primaryStudio) {
                                    NavigationLink(value: route) {
                                        archiveFactCell(label: studioLabel, value: primaryStudio.displayName, interactive: true)
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityIdentifier("detail-archive-primary-studio")
                                } else {
                                    archiveFactCell(label: studioLabel, value: primaryStudio.displayName, interactive: false)
                                }
                            }

                            ForEach(factItems, id: \.label) { item in
                                archiveFactCell(label: item.label, value: item.value, interactive: false)
                            }

                            if let primaryEpisode {
                                Button {
                                    danmakuSheetEpisode = primaryEpisode
                                } label: {
                                    archiveFactCell(
                                        label: "弹幕库",
                                        value: danmakuTitle ?? "自动匹配",
                                        interactive: true
                                    )
                                }
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("detail-archive-danmaku")
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }

                    if !distribution.isEmpty || (subject.rating ?? 0) > 0 {
                        Divider().opacity(0.35)
                        scoreDistributionBlock(
                            subject,
                            distribution: distribution,
                            totalCount: subject.statistics?.ratingCount
                        )
                    }
                }
                .padding(18)
                .background(
                    .primary.opacity(scheme == .dark ? 0.065 : 0.05),
                    in: cardShape
                )
                .overlay {
                    cardShape.strokeBorder(DokiCinemaSurfaces.specularRimGradient(hovering: false), lineWidth: 0.75)
                }
                .padding(.horizontal, 20)
            }
        }
    }

    private func archiveFactCell(label: String, value: String, interactive: Bool) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
            HStack(spacing: 3) {
                Text(value)
                    .font(.footnote.weight(interactive ? .semibold : .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                if interactive {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func buildFactItems(
        _ subject: Subject,
        studios: [SubjectStudioEntry],
        characters: [CatalogCredit],
        staff: [CatalogCredit]
    ) -> [(label: String, value: String)] {
        var items: [(label: String, value: String)] = []
        if !subject.originalTitle.isEmpty && subject.originalTitle != subject.title {
            items.append(("原名", subject.originalTitle))
        }
        if let airDate = model.effectiveAirDateString(for: subject), !airDate.isEmpty {
            items.append(("首播日期", airDate))
        } else if subject.year > 0 {
            items.append(("年份", String(subject.year)))
        }
        items.append(("话数", subject.totalEpisodes > 0 ? "全 \(subject.totalEpisodes) 话" : "连载中"))
        if let rank = subject.statistics?.rank, rank > 0 {
            items.append(("Bangumi 排名", "#\(rank.formatted())"))
        }
        if let watching = subject.statistics?.watching, watching > 0 {
            items.append(("在看人数", "\(watching.formatted()) 人"))
        }
        let directorList = staff.prefix(3).map(\.name).joined(separator: " / ")
        if !directorList.isEmpty {
            items.append(("制作人员", directorList))
        } else {
            let actorList = characters.compactMap { $0.actors?.first?.name }.prefix(3).joined(separator: " / ")
            if !actorList.isEmpty {
                items.append(("主要声优", actorList))
            }
        }
        return items
    }

    @ViewBuilder
    private func scoreDistributionBlock(
        _ subject: Subject,
        distribution: [String: Int],
        totalCount: Int?
    ) -> some View {
        let rating = subject.rating ?? 0
        let rank = subject.statistics?.rank
        let myRate = model.collectionEditorDraft(for: subject).rate
        let pairs = (1...10).map { score in (score: score, count: max(0, distribution[String(score)] ?? 0)) }
        let distributionTotal = max(totalCount ?? 0, pairs.reduce(0) { $0 + $1.count })
        let selectedItem = selectedScore.flatMap { score in pairs.first(where: { $0.score == score }) }

        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("Bangumi 口碑")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 6)
                if let selectedItem {
                    let pct = DokiCinemaMetadataFormatter.scoreSharePercentage(
                        count: selectedItem.count,
                        total: distributionTotal
                    )
                    Text(String(format: "%d 分 · %@ 人 (%.1f%%)", selectedItem.score, selectedItem.count.formatted(), pct))
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(IOSPalette.ratingGold)
                        .transition(.opacity)
                } else if let rank, rank > 0 {
                    Text("排名 #\(rank.formatted())")
                        .font(.caption.weight(.bold).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.74))
                }
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: selectedScore)

            HStack(alignment: .firstTextBaseline, spacing: 10) {
                if rating > 0 {
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        Image(systemName: "star.fill")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(IOSPalette.ratingGold)
                        Text(String(format: "%.1f", rating))
                            .font(.system(size: 28, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(.white)
                    }
                    if distributionTotal > 0 {
                        Text("\(distributionTotal.formatted()) 人评分")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 6)
                Button {
                    showCollectionEditor = true
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: myRate > 0 ? "star.fill" : "plus")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(myRate > 0 ? IOSPalette.ratingGold : .white.opacity(0.85))
                        Text(myRate > 0 ? "我评 \(myRate)" : "写短评")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white.opacity(0.92))
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(.white.opacity(0.11), in: Capsule())
                    .overlay {
                        Capsule().strokeBorder(.white.opacity(0.16), lineWidth: 0.6)
                    }
                }
                .buttonStyle(.plain)
            }

            if !distribution.isEmpty {
                DokiInteractiveRatingChart(
                    distribution: distribution,
                    totalCount: distributionTotal,
                    barHeight: 62,
                    scale: .compact,
                    ratingGold: IOSPalette.ratingGold,
                    selectedScore: $selectedScore
                )
            }
        }
    }

    @ViewBuilder
    private func commentsSection(_ comments: [CatalogComment]) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Bangumi 吐槽箱")
                    .font(.system(size: 19, weight: .semibold))
                Spacer()
                Button {
                    showAllCommentsSheet = true
                } label: {
                    HStack(spacing: 3) {
                        Text("查看全部")
                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.bold))
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 20)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(comments.prefix(10)) { item in
                        Button {
                            showAllCommentsSheet = true
                        } label: {
                            VStack(alignment: .leading, spacing: 8) {
                                HStack(spacing: 7) {
                                    SharedCommentAvatarView(
                                        comment: item,
                                        avatarURL: SharedCommentAvatarView.resolvedURL(for: item, in: model),
                                        size: 22
                                    )
                                    Text(item.authorName)
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                    Spacer()
                                    if let score = item.score {
                                        Label("\(score)", systemImage: "star.fill")
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(IOSPalette.ratingGold)
                                    }
                                }
                                Text(item.comment)
                                    .font(.footnote)
                                    .foregroundStyle(.primary.opacity(0.9))
                                    .lineLimit(4)
                                    .multilineTextAlignment(.leading)
                                Spacer(minLength: 0)
                            }
                            .padding(14)
                            .frame(width: 272, height: 132, alignment: .topLeading)
                            .background(
                                .primary.opacity(scheme == .dark ? 0.06 : 0.05),
                                in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 20)
            }
        }
        .accessibilityIdentifier("detail-comments-section")
    }

    private func relatedRail(title: String, subjects: [Subject], identifier: String) -> some View {
        IOSRelatedSubjectsRail(
            title: title,
            subjects: subjects,
            identifier: identifier,
            model: model
        )
    }

    private func lowerLoadingRow(message: String, identifier: String) -> some View {
        HStack(spacing: 10) {
            ProgressView()
                .controlSize(.small)
            Text(message)
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 20)
        .padding(.horizontal, 20)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(identifier)
    }

    @ViewBuilder
    private func bangumiFooterLink(_ subject: Subject) -> some View {
        if subject.isRealCatalog,
           let url = model.bangumiSubjectWebURL(for: subject.bgmSubjectId) {
            Link(destination: url) {
                Label("在 Bangumi 查看条目", systemImage: "arrow.up.right.square")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
            }
            .tint(.secondary)
        }
    }
}

struct IOSRelatedSubjectsRail: View {
    let title: String
    let subjects: [Subject]
    let identifier: String
    let model: AppModel

    private var hasAnyYear: Bool {
        subjects.contains { $0.year > 0 }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title)
                .font(.system(size: 19, weight: .semibold))
                .padding(.horizontal, 20)

            IOSHorizontalPosterViewport(
                cardWidth: 114,
                cardHeight: 171,
                includesSubtitle: hasAnyYear
            ) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(subjects) { related in
                        IOSCleanPosterCard(
                            subject: related,
                            width: 114,
                            height: 171,
                            subtitle: related.year > 0 ? String(related.year) : nil,
                            model: model,
                            sourceID: "\(identifier)-\(related.id)",
                            reservesTitleHeight: true,
                            reservesSubtitleHeight: hasAnyYear
                        )
                    }
                }
                .padding(.horizontal, 20)
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(identifier)
        }
    }
}

private struct IOSDetailPosterBackdrop: View {
    let subject: Subject
    var detailPortrait: URL? = nil
    var awaitingPortrait: Bool = false

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @Environment(\.dokiOpenAIContext) private var openAIContext
    @State private var extractor = IOSPosterColorExtractor.shared
    @State private var poster: IOSPreparedHeroPoster?
    @State private var posterKey: IOSHeroPosterKey?
    @State private var loadFailed = false

    var body: some View {
        let key = IOSHeroPosterKey(subject, detailPortrait: detailPortrait)
        let soften = !reduceTransparency
        let awaitingPortraitAsset = awaitingPortrait && key.portrait == nil
        let cachedPoster = awaitingPortraitAsset ? nil : IOSHeroPosterCache.shared.poster(for: key, soften: soften)
        let activePoster = (posterKey == key ? poster : nil) ?? cachedPoster
        let loadedPoster = activePoster != nil
        let assetImage = key.asset.flatMap { UIImage(named: $0) }
        let isBackdropReady = (loadedPoster && !awaitingPortraitAsset)
            || (activePoster == nil && !awaitingPortraitAsset && assetImage != nil)
        let isBackdropFailed = !awaitingPortraitAsset && !isBackdropReady && loadFailed && posterKey == key

        GeometryReader { geometry in
            DokiCelHeroStage(
                isReady: isBackdropReady,
                failed: isBackdropFailed,
                accentHex: subject.accentHex,
                graceDuration: 0.28
            ) {
                Group {
                    if let activePoster {
                        Image(decorative: activePoster.image, scale: 1)
                            .resizable()
                            .scaledToFill()
                            .frame(width: geometry.size.width, height: geometry.size.height, alignment: .top)
                            .clipped()
                            .id(activePoster.quality)
                    } else if let assetImage {
                        Image(uiImage: assetImage)
                            .resizable()
                            .scaledToFill()
                            .frame(width: geometry.size.width, height: geometry.size.height, alignment: .top)
                            .clipped()
                    } else {
                        Color.clear
                            .frame(width: geometry.size.width, height: geometry.size.height)
                    }
                }
                .mask { IOSHeroArtworkMetrics.posterFadeMask }
            }
            .overlay(alignment: .top) {
                IOSHeroArtworkMetrics.statusBarScrim(for: scheme)
                    .frame(height: 76)
            }
        }
        .accessibilityHidden(true)
        .task(id: PosterRequest(key: key, soften: soften, awaitingPortrait: awaitingPortrait)) {
            await prepare(key: key, soften: soften, awaitingPortrait: awaitingPortrait)
        }
    }

    private struct PosterRequest: Hashable {
        let key: IOSHeroPosterKey
        let soften: Bool
        let awaitingPortrait: Bool
    }

    private func prepare(key: IOSHeroPosterKey, soften: Bool, awaitingPortrait: Bool) async {
        let hadCurrentPoster = posterKey == key
        let awaitingPortraitAsset = awaitingPortrait && key.portrait == nil
        let cached = awaitingPortraitAsset ? nil : IOSHeroPosterCache.shared.poster(for: key, soften: soften)
        if !hadCurrentPoster {
            poster = cached
            posterKey = key
        } else if poster == nil, let cached {
            poster = cached
        }
        loadFailed = false
        // While the detail portrait is being resolved, leave the theme canvas
        // visible instead of flashing the printed-title Bangumi cover first.
        guard !awaitingPortraitAsset else { return }

        let preferred: IOSHeroPosterQuality = key.portrait == nil ? .original : .tmdbPortrait
        if let poster, poster.soften == soften, poster.quality == preferred {
            if let color = poster.color {
                extractor.rememberHeroColor(color, for: key.id)
            }
            return
        }

        if poster == nil, key.portrait == nil, !hasPreferredBitmap(key),
           let preview = await Self.preparePreview(key, soften: soften) {
            guard !Task.isCancelled else { return }
            poster = preview
            posterKey = key
            loadFailed = false
            if let color = preview.color {
                extractor.rememberHeroColor(color, for: key.id)
            }
        }

        if let full = await Self.prepareFull(key, soften: soften) {
            guard !Task.isCancelled else { return }
            IOSHeroPosterCache.shared.store(full, for: key)
            let shouldAnimate = !reduceMotion && poster == nil
            withAnimation(shouldAnimate ? .easeOut(duration: 0.30) : nil) {
                poster = full
                posterKey = key
                loadFailed = false
                if let color = full.color {
                    extractor.rememberHeroColor(color, for: key.id)
                }
            }
        } else if !Task.isCancelled && poster == nil {
            loadFailed = true
        }
    }

    private func hasPreferredBitmap(_ key: IOSHeroPosterKey) -> Bool {
        if let url = key.portrait ?? key.original {
            return DokiArtworkView.cachedImage(at: url, pixelLimit: 1200) != nil
        }
        return key.asset != nil
    }

    private static func preparePreview(_ key: IOSHeroPosterKey, soften: Bool) async -> IOSPreparedHeroPoster? {
        if let url = key.original, let cached = DokiArtworkView.cachedImage(at: url, pixelLimit: 1200)?.cgImage {
            return await IOSHeroPosterRenderer.shared.render(cached, quality: .original, soften: soften)
        }
        guard let url = key.thumbnail else { return nil }
        let image = if let cached = DokiArtworkView.cachedImage(at: url) { cached }
                    else { try? await DokiArtworkView.loadImage(at: url, pixelLimit: DokiArtworkView.cardPosterPixelLimit) }
        guard let source = image?.cgImage, !Task.isCancelled else { return nil }
        return await IOSHeroPosterRenderer.shared.render(source, quality: .thumbnail, soften: soften)
    }

    private static func prepareFull(_ key: IOSHeroPosterKey, soften: Bool) async -> IOSPreparedHeroPoster? {
        let renditions: [(URL?, IOSHeroPosterQuality)] = [(key.portrait, .tmdbPortrait), (key.original, .original)]
        for (url, quality) in renditions {
            guard !Task.isCancelled else { return nil }
            if let url, let source = try? await DokiArtworkView.loadImage(at: url, pixelLimit: 1200), let cgImage = source.cgImage {
                if let rendered = await IOSHeroPosterRenderer.shared.render(cgImage, quality: quality, soften: soften) {
                    return rendered
                }
            }
        }
        guard !Task.isCancelled, let asset = key.asset, let source = UIImage(named: asset)?.cgImage else { return nil }
        return await IOSHeroPosterRenderer.shared.render(source, quality: .original, soften: soften)
    }
}

private struct IOSDetailOverviewSheet: View {
    @Bindable var model: AppModel
    let subject: Subject
    let tagline: String?
    let synopsis: String
    let characters: [CatalogCredit]
    let staff: [CatalogCredit]

    @Environment(\.dismiss) private var dismiss

    private var glossary: [AITranslationGlossaryEntry] {
        AITranslationGlossaryBuilder.forSubject(subject, characters: characters)
    }

    var body: some View {
        let displayedTagline: String? = tagline.map { raw in
            model.ai.isShowingTranslatedMetadata(entityType: .subjectTagline, entityID: subject.id, sourceText: raw)
                ? (model.ai.cachedTranslation(entityType: .subjectTagline, entityID: subject.id, sourceText: raw) ?? raw)
                : raw
        }
        let displayedSynopsis = model.ai.isShowingTranslatedMetadata(
            entityType: .subjectSynopsis,
            entityID: subject.id,
            sourceText: synopsis
        ) ? (model.ai.cachedTranslation(
            entityType: .subjectSynopsis,
            entityID: subject.id,
            sourceText: synopsis
        ) ?? synopsis) : synopsis

        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(subject.title)
                        .font(.title2.bold())

                    if !subject.originalTitle.isEmpty && subject.originalTitle != subject.title {
                        Text(subject.originalTitle)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }

                    if let rawTagline = tagline, let displayedTagline {
                        VStack(alignment: .leading, spacing: 6) {
                            DokiDetailTaglineView(
                                tagline: displayedTagline,
                                accentColor: IOSPalette.accent,
                                font: .subheadline,
                                lineLimit: nil,
                                textSelectionEnabled: true
                            )
                            IOSAIMetadataTranslatePill(
                                ai: model.ai,
                                entityType: .subjectTagline,
                                entityID: subject.id,
                                sourceText: rawTagline,
                                glossary: glossary,
                                shortTitleMode: true,
                                compactLabel: "译标语"
                            )
                        }
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        IOSAIMetadataTranslatePill(
                            ai: model.ai,
                            entityType: .subjectSynopsis,
                            entityID: subject.id,
                            sourceText: synopsis,
                            glossary: glossary,
                            compactLabel: "AI 翻译简介"
                        )

                        Text(displayedSynopsis)
                            .font(.body)
                            .lineSpacing(5)
                            .textSelection(.enabled)
                    }

                    let actors = characters.compactMap { $0.actors?.first?.name }.prefix(6)
                    if !actors.isEmpty {
                        Text("声优：" + actors.joined(separator: "、"))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }

                    let directors = staff.prefix(5).map(\.name)
                    if !directors.isEmpty {
                        Text("制作：" + directors.joined(separator: "、"))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .navigationTitle("作品简介")
            .navigationBarTitleDisplayMode(.inline)
            .accessibilityIdentifier("detail-overview-sheet")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .tint(Color.primary)
        .presentationDetents([.medium, .large])
    }
}

private struct IOSDetailAllEpisodesSheet: View {
    @Bindable var model: AppModel
    let subject: Subject
    let episodes: [Episode]
    @Binding var danmakuSheetEpisode: Episode?

    @AppStorage("doki.ios.detail.episodeGridMode") private var episodeGridMode = false
    @Environment(\.dismiss) private var dismiss
    @State private var reversed = false
    @State private var selectedSegmentStart: Int?

    private var orderedEpisodes: [Episode] {
        reversed ? episodes.reversed() : episodes
    }

    private var segments: [Range<Int>] {
        DokiCinemaMetadataFormatter.episodeSegments(totalCount: orderedEpisodes.count)
    }

    private var activeSegment: Range<Int>? {
        guard !segments.isEmpty else { return nil }
        if let selectedSegmentStart,
           let matched = segments.first(where: { $0.lowerBound == selectedSegmentStart }) {
            return matched
        }
        return segments.first
    }

    private var displayedEpisodes: [Episode] {
        activeSegment.map { Array(orderedEpisodes[$0]) } ?? orderedEpisodes
    }

    private func segmentTitle(for range: Range<Int>) -> String {
        guard !orderedEpisodes.isEmpty,
              orderedEpisodes.indices.contains(range.lowerBound),
              orderedEpisodes.indices.contains(range.upperBound - 1) else {
            return "\(range.lowerBound + 1)–\(range.upperBound)"
        }
        let first = orderedEpisodes[range.lowerBound].sort.formatted()
        let last = orderedEpisodes[range.upperBound - 1].sort.formatted()
        return "\(first)–\(last) 话"
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if !segments.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(segments, id: \.lowerBound) { range in
                                let selected = activeSegment?.lowerBound == range.lowerBound
                                Button {
                                    selectedSegmentStart = range.lowerBound
                                } label: {
                                    Text(segmentTitle(for: range))
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(selected ? .black : .primary)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 6)
                                        .background(
                                            selected ? Color.white : Color.primary.opacity(0.10),
                                            in: Capsule()
                                        )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                    }
                }

                ScrollViewReader { proxy in
                    if episodeGridMode {
                        ScrollView {
                            LazyVGrid(
                                columns: [GridItem(.flexible(), spacing: 12, alignment: .top), GridItem(.flexible(), spacing: 12, alignment: .top)],
                                spacing: 14
                            ) {
                                ForEach(displayedEpisodes) { episode in
                                    allEpisodesGridCard(episode)
                                        .id(episode.id)
                                }
                            }
                            .padding(16)
                        }
                        .task(id: episodes.map(\.id)) {
                            scrollToFocusedEpisode(using: proxy)
                        }
                    } else {
                        List {
                if let batchError = seasonStatusInSheet.error, !seasonStatusInSheet.isTranslating {
                    Section {
                        HStack(spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.caption2)
                                .foregroundStyle(.orange)
                            Text(batchError)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                            Spacer(minLength: 4)
                            Button("重试") {
                                let inputs = episodes.map { ep in
                                    let t = model.rawDisplayEpisodeTitle(for: ep, subjectID: subject.id)
                                    let s = model.rawDisplayEpisodeSynopsis(for: ep, subjectID: subject.id)
                                    return AITranslationEpisodeInput(
                                        id: ep.id,
                                        numberLabel: model.episodeShortLabel(for: ep, in: subject),
                                        title: t,
                                        synopsis: s.isEmpty ? nil : s
                                    )
                                }
                                Task {
                                    await model.ai.translateSeasonEpisodes(
                                        subjectID: subject.id,
                                        subjectTitle: subject.title,
                                        episodes: inputs,
                                        glossary: AITranslationGlossaryBuilder.forSubject(
                                            subject,
                                            characters: model.characterCredits[subject.id] ?? []
                                        )
                                    )
                                }
                            }
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(IOSPalette.accent)
                            .buttonStyle(.borderless)
                        }
                    }
                }
                ForEach(displayedEpisodes) { episode in
                    let watched = model.isWatched(episode)
                    let downloaded = model.isEpisodeOfflineDownloaded(episode.id)
                    let downloading = model.activeOfflineDownloads.contains(episode.id)
                    let dlProgress = model.offlineDownloadProgress[episode.id] ?? 0

                    HStack(spacing: 12) {
                        Button {
                            dismiss()
                            model.presentPlayer(for: subject, episode: episode)
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(displayedAllEpisodeFullLine(for: episode))
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.primary)
                                    .lineLimit(2)

                                if let translatedSynopsis = translatedEpisodeSynopsis(for: episode), !translatedSynopsis.isEmpty {
                                    Text(translatedSynopsis)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(2)
                                }

                                HStack(spacing: 8) {
                                    let mins = Int((episode.durationSeconds / 60).rounded())
                                    if mins > 0 {
                                        Text("\(mins) 分钟")
                                    }
                                    if watched {
                                        Label("已看", systemImage: "checkmark")
                                            .foregroundStyle(.green)
                                    } else if let progress = model.progress(for: episode.id), progress.positionSeconds > 1 {
                                        Text(DokiCinemaMetadataFormatter.episodeWatchedText(seconds: progress.positionSeconds))
                                            .foregroundStyle(IOSPalette.accent)
                                    }
                                }
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        if downloading {
                            ProgressView(value: max(0.05, dlProgress))
                                .progressViewStyle(.circular)
                                .frame(width: 24, height: 24)
                        } else if downloaded {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(.green)
                                .accessibilityLabel("已离线")
                        } else {
                            Button {
                                Task { await model.downloadEpisodeOfflinePack(subject: subject, episode: episode) }
                            } label: {
                                Image(systemName: "arrow.down.circle")
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("离线缓存\(model.episodeShortLabel(for: episode, in: subject))")
                        }

                        Menu {
                            Button(watched ? "标为未看" : "标为已看") {
                                model.markWatched(episode, watched: !watched)
                            }
                            Button("手动选源播放") {
                                dismiss()
                                model.sourceSelection = DirectSourceSelection(
                                    subject: subject,
                                    episode: episode,
                                    startAt: nil,
                                    autoStart: false
                                )
                            }
                            Button("弹幕库匹配") {
                                dismiss()
                                danmakuSheetEpisode = episode
                            }
                        } label: {
                            Image(systemName: "ellipsis.circle")
                                .foregroundStyle(.secondary)
                        }
                        .tint(.secondary)
                    }
                    .id(episode.id)
                }
            }
            .listStyle(.insetGrouped)
            .task(id: episodes.map(\.id)) {
                scrollToFocusedEpisode(using: proxy)
            }
                    }
                }
            }
            .navigationTitle("全部选集（\(episodes.count)）")
            .navigationBarTitleDisplayMode(.inline)
            .accessibilityIdentifier("detail-all-episodes-sheet")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Menu {
                        Button {
                            episodeGridMode.toggle()
                        } label: {
                            Label(episodeGridMode ? "切换列表视图" : "切换剧照网格", systemImage: episodeGridMode ? "list.bullet" : "square.grid.2x2")
                        }
                        Button {
                            reversed.toggle()
                            selectedSegmentStart = nil
                        } label: {
                            Label(reversed ? "切换正序" : "切换倒序", systemImage: "arrow.up.arrow.down")
                        }
                        Button {
                            model.startOfflineDownloadsForUnwatched(for: subject)
                        } label: {
                            Label("缓存全部未看分集", systemImage: "square.and.arrow.down.on.square")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                }
                if seasonStatusInSheet.translatableCount > 0 {
                    ToolbarItem(placement: .topBarTrailing) {
                        IOSAISeasonEpisodesTranslatePill(
                            ai: model.ai,
                            subject: subject,
                            episodes: episodes,
                            glossary: AITranslationGlossaryBuilder.forSubject(
                                subject,
                                characters: model.characterCredits[subject.id] ?? []
                            ),
                            episodeNumberLabel: { ep in
                                model.episodeShortLabel(for: ep, in: subject)
                            },
                            localizedTitle: { ep in
                                model.rawDisplayEpisodeTitle(for: ep, subjectID: subject.id)
                            },
                            localizedSynopsis: { ep in
                                let syn = model.rawDisplayEpisodeSynopsis(for: ep, subjectID: subject.id)
                                return syn.isEmpty ? nil : syn
                            }
                        )
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .tint(Color.primary)
        .presentationDetents([.medium, .large])
    }

    private var seasonStatusInSheet: (translatableCount: Int, cachedCount: Int, isTranslating: Bool, showingTranslated: Bool, error: String?) {
        model.ai.seasonEpisodeTranslationStatus(
            subjectID: subject.id,
            episodes: episodes.map { ep in
                let t = model.rawDisplayEpisodeTitle(for: ep, subjectID: subject.id)
                let s = model.rawDisplayEpisodeSynopsis(for: ep, subjectID: subject.id)
                return (id: ep.id, title: t, synopsis: s.isEmpty ? nil : s)
            }
        )
    }

    private func displayedAllEpisodeFullLine(for episode: Episode) -> String {
        model.episodeFullLine(for: episode, in: subject)
    }

    private func translatedEpisodeSynopsis(for episode: Episode) -> String? {
        let syn = model.displayEpisodeSynopsis(for: episode, subjectID: subject.id)
        return syn.isEmpty ? nil : syn
    }

    private func scrollToFocusedEpisode(using proxy: ScrollViewProxy) {
        let target = model.subjectWatchAction(for: subject).episode?.id
            ?? model.latestPosition(for: subject.id)?.episodeID
        guard let target else { return }
        if !segments.isEmpty,
           let idx = orderedEpisodes.firstIndex(where: { $0.id == target }),
           let range = segments.first(where: { $0.contains(idx) }) {
            selectedSegmentStart = range.lowerBound
        }
        DispatchQueue.main.async {
            proxy.scrollTo(target, anchor: .center)
        }
    }

    @ViewBuilder
    private func allEpisodesGridCard(_ episode: Episode) -> some View {
        let watched = model.isWatched(episode)
        let downloaded = model.isEpisodeOfflineDownloaded(episode.id)
        let progress = model.progress(for: episode.id)
        let stillURL = model.episodeStillURL(subjectID: subject.id, episode: episode)
        let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)

        VStack(alignment: .leading, spacing: 6) {
            Button {
                dismiss()
                model.presentPlayer(for: subject, episode: episode)
            } label: {
                ZStack {
                    if let stillURL {
                        DokiArtworkView(
                            assetName: nil,
                            title: model.episodeShortLabel(for: episode, in: subject),
                            accentHex: subject.accentHex,
                            remoteURL: stillURL,
                            retainWhileLoading: true,
                            pixelLimit: 480
                        )
                    } else {
                        ZStack {
                            LinearGradient(
                                colors: [DokiTheme.accent(hex: subject.accentHex).opacity(0.5), Color(dokiHex: "14161D")],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                            Text(String(format: "%02.0f", episode.sort))
                                .font(.system(size: 32, weight: .black, design: .rounded))
                                .foregroundStyle(.white.opacity(0.22))
                        }
                    }

                    VStack {
                        HStack {
                            Spacer()
                            if downloaded {
                                Image(systemName: "arrow.down.circle.fill")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(.green)
                                    .padding(4)
                                    .background(.black.opacity(0.55), in: Circle())
                            } else if watched {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.white.opacity(0.92))
                                    .padding(4)
                                    .background(.black.opacity(0.46), in: Circle())
                            }
                        }
                        Spacer()
                    }
                    .padding(6)

                    if let progress, progress.positionSeconds > 1, !watched {
                        VStack {
                            Spacer()
                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    Rectangle().fill(.white.opacity(0.24))
                                    Rectangle()
                                        .fill(IOSPalette.accent)
                                        .frame(width: geo.size.width * min(1, max(0, progress.fraction)))
                                }
                            }
                            .frame(height: 3)
                        }
                    }
                }
                .aspectRatio(16.0 / 9.0, contentMode: .fit)
                .clipShape(shape)
                .overlay {
                    shape.strokeBorder(DokiCinemaSurfaces.specularRimGradient(hovering: false), lineWidth: 0.65)
                }
            }
            .buttonStyle(.plain)

            Text(displayedAllEpisodeFullLine(for: episode))
                .font(.caption.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(2)

            if let progress, progress.positionSeconds > 1, !watched {
                Text(DokiCinemaMetadataFormatter.episodeWatchedText(seconds: progress.positionSeconds))
                    .font(.caption2)
                    .foregroundStyle(IOSPalette.accent)
                    .lineLimit(1)
            }
        }
        .contextMenu {
            Button(watched ? "标为未看" : "标为已看") {
                model.markWatched(episode, watched: !watched)
            }
            Button("手动选源播放") {
                dismiss()
                model.sourceSelection = DirectSourceSelection(
                    subject: subject,
                    episode: episode,
                    startAt: nil,
                    autoStart: false
                )
            }
            Button("弹幕库匹配") {
                dismiss()
                danmakuSheetEpisode = episode
            }
        }
    }
}

struct IOSDetailCommentsSheet: View {
    @Bindable var model: AppModel
    let subject: Subject

    @Environment(\.dismiss) private var dismiss

    private var comments: [CatalogComment] {
        model.comments(for: subject.id)
    }

    private var isLoading: Bool {
        model.loadingComments.contains(subject.id)
    }

    private var hasMore: Bool {
        model.subjectComments[subject.id]?.hasMore ?? false
    }

    private var totalCount: Int? {
        model.subjectComments[subject.id]?.total
    }

    private var commentError: String? {
        model.commentErrors[subject.id]
    }

    static func shouldTriggerAutoLoad(
        index: Int,
        count: Int,
        hasMore: Bool,
        isLoading: Bool,
        hasError: Bool
    ) -> Bool {
        guard hasMore, !isLoading, !hasError, count > 0 else { return false }
        return index >= max(0, count - 4)
    }

    private func triggerAutoLoadMore() {
        guard hasMore, !isLoading, commentError == nil else { return }
        Task { await model.loadComments(subject.id, more: true) }
    }

    var body: some View {
        NavigationStack {
            List {
                if comments.isEmpty && isLoading {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("正在加载短评…")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 24)
                    .listRowBackground(Color.clear)
                } else if comments.isEmpty, let commentError {
                    VStack(spacing: 10) {
                        Label(commentError, systemImage: "exclamationmark.triangle.fill")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                        Button("重试") {
                            Task { await model.loadComments(subject.id, more: true) }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 20)
                    .listRowBackground(Color.clear)
                } else if comments.isEmpty {
                    Text("暂无短评")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.vertical, 24)
                        .listRowBackground(Color.clear)
                } else {
                    Section {
                        ForEach(Array(comments.enumerated()), id: \.element.id) { index, item in
                            VStack(alignment: .leading, spacing: 6) {
                                HStack(spacing: 8) {
                                    SharedCommentAvatarView(
                                        comment: item,
                                        avatarURL: SharedCommentAvatarView.resolvedURL(for: item, in: model),
                                        size: 26
                                    )
                                    Text(item.authorName)
                                        .font(.caption.weight(.semibold))
                                        .lineLimit(1)
                                    Spacer()
                                    if let score = item.score {
                                        Label("\(score)", systemImage: "star.fill")
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(IOSPalette.ratingGold)
                                    }
                                }
                                Text(item.comment)
                                    .font(.subheadline)
                                    .foregroundStyle(.primary)
                                    .textSelection(.enabled)
                            }
                            .padding(.vertical, 4)
                            .onAppear {
                                if Self.shouldTriggerAutoLoad(
                                    index: index,
                                    count: comments.count,
                                    hasMore: hasMore,
                                    isLoading: isLoading,
                                    hasError: commentError != nil
                                ) {
                                    triggerAutoLoadMore()
                                }
                            }
                        }
                    }

                    Section {
                        if isLoading {
                            HStack(spacing: 8) {
                                ProgressView()
                                    .controlSize(.small)
                                Text("正在加载更多短评…")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity, alignment: .center)
                            .padding(.vertical, 6)
                            .accessibilityIdentifier("ios-comments-loading-more")
                        } else if let commentError {
                            VStack(spacing: 8) {
                                Label(commentError, systemImage: "exclamationmark.triangle.fill")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                                    .multilineTextAlignment(.center)
                                Button("重试") {
                                    Task { await model.loadComments(subject.id, more: true) }
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                            .frame(maxWidth: .infinity, alignment: .center)
                            .padding(.vertical, 6)
                            .accessibilityIdentifier("ios-comments-retry")
                        } else if hasMore {
                            Color.clear
                                .frame(height: 1)
                                .accessibilityHidden(true)
                                .onAppear { triggerAutoLoadMore() }
                        } else {
                            Text(totalCount.map { "已显示全部 \($0.formatted()) 条短评" } ?? "已显示全部短评")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .center)
                                .padding(.vertical, 4)
                                .accessibilityIdentifier("ios-comments-end")
                        }
                    }
                    .listRowBackground(Color.clear)
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("Bangumi 吐槽箱")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .task(id: subject.id) {
                if comments.isEmpty {
                    await model.loadComments(subject.id)
                }
            }
        }
        .tint(Color.primary)
        .presentationDetents([.medium, .large])
    }
}
#endif
