import SwiftUI
import DokiCore
import DokiUI
import DokiAppCore

struct RootTabView: View {
    @Bindable var model: AppModel
    static func normalizedTVTab(_ tab: AppTab) -> AppTab {
        tab == .library ? .profile : tab
    }
    var body: some View { TVFocusRoot { RootTabContent(model: model) }.ignoresSafeArea() }
}

private struct RootTabContent: View {
    @Bindable var model: AppModel

    @Environment(\.tvFocusRouter) private var focusRouter
    @State private var connectivity = TVNetworkState()
    @State private var handoff: Subject?
    @State private var handoffWideState: WideArtworkState?
    @State private var handoffReturning = false
    @State private var handoffRevision = UUID()
    @Namespace private var transitionNamespace
    /// Tab changes restart the lifecycle task; only an app foreground
    /// transition may rotate the personal discovery rows.
    @State private var handledForegroundActivation = false

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dokiReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            DokiHeroBackdrop(subject: backdropSubject,
                             wideState: backdropWideState,
                             frosted: !usesCinematicBackdrop || isSubjectDetail,
                             contentOpacity: model.selectedTab == .discover && model.discoverShelfPreviewVisible && activePath.isEmpty
                                 ? model.discoverShelfPreviewProgress : 1,
                             clearHeight: 740, slideDirection: model.discoverHeroDirection, sharpHidden: handoff != nil,
                             progressive: isDiscoverCarouselBackdrop)
                .dokiTransitionSource("discover-hero")
                .ignoresSafeArea()
            // All root previews use this persistent discovery backdrop host,
            // including its retained bitmap and exit animation.
            Group {
                // A single live content tree. SwiftUI opacity on a persistent
                // stack does not remove its embedded UIKit views from focus
                // occlusion; inactive destinations must leave the hierarchy.
                switch model.selectedTab {
                case .discover: tabPage(.discover, path: $model.discoverPath) { DiscoverView(model: model) }
                case .catalog: tabPage(.catalog, path: $model.catalogPath) { CatalogView(model: model) }
                case .calendar: tabPage(.calendar, path: $model.calendarPath) { CalendarView(model: model) }
                case .search: tabPage(.search, path: $model.searchPath) { SearchView(model: model) }
                case .library, .profile:
                    tabPage(.profile, path: $model.profilePath) { ProfileView(model: model) }
                case .settings:
                    tabPage(.settings, path: $model.settingsPath) { SettingsView(model: model) }
                        .background(DokiTheme.pageBackground(for: colorScheme, pureBlack: model.pureBlackDark).ignoresSafeArea())
                }
            }
            .opacity(handoff == nil ? 1 : 0)
            .environment(\.dokiSharedBackground, true)
            .accessibilityHidden(model.navigationExpanded)
            if let handoff, let handoffWideState {
                DetailHandoffFloor(subject: handoff, wideState: handoffWideState, returning: handoffReturning)
                    .ignoresSafeArea().zIndex(19)
                let revision = handoffRevision
                DokiCoverHandoff(
                    subject: handoff,
                    wideURL: handoffWideState.previewURL,
                    usesExplicitWideURL: true,
                    returning: handoffReturning
                ) {
                    if revision == handoffRevision { self.handoff = nil }
                }.id(revision).ignoresSafeArea().zIndex(20)
            }
            if activePath.isEmpty {
                TVNavigationOverlay(model: model, previewActive: rootPreviewID != nil, close: closeNavigation)
                    .opacity(handoff == nil ? 1 : 0)
            }
        }
        .modifier(TVNavigationFocusBridge(enabled: activePath.isEmpty && model.playerRoute == nil,
                                           expanded: model.navigationExpanded,
                                           open: openNavigation, close: closeNavigation))
        .onExitCommand(perform: rootExitAction)
        .overlay(alignment: .bottomTrailing) {
            if let notice = model.refreshNotice, activePath.isEmpty {
                Text(notice).font(DokiType.caption).padding(14)
                    .accessibilityIdentifier("content-refresh-notice")
                    .background(.background.opacity(0.88), in: RoundedRectangle(cornerRadius: 12))
                    .padding(32).allowsHitTesting(false)
            }
        }
        .environment(\.dokiTransitionNamespace, transitionNamespace)
        .onAppear {
            if model.selectedTab == .library {
                if let focus = model.libraryFocusID {
                    model.profileFocusID = focus
                }
                model.selectedTab = .profile
            }
        }
        .onChange(of: model.selectedTab) { _, tab in
            if tab == .library {
                if let focus = model.libraryFocusID {
                    model.profileFocusID = focus
                }
                model.selectedTab = .profile
            }
        }
        .onChange(of: activePath) { old, new in
            guard !reduceMotion, usesRootArtworkHandoff else { handoff = nil; return }
            let id: String
            if old.isEmpty, case .subject(let next) = new.last {
                id = next; handoffReturning = false
            } else if new.isEmpty, case .subject(let previous) = old.last {
                id = previous; handoffReturning = true
            } else { handoff = nil; return }
            guard let subject = model.subject(id: id) else { return }
            let wideState = model.wideArtworkState(for: subject)
            guard wideState.previewURL != nil || subject.backdropAsset != nil else {
                handoff = nil
                return
            }
            handoffWideState = wideState
            handoffRevision = UUID()
            handoff = subject
        }
        .task(id: backdropSubject.map { "\($0.id)|\(model.wideArtworkTriggerKey(for: $0.id))" } ?? "") {
            guard let subject = backdropSubject else { return }
            await model.prepareWideArtwork(subject.id)
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase != .active else { return }
            handledForegroundActivation = false
            model.flushPendingWrites()
            model.flushSourceHealth()
        }
        .onChange(of: connectivity.online) { wasOnline, online in
            // Only react to offline→online; cold start is owned by the lifecycle task below.
            guard online, !wasOnline, scenePhase == .active else { return }
            Task { await model.refreshAfterActivation(entering: false, recoveringNetwork: true) }
        }
        .task(id: [String(describing: scenePhase), model.catalogReadIdentity, model.selectedTab.rawValue]) {
            guard scenePhase == .active else { return }
            let entering = !handledForegroundActivation
            handledForegroundActivation = true
            await model.refreshAfterActivation(entering: entering)
            model.prepareContinueWatchingStills()
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(model.nextAutomaticRefreshDelay())) } catch { return }
                await model.refreshAfterActivation(entering: false)
            }
        }
        .task {
            #if DEBUG
            await model.prepareDirectLiveProbe()
            #endif
            #if DEBUG
            if let request = model.pendingSourceSelectionDemo {
                model.pendingSourceSelectionDemo = nil
                try? await Task.sleep(for: .milliseconds(700))
                let subject = request.subjectID.flatMap { model.subject(id: $0) }
                    ?? model.catalogSubjects.values.first(where: { $0.isRealCatalog })
                if let subject {
                    let episode = model.episodes(for: subject).first
                        ?? Episode(id: "preview-\(subject.id)", bgmEpisodeId: 1, subjectID: subject.id,
                                   number: 1, sort: 1, title: "第 1 话", synopsis: "", durationSeconds: 1440,
                                   airDate: nil, availability: .unavailable)
                    model.sourceSelection = DirectSourceSelection(subject: subject, episode: episode, startAt: nil,
                                                                  autoStart: !request.manual)
                }
            }
            #endif
            // Debug launch route: wait until the scene owns a window before
            // presenting the player cover.
            guard let request = model.pendingDemoPlayer else { return }
            model.pendingDemoPlayer = nil
            try? await Task.sleep(for: .milliseconds(700))
            guard let subject = model.subject(id: request.subjectID),
                  let episode = model.episodes(for: subject).first(where: {
                      $0.number == request.episodeNumber
                  }) else { return }
            model.presentPlayer(for: subject, episode: episode, startAt: request.startAt)
        }
        // Full-screen source panel: the blurred artwork is the page background,
        // so there is no 1280x820 sheet edge where the blur stops.
        .fullScreenCover(item: $model.sourceSelection, onDismiss: {
            if let route = model.pendingResolvedRoute { model.pendingResolvedRoute = nil; model.playerRoute = route }
        }) { selection in DirectSourceSelectionView(model: model, selection: selection) }
        .fullScreenCover(item: $model.playerRoute, onDismiss: {
            if let next = model.pendingSourceSelection { model.pendingSourceSelection = nil; model.sourceSelection = next }
        }) { route in
            PlayerScreen(model: model, route: route)
        }
    }

    private var rootExitAction: (() -> Void)? {
        guard activePath.isEmpty, model.playerRoute == nil, model.navigationExpanded else { return nil }
        return { closeNavigation() }
    }

    private func openNavigation() {
        guard !model.navigationExpanded else { return }
        withAnimation(reduceMotion ? nil : .spring(response: 0.42, dampingFraction: 0.88)) { model.navigationExpanded = true }
    }
    private func closeNavigation() {
        guard model.navigationExpanded else { return }
        // Lock the remembered content cell before the rail leaves the tree.
        // Otherwise UIKit redistributes from the rail's top-left geometry onto
        // a nearby upper content cell, scrolls up, then restore scrolls back.
        // Collapse next, then claim focus: releasing the rail itself stays on
        // the next runloop so the closing Right is not applied to the page
        // (calendar previously jumped one date to the left).
        focusRouter?.lockContentFocusRestoration()
        model.navigationExpanded = false
        focusRouter?.restoreContentFocus()
        Task { @MainActor in
            focusRouter?.dismissNavigation()
            focusRouter?.restoreContentFocus()
        }
    }
    private var rootPreviewID: String? {
        switch model.selectedTab {
        case .discover: model.discoverShelfPreviewID
        case .catalog: model.catalogPreviewID
        case .library: model.posterPreviewIDs[.profile]
        default: model.posterPreviewIDs[model.selectedTab]
        }
    }
    private var usesRootArtworkHandoff: Bool {
        rootPreviewID != nil || (model.selectedTab == .discover && model.discoverHeroVisible)
    }
    private var activePath: [AppRoute] {
        switch model.selectedTab {
        case .discover: model.discoverPath
        case .catalog: model.catalogPath
        case .calendar: model.calendarPath
        case .search: model.searchPath
        case .library, .profile: model.profilePath
        case .settings: model.settingsPath
        }
    }
    private var usesCinematicBackdrop: Bool {
        if case .subject = activePath.last { return true }
        if activePath.isEmpty, rootPreviewID != nil { return true }
        return model.selectedTab == .discover && activePath.isEmpty
            && ((model.discoverHeroVisible && !model.discoverBrowsingShelf) || model.discoverShelfPreviewVisible)
    }
    private var isSubjectDetail: Bool {
        if case .subject = activePath.last { return true }
        return false
    }
    private var isDiscoverCarouselBackdrop: Bool {
        model.selectedTab == .discover && activePath.isEmpty && !model.discoverShelfPreviewVisible
    }
    private var backdropWideState: WideArtworkState? {
        guard let subject = backdropSubject else { return nil }
        return model.wideArtworkState(for: subject)
    }
    private var backdropSubject: Subject? {
        guard usesCinematicBackdrop, let subject = activeSubject else { return nil }
        if isDiscoverCarouselBackdrop || subject.backdropAsset != nil { return subject }
        let state = model.wideArtworkState(for: subject)
        if state.previewURL != nil || state.isResolving { return subject }
        // nil explicitly exits to the default background. Pending metadata must
        // not impersonate that exit during a cover-to-cover move.
        if model.usesFixtures || model.artworkResults[subject.id] != nil || model.artworkMapIDs.contains(subject.id) { return nil }
        return subject
    }
    private var activeSubject: Subject? {
        let path = activePath
        if case .subject(let id) = path.last { return model.subject(id: id) }
        if path.isEmpty, let id = rootPreviewID { return model.subject(id: id) }
        if model.selectedTab == .discover {
            if model.discoverShelfPreviewVisible, let id = model.discoverShelfPreviewID { return model.subject(id: id) }
            return model.discoverHeroID.flatMap { model.subject(id: $0) }
                ?? model.popularSubjects.first ?? model.seasonPicks.first(where: { $0.backdropURL != nil }) ?? model.seasonPicks.first
        }
        return nil
    }

    @ViewBuilder
    private func tabPage<Content: View>(
        _ tab: AppTab,
        path: Binding<[AppRoute]>,
        @ViewBuilder content: () -> Content
    ) -> some View {
        NavigationStack(path: Binding(get: { path.wrappedValue }, set: { next in
            if usesRootArtworkHandoff, next.isEmpty, case .subject = path.wrappedValue.last {
                var transaction = Transaction(); transaction.disablesAnimations = true
                withTransaction(transaction) { path.wrappedValue = next }
            } else { path.wrappedValue = next }
        })) {
            content()
                // Content walls reserve avatar space inside their UIKit viewport.
                // Settings pages clear the overlay chip themselves (see
                // SettingsChrome.avatarClearance) so Form content is not pushed
                // into the lower third by a second outer pad.
                .navigationDestination(for: AppRoute.self) { route in
                    RouteDestination(model: model, route: route)
                }
        }

    }
}

struct RouteDestination: View {
    @Bindable var model: AppModel
    let route: AppRoute
    @State private var sourceID: String?
    init(model: AppModel, route: AppRoute) {
        self.model = model; self.route = route
        _sourceID = State(initialValue: model.transitionSourceID)
    }
    @Environment(\.dokiTransitionNamespace) private var namespace
    @Environment(\.dokiReduceMotion) private var reduceMotion

    var body: some View {
        switch route {
        case .subject(let id):
            if let namespace, let source = sourceID, !reduceMotion {
                SubjectDetailView(model: model, subjectID: id).navigationTransition(.zoom(sourceID: source, in: namespace))
            } else {
                SubjectDetailView(model: model, subjectID: id)
            }
        case .credit(let id, let character):
            CreditDetailView(model: model, creditID: id, character: character)
        case .discoveryShelf(let id):
            DiscoveryShelfView(model: model, shelfID: id)
        case .discoveryCollection(let id):
            TVDiscoveryDestinationView(model: model, destination: .collection(id), route: route)
        case .discoveryAllCollections:
            TVDiscoveryAllCollectionsView(model: model)
        case .discoveryStudio(let id):
            TVStudioProfileView(model: model, target: .curated(id), route: route)
        case .studioPerson(let personID, let fallbackName):
            TVStudioProfileView(model: model, target: .person(id: personID, fallbackName: fallbackName), route: route)
        case .discoveryRanking(let id):
            TVDiscoveryDestinationView(model: model, destination: .ranking(id), route: route)
        case .discoveryDarkHorses:
            TVDiscoveryDestinationView(model: model, destination: .darkHorses, route: route)
        case .tagBrowse(let tag):
            TVTagBrowseView(model: model, tag: tag, route: route)
        case .subjectShelf(let id, let kind):
            SubjectDetailView(model: model, subjectID: id, shelf: kind)
        case .integrationSettings:
            IntegrationSettingsView(model: model)
        case .progressSyncSettings:
            ProgressSyncSettingsView(model: model)
        case .offlinePacks:
            // Offline packs are iPhone/Mac exclusive (M7); tvOS has no persistent download store.
            ContentUnavailableView("离线缓存仅限 iPhone / Mac", systemImage: "iphone.and.arrow.forward")
        case .tmdbTokenEditor:
            TMDBTokenEditor(model: model)
        case .danmakuCredentialEditor:
            DanmakuCredentialEditor(model: model)
        case .sourceSettings:
            SourceSettingsView(model: model)
        case .sourceSubscription:
            MaintainedSourceSubscriptionView(model: model)
        case .sourceDetail(let ruleID):
            SourceDetailView(model: model, ruleID: ruleID)
        case .danmakuSettings:
            DanmakuSettingsView(model: model)
        case .bangumiAuth:
            BangumiAuthView(model: model)
        case .bangumiEmailLogin:
            BangumiEmailLoginView(model: model)
        case .bangumiTokenLogin:
            BangumiTokenLoginView(model: model)
        case .playbackHistory:
            PlaybackHistoryView(model: model)
        case .playbackHistoryManage:
            PlaybackHistoryManageView(model: model)
        case .about:
            AboutView(model: model)
        case .storageSettings:
            StorageSettingsView(model: model)
        case .appearanceSettings:
            AppearanceSettingsView(model: model)
        case .diagnostics:
            DiagnosticsView(model: model)
        case .notificationSettings:
            ContentUnavailableView("开播提醒仅支持 iPhone 端", systemImage: "bell.slash")
        case .aiSettings:
            ContentUnavailableView("AI 看板娘完整聊天支持 iPhone 与 Mac 端", systemImage: "sparkles")
        case .licenses:
            TVLicensesView()
        }
    }
}

/// Match the detail's same-image blur at the handoff endpoint, then reveal
/// the existing discovery material continuously on return.
private struct DetailHandoffFloor: View {
    let subject: Subject
    let wideState: WideArtworkState
    let returning: Bool
    @State private var visible: Bool
    init(subject: Subject, wideState: WideArtworkState, returning: Bool) {
        self.subject = subject; self.wideState = wideState; self.returning = returning
        _visible = State(initialValue: returning)
    }
    var body: some View {
        DokiDetailCoverArtwork(subject: subject, blurredOnly: true, wideState: wideState)
            .opacity(visible ? 1 : 0)
            .onAppear { withAnimation(.easeInOut(duration: 0.42)) { visible = !returning } }
    }
}
