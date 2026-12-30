import SwiftUI
import DokiCore
import DokiUI
import DokiAppCore

struct DiscoverView: View {
    @Bindable var model: AppModel
    @State private var carouselID: String?
    @State private var previewID: String?
    @State private var manualRevision = 0
    @State private var imageGeneration = 0
    @State private var showRandomBox = false
    @State private var randomBoxPick: DiscoveryRandomPick?
    @State private var randomBoxDetailID: String?
    @State private var showLayoutEditor = false
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    init(model: AppModel) {
        self.model = model
        _carouselID = State(initialValue: model.discoverHeroID)
        _previewID = State(initialValue: model.discoverShelfPreviewID)
    }

    private var carousel: [Subject] {
        let hero = model.discoverHeroSubjects
        if !hero.isEmpty { return hero }
        return Array(model.popularSubjects.prefix(8))
    }

    private var featured: Subject? {
        carousel.first { $0.id == carouselID } ?? carousel.first ?? model.seasonPicks.first
    }

    private var canRotate: Bool {
        model.wallIsActive(.discover) && !model.discoverBrowsingShelf && previewID == nil
            && !showRandomBox && !showLayoutEditor
            && scenePhase == .active && !reduceMotion && !voiceOver && carousel.count > 1
    }

    private var rotationKey: String { "\(canRotate)-\(manualRevision)-" + carousel.map(\.id).joined(separator: ",") }

    private var today: [Subject] {
        var seen = Set<String>()
        return (model.usesFixtures ? model.library.todayEntries.map(\.subject) : model.todayCatalog).filter { seen.insert($0.id).inserted }
    }

    private func sectionVisible(_ id: DiscoverySectionID) -> Bool {
        model.discoverySectionLayout.isVisible(id)
    }

    var body: some View {
        let navigationExpanded = model.navigationExpanded
        ZStack(alignment: .topLeading) {
            TVContentWall(
                sections: previewID == nil ? sections : sections.posterPreviewSections,
                active: model.discoverPath.isEmpty && model.playerRoute == nil && !navigationExpanded && !showRandomBox && !showLayoutEditor,
                focusID: model.discoverFocusID ?? "hero-primary",
                preview: previewID != nil,
                onFocus: focusChanged,
                onBoundary: { direction in
                    if previewID != nil && direction == .up { return }
                    let focused = model.discoverFocusID
                    let heroHasPlay = featured.map { model.externalPlayIntent(for: $0).isPlayable } ?? false
                    if focused == "hero-primary", direction == .left {
                        Task { await advance(manual: true, step: -1) }
                    } else if focused == "hero-primary", !heroHasPlay, direction == .right {
                        Task { await advance(manual: true, step: 1) }
                    } else if focused == "hero-detail", direction == .right {
                        Task { await advance(manual: true, step: 1) }
                    } else {
                        model.wallBoundary(direction)
                    }
                },
                onViewport: { model.discoverHeroVisible = $0 }
            )
            if let subject = previewID.flatMap({ model.subject(id: $0) }) {
                PosterPreviewStage(
                    subject: subject,
                    synopsis: model.displaySynopsis(for: subject),
                    isSynopsisLoading: model.isSynopsisResolving(for: subject),
                    stageIdentifier: "shelf-preview",
                    pick: model.discoverFocusID.flatMap { model.discoveryPick(for: $0) }
                )
                .transition(PosterPreviewMotion.transition)
                .allowsHitTesting(false)
            }
        }
        .ignoresSafeArea(.container, edges: .bottom)
        .toolbar(.hidden, for: .navigationBar)
        .onExitCommand(perform: previewID != nil && !model.navigationExpanded ? { setPreview(nil) } : nil)
        .onChange(of: featured?.id, initial: true) { _, id in model.discoverHeroID = id }
        .onChange(of: model.navigationExpanded) { _, _ in imageGeneration += 1 }
        .onChange(of: model.selectedTab) { _, _ in imageGeneration += 1 }
        .task { if model.usesFixtures { await model.refreshDiscoveryCuration() } }
        .task(id: model.popularSubjects.isEmpty) {
            guard !model.usesFixtures, !model.popularSubjects.isEmpty else { return }
            await model.refreshDiscoveryCuration()
        }
        .task(id: model.continueWatching.map(\.id)) { model.prepareContinueWatchingStills() }
        .task(id: [featured?.id ?? "", model.hubURLString, featured.map { model.wideArtworkTriggerKey(for: $0.id) } ?? ""]) {
            if let id = featured?.id {
                model.preheatHeroChapters(activeID: id, lineup: carousel)
                await model.prepareWideArtwork(id)
            }
        }
        .task(id: model.discoverFocusID) { await model.preheatDiscoveryNearFocus(model.discoverFocusID) }
        .task(id: [previewID ?? "", model.hubURLString, previewID.map { model.wideArtworkTriggerKey(for: $0) } ?? ""]) {
            if let previewID {
                async let preview: Void = model.preparePosterPreview(previewID)
                await model.prepareWideArtwork(previewID)
                await preview
            }
        }
        .task(id: "\(featured?.id ?? "")|\(model.tmdbLanguage)|\(model.serviceConfigurationRevision)") {
            guard let featured, model.needsChineseSynopsis(for: featured) else { return }
            await model.enrichSubjectMetadataIfNeeded(featured.id)
        }
        .task(id: "\(previewID ?? "")|\(model.tmdbLanguage)|\(model.serviceConfigurationRevision)") {
            guard let previewID,
                  let subject = model.subject(id: previewID),
                  model.needsChineseSynopsis(for: subject) else { return }
            await model.enrichSubjectMetadataIfNeeded(subject.id)
        }
        .task(id: rotationKey) {
            guard canRotate else { return }
            do {
                while !Task.isCancelled {
                    try await Task.sleep(for: .seconds(8))
                    try Task.checkCancellation()
                    guard canRotate else { return }
                    await advance(manual: false)
                }
            } catch { }
        }
        .sheet(isPresented: $showRandomBox, onDismiss: openRandomBoxDetail) {
            TVRandomBoxSheet(model: model, initialPick: randomBoxPick) { subject in
                randomBoxDetailID = subject.id
            }
        }
        .sheet(isPresented: $showLayoutEditor) {
            TVDiscoverLayoutSheet(model: model)
        }
    }

    private func openDetail(_ id: String) {
        var transaction = Transaction(); transaction.disablesAnimations = true
        withTransaction(transaction) { model.discoverPath.append(.subject(id)) }
    }

    private func openRandomBoxDetail() {
        guard let id = randomBoxDetailID else { return }
        randomBoxDetailID = nil
        model.transitionSourceID = nil
        openDetail(id)
    }

    private var heroActionItems: [TVWallItem] {
        let randomMenu = [
            TVWallCommand(title: "手气不错 · 随机看一部") {
                if let pick = model.pickDiscoveryRandomBox() {
                    model.transitionSourceID = nil
                    openDetail(pick.subject.id)
                }
            }
        ]
        if let subject = featured {
            let intent = model.externalPlayIntent(for: subject)
            if intent.isPlayable {
                let playTitle = intent.buttonTitle
                let playWidth = TVDesignTokens.measurePillWidth(
                    title: playTitle,
                    fontSize: 21,
                    hasSymbol: true,
                    extraPadding: 60,
                    minWidth: 176,
                    maxWidth: 320
                )
                let detailWidth = TVDesignTokens.measurePillWidth(
                    title: "查看详细",
                    fontSize: 21,
                    hasSymbol: true,
                    extraPadding: 56,
                    minWidth: 168,
                    maxWidth: 240
                )
                return [
                    TVWallItem(
                        id: "hero-primary",
                        label: playTitle,
                        menu: randomMenu,
                        revision: AnyHashable("play|\(subject.id)|\(playTitle)"),
                        width: playWidth,
                        content: { focused in AnyView(DokiPillLabel(title: playTitle, systemImage: "play.fill", focused: focused, fillsWidth: true)) },
                        select: { model.playSubjectExternally(subject) }
                    ),
                    TVWallItem(
                        id: "hero-detail",
                        label: "查看详细",
                        menu: randomMenu,
                        revision: AnyHashable("detail|\(subject.id)"),
                        width: detailWidth,
                        content: { focused in AnyView(DokiPillLabel(title: "查看详细", systemImage: "info.circle", focused: focused, fillsWidth: true)) },
                        select: {
                            model.transitionSourceID = nil
                            openDetail(subject.id)
                        }
                    )
                ]
            }
        }
        let fallbackWidth = TVDesignTokens.measurePillWidth(
            title: "查看详细",
            fontSize: 21,
            hasSymbol: true,
            extraPadding: 56,
            minWidth: 168,
            maxWidth: 240
        )
        return [
            TVWallItem(
                id: "hero-primary",
                label: "查看详细",
                menu: randomMenu,
                width: fallbackWidth,
                content: { focused in AnyView(DokiPillLabel(title: "查看详细", systemImage: "info.circle", focused: focused, fillsWidth: true)) },
                select: {
                    if let subject = featured {
                        model.transitionSourceID = nil
                        openDetail(subject.id)
                    }
                }
            )
        ]
    }

    private var sections: [TVWallSection] {
        var result = [
            TVWallSection(
                id: "hero",
                header: AnyView(heroText),
                headerHeight: 452,
                size: CGSize(width: 220, height: 64),
                gap: 18,
                spacing: 16,
                resetsColumnOnExit: true,
                items: heroActionItems
            )
        ]
        result.append(TVWallSection(id: "hero-dots", header: AnyView(dots), headerHeight: 48))

        if let error = model.catalogError {
            result.append(TVWallSection(id: "catalog-error", header: AnyView(Text(error).font(DokiType.caption).padding(30)), headerHeight: 90))
        }
        if let error = model.popularError {
            result.append(TVWallSection(id: "popular-error", header: AnyView(Text(error).font(DokiType.caption).padding(30)), headerHeight: 90))
        }
        let waitingForHero = model.isRefreshing
            || model.isResourceRefreshing(.popular)
            || model.isResourceRefreshing(.recommendations)
            || model.discoveryLoading
        if waitingForHero && model.seasonPicks.isEmpty && model.popularSubjects.isEmpty {
            result.append(TVWallSection(id: "loading", header: AnyView(ProgressView("正在读取番剧…")), headerHeight: 160))
        }

        if !model.continueWatching.isEmpty {
            let artWidth: CGFloat = 380
            let artHeight: CGFloat = 214
            result.append(
                TVWallSection(
                    id: "continue",
                    header: AnyView(DokiSectionHeader("继续观看")),
                    headerHeight: 70,
                    size: CGSize(width: artWidth, height: artHeight + ProfileContinueCard.captionHeight),
                    gap: 28,
                    items: model.continueWatching.map { item in
                        let remaining = item.remainingText.map { "，\($0)" } ?? ""
                        let label = "继续观看，\(item.subject.title)，\(item.episodeLine)\(remaining)"
                        return TVWallItem(
                            id: "continue-\(item.id)",
                            label: label,
                            menu: [
                                TVWallCommand(title: item.playTitle) { model.resume(item) },
                            ] + (item.isNextEpisode ? [] : [TVWallCommand(title: "从头播放") {
                                model.presentPlayer(for: item.subject, episode: item.episode, startAt: 0)
                            }]) + [
                                TVWallCommand(title: "标记本集已看") { model.markWatched(item.episode, watched: true) },
                                TVWallCommand(title: "查看详情") {
                                    model.transitionSourceID = nil
                                    model.discoverPath.append(.subject(item.subject.id))
                                },
                                TVWallCommand(title: "移出继续观看") { model.hideFromContinueWatching(item) },
                            ],
                            focusScale: 1.035,
                            content: { focused in
                                AnyView(ProfileContinueCard(
                                    item: item,
                                    stillURL: model.episodeStillURL(
                                        subjectID: item.subject.id,
                                        episodeID: item.episode.bgmEpisodeId
                                    ),
                                    focused: focused,
                                    width: artWidth,
                                    artHeight: artHeight
                                ))
                            },
                            select: { model.resume(item) }
                        )
                    }
                )
            )
        }

        if !model.usesFixtures || model.hasDiscoveryFixtures {
            result.append(contentsOf: curatedSections)
        } else {
            // Historical compact/dense fixtures remain for existing focus-wall geometry regressions.
            for start in stride(from: 0, to: model.seasonPicks.count, by: 8) {
                result.append(shelf(Array(model.seasonPicks.dropFirst(start).prefix(8)), id: "season-\(start)", prefix: "season", title: start == 0 ? "本季值得追" : nil))
            }
            if !today.isEmpty { result.append(shelf(today, id: "today", prefix: "today", title: "今日放送")) }
        }

        return result + [footerControlsSection]
    }

    private var curatedSections: [TVWallSection] {
        var result: [TVWallSection] = []

        // Layer 1: Schedule & Wish alerts
        if sectionVisible(.schedule) {
            let schedule = model.discoverSchedule
            if !schedule.items.isEmpty {
                result.append(
                    TVWallSection(
                        id: "discover-shelf-schedule",
                        header: sectionHeaderView(schedule.title, id: "schedule"),
                        headerHeight: 75,
                        size: TVScheduleCard.size,
                        items: schedule.items.map { item in
                            TVWallItem(
                                id: "discovery-schedule-\(item.subject.id)",
                                label: [
                                    item.subject.title,
                                    item.hasDistinctTimeBadge ? item.timeLabel : nil,
                                    item.statusLabel
                                ].compactMap { $0 }.joined(separator: "，"),
                                poster: true,
                                previewSubjectID: item.subject.id,
                                revision: AnyHashable(item),
                                content: { focused in AnyView(TVScheduleCard(item: item, focused: focused)) },
                                select: { handlePosterTap(item.subject, focusKey: "discovery-schedule-\(item.subject.id)") }
                            )
                        }
                    )
                )
            }
        }

        if sectionVisible(.wishAlerts) {
            let alerts = model.discoverWishAlerts
            if !alerts.isEmpty {
                result.append(
                    TVWallSection(
                        id: "discover-shelf-wish-alerts",
                        header: sectionHeaderView("想看清单有动静", id: "wish-alerts"),
                        headerHeight: 75,
                        items: alerts.map { alert in
                            TVWallItem.poster(alert.subject, prefix: "discovery-wish", detail: alert.badge, rating: alert.subject.rating) {
                                handlePosterTap(alert.subject, focusKey: "discovery-wish-\(alert.subject.id)")
                            }
                        }
                    )
                )
            }
        }

        // Layer 2: Honest TOP 10 (Netflix-style giant rank numerals) & 16:9 Dark Horses
        if sectionVisible(.popularTopTen) {
            let topTen = model.discoverPopularShelfSubjects
            if !topTen.isEmpty {
                result.append(
                    TVWallSection(
                        id: "discover-shelf-popular-top10",
                        header: sectionHeaderView("正在热播 TOP 10", id: "popular-top10"),
                        headerHeight: 75,
                        size: TVTopTenCard.size,
                        gap: 22,
                        items: topTen.enumerated().map { idx, subject in
                            let rank = idx + 1
                            return TVWallItem(
                                id: "discovery-top10-\(subject.id)",
                                label: "第 \(rank) 名，\(subject.title)",
                                poster: true,
                                previewSubjectID: subject.id,
                                revision: AnyHashable("top10|\(rank)|\(subject.id)|\(subject.title)|\(subject.preferredCardPosterURL?.absoluteString ?? "")|\(subject.rating ?? 0)"),
                                focusScale: 1.055,
                                width: TVTopTenCard.cardWidth(for: rank),
                                content: { focused in
                                    AnyView(TVTopTenCard(rank: rank, subject: subject, focused: focused))
                                },
                                select: {
                                    handlePosterTap(subject, focusKey: "discovery-top10-\(subject.id)")
                                }
                            )
                        }
                    )
                )
            }
        }

        if sectionVisible(.darkHorses) {
            let horses = model.discoverDarkHorses
            if !horses.isEmpty {
                var section = TVWallSection(
                    id: "discover-shelf-dark-horses",
                    header: sectionHeaderView("本周口碑黑马", id: "dark-horses"),
                    headerHeight: 75,
                    size: TVDarkHorseCard.size,
                    items: horses.map { subject in
                        let wideURL = model.wideArtworkState(for: subject).previewURL
                        return TVWallItem(
                            id: "discovery-darkhorse-\(subject.id)",
                            label: subject.title,
                            poster: true,
                            previewSubjectID: subject.id,
                            revision: AnyHashable("\(subject)|\(wideURL?.absoluteString ?? "")"),
                            focusScale: 1.05,
                            content: { focused in
                                AnyView(
                                    TVDarkHorseCard(subject: subject, model: model, focused: focused)
                                        .id(subject.id)
                                )
                            },
                            select: { handlePosterTap(subject, focusKey: "discovery-darkhorse-\(subject.id)") }
                        )
                    }
                )
                section.trailingAction = TVWallCommand(title: "查看全部") {
                    setPreview(nil)
                    model.discoverPath.append(.discoveryDarkHorses)
                }
                result.append(section)
            }
        }

        // Layer 3: Personal Shelves
        let visiblePersonal = model.discoverPersonalShelves.filter { shelf in
            switch shelf.kind {
            case .seedForYou, .seedForYouB: return sectionVisible(.personalSeeds)
            case .seasonTaste, .season: return sectionVisible(.seasonForYou)
            case .forYouHighRated, .completed: return sectionVisible(.bingeComplete)
            default: return true
            }
        }
        if !visiblePersonal.isEmpty {
            for row in visiblePersonal {
                let prefix = row.kind == .season ? "season" : "discovery-" + row.id
                let items = row.picks.compactMap { model.subject(id: $0.subjectID) ?? model.catalogSubjects[$0.subjectID] }
                var section = shelf(items, id: row.kind == .season ? "season-0" : row.id, prefix: prefix, title: row.title)
                if model.personalShelfHasMore(row.kind) {
                    section.trailingAction = TVWallCommand(title: "查看全部") {
                        setPreview(nil)
                        model.discoverPath.append(.discoveryShelf(row.id))
                    }
                }
                result.append(section)
            }
        }

        // Layer 4: Editorial Collections, Studios, Rankings, Genres, Creators
        if sectionVisible(.editorialCollections) {
            let collections = model.discoverEditorialCollections
            let covers = DiscoveryCuration.distinctCollectionCovers(for: collections.map(\.subjects))
            if !collections.isEmpty {
                var section = TVWallSection(
                    id: "discover-shelf-collections",
                    header: sectionHeaderView("Doki 策展特辑", id: "collections"),
                    headerHeight: 75,
                    size: TVEditorialCollectionCard.size,
                    spacing: 40,
                    items: collections.enumerated().map { index, entry in
                        TVWallItem(
                            id: "discovery-collection-\(entry.collection.id)",
                            label: entry.collection.title,
                            revision: AnyHashable([
                                entry.collection.id,
                                covers[index]?.id ?? "",
                                covers[index]?.preferredCardPosterURL?.absoluteString ?? "",
                                entry.subjects.prefix(4).map { "\($0.id)|\($0.preferredCardPosterURL?.absoluteString ?? "")" }.joined(separator: ",")
                            ]),
                            focusScale: 1.04,
                            content: { focused in
                                AnyView(TVEditorialCollectionCard(
                                    collection: entry.collection,
                                    subjects: entry.subjects,
                                    coverSubject: covers[index],
                                    focused: focused,
                                    model: model
                                ))
                            },
                            select: {
                                setPreview(nil)
                                model.discoverPath.append(.discoveryCollection(entry.collection.id))
                            }
                        )
                    }
                )
                section.trailingAction = TVWallCommand(title: "全部特辑") {
                    setPreview(nil)
                    model.discoverPath.append(.discoveryAllCollections)
                }
                result.append(section)
            }
        }

        if sectionVisible(.studios) {
            let studios = model.discoverStudios
            if !studios.isEmpty {
                result.append(
                    TVWallSection(
                        id: "discover-shelf-studios",
                        header: sectionHeaderView("名门动画厂牌", id: "studios"),
                        headerHeight: 75,
                        size: TVStudioBrandCard.size,
                        spacing: 36,
                        items: studios.map { entry in
                            TVWallItem(
                                id: "discovery-studio-\(entry.studio.id)",
                                label: "\(entry.studio.name)，\(entry.studio.tagline)",
                                revision: AnyHashable([
                                    entry.studio.id,
                                    entry.subjects.prefix(4).map { "\($0.id)|\($0.preferredCardPosterURL?.absoluteString ?? "")" }.joined(separator: ",")
                                ]),
                                focusScale: 1.04,
                                content: { focused in
                                    AnyView(TVStudioBrandCard(studio: entry.studio, subjects: entry.subjects, focused: focused))
                                },
                                select: {
                                    setPreview(nil)
                                    model.discoverPath.append(.discoveryStudio(entry.studio.id))
                                }
                            )
                        }
                    )
                )
            }
        }

        if sectionVisible(.rankings) {
            let rankings = model.discoverRankings
            if !rankings.isEmpty {
                result.append(
                    TVWallSection(
                        id: "discover-shelf-rankings",
                        header: sectionHeaderView("殿堂榜单", id: "rankings"),
                        headerHeight: 75,
                        size: TVRankingMosaicCard.size,
                        spacing: 36,
                        items: rankings.map { entry in
                            TVWallItem(
                                id: "discovery-ranking-\(entry.ranking.id)",
                                label: entry.ranking.title,
                                revision: AnyHashable([
                                    entry.ranking.id,
                                    entry.subjects.prefix(15).map { "\($0.id)|\($0.preferredCardPosterURL?.absoluteString ?? "")" }.joined(separator: ",")
                                ]),
                                focusScale: 1.04,
                                content: { focused in
                                    AnyView(TVRankingMosaicCard(ranking: entry.ranking, subjects: entry.subjects, focused: focused))
                                },
                                select: {
                                    setPreview(nil)
                                    model.discoverPath.append(.discoveryRanking(entry.ranking.id))
                                }
                            )
                        }
                    )
                )
            }
        }

        if sectionVisible(.genres) {
            let genres = model.discoverGenres
            if !genres.isEmpty {
                result.append(
                    TVWallSection(
                        id: "discover-shelf-genres",
                        header: sectionHeaderView("按题材与氛围探索", id: "genres"),
                        headerHeight: 75,
                        size: TVGenreFanCard.size,
                        spacing: 30,
                        items: genres.map { entry in
                            TVWallItem(
                                id: "discovery-genre-\(entry.genre.id)",
                                label: "\(entry.genre.title)，\(entry.genre.blurb)，进入标签专题",
                                revision: AnyHashable([entry.genre.id] + entry.posters.prefix(3).map(\.absoluteString)),
                                focusScale: 1.05,
                                content: { focused in
                                    AnyView(TVGenreFanCard(genre: entry.genre, posters: entry.posters, focused: focused))
                                },
                                select: {
                                    setPreview(nil)
                                    model.openTagSearch(entry.genre.tag)
                                }
                            )
                        }
                    )
                )
            }
        }

        if sectionVisible(.creators) {
            let creators = model.discoverCreators
            if !creators.isEmpty {
                result.append(
                    TVWallSection(
                        id: "discover-shelf-creators",
                        header: sectionHeaderView("焦点监督与声优", id: "creators"),
                        headerHeight: 75,
                        size: TVCreatorCircleCard.size,
                        spacing: 34,
                        items: creators.map { entry in
                            TVWallItem(
                                id: "discovery-creator-\(entry.creator.personID)",
                                label: "\(entry.creator.name)，\(entry.creator.role)",
                                revision: AnyHashable("\(entry.creator.personID)|\(entry.avatarURL?.absoluteString ?? "")"),
                                focusScale: 1.06,
                                content: { focused in
                                    AnyView(TVCreatorCircleCard(creator: entry.creator, avatarURL: entry.avatarURL, focused: focused))
                                },
                                select: {
                                    setPreview(nil)
                                    model.transitionSourceID = nil
                                    model.discoverPath.append(.credit(entry.creator.personID, false))
                                }
                            )
                        }
                    )
                )
            }
        }

        // Layer 5: Change Taste
        if sectionVisible(.changeTaste), let row = model.discoverChangeTasteShelf {
            let items = row.picks.compactMap { model.subject(id: $0.subjectID) ?? model.catalogSubjects[$0.subjectID] }
            if !items.isEmpty {
                var section = shelf(items, id: row.id, prefix: "discovery-" + row.id, title: row.title)
                if model.personalShelfHasMore(row.kind) {
                    section.trailingAction = TVWallCommand(title: "查看全部") {
                        setPreview(nil)
                        model.discoverPath.append(.discoveryShelf(row.id))
                    }
                }
                result.append(section)
            }
        }

        if !model.usesFixtures && model.curationLoading && model.discoverStudios.isEmpty && model.discoverCreators.isEmpty && (sectionVisible(.studios) || sectionVisible(.creators)) {
            result.append(TVWallSection(
                id: "discover-curation-loading",
                header: AnyView(
                    HStack(spacing: 12) {
                        ProgressView()
                            .tint(DokiTheme.accent)
                        Text("正在加载更多策展栏目…")
                            .font(.system(size: 22, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                    .accessibilityIdentifier("discover-curation-loading")
                ),
                headerHeight: 90
            ))
        }

        if let error = model.discoveryError {
            result.append(TVWallSection(id: "discovery-error", header: AnyView(Text(error).font(DokiType.caption).padding(30)), headerHeight: 90))
        }

        return result
    }

    private var footerControlsSection: TVWallSection {
        TVWallSection(
            id: "discover-random-row",
            headerHeight: 16,
            size: CGSize(width: 280, height: 64),
            spacing: 32,
            items: [
                TVWallItem(
                    id: "discover-random",
                    label: "手气不错，随机挑选一部推荐动画",
                    focusScale: 1,
                    width: 280,
                    content: { focused in
                        AnyView(DokiPillLabel(
                            title: "手气不错 · 随机推荐",
                            systemImage: "dice.fill",
                            focused: focused
                        ))
                    },
                    select: {
                        randomBoxPick = model.pickDiscoveryRandomBox()
                        showRandomBox = true
                    }
                ),
                TVWallItem(
                    id: "discover-edit-layout",
                    label: "自定义首页栏目",
                    focusScale: 1,
                    width: 260,
                    content: { focused in
                        AnyView(DokiPillLabel(
                            title: "自定义首页栏目",
                            systemImage: "slider.horizontal.3",
                            focused: focused
                        ))
                    },
                    select: {
                        showLayoutEditor = true
                    }
                )
            ]
        )
    }

    private func handlePosterTap(_ subject: Subject, focusKey: String) {
        if previewID == nil {
            setPreview(subject.id)
        } else {
            model.discoverFocusID = focusKey
            model.transitionSourceID = nil
            openDetail(subject.id)
        }
    }

    private func sectionHeaderView(_ title: String, id: String) -> AnyView {
        AnyView(
            Text(title)
                .font(DokiType.sectionTitle)
                .accessibilityIdentifier("discovery-header-\(id)")
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 64)
        )
    }

    private func shelf(_ subjects: [Subject], id: String, prefix: String, title: String?) -> TVWallSection {
        TVWallSection(
            id: "discover-shelf-\(id)",
            header: title.map { sectionHeaderView($0, id: id) },
            headerHeight: title == nil ? 0 : 75,
            items: subjects.map { subject in
                .poster(subject, prefix: prefix) {
                    handlePosterTap(subject, focusKey: "\(prefix)-\(subject.id)")
                }
            }
        )
    }

    private func isHeroFocusID(_ id: String?) -> Bool {
        id == "hero-primary" || id == "hero-detail"
    }

    private func focusChanged(_ id: String) {
        model.discoverFocusID = id
        model.discoverBrowsingShelf = !isHeroFocusID(id)
        if !model.usesFixtures, !model.curationLoading, (sectionVisible(.studios) || sectionVisible(.creators)),
           extendedCurationApproaches(id) {
            Task { await model.refreshDiscoveryCuration() }
        }
        if isHeroFocusID(id) {
            setPreview(nil)
        } else if previewID != nil, let subject = subject(for: id) {
            setPreview(subject.id)
        }
    }

    private func extendedCurationApproaches(_ id: String) -> Bool {
        ["discovery-collection-", "discovery-studio-", "discovery-ranking-", "discovery-genre-",
         "discovery-creator-", "discover-edit-layout", "discover-random"]
            .contains { id.hasPrefix($0) }
    }

    private func subject(for id: String) -> Subject? {
        if let pick = model.discoveryPick(for: id) { return model.subject(id: pick.subjectID) }
        for prefix in [
            "season-", "today-", "discovery-schedule-", "discovery-wish-",
            "discovery-top10-", "discovery-darkhorse-"
        ] where id.hasPrefix(prefix) {
            return model.subject(id: String(id.dropFirst(prefix.count)))
        }
        return nil
    }

    private func setPreview(_ id: String?) {
        withAnimation(PosterPreviewMotion.animation(reduced: reduceMotion)) {
            previewID = id
            model.discoverShelfPreviewID = id
            model.discoverShelfPreviewVisible = id != nil
            model.discoverShelfPreviewProgress = id == nil ? 0 : 1
        }
    }

    private var heroText: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let subject = featured {
                if model.usesFixtures { DemoNotice() }
                if let badge = model.discoverHeroBadge(for: subject.id) {
                    HStack(spacing: 8) {
                        Circle()
                            .fill(TVDesignTokens.accent(for: colorScheme))
                            .frame(width: 8, height: 8)
                        Text(badge)
                            .font(.system(size: 18, weight: .bold))
                            .foregroundStyle(.primary)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(TVDesignTokens.surface1(for: colorScheme), in: Capsule())
                    .overlay(Capsule().strokeBorder(TVDesignTokens.specularRim(for: colorScheme), lineWidth: 1))
                }
                DokiTitleArtwork(subject: subject, width: 580, height: 118, resolutionGraceMilliseconds: 0)
                    .shadow(color: colorScheme == .dark ? .black.opacity(0.45) : .clear, radius: 14, y: 6)
                HStack(spacing: 14) {
                    if let rating = subject.rating {
                        HStack(spacing: 6) {
                            Image(systemName: "star.fill")
                                .font(.system(size: 19, weight: .bold))
                                .foregroundStyle(TVDesignTokens.rating(for: colorScheme))
                            Text(String(format: "%.1f", rating))
                                .fontWeight(.bold)
                                .foregroundStyle(.primary)
                        }
                        .monospacedDigit()
                    }
                    if let watching = subject.statistics?.watching {
                        Text("·").foregroundStyle(.tertiary)
                        Label("\(watching.formatted()) 人在追", systemImage: "person.2.fill")
                            .accessibilityIdentifier("hero-watching")
                    }
                    if subject.totalEpisodes > 0 {
                        Text("·").foregroundStyle(.tertiary)
                        Text("全 \(subject.totalEpisodes) 话")
                    }
                    let dateStr = subject.airDate ?? (subject.year > 0 ? String(subject.year) : "")
                    if !dateStr.isEmpty {
                        Text("·").foregroundStyle(.tertiary)
                        Text(dateStr).monospacedDigit()
                    }
                }
                .font(.system(size: 22, weight: .medium))
                .foregroundStyle(.secondary)
                Group {
                    if model.isSynopsisResolving(for: subject) {
                        DokiSynopsisSkeleton()
                            .frame(width: 420, alignment: .leading)
                            .transition(.opacity)
                    } else {
                        let synopsis = model.displaySynopsis(for: subject)
                        let fallback = subject.synopsis == "暂无简介" ? subject.originalTitle : subject.synopsis
                        Text(synopsis.isEmpty ? fallback : synopsis)
                            .font(.system(size: 24, weight: .regular))
                            .foregroundStyle(.primary.opacity(colorScheme == .dark ? 0.86 : 0.80))
                            .lineSpacing(7)
                            .lineLimit(3)
                            .frame(width: 680, alignment: .leading)
                            .transition(.opacity)
                    }
                }
                .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: model.isSynopsisResolving(for: subject))
            } else { Text("Doki").font(.system(size: 58, weight: .bold)) }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 64)
        .padding(.top, 108)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var dots: some View {
        HStack {
            Spacer(minLength: 0)
            HStack(spacing: 8) {
                ForEach(carousel) { item in
                    Capsule()
                        .fill(
                            item.id == featured?.id
                                ? (colorScheme == .dark ? Color.white : Color(dokiHex: "1D1D1F"))
                                : Color.primary.opacity(0.26)
                        )
                        .frame(width: item.id == featured?.id ? 26 : 8, height: 7)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(TVDesignTokens.surface1(for: colorScheme), in: Capsule())
            .overlay(Capsule().strokeBorder(TVDesignTokens.specularRim(for: colorScheme), lineWidth: 1))
        }
        .padding(.horizontal, 64)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        .accessibilityElement(children: .ignore).accessibilityLabel("番剧轮播").accessibilityIdentifier("hero-page")
        .accessibilityValue("第 \((carousel.firstIndex { $0.id == featured?.id } ?? 0) + 1) 部，共 \(carousel.count) 部")
    }

    private func advance(manual: Bool, step: Int = 1) async {
        guard !carousel.isEmpty else { return }
        imageGeneration += 1
        let generation = imageGeneration
        let index = carousel.firstIndex { $0.id == featured?.id } ?? 0
        if manual {
            guard model.wallIsActive(.discover), !model.discoverBrowsingShelf else { return }
            showCarouselItem(carousel[(index + step + carousel.count) % carousel.count], direction: step)
            manualRevision += 1
            return
        }
        for distance in 1..<carousel.count {
            let next = carousel[(index + distance + carousel.count) % carousel.count]
            await model.prepareWideArtwork(next.id)
            if let current = model.subject(id: next.id),
               let url = model.wideArtworkState(for: current).previewURL {
                do { try await DokiArtworkView.prefetch(url) } catch { continue }
            }
            guard generation == imageGeneration, !Task.isCancelled, model.wallIsActive(.discover), !model.discoverBrowsingShelf else { return }
            showCarouselItem(next, direction: distance)
            return
        }
    }

    private func showCarouselItem(_ subject: Subject, direction: Int) {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.35)) {
            model.discoverHeroDirection = direction < 0 ? -1 : 1
            carouselID = subject.id
        }
    }
}
