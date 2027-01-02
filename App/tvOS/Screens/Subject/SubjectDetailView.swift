import SwiftUI
import DokiCore
import DokiUI
import DokiAI
import DokiAppCore

struct SubjectDetailView: View {
    @Bindable var model: AppModel
    let subjectID: String
    var shelf: SubjectShelfKind? = nil
    var initialFocusOverride: String? = nil
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    @State private var focusedID: String?
    @State private var coverVisible = true
    @State private var selectedEpisodeID: String?
    @State private var showMore = false
    @State private var showFollow = false
    @State private var showCollectionEditor = false
    @State private var showDanmakuMapping = false
    @State private var showArtworkPicker = false
    @State private var showPosterViewer = false
    @State private var reading: DetailReading?
    @State private var selectedComment: CatalogComment?
    @State private var stillViewer: SubjectStillViewerSelection?
    private var subject: Subject? { model.subject(id: subjectID) }
    private var episodesState: SubjectEpisodesState { model.episodesState(for: subjectID) }
    private var episodes: [Episode] { episodesState.episodes }
    private var canPlay: Bool { !episodes.isEmpty || episodesState.isDegraded }
    private var watchAction: SubjectWatchAction { subject.map { model.subjectWatchAction(for: $0) } ?? .unavailable }
    private var showsPrimaryPlayControl: Bool {
        watchAction.episode != nil || watchAction == .completed || episodesState.isLoadingInitial || episodesState.isDegraded
    }
    private var initialFocus: String {
        if let initialFocusOverride { return initialFocusOverride }
        #if DEBUG
        // Explicit simulator check for the episode shelf's focus/scroll state.
        if let raw = ProcessInfo.processInfo.environment["DOKI_DETAIL_FOCUS_SORT"],
           let sort = Double(raw), let episode = episodes.first(where: { $0.sort == sort }) {
            return episode.id
        }
        #endif
        if shelf == .episodes, let target = watchAction.episode?.id ?? model.latestPosition(for: subjectID)?.episodeID,
           episodes.contains(where: { $0.id == target }) { return target }
        return shelf.flatMap { items(for: $0).first?.id }
            ?? (showsPrimaryPlayControl ? "detail-play" : "detail-follow")
    }
    private var targetEpisode: Episode? { episodes.first { $0.id == selectedEpisodeID } }
    /// DEBUG-only screenshot hook: keep requesting the first similar item until
    /// it exists, including after the fallback network request finishes.
    private var debugSectionFocusID: String? {
        #if DEBUG
        if ProcessInfo.processInfo.environment["DOKI_DETAIL_FOCUS_SECTION"] == "recommendations",
           let first = items(for: .recommendations).first {
            return first.id
        }
        #endif
        return nil
    }

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                if shelf == nil, let subject {
                    DokiDetailCoverArtwork(
                        subject: subject,
                        contentVisible: !coverVisible,
                        wideState: model.wideArtworkState(for: subject),
                        heroLoadFailed: model.isDetailHeroTransientlyFailed(subject.id)
                    )
                        .ignoresSafeArea()
                    // Subtle lower-edge cinema scrim behind the hero title & controls
                    // so copy stays razor-sharp without darkening the upper artwork.
                    LinearGradient(
                        stops: [
                            .init(color: .clear, location: 0.50),
                            .init(color: Color(dokiHex: "0B0C10").opacity(0.46), location: 0.78),
                            .init(color: Color(dokiHex: "0B0C10").opacity(0.76), location: 1.0)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
                    .opacity(coverVisible ? 1 : 0)
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.30), value: coverVisible)

                    // Content-state scrim: the frosted backdrop and its
                    // sharp→blur transition stay untouched; the banner itself
                    // stays bright at rest.
                    if colorScheme == .dark {
                        Color(dokiHex: "0B0C10").opacity(coverVisible ? 0 : 0.44)
                            .ignoresSafeArea()
                            .allowsHitTesting(false)
                            .animation(reduceMotion ? nil : .easeInOut(duration: 0.35), value: coverVisible)
                    }
                }
                TVContentWall(sections: wallSections(viewport: geometry.size), active: isActive,
                              focusID: debugSectionFocusID ?? focusedID ?? initialFocus, horizontalInset: 80,
                              onFocus: { id in
                                  focusedID = id
                                  if episodes.contains(where: { $0.id == id }) { selectedEpisodeID = id }
                                  if let shelf, let index = items(for: shelf).firstIndex(where: { $0.id == id }),
                                     index >= items(for: shelf).count - 12 { requestMore() }
                              }, onBoundary: { direction in if direction == .down { requestMore() } },
                              onViewport: { coverVisible = $0 })
            }
        }
        .ignoresSafeArea()
        .toolbar(.hidden, for: .navigationBar)
        .scrollClipDisabled()
        .sheet(isPresented: $showMore) {
            DokiActionPanel(title: "更多") {
                if let subject {
                    if !model.displaySynopsis(for: subject).isEmpty {
                        Button("完整简介") { showMore = false; reading = .synopsis }
                    }
                    if model.ai.isActiveProviderReady, !episodes.isEmpty {
                        let tuples = episodes.map { ep -> (id: String, title: String, synopsis: String?) in
                            let t = model.displayEpisodeTitle(for: ep, subjectID: subject.id)
                            let s = model.displayEpisodeSynopsis(for: ep, subjectID: subject.id)
                            return (id: ep.id, title: t, synopsis: s.isEmpty ? nil : s)
                        }
                        let epStatus = model.ai.seasonEpisodeTranslationStatus(subjectID: subject.id, episodes: tuples)
                        if epStatus.translatableCount > 0 {
                            Button(epStatus.cachedCount > 0
                                   ? (epStatus.showingTranslated ? "分集译文：切回原文" : "分集译文：显示中文")
                                   : "AI 翻译本季 \(epStatus.translatableCount) 集标题") {
                                showMore = false
                                if epStatus.cachedCount > 0 {
                                    model.ai.toggleSeasonEpisodeTranslations(episodes: tuples)
                                } else {
                                    let inputs = tuples.enumerated().map { idx, tuple in
                                        AITranslationEpisodeInput(
                                            id: tuple.id,
                                            numberLabel: model.episodeShortLabel(for: episodes[idx], in: subject),
                                            title: tuple.title,
                                            synopsis: tuple.synopsis
                                        )
                                    }
                                    Task {
                                        await model.ai.translateSeasonEpisodes(
                                            subjectID: subject.id,
                                            subjectTitle: subject.title,
                                            episodes: inputs,
                                            glossary: TVAITranslationHelper.glossary(
                                                for: subject,
                                                characters: model.characterCredits[subject.id] ?? []
                                            )
                                        )
                                    }
                                }
                            }
                        }
                    }
                    if subject.statistics != nil { Button("评分与资料") { showMore = false; reading = .rating } }
                    Button("典藏竖版封面") {
                        showMore = false
                        showPosterViewer = true
                    }
                    Button("我的评价") {
                        showMore = false
                        showCollectionEditor = true
                    }
                    if model.artworkResults[subjectID]?.candidates.isEmpty == false {
                        Button("修正图片关联") { showMore = false; showArtworkPicker = true }
                    }
                    if subject.isRealCatalog,
                       let url = model.bangumiSubjectWebURL(for: subject.bgmSubjectId) {
                        Link("在 Bangumi 查看条目", destination: url)
                    }
                    ForEach(Array(subject.genres.prefix(6).enumerated()), id: \.offset) { _, tag in
                        Button("按题材查找：\(tag)") {
                            showMore = false
                            model.openTagSearch(tag)
                        }
                    }
                }
            }
        }
        .sheet(isPresented: $showFollow) {
            if let subject {
                DokiActionPanel(title: "追番状态", message: model.accountStatus?.binding == nil ? "保存在本机" : "先保存到本机，再同步到 Bangumi") {
                    TVSubjectFollowChoices(model: model, subject: subject) { showFollow = false }
                }
            }
        }
        .sheet(isPresented: $showCollectionEditor) {
            if let subject {
                DetailCollectionEditorSheet(model: model, subject: subject)
            }
        }
        .task(id: [subjectID, model.catalogReadIdentity, String(model.serviceConfigurationRevision), shelf?.rawValue ?? "detail"]) {
            if let shelf { await load(shelf, more: true) }
            else {
                await model.loadDetailPage(subjectID)
            }
        }
        .task(id: [subjectID, model.wideArtworkTriggerKey(for: subjectID)]) {
            guard shelf == nil else { return }
            await model.prepareWideArtwork(subjectID)
        }
        .onChange(of: model.loadingComments.contains(subjectID)) { _, loading in if !loading { prefetchIfNeeded() } }
        .onChange(of: model.loadingRelated) { _, _ in prefetchIfNeeded() }
        .sheet(isPresented: $showDanmakuMapping) {
            if let episode = targetEpisode { DanmakuMappingSheet(model: model, episode: episode) }
        }
        .sheet(isPresented: $showArtworkPicker) { artworkPicker.dokiFormPresentation() }
        .sheet(item: $reading) { item in
            if let subject {
                DetailReadingSheet(
                    subject: subject,
                    episode: targetEpisode,
                    content: item,
                    synopsisOverride: model.rawDisplaySynopsis(for: subject),
                    taglineOverride: model.displayTagline(for: subject),
                    episodeTitleOverride: targetEpisode.map { model.displayEpisodeTitle(for: $0, subjectID: subject.id) },
                    episodeSynopsisOverride: targetEpisode.map { model.displayEpisodeSynopsis(for: $0, subjectID: subject.id) },
                    airDateOverride: model.effectiveAirDateString(for: subject),
                    characters: model.characterCredits[subject.id] ?? [],
                    ai: model.ai
                )
            }
        }
        .task(id: "\(subjectID)|\(model.ai.autoTranslateForeignMetadata)|\(episodes.count)") {
            guard model.ai.autoTranslateForeignMetadata,
                  model.ai.isActiveProviderReady,
                  let subject else { return }
            let rawSyn = model.rawDisplaySynopsis(for: subject)
            let glossary = TVAITranslationHelper.glossary(
                for: subject,
                characters: model.characterCredits[subject.id] ?? []
            )
            if AITranslationLanguageDetector.needsTranslation(rawSyn),
               model.ai.cachedTranslation(entityType: .subjectSynopsis, entityID: subject.id, sourceText: rawSyn) == nil {
                await model.ai.translateMetadata(
                    entityType: .subjectSynopsis,
                    entityID: subject.id,
                    sourceText: rawSyn,
                    glossary: glossary
                )
            }
            if !episodes.isEmpty, !model.ai.hasAttemptedSeasonTranslation(subjectID: subject.id) {
                let tuples = episodes.map { ep -> (id: String, title: String, synopsis: String?) in
                    let t = model.rawDisplayEpisodeTitle(for: ep, subjectID: subject.id)
                    let s = model.rawDisplayEpisodeSynopsis(for: ep, subjectID: subject.id)
                    return (id: ep.id, title: t, synopsis: s.isEmpty ? nil : s)
                }
                let status = model.ai.seasonEpisodeTranslationStatus(subjectID: subject.id, episodes: tuples)
                if status.translatableCount > 0 && status.cachedCount < status.translatableCount {
                    let inputs = tuples.enumerated().map { idx, tuple in
                        AITranslationEpisodeInput(
                            id: tuple.id,
                            numberLabel: model.episodeShortLabel(for: episodes[idx], in: subject),
                            title: tuple.title,
                            synopsis: tuple.synopsis
                        )
                    }
                    await model.ai.translateSeasonEpisodes(
                        subjectID: subject.id,
                        subjectTitle: subject.title,
                        episodes: inputs,
                        glossary: glossary
                    )
                }
            }
        }
        .sheet(item: $selectedComment) { comment in SubjectCommentReadingSheet(comment: comment) }
        .fullScreenCover(item: $stillViewer) { selection in
            DetailStillViewer(model: model, selection: selection)
        }
        .fullScreenCover(isPresented: $showPosterViewer) {
            if let subject {
                DokiSubjectPosterViewer(subject: subject)
            }
        }
    }
    private var isActive: Bool {
        let route: AppRoute = shelf.map { .subjectShelf(subjectID, $0) } ?? .subject(subjectID)
        return model.selectedNavigationPath.last == route && model.playerRoute == nil
            && model.sourceSelection == nil && !showMore && !showFollow && !showCollectionEditor && !showDanmakuMapping && !showArtworkPicker && !showPosterViewer && reading == nil && selectedComment == nil && stillViewer == nil
    }

    private func wallSections(viewport: CGSize) -> [TVWallSection] {
        guard let subject else {
            return [TVWallSection(id: "missing", header: AnyView(DokiEmptyState(title: "暂时无法打开条目", message: "请返回后重新选择，资料会自动更新。", symbol: "questionmark.folder")), headerHeight: 400,
                size: CGSize(width: 250, height: 68), items: [])]
        }
        if let shelf {
            var content = makeSection(shelf, all: true)
            content.header = AnyView(Text(shelf.title).font(.system(size: 42, weight: .semibold))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                .padding(.horizontal, 80).padding(.bottom, 18))
            content.headerHeight = 146
            var sections = [content]
            if let error = error(for: shelf) {
                sections.append(TVWallSection(id: "subject-all-error", header: AnyView(Text(error).font(DokiType.caption).padding(28)), headerHeight: 90))
            } else if hasMore(shelf) || isLoading(shelf) {
                sections.append(TVWallSection(id: "subject-all-loading", header: AnyView(ProgressView().tint(DokiTheme.accent)
                    .frame(maxWidth: .infinity, maxHeight: .infinity).accessibilityIdentifier("subject-all-spinner")), headerHeight: 90))
            }
            return sections
        }
        var actions: [TVWallItem] = []
        let action = model.subjectWatchAction(for: subject)
        let epState = episodesState
        if let episode = action.episode {
            actions.append(detailControl("detail-play", title: action.title, symbol: "play.fill", width: 365) { play(episode) })
        } else if action == .completed {
            actions.append(detailControl("detail-play", title: action.title, symbol: "list.bullet", width: 365) {
                model.pushSubjectRoute(.subjectShelf(subjectID, .episodes))
            })
            if let sequel = model.directSequel(for: subject) {
                actions.append(detailControl("detail-next-season", title: "前往续篇", symbol: "arrow.right", width: 220) {
                    model.pushSubjectRoute(.subject(sequel.id))
                })
            }
        } else if epState.isLoadingInitial {
            actions.append(detailControl("detail-play", title: "加载分集…", symbol: "hourglass", width: 260) { })
        } else if case let .degradedSourceDirect(provisional, _) = epState {
            if let first = provisional.first {
                actions.append(detailControl("detail-play", title: "播放第 \(first.sort.formatted()) 话", symbol: "play.fill", width: 365) {
                    play(first)
                })
            } else {
                actions.append(detailControl("detail-play", title: "搜源选集播放", symbol: "antenna.radiowaves.left.and.right", width: 340) {
                    model.openEmergencySourceSearch(for: subject)
                })
            }
        }
        actions.append(detailControl("detail-follow", title: model.followOverrides[subjectID] != nil || model.accountCollectionIDs.contains(subjectID) || !subject.isRealCatalog ? subject.followState.title : "加入追番", symbol: "bookmark", width: 176) { showFollow = true })
        actions.append(detailControl("detail-more", title: "更多", symbol: "ellipsis", width: 144) { showMore = true })
        var result = [TVWallSection(id: "detail-hero",
            header: AnyView(heroHeader(subject: subject)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                .padding(.horizontal, 80).padding(.bottom, 26)), headerHeight: max(560, viewport.height - 156),
            size: CGSize(width: 300, height: 72), gap: 20, spacing: 88, items: actions)]
        let episodesComplete = items(for: .episodes)
        if !episodesComplete.isEmpty {
            result.append(makeSection(.episodes, all: false, precomputed: episodesComplete))
        }
        if let episodeError = error(for: .episodes) {
            result.append(TVWallSection(id: "detail-error-\(SubjectShelfKind.episodes.rawValue)", header: AnyView(Text(episodeError).font(DokiType.caption).padding(.horizontal, 80)), headerHeight: 60))
        }
        if !subject.genres.isEmpty {
            result.append(tagSection(for: subject))
        }

        let lowerState = model.detailLowerSectionsState(for: subjectID)
        if lowerState.showsLowerSections {
            for kind in SubjectShelfKind.allCases where kind != .episodes {
                let complete = items(for: kind)
                let count = complete.count
                if count > 0, kind != .series || count > 1 {
                    result.append(makeSection(kind, all: false, precomputed: complete))
                }
                if let error = error(for: kind) {
                    result.append(TVWallSection(id: "detail-error-\(kind.rawValue)", header: AnyView(Text(error).font(DokiType.caption).padding(.horizontal, 80)), headerHeight: 60))
                }
            }
            if lowerState.isLoadingMore {
                result.append(TVWallSection(
                    id: "detail-lower-loading-more",
                    header: AnyView(lowerLoadingHeader("正在继续加载其余关联资料…", identifier: "detail-lower-loading-more")),
                    headerHeight: 96
                ))
            }
        } else {
            result.append(TVWallSection(
                id: "detail-lower-loading",
                header: AnyView(lowerLoadingHeader("正在加载剧照、演职员与关联作品…", identifier: "detail-lower-loading")),
                headerHeight: 110
            ))
        }
        return result
    }

    private func lowerLoadingHeader(_ message: String, identifier: String) -> some View {
        HStack(spacing: 14) {
            ProgressView()
                .tint(DokiTheme.accent)
            Text(message)
                .font(.system(size: 24, weight: .medium))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(identifier)
    }

    private func tagSection(for subject: Subject) -> TVWallSection {
        let tags = Array(subject.genres.prefix(10))
        let tagItems = tags.map { tag -> TVWallItem in
            let width = min(280, max(144, CGFloat(tag.count) * 26 + 78))
            return TVWallItem(
                id: "detail-tag-\(tag)",
                label: "标签 \(tag)，浏览同类作品",
                revision: AnyHashable("detail-tag|\(tag)|\(reduceTransparency)"),
                focusScale: 1.05,
                width: width,
                content: { focused in
                    AnyView(
                        HStack(spacing: 6) {
                            Text("#")
                                .font(.system(size: 21, weight: .bold, design: .rounded))
                                .foregroundStyle(focused ? TVDesignTokens.focusText(for: colorScheme).opacity(0.70) : TVDesignTokens.accent(for: colorScheme))
                            Text(tag)
                                .font(.system(size: 22, weight: .semibold))
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .foregroundStyle(focused ? TVDesignTokens.focusText(for: colorScheme) : Color.primary)
                        .background {
                            if focused {
                                Capsule().fill(TVDesignTokens.focusFill(for: colorScheme))
                            } else if reduceTransparency {
                                Capsule().fill(TVDesignTokens.surface1(for: colorScheme, reduceTransparency: true))
                            } else {
                                Capsule().fill(.ultraThinMaterial)
                                Capsule().fill(TVDesignTokens.surface1(for: colorScheme))
                            }
                        }
                        .overlay {
                            if !focused {
                                Capsule().strokeBorder(TVDesignTokens.specularRim(for: colorScheme), lineWidth: 1)
                            }
                        }
                        .shadow(
                            color: TVDesignTokens.focusShadow(for: colorScheme, focused: focused),
                            radius: focused ? 16 : 6,
                            y: focused ? 6 : 2
                        )
                    )
                },
                select: {
                    model.openTagSearch(tag)
                }
            )
        }
        return TVWallSection(
            id: "subject-tags",
            header: AnyView(sectionHeading("题材与标签", detail: "按确定探索同类作品")),
            headerHeight: 74,
            size: CGSize(width: 180, height: 62),
            gap: 18,
            spacing: 38,
            focusTop: 180,
            items: tagItems
        )
    }

    private func makeSection(_ kind: SubjectShelfKind, all: Bool, precomputed: [TVWallItem]? = nil) -> TVWallSection {
        let complete = precomputed ?? items(for: kind)
        let visible = all || kind == .episodes ? complete : Array(complete.prefix(12))
        let supportsViewAll = kind != .stills || complete.count > 1
        let size: CGSize
        switch kind {
        case .episodes: size = DetailEpisodeCard.size
        case .stills: size = DetailStillCard.size
        case .characters, .staff: size = DetailCreditCard.size
        case .studios: size = TVDetailStudioCard.size
        case .comments: size = SubjectCommentCard.size
        case .series, .recommendations: size = CGSize(width: 230, height: 411)
        }
        var section = TVWallSection(id: "subject-\(kind.rawValue)", header: AnyView(sectionHeading(kind.title, detail: sectionDetail(kind), showsHoldHint: !all && kind != .episodes && !visible.isEmpty && supportsViewAll)), headerHeight: 80,
            size: size, gap: 28, spacing: 40, grid: all,
            focusTop: all ? nil : (kind == .recommendations ? 540 : 160), items: visible)
        if kind == .episodes, !all, let subject {
            section.header = AnyView(VStack(alignment: .leading, spacing: 0) {
                DetailAboutView(
                    subject: subject,
                    synopsis: model.displaySynopsis(for: subject),
                    tagline: model.displayTagline(for: subject),
                    airingLabel: {
                        // Only surface TMDB when Bangumi still looks “not on air”.
                        guard subject.updateState == .scheduled,
                              let kind = model.tmdbAiringKind(for: subjectID),
                              kind != .upcoming else { return nil }
                        return kind.title
                    }()
                ).frame(height: 280)
                sectionHeading(kind.title, detail: sectionDetail(kind)).frame(height: 80)
            })
            section.headerHeight = 360
            // Keep the read-only about block visible when the first episode
            // receives focus; only the rows are focus targets.
            section.focusTop = 400
        }
        if !all, kind != .episodes, !visible.isEmpty, supportsViewAll {
            section.trailingAction = TVWallCommand(title: "查看全部") {
                model.pushSubjectRoute(.subjectShelf(subjectID, kind))
            }
        }
        return section
    }
    private func sectionDetail(_ kind: SubjectShelfKind) -> String? {
        switch kind {
        case .episodes:
            let total = subject?.totalEpisodes ?? episodes.count
            let watched = episodes.filter { model.isWatched($0) }.count
            if total <= 0 { return watched > 0 ? "已看 \(watched) 话" : nil }
            return watched > 0 ? "全 \(total) 话 · 已看 \(watched) 话" : "全 \(total) 话"
        case .stills:
            let count = model.subjectStills(for: subjectID).count
            return count > 0 ? "共 \(count) 张" : nil
        default:
            return nil
        }
    }
    private func items(for kind: SubjectShelfKind) -> [TVWallItem] {
        switch kind {
        case .episodes:
            return episodes.map { episode in
                let still = model.episodeStillURL(subjectID: subjectID, episode: episode)
                let watched = model.isWatched(episode), fraction = model.fraction(for: episode)
                let displayTitle = model.displayEpisodeTitle(for: episode, subjectID: subjectID)
                let titleSuffix = displayTitle.isEmpty ? "" : " · \(displayTitle)"
                return TVWallItem(id: episode.id, label: "第 \(episode.sort.formatted()) 话\(titleSuffix)\(watched ? "，已看完" : "")", menu: [
                    TVWallCommand(title: "本集详情", action: { selectedEpisodeID = episode.id; reading = .episode }),
                    TVWallCommand(title: "匹配弹幕", action: { selectedEpisodeID = episode.id; showDanmakuMapping = true }),
                    TVWallCommand(title: watched ? "标记未看" : "标记已看", action: {
                        model.markWatched(episode, watched: !watched)
                        if !watched, let subject, subject.followState != .completed,
                           episodes.allSatisfy({ $0.id == episode.id || model.isWatched($0) }) {
                            model.showToast("全部正片已看完，可在收藏中标为「看过」")
                        }
                    }),
                    TVWallCommand(title: "此前全标已看", action: {
                        guard let subject else { return }
                        model.markEpisodesWatchedUpTo(episode, in: subject)
                    })
                ], revision: AnyHashable(DetailEpisodeRevision(episode: episode, displayTitle: displayTitle, stillURL: still, watched: watched, fraction: fraction)), focusScale: 1.045,
                content: { focused in AnyView(DetailEpisodeCard(episode: episode, stillURL: still, watched: watched, fraction: fraction, focused: focused, fixtureArtwork: fixtureStill(for: episode), titleOverride: displayTitle)) },
                select: { selectedEpisodeID = episode.id; play(episode) })
            }
        case .stills:
            let stills = model.subjectStills(for: subjectID)
            return stills.enumerated().map { index, still in
                TVWallItem(
                    id: "detail-still-\(still.id)",
                    label: "剧照 \(index + 1)，共 \(stills.count) 张",
                    revision: AnyHashable("\(still.id)|\(still.thumbURL.absoluteString)|\(model.usesFixtures)"),
                    focusScale: 1.035,
                    content: { focused in
                        AnyView(DetailStillCard(
                            still: still,
                            focused: focused,
                            fixtureAsset: model.usesFixtures ? still.fixtureAsset : nil
                        ))
                    },
                    select: {
                        stillViewer = SubjectStillViewerSelection(subjectID: subjectID, index: index)
                    }
                )
            }
        case .characters, .staff:
            let credits = kind == .characters ? model.characterCredits[subjectID] ?? [] : model.subjectPersonalStaff(for: subjectID)
            return credits.map { item in
                let imageURL = creditImageURL(item)
                return TVWallItem(
                    id: "\(kind.title)-\(item.id)",
                    label: item.name + " · " + item.subtitle,
                    isAction: true,
                    revision: AnyHashable("\(kind.rawValue)|\(item.id)|\(item.name)|\(item.subtitle)|\(imageURL?.absoluteString ?? "")"),
                    focusScale: 1.065,
                    content: { focused in AnyView(DetailCreditCard(credit: item, imageURL: imageURL, focused: focused)) },
                    select: { model.pushSubjectRoute(.credit(item.id, kind == .characters)) }
                )
            }
        case .studios:
            return model.subjectStudios(for: subjectID).map { studio in
                let route = model.studioRoute(for: studio)
                return TVWallItem(
                    id: "detail-studio-\(studio.id)",
                    label: "\(studio.displayName) · \(studio.roleLabel)",
                    isAction: true,
                    revision: AnyHashable("studio|\(studio.id)|\(studio.displayName)|\(studio.roleLabel)|\(studio.imageURL?.absoluteString ?? "")"),
                    focusScale: 1.055,
                    content: { focused in
                        AnyView(TVDetailStudioCard(studio: studio, accentHex: subject?.accentHex ?? "3B82F6", focused: focused))
                    },
                    select: {
                        if let route {
                            model.pushSubjectRoute(route)
                        }
                    }
                )
            }
        case .comments:
            return model.comments(for: subjectID).map { comment in
                let raw = comment.user.avatar?.medium ?? comment.user.avatar?.small
                let avatar = raw.flatMap { model.bangumiRoutePolicy.imageURL($0) }
                return TVWallItem(id: "detail-comment-\(comment.id)", label: "\(comment.authorName)：\(comment.comment)", revision: AnyHashable(comment),
                    content: { focused in AnyView(SubjectCommentCard(comment: comment, avatarURL: avatar, focused: focused)) }, select: { selectedComment = comment })
            }
        case .series:
            return model.series(for: subjectID).map { item in
                .poster(item, prefix: "detail-series") { model.pushSubjectRoute(.subject(item.id)) }
            }
        case .recommendations:
            return model.recommendations(for: subjectID).map { item in
                TVWallItem(id: "detail-recommendations-\(item.id)",
                           label: "\(item.title) · \(item.airDate?.prefix(4) ?? "")",
                           poster: true,
                           revision: AnyHashable("\(item.id)|\(item.title)|\(item.preferredCardPosterURL?.absoluteString ?? "")"),
                           focusScale: 1.06,
                           content: { focused in AnyView(DetailSimilarCard(subject: item, focused: focused)) },
                           select: { model.pushSubjectRoute(.subject(item.id)) })
            }
        }
    }
    private func hasMore(_ kind: SubjectShelfKind) -> Bool {
        switch kind {
        case .comments: model.subjectComments[subjectID]?.hasMore == true && (model.subjectComments[subjectID]?.offset ?? 0) <= 10000
        case .series: model.subjectSeries[subjectID]?.hasMore == true
        case .recommendations: model.subjectRecommendations[subjectID]?.hasMore == true
        default: false
        }
    }
    private func isLoading(_ kind: SubjectShelfKind) -> Bool {
        switch kind {
        case .comments: model.loadingComments.contains(subjectID)
        case .series, .recommendations: model.loadingRelated.contains("\(kind.rawValue):\(subjectID)")
        default: false
        }
    }
    private func error(for kind: SubjectShelfKind) -> String? {
        switch kind {
        case .episodes: model.detailErrors[subjectID]
        case .characters: model.creditErrors[subjectID]
        case .staff, .studios, .stills: nil
        case .comments: model.commentErrors[subjectID]
        case .series, .recommendations: model.relatedErrors["\(kind.rawValue):\(subjectID)"]
        }
    }
    private func load(_ kind: SubjectShelfKind, more: Bool) async {
        switch kind {
        case .comments: await model.loadComments(subjectID, more: more)
        case .series: await model.loadSeries(subjectID, more: more)
        case .recommendations: await model.loadRecommendations(subjectID, more: more)
        case .stills: await model.loadSubjectStills(subjectID)
        case .episodes, .characters, .staff, .studios: await model.loadDetailPage(subjectID)
        }
    }
    private func requestMore() {
        guard isActive else { return }
        if let shelf {
            guard (hasMore(shelf) || error(for: shelf) != nil), !isLoading(shelf) else { return }
            Task { await load(shelf, more: true) }
        }
        else {
            for kind in SubjectShelfKind.allCases where error(for: kind) != nil {
                Task { await load(kind, more: true) }
            }
        }
    }
    private func prefetchIfNeeded() {
        guard isActive, let shelf, hasMore(shelf), error(for: shelf) == nil, !isLoading(shelf) else { return }
        let values = items(for: shelf)
        if values.isEmpty || values.count < 24 || focusedID.flatMap({ id in values.firstIndex { $0.id == id } }).map({ $0 >= values.count - 12 }) == true { requestMore() }
    }
    private func play(_ episode: Episode) {
        guard let subject else { return }
        model.presentPlayer(for: subject, episode: episode)
    }
    private func fixtureStill(for episode: Episode) -> String? {
        #if DEBUG
        // Explicit, self-made demo assets exercise image geometry only; they
        // are never used as real catalog episode images.
        if model.usesFixtures && ProcessInfo.processInfo.arguments.contains("--demo-episode-stills") {
            return String(format: "backdrop-%02d", [1, 2, 3, 4, 5, 6][max(0, episode.number - 1) % 6])
        }
        #endif
        return nil
    }
    /// Hero actions share one focus language: frosted at rest, white with
    /// black type only while focused. The play action used to force white at
    /// rest, so it looked permanently focused (and knocked out when focus
    /// moved to 追番/更多). Its filled play glyph still marks it as primary.
    private func detailControl(_ id: String, title: String, symbol: String, width: CGFloat, action: @escaping () -> Void) -> TVWallItem {
        TVWallItem(id: id, label: title, revision: AnyHashable("\(id)|\(title)|\(symbol)|\(reduceTransparency)"), focusScale: 1.03, width: width, content: { focused in
            AnyView(HStack(spacing: 12) {
                Image(systemName: symbol).font(.system(size: 24, weight: .semibold))
                Text(title).font(.system(size: 23, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.82)
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
                .foregroundStyle(focused ? Color.black : Color.white)
                .background {
                    if focused {
                        Capsule().fill(.white)
                    } else if reduceTransparency {
                        Capsule().fill(Color.black.opacity(0.62))
                    } else {
                        Capsule().fill(.ultraThinMaterial)
                        Capsule().fill(.black.opacity(0.30))
                    }
                }
                .overlay {
                    if !focused {
                        Capsule().strokeBorder(
                            LinearGradient(
                                colors: [Color.white.opacity(0.32), Color.white.opacity(0.10)],
                                startPoint: .top,
                                endPoint: .bottom
                            ),
                            lineWidth: 1
                        )
                    }
                }
                .shadow(color: .black.opacity(focused ? 0.45 : 0.22), radius: focused ? 20 : 10, y: focused ? 8 : 4))
        }, select: action)
    }
    private func sectionHeading(_ title: String, detail: String? = nil, showsHoldHint: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 18) {
            Text(title).font(DokiType.sectionTitle)
            if let detail { Text(detail).font(DokiType.caption).foregroundStyle(.secondary) }
            Spacer(minLength: 24)
            if showsHoldHint {
                HStack(spacing: 7) {
                    Text("按住")
                    Image(systemName: "arrow.right").font(.system(size: 14, weight: .semibold))
                    Text("查看全部")
                }
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(.secondary)
                .accessibilityLabel("按住右键查看全部")
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading).padding(.horizontal, 80)
    }
    private func heroHeader(subject: Subject) -> some View {
        let myRate = model.accountCollectionRates[subject.id] ?? 0
        let airingNote: String? = {
            guard subject.updateState == .scheduled,
                  let kind = model.tmdbAiringKind(for: subject.id),
                  kind != .upcoming else { return nil }
            return kind.title
        }()

        return VStack(alignment: .leading, spacing: 18) {
            DokiTitleArtwork(subject: subject, width: 640, height: 180)
                .shadow(color: .black.opacity(0.55), radius: 22, y: 10)
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    if let season = subject.seasonBadge { seasonBadge(season) }
                    DokiCinemaMetadataRow(
                        subject: subject,
                        scale: .tv,
                        maxGenres: 3,
                        preferFullAirDate: false,
                        showOngoingFallback: true
                    ) {
                        if let airingNote {
                            Rectangle()
                                .fill(Color.white.opacity(0.28))
                                .frame(width: 1, height: 15)
                            Text(airingNote)
                                .font(.system(size: 19, weight: .semibold))
                                .foregroundStyle(TVDesignTokens.accent(for: .dark))
                        }
                    }
                    if case .upcoming = watchAction { seasonBadge(watchAction.title) }
                }
                DokiDetailReputationStrip(
                    subject: subject,
                    badgeTint: TVDesignTokens.accent(for: .dark),
                    myRate: myRate,
                    scale: .tv
                )
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("detail-meta-pill")
        }
        .environment(\.colorScheme, .dark)
    }
    private func seasonBadge(_ season: String) -> some View {
        Text(season)
            .font(.system(size: 18, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 14).padding(.vertical, 8)
            .background {
                if reduceTransparency { Capsule().fill(Color.black.opacity(0.62)) }
                else {
                    Capsule().fill(.ultraThinMaterial)
                    Capsule().fill(Color.black.opacity(0.24))
                }
            }
            .overlay(Capsule().strokeBorder(.white.opacity(0.22), lineWidth: 1))
            .accessibilityIdentifier("detail-season-badge")
    }
    private func metaPill(_ subject: Subject) -> some View {
        HStack(spacing: 12) {
            Text(heroMetaText(subject))
            if let rating = subject.rating {
                Circle().fill(Color.white.opacity(0.28)).frame(width: 4, height: 4)
                HStack(spacing: 6) {
                    Image(systemName: "star.fill").font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(TVDesignTokens.rating(for: .dark))
                    Text(String(format: "%.1f", rating)).fontWeight(.bold).foregroundStyle(.white)
                }
                .monospacedDigit()
            }
        }
        .font(.system(size: 21, weight: .medium))
        .foregroundStyle(.white.opacity(0.9))
        .padding(.horizontal, 18).padding(.vertical, 10)
        .background {
            if reduceTransparency { Capsule().fill(Color.black.opacity(0.62)) }
            else {
                Capsule().fill(.ultraThinMaterial)
                Capsule().fill(Color.black.opacity(0.26))
            }
        }
        .overlay(Capsule().strokeBorder(.white.opacity(0.18), lineWidth: 1))
        .accessibilityIdentifier("detail-meta-pill")
    }
    private func heroMetaText(_ subject: Subject) -> String {
        var parts: [String?] = [
            subject.airDate.map { String($0.prefix(4)) } ?? (subject.year > 0 ? String(subject.year) : nil),
            subject.season,
            subject.totalEpisodes > 0 ? "全 \(subject.totalEpisodes) 话" : nil
        ]
        if subject.updateState == .scheduled,
           let kind = model.tmdbAiringKind(for: subject.id),
           kind != .upcoming {
            parts.append(kind.title)
        }
        return parts.compactMap { $0 }.joined(separator: " · ")
    }
    private func creditImageURL(_ item: CatalogCredit) -> URL? {
        guard let raw = item.imageURL?.absoluteString else { return nil }
        return model.bangumiRoutePolicy.imageURL(raw) ?? item.imageURL
    }
    private var artworkPicker: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    Text("选择 TMDB 关联").font(DokiType.sectionTitle)
                    ForEach(model.artworkResults[subjectID]?.candidates ?? [], id: \.identity) { candidate in
                        Button {
                            model.chooseArtwork(candidate, subjectID: subjectID); showArtworkPicker = false
                        } label: {
                            HStack(spacing: 24) {
                                if let path = candidate.backdropURL, let url = URL(string: path), url.scheme == "https", url.host == "image.tmdb.org" {
                                    DokiArtworkView(assetName: nil, title: candidate.title, accentHex: "8BB8C8", remoteURL: url).frame(width: 320, height: 180).clipShape(RoundedRectangle(cornerRadius: 12))
                                }
                                VStack(alignment: .leading, spacing: 8) {
                                    Text(candidate.title).font(DokiType.cardTitle)
                                    Text("\(candidate.originalTitle) · \(candidate.year) · \(candidate.mediaType.uppercased())").font(DokiType.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                            }
                            .padding(16)
                            .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        }
                        .buttonStyle(DokiContentButtonStyle())
                        .focusEffectDisabled()
                        .disabled(candidate.backdropURL == nil)
                    }
                }.padding(DokiTheme.pagePadding)
            }.background(DokiBackground())
        }
    }
}
