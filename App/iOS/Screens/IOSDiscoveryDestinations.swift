#if os(iOS)
import SwiftUI
import DokiCore
import DokiUI
import DokiAI
import DokiAppCore

struct IOSDiscoveryDestinationView: View {
    @Bindable var model: AppModel
    let destination: DiscoveryDestinationBrowseModel.Destination
    var zoomNamespace: Namespace.ID? = nil
    var zoomCoordinator: IOSZoomCoordinator? = nil

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiPureBlackDark) private var pureBlack
    @State private var browser: DiscoveryDestinationBrowseModel?

    var body: some View {
        ZStack(alignment: .top) {
            IOSPalette.background(for: scheme, pureBlack: pureBlack).ignoresSafeArea()
            IOSAmbientHeaderBackdrop(subject: browser?.displayedSubjects.first)

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let browser {
                        if !browser.subtitle.isEmpty {
                            Text(browser.subtitle)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }

                        if browser.displayedSubjects.isEmpty {
                            SharedBrowseStateView(
                                isLoading: browser.isLoading,
                                error: browser.error,
                                isEmpty: true,
                                emptyTitle: browser.hideFollowed ? "已隐藏全部已追作品" : "暂无作品",
                                emptySystemImage: "square.grid.2x2",
                                emptyDescription: browser.hideFollowed ? "取消“隐藏已追”筛选即可恢复完整列表。" : "内容会在后台自动更新，请稍后再看。",
                                retry: { Task { await browser.loadMore() } }
                            )
                        } else {
                            let rankMap = Dictionary(
                                browser.displayedSubjects.enumerated().map { ($0.element.id, "#\($0.offset + 1)") },
                                uniquingKeysWith: { first, _ in first }
                            )
                            IOSPosterGrid(
                                subjects: browser.displayedSubjects,
                                model: model,
                                ratingMeta: { subject in
                                    let tail = subject.year > 0 ? String(subject.year) : nil
                                    return (subject.rating, tail)
                                },
                                overlayBadge: browser.showsRankBadges ? { rankMap[$0.id] } : nil,
                                topTrailingDotColor: { subject in
                                    model.resolvedFollowState(for: subject.id) == .watching
                                        && (model.followOverrides[subject.id] != nil || model.accountCollectionIDs.contains(subject.id))
                                        ? IOSPalette.accent : nil
                                },
                                sourcePrefix: "dest-\(browser.title)",
                                zoomNamespace: zoomNamespace,
                                zoomCoordinator: zoomCoordinator,
                                hasMore: browser.hasMore,
                                showsLoadingSkeletonRow: browser.isLoading,
                                onNearEnd: {
                                    if let last = browser.displayedSubjects.last {
                                        browser.nearing(last.id, columns: IOSMetrics.gridColumns)
                                    }
                                }
                            )
                            if browser.isLoading {
                                ProgressView()
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 8)
                            } else if let error = browser.error {
                                HStack {
                                    Text(error).font(.caption).foregroundStyle(.secondary)
                                    Button("重试") { Task { await browser.loadMore() } }
                                        .buttonStyle(.bordered)
                                        .controlSize(.small)
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 8)
                            }
                        }
                    } else {
                        ProgressView("加载中…")
                            .frame(maxWidth: .infinity, minHeight: 240)
                    }
                }
                .padding(.horizontal, IOSMetrics.horizontalPadding)
                .padding(.top, 12)
                .padding(.bottom, 96)
            }
        }
        .navigationTitle(browser?.title ?? "精选列表")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbar {
            if let browser {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        if browser.showsSortMenu {
                            Menu("排序方式") {
                                ForEach(DiscoveryStudioSort.allCases) { sort in
                                    Button {
                                        Task { await browser.updateStudioSort(sort) }
                                    } label: {
                                        if browser.studioSort == sort {
                                            Label(sort.title, systemImage: "checkmark")
                                        } else {
                                            Text(sort.title)
                                        }
                                    }
                                }
                            }
                        }
                        Button {
                            browser.hideFollowed.toggle()
                        } label: {
                            if browser.hideFollowed {
                                Label("隐藏已追作品", systemImage: "checkmark")
                            } else {
                                Text("隐藏已追作品")
                            }
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .accessibilityIdentifier("destination-filter-menu")
                }
            }
        }
        .tint(Color.primary)
        .accessibilityIdentifier("discovery-destination-root")
        .task(id: destination) {
            let current: DiscoveryDestinationBrowseModel
            if let existing = browser, existing.destination == destination {
                current = existing
            } else {
                current = DiscoveryDestinationBrowseModel(app: model, destination: destination)
                browser = current
            }
            await current.loadInitialIfNeeded()
        }
    }
}

struct IOSDiscoveryAllCollectionsView: View {
    @Bindable var model: AppModel
    var zoomNamespace: Namespace.ID? = nil
    var zoomCoordinator: IOSZoomCoordinator? = nil

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dokiPureBlackDark) private var pureBlack

    private let collections = DiscoveryCuration.allCollections()

    private var collectionRows: [(collection: DiscoveryEditorialCollection, subjects: [Subject])] {
        collections.map { collection in
            let ids = model.curatedCollectionItems[collection.id] ?? []
            let subjects = ids.compactMap { model.subject(id: $0) ?? model.catalogSubjects[$0] }
            return (collection, subjects)
        }
    }

    var body: some View {
        ZStack(alignment: .top) {
            IOSPalette.background(for: scheme, pureBlack: pureBlack).ignoresSafeArea()

            let rows = collectionRows
            let covers = DiscoveryCuration.distinctCollectionCovers(for: rows.map(\.subjects))
            ScrollView {
                LazyVStack(spacing: 16) {
                    ForEach(Array(rows.enumerated()), id: \.element.collection.id) { index, row in
                        IOSEditorialCollectionCard(
                            collection: row.collection,
                            subjects: row.subjects,
                            coverSubject: covers[index],
                            zoomNamespace: zoomNamespace,
                            zoomCoordinator: zoomCoordinator,
                            width: 360,
                            model: model
                        )
                    }
                }
                .padding(.horizontal, IOSMetrics.horizontalPadding)
                .padding(.top, 12)
                .padding(.bottom, 96)
            }
        }
        .navigationTitle("全部策展特辑")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .task { await model.loadCollectionPreviewsIfNeeded() }
        .accessibilityIdentifier("discovery-all-collections-root")
    }
}

@MainActor
@Observable
private final class IOSCreditScrollState {
    var showStickyTitle = false
    var showNavBarMaterial = false

    func update(offset: CGFloat) {
        let nextNav = offset > (showNavBarMaterial ? 150 : 172)
        if nextNav != showNavBarMaterial { showNavBarMaterial = nextNav }
        let nextSticky = offset > (showStickyTitle ? 245 : 268)
        if nextSticky != showStickyTitle { showStickyTitle = nextSticky }
    }
}

private struct IOSCreditTopScrollEdgeModifier: ViewModifier {
    let scrollState: IOSCreditScrollState

    func body(content: Content) -> some View {
        content
            .scrollEdgeEffectHidden(!scrollState.showNavBarMaterial, for: .top)
    }
}

private struct IOSCreditDarkStatusBarHost: UIViewControllerRepresentable {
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

private struct IOSCreditNavBarModifier: ViewModifier {
    let title: String
    let scrollState: IOSCreditScrollState

    func body(content: Content) -> some View {
        content
            .background(IOSCreditDarkStatusBarHost().allowsHitTesting(false))
            .navigationTitle(scrollState.showStickyTitle ? title : "")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.visible, for: .navigationBar)
            .toolbar(.hidden, for: .tabBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbarBackground(scrollState.showNavBarMaterial ? .visible : .hidden, for: .navigationBar)
    }
}

struct IOSCreditDetailView: View {
    @Bindable var model: AppModel
    let creditID: Int
    let character: Bool
    var zoomNamespace: Namespace.ID? = nil
    var zoomCoordinator: IOSZoomCoordinator? = nil
    private let skipAutoLoad: Bool
    private let overrideViewMode: CreditWorksViewMode?

    @AppStorage("doki.ios.credit.viewMode") private var storedViewMode = CreditWorksViewMode.timeline.rawValue
    @Environment(\.dokiPureBlackDark) private var pureBlack
    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @Environment(\.dokiOpenAIContext) private var openAIContext

    @State private var data: CreditDetailModel
    @State private var scrollState = IOSCreditScrollState()
    @State private var showBio = false
    @State private var showPortraitViewer = false
    @State private var extractor = IOSPosterColorExtractor.shared
    #if DEBUG
    @State private var didAutoOpenBio = false
    #endif

    init(
        model: AppModel,
        creditID: Int,
        character: Bool,
        zoomNamespace: Namespace.ID? = nil,
        zoomCoordinator: IOSZoomCoordinator? = nil,
        seededData: CreditDetailModel? = nil,
        overrideViewMode: CreditWorksViewMode? = nil
    ) {
        self._model = Bindable(model)
        self.creditID = creditID
        self.character = character
        self.zoomNamespace = zoomNamespace
        self.zoomCoordinator = zoomCoordinator
        self.skipAutoLoad = seededData != nil
        self.overrideViewMode = overrideViewMode
        self._data = State(initialValue: seededData ?? CreditDetailModel())
    }

    private var viewMode: CreditWorksViewMode {
        overrideViewMode ?? CreditWorksViewMode(rawValue: storedViewMode) ?? .timeline
    }

    private var profileTitle: String {
        if let name = data.detail?.name { return name }
        if character { return "角色详情" }
        return DiscoveryCuration.creators.first { $0.personID == creditID }?.name ?? "人物详情"
    }

    private var watchedCount: Int {
        data.watchedCount(model: model)
    }

    private var castEntries: [CharacterCastEntry] {
        if data.hasCastMetadata { return data.voiceActors }
        return data.actors.map { CharacterCastEntry(credit: $0) }
    }

    private var castNote: String? {
        guard data.hasCastMetadata, data.voiceActors.count > 1 else { return nil }
        return "同一角色的幼年、成年或不同配音版本可能由不同声优饰演。"
    }

    private var profileRoleLabel: String {
        if character { return "登场角色" }
        let careers = data.localizedCareers
        return careers.isEmpty ? "声优 · 制作人员" : careers.prefix(3).joined(separator: " · ")
    }

    private var profileAccent: Color {
        character ? IOSPalette.accent : Color(dokiHex: "7AA2FF")
    }

    private var profileFacts: [CatalogPersonDisplayFact] {
        data.displayFacts
    }

    private var themeAnchorSubject: Subject? {
        data.collageWorks.first ?? data.works.first
    }

    private var usesWideStillStage: Bool {
        DokiCreditStagePolicy.usesWideStillStage(workCount: data.works.count)
    }

    private var wideAnchorState: WideArtworkState? {
        guard usesWideStillStage, let anchor = themeAnchorSubject else { return nil }
        let resolved = model.subject(id: anchor.id) ?? anchor
        return model.wideArtworkState(for: resolved)
    }

    private var avatarURL: URL? {
        let rawImage = [data.detail?.images?.large, data.detail?.images?.medium, data.detail?.images?.small]
            .compactMap(CatalogSubject.approvedImage)
            .first?
            .absoluteString
        let creatorAvatarURL = model.curatedCreatorAvatars[creditID]
            ?? DiscoveryCuration.creators.first { $0.personID == creditID }?
                .defaultAvatarURL
                .flatMap { model.bangumiRoutePolicy.imageURL($0) ?? URL(string: $0) }
        return rawImage.flatMap { model.bangumiRoutePolicy.imageURL($0) ?? URL(string: $0) }
            ?? (character ? nil : creatorAvatarURL)
    }

    private var bangumiProfileURL: URL? {
        guard creditID > 0 else { return nil }
        return URL(string: "https://bgm.tv/\(character ? "character" : "person")/\(creditID)")
    }

    private var cinemaPalette: SubjectThemePalette {
        extractor.themePalette(for: themeAnchorSubject, scheme: .dark, pureBlack: pureBlack)
    }

    var body: some View {
        let palette = cinemaPalette
        let filteredWorks = data.filteredWorks(model: model)
        let timelineEntries = data.timelineEntries(model: model)

        GeometryReader { geo in
            let isLandscape = geo.size.width > geo.size.height
            let horizontalInset: CGFloat = isLandscape ? 24 : IOSMetrics.horizontalPadding
            let heroHeight: CGFloat = isLandscape ? 260 : 410
            let portraitTopPad: CGFloat = isLandscape ? 54 : 162

            ZStack(alignment: .top) {
                cinemaCanvas(palette: palette)

                ScrollView {
                    ZStack(alignment: .top) {
                        backdropStage(
                            heroHeight: heroHeight,
                            isLandscape: isLandscape,
                            meltColor: pureBlack ? .black : palette.heroMelt
                        )

                        VStack(alignment: .leading, spacing: 20) {
                            profileHeader(
                                palette: palette,
                                isLandscape: isLandscape,
                                portraitTopPad: portraitTopPad
                            )

                            if character && !castEntries.isEmpty {
                                voiceActorsSection(
                                    palette: palette,
                                    centeredSingle: !isLandscape && castEntries.count == 1
                                )
                            }

                            if let error = data.error {
                                SharedBrowseStateView(
                                    isLoading: false,
                                    error: error,
                                    isEmpty: data.works.isEmpty,
                                    emptyTitle: "加载失败",
                                    emptySystemImage: "wifi.exclamationmark",
                                    emptyDescription: error,
                                    retry: { Task { await data.load(model: model, id: creditID, character: character, force: true) } }
                                )
                            } else if data.loading && data.works.isEmpty {
                                ProgressView("正在加载作品…")
                                    .tint(.white)
                                    .foregroundStyle(.white.opacity(0.78))
                                    .frame(maxWidth: .infinity, minHeight: 200)
                            } else if !data.works.isEmpty {
                                worksSection(
                                    palette: palette,
                                    filteredWorks: filteredWorks,
                                    timelineEntries: timelineEntries
                                )
                            } else {
                                ContentUnavailableView("暂无关联动画作品", systemImage: "person.fill")
                                    .frame(maxWidth: .infinity, minHeight: 180)
                            }
                        }
                        .padding(.horizontal, horizontalInset)
                        .padding(.bottom, 112)
                    }
                }
                .ignoresSafeArea(edges: .top)
                .modifier(IOSCreditTopScrollEdgeModifier(scrollState: scrollState))
                .onScrollGeometryChange(for: Int.self) { scrollGeo in
                    let offset = scrollGeo.contentOffset.y + scrollGeo.contentInsets.top
                    if offset > 268 { return 3 }
                    if offset > 245 { return 2 }
                    if offset > 172 { return 1 }
                    if offset > 150 { return 0 }
                    return -1
                } action: { _, band in
                    let probeOffset: CGFloat = switch band {
                    case 3: 280
                    case 2: 255
                    case 1: 180
                    case 0: 160
                    default: 0
                    }
                    scrollState.update(offset: probeOffset)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if !data.works.isEmpty {
                    floatingFilterMenu(palette: palette, compact: isLandscape)
                        .padding(.trailing, isLandscape ? 20 : horizontalInset + 4)
                        .padding(.bottom, isLandscape ? 14 : 22)
                }
            }
        }
        .environment(\.colorScheme, .dark)
        .preferredColorScheme(.dark)
        .tint(.white)
        .modifier(IOSCreditNavBarModifier(title: profileTitle, scrollState: scrollState))
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                IOSAIToolbarButton(
                    persona: model.ai.activePersona,
                    isStreaming: model.ai.isStreaming,
                    accessibilityLabel: "问 \(model.ai.activePersona.name)",
                    accessibilityIdentifier: "ios-credit-open-ai"
                ) {
                    openAIContext?(
                        model.aiPageContext(
                            forCreditID: creditID,
                            isCharacter: character,
                            name: profileTitle,
                            workCount: data.works.count,
                            watchedCount: watchedCount
                        )
                    )
                }
            }
            .sharedBackgroundVisibility(.hidden)
        }
        .accessibilityIdentifier("credit-detail-root")
        .task(id: "\(creditID)-\(character)-\(model.catalogReadIdentity)") {
            guard !skipAutoLoad else { return }
            await data.load(model: model, id: creditID, character: character)
        }
        .task(id: "\(themeAnchorSubject?.id ?? "none")|\(usesWideStillStage)|\(model.wideArtworkTriggerKey(for: themeAnchorSubject?.id ?? ""))") {
            guard let anchor = themeAnchorSubject else { return }
            if usesWideStillStage && !model.usesFixtures {
                if model.subject(id: anchor.id) == nil {
                    model.catalogSubjects[anchor.id] = anchor
                }
                await model.prepareWideArtwork(anchor.id)
            }
            await extractor.primeIfNeeded(
                for: anchor,
                preferBackdrop: usesWideStillStage,
                wideURL: wideAnchorState?.previewURL,
                allowLegacyBackdrop: false
            )
        }
        #if DEBUG
        .task(id: "auto-open-bio-\(creditID)") {
            guard ProcessInfo.processInfo.arguments.contains("--demo-open-bio"), !didAutoOpenBio else { return }
            didAutoOpenBio = true
            try? await Task.sleep(for: .seconds(2))
            showBio = true
        }
        #endif
        .sheet(isPresented: $showBio) {
            IOSCreditBioSheet(
                ai: model.ai,
                creditID: creditID,
                character: character,
                name: profileTitle,
                originalName: data.detail?.name,
                avatarURL: model.usesFixtures ? nil : avatarURL,
                roleLabel: profileRoleLabel,
                accent: profileAccent,
                facts: profileFacts,
                paragraphs: data.summaryParagraphs,
                works: data.works,
                watchedCount: watchedCount,
                bangumiURL: bangumiProfileURL,
                themeSubject: themeAnchorSubject
            )
            .preferredColorScheme(.dark)
        }
        .sheet(isPresented: $showPortraitViewer) {
            DokiCreditPortraitViewer(
                title: profileTitle,
                roleLabel: profileRoleLabel,
                remoteURL: model.usesFixtures ? nil : avatarURL,
                themeSubject: themeAnchorSubject
            )
            .preferredColorScheme(.dark)
        }
    }

    @ViewBuilder
    private func backdropStage(
        heroHeight: CGFloat,
        isLandscape: Bool,
        meltColor: Color
    ) -> some View {
        Group {
            if usesWideStillStage, let anchor = themeAnchorSubject {
                IOSCreditWideStillStage(
                    subject: anchor,
                    wideState: wideAnchorState ?? .unavailable,
                    heroHeight: heroHeight,
                    activeMelt: meltColor,
                    fallbackWorks: data.collageWorks,
                    usesFixtures: model.usesFixtures
                )
            } else {
                DokiCreditCollageBackdrop(
                    works: data.collageWorks,
                    baseColor: meltColor,
                    style: isLandscape ? .wideFullBleedCentered : .fullBleedCentered,
                    usesFixtures: model.usesFixtures,
                    darkCanvas: true
                )
                .frame(height: heroHeight)
            }
        }
        .visualEffect { content, proxy in
            let minY = proxy.frame(in: .scrollView).minY
            let pull = reduceMotion ? 0 : max(0, min(minY, 140))
            let scale = heroHeight > 0 ? (1 + pull / heroHeight) : 1
            return content.scaleEffect(scale, anchor: .bottom)
        }
    }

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
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.45), value: palette)
    }

    private func profileHeader(
        palette: SubjectThemePalette,
        isLandscape: Bool,
        portraitTopPad: CGFloat
    ) -> some View {
        let summary = data.summaryParagraphs.prefix(2).joined(separator: " ")
        let portraitShape = RoundedRectangle(cornerRadius: 20, style: .continuous)

        return VStack(alignment: isLandscape ? .leading : .center, spacing: 14) {
            if isLandscape {
                HStack(alignment: .bottom, spacing: 18) {
                    portraitCard(shape: portraitShape, width: 100, height: 132, palette: palette)
                    identityBlock(palette: palette, centered: false)
                    Spacer(minLength: 0)
                }
                .padding(.top, portraitTopPad)
            } else {
                portraitCard(shape: portraitShape, width: 114, height: 150, palette: palette)
                    .padding(.top, portraitTopPad)

                identityBlock(palette: palette, centered: true)
            }

            if !profileFacts.isEmpty {
                profileFactsRow(centered: !isLandscape)
            }

            if !summary.isEmpty {
                let entityType: AITranslationEntityType = character ? .characterBio : .personBio
                let fullBioText = data.summaryParagraphs.joined(separator: "\n\n")
                let entityKeyID = "\(character ? "char" : "person")-\(creditID)"
                let glossary = AITranslationGlossaryBuilder.forCredit(
                    name: profileTitle,
                    originalName: data.detail?.name,
                    works: data.works
                )
                let displayedSummary: String = {
                    if model.ai.isShowingTranslatedMetadata(entityType: entityType, entityID: entityKeyID, sourceText: fullBioText),
                       let translated = model.ai.cachedTranslation(entityType: entityType, entityID: entityKeyID, sourceText: fullBioText) {
                        return translated.components(separatedBy: "\n\n").prefix(2).joined(separator: " ")
                    }
                    return summary
                }()

                VStack(alignment: .leading, spacing: 8) {
                    Button {
                        showBio = true
                    } label: {
                        Text(displayedSummary)
                            .font(.system(size: 14))
                            .lineSpacing(4.5)
                            .foregroundStyle(.white.opacity(0.84))
                            .lineLimit(3)
                            .multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.plain)

                    HStack(spacing: 10) {
                        Button {
                            showBio = true
                        } label: {
                            HStack(spacing: 4) {
                                Text("阅读完整档案")
                                Image(systemName: "chevron.right")
                                    .font(.caption2.weight(.bold))
                            }
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.badgeTint)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("credit-read-full-bio")

                        IOSAIMetadataTranslatePill(
                            ai: model.ai,
                            entityType: entityType,
                            entityID: entityKeyID,
                            sourceText: fullBioText,
                            glossary: glossary,
                            onDarkCinemaSurface: true,
                            compactLabel: "译档案",
                            inlineError: false
                        )
                    }

                    if !model.ai.isTranslatingMetadata(entityType: entityType, entityID: entityKeyID, sourceText: fullBioText),
                       let err = model.ai.translationError(entityType: entityType, entityID: entityKeyID, sourceText: fullBioText) {
                        IOSAIMetadataTranslationErrorRow(
                            ai: model.ai,
                            entityType: entityType,
                            entityID: entityKeyID,
                            sourceText: fullBioText,
                            glossary: glossary,
                            errorText: err,
                            onDarkCinemaSurface: true
                        )
                    }
                }
                .padding(.top, 2)
            }
        }
        .frame(maxWidth: .infinity, alignment: isLandscape ? .leading : .center)
        .accessibilityIdentifier("credit-profile-header")
    }

    private func portraitCard(
        shape: RoundedRectangle,
        width: CGFloat,
        height: CGFloat,
        palette: SubjectThemePalette
    ) -> some View {
        Button {
            showPortraitViewer = true
        } label: {
            ZStack {
                Circle()
                    .fill(
                        RadialGradient(
                            stops: [
                                .init(color: palette.badgeTint.opacity(0.24), location: 0.0),
                                .init(color: palette.heroMelt.opacity(0.30), location: 0.48),
                                .init(color: .clear, location: 1.0)
                            ],
                            center: .center,
                            startRadius: 18,
                            endRadius: width * 0.98
                        )
                    )
                    .frame(width: width * 1.9, height: width * 1.9)
                    .allowsHitTesting(false)

                ZStack {
                    // Solid elevated backing prevents the tilted collage behind from bleeding
                    // through placeholder busts or while high-res portraits load.
                    Color(dokiHex: "1C222D")
                    DokiPersonAvatarView(
                        title: profileTitle,
                        remoteURL: model.usesFixtures ? nil : avatarURL,
                        minimumShortEdge: 360,
                        pixelLimit: 540
                    )
                }
                .frame(width: width, height: height)
                .clipShape(shape)
                .overlay {
                    shape.strokeBorder(
                        DokiCinemaSurfaces.specularRimGradient(hovering: false),
                        lineWidth: 0.95
                    )
                }
                .shadow(color: .black.opacity(0.50), radius: 22, y: 10)
            }
            .frame(width: width, height: height)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(profileTitle) 肖像，点击赏析高清原图")
        .accessibilityIdentifier("credit-portrait-button")
    }

    private func profileFactsRow(centered: Bool) -> some View {
        let visibleFacts = Array(profileFacts.prefix(4))
        let row = HStack(spacing: 7) {
            ForEach(visibleFacts) { fact in
                HStack(spacing: 4) {
                    Text(fact.label)
                        .foregroundStyle(.white.opacity(0.52))
                    Text(fact.value)
                        .foregroundStyle(.white.opacity(0.90))
                        .fontWeight(.medium)
                }
                .font(.system(size: 11.5))
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 9.5)
                .padding(.vertical, 4)
                .background(
                    reduceTransparency ? Color(white: 0.16) : Color.white.opacity(0.08),
                    in: Capsule()
                )
                .overlay {
                    Capsule().strokeBorder(Color.white.opacity(0.12), lineWidth: 0.55)
                }
            }
        }

        return ViewThatFits(in: .horizontal) {
            row
                .frame(maxWidth: .infinity, alignment: centered ? .center : .leading)
            ScrollView(.horizontal, showsIndicators: false) {
                row
            }
            .scrollClipDisabled()
        }
        .accessibilityIdentifier("credit-profile-facts")
    }

    private func identityBlock(palette: SubjectThemePalette, centered: Bool) -> some View {
        VStack(alignment: centered ? .center : .leading, spacing: 6) {
            Text(profileTitle)
                .font(.system(size: 28, weight: .bold))
                .tracking(-0.3)
                .foregroundStyle(.white)
                .multilineTextAlignment(centered ? .center : .leading)
                .lineLimit(2)

            HStack(spacing: 6) {
                Text(profileRoleLabel)
                    .lineLimit(1)
                if !data.works.isEmpty {
                    Text("·")
                        .opacity(0.6)
                    Text("\(data.works.count) 部作品")
                        .monospacedDigit()
                }
                if watchedCount > 0 {
                    Text("·")
                        .opacity(0.6)
                    Text("看过 \(watchedCount) 部")
                        .foregroundStyle(palette.badgeTint)
                        .fontWeight(.semibold)
                        .monospacedDigit()
                }
            }
            .font(.system(size: 13.5, weight: .medium))
            .foregroundStyle(.white.opacity(0.76))
        }
    }

    private func voiceActorsSection(
        palette: SubjectThemePalette,
        centeredSingle: Bool
    ) -> some View {
        VStack(alignment: centeredSingle ? .center : .leading, spacing: 10) {
            HStack(spacing: 7) {
                Text("配音声优")
                    .font(centeredSingle ? .subheadline.weight(.bold) : .headline.weight(.bold))
                    .foregroundStyle(centeredSingle ? .white.opacity(0.76) : .white)
                Text("\(castEntries.count)")
                    .font(.caption2.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.62))
                    .padding(.horizontal, 6.5)
                    .padding(.vertical, 2)
                    .background(Color.white.opacity(0.10), in: Capsule())
            }
            .accessibilityAddTraits(.isHeader)

            if let castNote {
                Text(castNote)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.66))
                    .multilineTextAlignment(centeredSingle ? .center : .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if centeredSingle, let only = castEntries.first {
                voiceActorCard(entry: only, badgeTint: palette.badgeTint)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 10) {
                        ForEach(castEntries) { entry in
                            voiceActorCard(entry: entry, badgeTint: palette.badgeTint)
                        }
                    }
                }
                .scrollClipDisabled()
            }
        }
        .frame(maxWidth: .infinity, alignment: centeredSingle ? .center : .leading)
        .accessibilityIdentifier("credit-actors-rail")
    }

    private func voiceActorCard(entry: CharacterCastEntry, badgeTint: Color) -> some View {
        let actor = entry.credit
        let actorAvatarURL = actor.imageURL.flatMap {
            model.bangumiRoutePolicy.imageURL($0.absoluteString) ?? $0
        }
        let cardShape = RoundedRectangle(cornerRadius: 17, style: .continuous)
        return NavigationLink(value: AppRoute.credit(actor.id, false)) {
            HStack(spacing: 11) {
                ZStack {
                    Color(dokiHex: "1E2430")
                    DokiPersonAvatarView(
                        title: actor.name,
                        remoteURL: model.usesFixtures ? nil : actorAvatarURL,
                        minimumShortEdge: 220,
                        pixelLimit: 360
                    )
                }
                .frame(width: 46, height: 46)
                .clipShape(Circle())
                .overlay {
                    Circle().strokeBorder(badgeTint.opacity(0.32), lineWidth: 0.85)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(actor.name)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)

                    Text(entry.compactDetail.isEmpty ? "声优 · 人物资料" : entry.compactDetail)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.white.opacity(0.66))
                        .lineLimit(1)
                }

                Image(systemName: "chevron.right")
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundStyle(.white.opacity(0.46))
                    .padding(.leading, 2)
            }
            .padding(.leading, 10)
            .padding(.trailing, 14)
            .padding(.vertical, 8.5)
            .background(
                reduceTransparency ? Color(white: 0.16) : Color.white.opacity(0.095),
                in: cardShape
            )
            .overlay {
                cardShape.strokeBorder(
                    DokiCinemaSurfaces.specularRimGradient(hovering: false),
                    lineWidth: 0.7
                )
            }
            .shadow(color: .black.opacity(0.18), radius: 8, y: 3)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(actor.name)
        .accessibilityValue(entry.detail)
        .accessibilityIdentifier("credit-actor-\(actor.id)")
    }

    @ViewBuilder
    private func worksSection(
        palette: SubjectThemePalette,
        filteredWorks: [Subject],
        timelineEntries: [CreditTimelineEntry]
    ) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            if data.hasActiveFilters || data.sortMode != .newest || viewMode != .timeline {
                activeFilterBanner(palette: palette, shownCount: filteredWorks.count)
            }

            if filteredWorks.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "line.3.horizontal.decrease.circle")
                        .font(.system(size: 28))
                        .foregroundStyle(.white.opacity(0.5))
                    Text("当前筛选条件下没有作品")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.white.opacity(0.76))
                    Button("重置筛选") {
                        data.resetFilters()
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(Color.white, in: Capsule())
                    .buttonStyle(.plain)
                }
                .frame(maxWidth: .infinity, minHeight: 160)
            } else if viewMode == .timeline {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(timelineEntries.enumerated()), id: \.element.id) { index, entry in
                        let needsEnrichment = (entry.subject.airDate ?? "").isEmpty && entry.subject.year == 0
                        IOSCreditTimelineRow(
                            entry: entry,
                            isFirst: index == 0,
                            isLast: index == timelineEntries.count - 1,
                            model: model,
                            reduceTransparency: reduceTransparency,
                            badgeTint: palette.badgeTint,
                            sourcePrefix: "credit-\(creditID)",
                            zoomNamespace: zoomNamespace,
                            zoomCoordinator: zoomCoordinator
                        )
                        .task(id: needsEnrichment ? data.enrichmentTick : -1) {
                            if needsEnrichment {
                                data.enrichNextBatchIfNeeded(model: model)
                            }
                        }
                    }
                    if data.hasPendingEnrichment {
                        enrichmentFooter
                    }
                }
                .accessibilityIdentifier("credit-works-timeline")
            } else {
                LazyVStack(alignment: .leading, spacing: 12) {
                    Text(character ? "登场动画" : "参与动画作品")
                        .font(.headline.weight(.bold))
                        .foregroundStyle(.white)

                    IOSPosterGrid(
                        subjects: filteredWorks,
                        model: model,
                        subtitle: { subject in
                            let followTitle: String? = (model.followOverrides[subject.id] != nil || model.accountCollectionIDs.contains(subject.id))
                                ? model.resolvedFollowState(for: subject.id).title
                                : nil
                            return data.cardSubtitle(for: subject, followTitle: followTitle)
                        },
                        topTrailingDotColor: { subject in
                            model.resolvedFollowState(for: subject.id) == .watching
                                && (model.followOverrides[subject.id] != nil || model.accountCollectionIDs.contains(subject.id))
                                ? IOSPalette.accent : nil
                        },
                        sourcePrefix: "credit-\(creditID)",
                        zoomNamespace: zoomNamespace,
                        zoomCoordinator: zoomCoordinator,
                        enrichmentTick: data.enrichmentTick,
                        needsEnrichment: { subject in
                            (subject.airDate ?? "").isEmpty && subject.year == 0
                        },
                        onNeedsEnrichment: {
                            _ = data.enrichNextBatchIfNeeded(model: model)
                        }
                    )
                    if data.hasPendingEnrichment {
                        enrichmentFooter
                    }
                }
                .accessibilityIdentifier("credit-works-grid")
            }
        }
    }

    @ViewBuilder
    private var enrichmentFooter: some View {
        HStack(spacing: 8) {
            if data.isEnrichingMetadata {
                ProgressView()
                    .controlSize(.small)
                    .tint(.white)
                Text("正在补全更早作品的封面与年份…")
            } else {
                Image(systemName: "clock.arrow.circlepath")
                Text("继续下滑补全剩余 \(data.pendingEnrichmentCount) 部作品资料")
            }
        }
        .font(.caption.weight(.medium))
        .foregroundStyle(.white.opacity(0.72))
        .frame(maxWidth: .infinity)
        .padding(.vertical, 18)
        .task(id: data.enrichmentTick) {
            _ = data.enrichNextBatchIfNeeded(model: model)
        }
        .accessibilityIdentifier("credit-enrichment-footer")
    }

    private func activeFilterBanner(palette: SubjectThemePalette, shownCount: Int) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                filterPill(
                    title: "\(viewMode.title) · \(data.sortMode.title)",
                    active: false,
                    tint: palette.badgeTint
                )
                if let role = data.roleFilter {
                    Button {
                        data.roleFilter = nil
                    } label: {
                        filterPill(title: "\(role) ×", active: true, tint: palette.badgeTint)
                    }
                    .buttonStyle(.plain)
                }
                if data.watchedOnly {
                    Button {
                        data.watchedOnly = false
                    } label: {
                        filterPill(title: "在追 / 已看 ×", active: true, tint: palette.badgeTint)
                    }
                    .buttonStyle(.plain)
                }
                Text("\(shownCount) 部")
                    .font(.caption.weight(.medium).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.62))
            }
        }
        .scrollClipDisabled()
    }

    private func filterPill(title: String, active: Bool, tint: Color) -> some View {
        Text(title)
            .font(.caption.weight(.semibold))
            .foregroundStyle(active ? .white : .white.opacity(0.84))
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(
                active ? tint.opacity(0.32) : Color.white.opacity(0.11),
                in: Capsule()
            )
            .overlay {
                Capsule().strokeBorder(
                    active ? tint.opacity(0.55) : Color.white.opacity(0.16),
                    lineWidth: 0.6
                )
            }
    }

    private func floatingFilterMenu(palette: SubjectThemePalette, compact: Bool = false) -> some View {
        let buttonSide: CGFloat = compact ? 46 : 52
        return Menu {
            Section("展示方式") {
                ForEach(CreditWorksViewMode.allCases) { mode in
                    Button {
                        storedViewMode = mode.rawValue
                    } label: {
                        Label(mode.title, systemImage: viewMode == mode ? "checkmark" : mode.systemImage)
                    }
                }
            }

            Section("排序") {
                ForEach(CreditWorksSort.allCases) { sort in
                    Button {
                        data.sortMode = sort
                    } label: {
                        if data.sortMode == sort {
                            Label(sort.title, systemImage: "checkmark")
                        } else {
                            Text(sort.title)
                        }
                    }
                }
            }

            Section("筛选") {
                if watchedCount > 0 || data.watchedOnly {
                    Button {
                        data.watchedOnly.toggle()
                    } label: {
                        Label(
                            "仅看在追 / 已看",
                            systemImage: data.watchedOnly ? "checkmark.circle.fill" : "eye"
                        )
                    }
                }

                if !data.availableRoleFilters.isEmpty {
                    Menu("按职务筛选") {
                        Button {
                            data.roleFilter = nil
                        } label: {
                            if data.roleFilter == nil {
                                Label("全部职务", systemImage: "checkmark")
                            } else {
                                Text("全部职务")
                            }
                        }
                        ForEach(data.availableRoleFilters, id: \.self) { bucket in
                            Button {
                                data.roleFilter = bucket
                            } label: {
                                if data.roleFilter == bucket {
                                    Label(bucket, systemImage: "checkmark")
                                } else {
                                    Text(bucket)
                                }
                            }
                        }
                    }
                }

                if data.hasActiveFilters {
                    Button(role: .destructive) {
                        data.resetFilters()
                    } label: {
                        Label("重置筛选", systemImage: "arrow.counterclockwise")
                    }
                }
            }
        } label: {
            ZStack(alignment: .topTrailing) {
                Image(systemName: "line.3.horizontal.decrease")
                    .font(.system(size: compact ? 17 : 19, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: buttonSide, height: buttonSide)
                    .modifier(IOSCreditFloatingGlassCircle(reduceTransparency: reduceTransparency))

                if data.hasActiveFilters || data.sortMode != .newest || viewMode != .timeline {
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
        .accessibilityLabel("排序与筛选作品")
        .accessibilityIdentifier("credit-filter-menu")
    }
}

private struct IOSCreditFloatingGlassCircle: ViewModifier {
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

private struct IOSCreditTimelineRow: View {
    let entry: CreditTimelineEntry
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
            // Left year & month column
            VStack(alignment: .leading, spacing: 2) {
                if entry.showYearLabel {
                    Text(entry.dateParts.yearLabel)
                        .font(.system(size: 15.5, weight: .bold).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.95))
                        .lineLimit(1)
                }
                if let month = entry.dateParts.monthLabel {
                    Text(month)
                        .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.60))
                        .lineLimit(1)
                }
            }
            .frame(width: 46, alignment: .leading)
            .padding(.top, 4)

            // Center vertical timeline axis + node dot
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

            // Right translucent glass work card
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
                    reduceTransparency ? Color(white: 0.14) : Color.white.opacity(0.09),
                    in: cardShape
                )
                .overlay {
                    cardShape.strokeBorder(
                        DokiCinemaSurfaces.specularRimGradient(hovering: false),
                        lineWidth: 0.65
                    )
                }
                .shadow(color: .black.opacity(0.14), radius: 6, y: 2)
            }
            .buttonStyle(.plain)
            .simultaneousGesture(
                TapGesture().onEnded {
                    zoomCoordinator?.register(sourceID: "\(sourcePrefix)-\(entry.subject.id)", for: entry.subject.id)
                }
            )
            .padding(.bottom, 12)
        }
        .accessibilityIdentifier("credit-timeline-work-\(entry.subject.id)")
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

// MARK: - Few-Work Widescreen Still Bokeh Stage (iPhone)

private struct IOSCreditWideStillStage: View {
    let subject: Subject
    let wideState: WideArtworkState
    let heroHeight: CGFloat
    let activeMelt: Color
    let fallbackWorks: [Subject]
    let usesFixtures: Bool

    @Environment(\.dokiReduceMotion) private var reduceMotion
    @Environment(\.dokiReduceTransparency) private var reduceTransparency

    private var wideRemoteURL: URL? {
        guard !usesFixtures else { return nil }
        switch wideState {
        case .ready(let wide): return wide.fullURL
        case .mapFallback(let url): return url
        case .resolving, .unavailable: return nil
        }
    }

    private var hasWideBackdrop: Bool {
        if usesFixtures {
            return subject.backdropAsset.flatMap(PlatformImage.dokiNamed) != nil
        }
        return wideRemoteURL != nil || subject.backdropAsset.flatMap(PlatformImage.dokiNamed) != nil
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            if hasWideBackdrop {
                GeometryReader { geometry in
                    DokiArtworkView(
                        assetName: subject.backdropAsset,
                        title: subject.title,
                        accentHex: subject.accentHex,
                        contentMode: .fill,
                        remoteURL: wideRemoteURL,
                        retainWhileLoading: true,
                        pixelLimit: 1_800,
                        animateTransition: !reduceMotion
                    )
                    .frame(width: geometry.size.width, height: geometry.size.height, alignment: .center)
                    .clipped()
                }
                .frame(maxWidth: .infinity)
                .frame(height: heroHeight)

                // Subtle top scrim for status bar & navigation buttons
                LinearGradient(
                    colors: [Color.black.opacity(0.46), Color.black.opacity(0.14), .clear],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 104)
                .frame(maxHeight: .infinity, alignment: .top)

                // Progressive lower jewel-tone melt & portrait readability halo
                LinearGradient(
                    stops: [
                        .init(color: activeMelt.opacity(0.92), location: 0.00),
                        .init(color: activeMelt.opacity(0.54), location: 0.34),
                        .init(color: Color.black.opacity(0.14), location: 0.62),
                        .init(color: .clear, location: 0.84)
                    ],
                    startPoint: .bottom,
                    endPoint: .top
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                IOSCreditTriFrameFallbackBackdrop(
                    works: fallbackWorks.isEmpty ? [subject] : fallbackWorks,
                    heroHeight: heroHeight,
                    activeMelt: activeMelt,
                    usesFixtures: usesFixtures,
                    reduceTransparency: reduceTransparency
                )
            }
        }
        .mask {
            LinearGradient(
                stops: [
                    .init(color: .black, location: 0.00),
                    .init(color: .black, location: 0.56),
                    .init(color: .black.opacity(0.74), location: 0.74),
                    .init(color: .black.opacity(0.24), location: 0.89),
                    .init(color: .clear, location: 0.99),
                    .init(color: .clear, location: 1.00)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        .frame(maxWidth: .infinity)
        .frame(height: heroHeight)
        .clipped()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct IOSCreditTriFrameFallbackBackdrop: View {
    let works: [Subject]
    let heroHeight: CGFloat
    let activeMelt: Color
    let usesFixtures: Bool
    let reduceTransparency: Bool

    var body: some View {
        let primary = works.first
        let secondary = works.count > 1 ? works[1] : primary
        let tertiary = works.count > 2 ? works[2] : secondary

        ZStack {
            if let primary {
                DokiBlurredArtworkView(
                    assetName: primary.posterAsset,
                    title: primary.title,
                    accentHex: primary.accentHex,
                    remoteURL: usesFixtures ? nil : (primary.preferredHeroPosterURL ?? primary.preferredCardPosterURL),
                    pixelLimit: 180,
                    blurRadius: 42
                )
                .scaleEffect(1.22)
                .opacity(reduceTransparency ? 0.34 : 0.62)
            }

            HStack(spacing: 18) {
                if let secondary {
                    collectorFrame(subject: secondary, width: 118, height: 172, angle: -9.5, opacity: 0.58)
                        .offset(y: 16)
                }
                if let primary {
                    collectorFrame(subject: primary, width: 138, height: 202, angle: -3.0, opacity: 0.82)
                        .offset(y: -14)
                }
                if let tertiary {
                    collectorFrame(subject: tertiary, width: 118, height: 172, angle: 8.0, opacity: 0.54)
                        .offset(y: 20)
                }
            }
            .offset(y: -18)

            RadialGradient(
                stops: [
                    .init(color: activeMelt.opacity(0.62), location: 0.0),
                    .init(color: activeMelt.opacity(0.28), location: 0.48),
                    .init(color: .clear, location: 0.84)
                ],
                center: UnitPoint(x: 0.5, y: 0.72),
                startRadius: 18,
                endRadius: 230
            )
        }
        .frame(maxWidth: .infinity)
        .frame(height: heroHeight)
        .clipped()
    }

    private func collectorFrame(subject: Subject, width: CGFloat, height: CGFloat, angle: Double, opacity: Double) -> some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return DokiArtworkView(
            assetName: subject.posterAsset,
            title: subject.title,
            accentHex: subject.accentHex,
            contentMode: .fill,
            remoteURL: usesFixtures ? nil : subject.preferredCardPosterURL,
            retainWhileLoading: true,
            pixelLimit: 320
        )
        .frame(width: width, height: height)
        .clipShape(shape)
        .overlay {
            shape.strokeBorder(Color.white.opacity(0.18), lineWidth: 0.7)
        }
        .shadow(color: .black.opacity(0.42), radius: 18, y: 10)
        .rotationEffect(.degrees(angle))
        .opacity(opacity)
    }
}

private struct IOSCreditBioSheet: View {
    @Bindable var ai: AICompanionModel
    let creditID: Int
    let character: Bool
    let name: String
    var originalName: String? = nil
    let avatarURL: URL?
    let roleLabel: String
    let accent: Color
    let facts: [CatalogPersonDisplayFact]
    let paragraphs: [String]
    let works: [Subject]
    var watchedCount: Int = 0
    let bangumiURL: URL?
    var themeSubject: Subject? = nil

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dokiPureBlackDark) private var pureBlack
    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    @State private var extractor = IOSPosterColorExtractor.shared

    private var entityType: AITranslationEntityType {
        character ? .characterBio : .personBio
    }

    private var entityKeyID: String {
        "\(character ? "char" : "person")-\(creditID)"
    }

    private var fullBioText: String {
        paragraphs.joined(separator: "\n\n")
    }

    private var displayedParagraphs: [String] {
        guard !fullBioText.isEmpty,
              ai.isShowingTranslatedMetadata(entityType: entityType, entityID: entityKeyID, sourceText: fullBioText),
              let translated = ai.cachedTranslation(entityType: entityType, entityID: entityKeyID, sourceText: fullBioText) else {
            return paragraphs
        }
        return translated
            .components(separatedBy: "\n\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    private var summaryChips: [String] {
        var values: [String] = []
        if !works.isEmpty {
            values.append(character ? "登场 \(works.count) 部动画" : "参与 \(works.count) 部动画")
        }
        if watchedCount > 0 {
            values.append("在追/已看 \(watchedCount) 部")
        }
        return values
    }

    var body: some View {
        let portraitShape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        let palette = extractor.themePalette(for: themeSubject, scheme: .dark, pureBlack: pureBlack)

        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    HStack(alignment: .center, spacing: 16) {
                        ZStack {
                            Color(dokiHex: "191E28")
                            DokiPersonAvatarView(
                                title: name,
                                remoteURL: avatarURL,
                                minimumShortEdge: 300,
                                pixelLimit: 480
                            )
                        }
                        .frame(width: 78, height: 104)
                        .clipShape(portraitShape)
                        .overlay {
                            portraitShape.strokeBorder(
                                DokiCinemaSurfaces.specularRimGradient(hovering: false),
                                lineWidth: 0.85
                            )
                        }
                        .shadow(color: .black.opacity(0.42), radius: 14, y: 6)

                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 7) {
                                Circle().fill(accent).frame(width: 6, height: 6)
                                Text(roleLabel)
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(.white.opacity(0.68))
                            }
                            Text(name)
                                .font(.title2.weight(.bold))
                                .foregroundStyle(.white)
                                .lineLimit(2)

                            if !summaryChips.isEmpty {
                                HStack(spacing: 6) {
                                    ForEach(summaryChips, id: \.self) { chip in
                                        Text(chip)
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(.white.opacity(0.84))
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 3.5)
                                            .background(Color.white.opacity(0.10), in: Capsule())
                                    }
                                }
                            }
                        }
                        Spacer(minLength: 0)
                    }

                    if !facts.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 7) {
                                ForEach(facts.prefix(6)) { fact in
                                    HStack(spacing: 4) {
                                        Text(fact.label)
                                            .foregroundStyle(.white.opacity(0.52))
                                        Text(fact.value)
                                            .foregroundStyle(.white.opacity(0.90))
                                            .fontWeight(.medium)
                                    }
                                    .font(.caption2)
                                    .lineLimit(1)
                                    .padding(.horizontal, 9.5)
                                    .padding(.vertical, 5)
                                    .background(
                                        reduceTransparency ? Color(white: 0.16) : Color.white.opacity(0.085),
                                        in: Capsule()
                                    )
                                    .overlay {
                                        Capsule().strokeBorder(Color.white.opacity(0.13), lineWidth: 0.6)
                                    }
                                }
                            }
                        }
                        .scrollClipDisabled()
                    }

                    Divider().opacity(0.22)

                    if paragraphs.isEmpty {
                        Text("暂无简介")
                            .font(.callout)
                            .foregroundStyle(.white.opacity(0.56))
                    } else {
                        VStack(alignment: .leading, spacing: 14) {
                            IOSAIMetadataTranslatePill(
                                ai: ai,
                                entityType: entityType,
                                entityID: entityKeyID,
                                sourceText: fullBioText,
                                glossary: AITranslationGlossaryBuilder.forCredit(
                                    name: name,
                                    originalName: originalName ?? name,
                                    works: works
                                ),
                                onDarkCinemaSurface: true,
                                compactLabel: "AI 翻译档案"
                            )

                            ForEach(Array(displayedParagraphs.enumerated()), id: \.offset) { _, paragraph in
                                Text(paragraph)
                                    .font(.system(size: 15.5))
                                    .lineSpacing(6)
                                    .foregroundStyle(.white.opacity(0.84))
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }

                    if let bangumiURL {
                        Divider().opacity(0.22)
                        Link(destination: bangumiURL) {
                            HStack(spacing: 6) {
                                Image(systemName: "arrow.up.right.square")
                                    .font(.caption.weight(.semibold))
                                Text("在 Bangumi 查看")
                                    .font(.caption.weight(.semibold))
                                Spacer(minLength: 0)
                            }
                            .foregroundStyle(.white.opacity(0.72))
                        }
                        .tint(.white.opacity(0.72))
                    }
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background {
                Group {
                    if pureBlack {
                        Color.black
                    } else {
                        LinearGradient(
                            stops: [
                                .init(color: palette.heroMelt, location: 0.0),
                                .init(color: palette.pageMid, location: 0.48),
                                .init(color: palette.pageDeep, location: 1.0)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    }
                }
                .ignoresSafeArea()
            }
            .navigationTitle(character ? "角色档案" : "影人档案")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
        .environment(\.colorScheme, .dark)
        .tint(.white)
    }
}
#endif
