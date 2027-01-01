import SwiftUI
import DokiCore
import DokiUI
import DokiAI
import DokiAppCore

private struct DokiOpenAIContextKey: EnvironmentKey {
    static let defaultValue: (@MainActor (AIPageContext) -> Void)? = nil
}

extension EnvironmentValues {
    var dokiOpenAIContext: (@MainActor (AIPageContext) -> Void)? {
        get { self[DokiOpenAIContextKey.self] }
        set { self[DokiOpenAIContextKey.self] = newValue }
    }
}

private struct DokiPushRouteKey: EnvironmentKey {
    static let defaultValue: (@MainActor (AppRoute) -> Void)? = nil
}

extension EnvironmentValues {
    /// Pushes a route onto the NavigationStack that hosts the calling view.
    /// Views embedded in sheets (settings, history) use this instead of guessing
    /// from `selectedTab`, so Back always returns to the page they came from.
    var dokiPushRoute: (@MainActor (AppRoute) -> Void)? {
        get { self[DokiPushRouteKey.self] }
        set { self[DokiPushRouteKey.self] = newValue }
    }
}

private enum PendingRootModal {
    case aiSettings
    case aiFullScreenChat
    case aiContextSheet(AIPageContext)
    case settingsRoute(AppRoute)
}

@MainActor
@Observable
private final class IOSAIChatOverlayState {
    var isPresented = false
    var path: [AppRoute] = []
    var isContextSheetPresented = false
    var contextSheetPath: [AppRoute] = []
    var contextSheetDetent: PresentationDetent = .medium
    var stagedContext: AIPageContext? = nil
}

struct IOSRootView: View {
    @Bindable var model: AppModel
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @State private var connectivity = NetworkState()

    @State private var showAccount = false
    @State private var showSettings = false
    @State private var aiOverlay = IOSAIChatOverlayState()
    @State private var pendingModalAfterDismiss: PendingRootModal?
    @State private var settingsPath: [AppRoute] = []
    @State private var isSheetVisibleInWindow = false
    @State private var stagedRouteAfterSheet: PlaybackRoute?
    @State private var stagedSelectionAfterSheet: DirectSourceSelection?
    /// The lifecycle task restarts on tab changes too; only a real app
    /// foreground transition may rotate the personal discovery rows.
    @State private var handledForegroundActivation = false

    @Namespace private var discoverZoom
    @Namespace private var calendarZoom
    @Namespace private var catalogZoom
    @Namespace private var profileZoom
    @Namespace private var searchZoom
    @Namespace private var aiChatZoom
    @Namespace private var aiContextZoom

    @State private var discoverZoomCoordinator = IOSZoomCoordinator()
    @State private var calendarZoomCoordinator = IOSZoomCoordinator()
    @State private var catalogZoomCoordinator = IOSZoomCoordinator()
    @State private var profileZoomCoordinator = IOSZoomCoordinator()
    @State private var searchZoomCoordinator = IOSZoomCoordinator()
    @State private var aiChatZoomCoordinator = IOSZoomCoordinator()
    @State private var aiContextZoomCoordinator = IOSZoomCoordinator()

    static func normalizedIOSTab(_ tab: AppTab) -> AppTab {
        switch tab {
        case .library, .settings:
            return .profile
        default:
            return tab
        }
    }

    var body: some View {
        ZStack {
            TabView(selection: $model.selectedTab) {
            Tab("首页", systemImage: AppTab.discover.systemImage(selected: false), value: AppTab.discover) {
                NavigationStack(path: $model.discoverPath) {
                    IOSDiscoverView(
                        model: model,
                        zoomNamespace: discoverZoom,
                        zoomCoordinator: discoverZoomCoordinator,
                        onOpenAIChat: { aiOverlay.isPresented = true }
                    )
                    .iosBrowseDestinations(
                        model: model,
                        zoomNamespace: discoverZoom,
                        zoomCoordinator: discoverZoomCoordinator
                    )
                    .toolbarVisibility(model.discoverPath.isEmpty ? .visible : .automatic, for: .tabBar)
                }
                .accessibilityIdentifier("ios-tab-discover")
            }

            Tab("放送", systemImage: AppTab.calendar.systemImage(selected: true), value: AppTab.calendar) {
                NavigationStack(path: $model.calendarPath) {
                    IOSBroadcastView(
                        model: model,
                        zoomNamespace: calendarZoom,
                        zoomCoordinator: calendarZoomCoordinator
                    )
                    .iosBrowseDestinations(
                        model: model,
                        zoomNamespace: calendarZoom,
                        zoomCoordinator: calendarZoomCoordinator
                    )
                    .toolbarVisibility(model.calendarPath.isEmpty ? .visible : .automatic, for: .tabBar)
                }
                .accessibilityIdentifier("ios-tab-calendar")
            }

            Tab("片库", systemImage: AppTab.catalog.systemImage(selected: false), value: AppTab.catalog) {
                NavigationStack(path: $model.catalogPath) {
                    IOSCatalogView(
                        model: model,
                        zoomNamespace: catalogZoom,
                        zoomCoordinator: catalogZoomCoordinator,
                        onOpenAIChat: { aiOverlay.isPresented = true }
                    )
                    .iosBrowseDestinations(
                        model: model,
                        zoomNamespace: catalogZoom,
                        zoomCoordinator: catalogZoomCoordinator
                    )
                    .toolbarVisibility(model.catalogPath.isEmpty ? .visible : .automatic, for: .tabBar)
                }
                .accessibilityIdentifier("ios-tab-catalog")
            }

            Tab("我的", systemImage: AppTab.profile.systemImage(selected: false), value: AppTab.profile) {
                NavigationStack(path: $model.profilePath) {
                    IOSMyDokiView(
                        model: model,
                        zoomNamespace: profileZoom,
                        zoomCoordinator: profileZoomCoordinator,
                        onOpenSettings: { showSettings = true },
                        onOpenAIChat: { aiOverlay.isPresented = true }
                    )
                    .iosBrowseDestinations(
                        model: model,
                        zoomNamespace: profileZoom,
                        zoomCoordinator: profileZoomCoordinator
                    )
                    .toolbarVisibility(model.profilePath.isEmpty ? .visible : .automatic, for: .tabBar)
                }
                .accessibilityIdentifier("ios-tab-profile")
            }

            Tab(value: AppTab.search, role: .search) {
                NavigationStack(path: $model.searchPath) {
                    IOSSearchView(
                        model: model,
                        zoomNamespace: searchZoom,
                        zoomCoordinator: searchZoomCoordinator
                    )
                    .iosBrowseDestinations(
                        model: model,
                        zoomNamespace: searchZoom,
                        zoomCoordinator: searchZoomCoordinator
                    )
                    .toolbarVisibility(model.searchPath.isEmpty ? .visible : .automatic, for: .tabBar)
                }
                .accessibilityIdentifier("ios-tab-search")
            } label: {
                Label("搜索", systemImage: AppTab.search.systemImage)
            }
            }
            .tint(Color.primary)
            #if os(iOS)
            .tabBarMinimizeBehavior(.onScrollDown)
            #endif
            .accessibilityHidden(aiOverlay.isPresented)
            .environment(\.dokiPushRoute) { @MainActor route in
                pushRouteOnActiveTab(route)
            }

            IOSAIChatOverlayHost(
                model: model,
                overlay: aiOverlay,
                zoomNamespace: aiChatZoom,
                zoomCoordinator: aiChatZoomCoordinator,
                contextZoomNamespace: aiContextZoom,
                contextZoomCoordinator: aiContextZoomCoordinator,
                onOpenSettings: {
                    aiOverlay.stagedContext = nil
                    model.ai.clearPageContext()
                    settingsPath = [.aiSettings]
                    showSettings = true
                },
                onRequestPendingSettings: {
                    pendingModalAfterDismiss = .aiSettings
                },
                onNavigateRoute: { route in
                    navigateToRouteFromFullScreenAI(route)
                },
                onNavigateContextRoute: { route in
                    navigateToRouteFromContextSheetAI(route)
                },
                onPlayStarted: {
                    showSettings = false
                    showAccount = false
                    aiOverlay.isContextSheetPresented = false
                },
                onSheetAppeared: {
                    isSheetVisibleInWindow = true
                },
                onDismissed: {
                    handleModalSheetDismissed()
                }
            )
            .zIndex(10)
        }
        .environment(\.dokiOpenAIContext) { @MainActor context in
            aiOverlay.stagedContext = context
            aiOverlay.contextSheetPath = []
            aiOverlay.contextSheetDetent = .medium
            model.ai.stagePageContext(context)
            aiOverlay.isContextSheetPresented = true
        }
        .onAppear {
            let normalized = Self.normalizedIOSTab(model.selectedTab)
            if normalized != model.selectedTab {
                if model.selectedTab == .settings { showSettings = true }
                model.selectedTab = normalized
            }
        }
        .task {
            #if DEBUG
            IOSDebugLaunch.apply(
                to: model,
                showAIChat: Binding(
                    get: { aiOverlay.isPresented },
                    set: { aiOverlay.isPresented = $0 }
                ),
                showSettings: $showSettings,
                settingsPath: $settingsPath
            )
            #endif
        }
        .onChange(of: model.selectedTab) { _, tab in
            let normalized = Self.normalizedIOSTab(tab)
            if normalized != tab {
                if tab == .settings { showSettings = true }
                model.selectedTab = normalized
            }
        }
        .sheet(isPresented: $showAccount, onDismiss: handleModalSheetDismissed) {
            NavigationStack {
                SharedBangumiAuthView(model: model, onboarding: false)
                    .iosBrowseDestinations(model: model)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("关闭") { showAccount = false }
                        }
                    }
            }
            .tint(Color.primary)
            .environment(\.dokiOnPlayStarted) { @MainActor in
                showSettings = false
                showAccount = false
            }
            .onAppear { isSheetVisibleInWindow = true }
            .dokiToastOverlay(model: model)
        }
        .sheet(isPresented: $showSettings, onDismiss: handleModalSheetDismissed) {
            NavigationStack(path: $settingsPath) {
                SharedSettingsView(model: model)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("关闭") { showSettings = false }
                        }
                    }
            }
            .environment(\.dokiPushRoute) { @MainActor route in
                settingsPath.append(route)
            }
            .environment(\.dokiOpenAIContext) { @MainActor context in
                pendingModalAfterDismiss = .aiContextSheet(context)
                showSettings = false
            }
            .environment(\.dokiOnPlayStarted) { @MainActor in
                showSettings = false
                showAccount = false
                aiOverlay.isPresented = false
            }
            .onAppear { isSheetVisibleInWindow = true }
            .dokiToastOverlay(model: model)
        }
        .onChange(of: model.playerRoute?.id) { _, _ in
            guard let route = model.playerRoute,
                  showSettings || showAccount || aiOverlay.isContextSheetPresented || isSheetVisibleInWindow else { return }
            stagedRouteAfterSheet = route
            model.playerRoute = nil
            pendingModalAfterDismiss = nil
            showSettings = false
            showAccount = false
            aiOverlay.isContextSheetPresented = false
        }
        .onChange(of: model.sourceSelection?.id) { _, _ in
            guard let selection = model.sourceSelection,
                  showSettings || showAccount || aiOverlay.isContextSheetPresented || isSheetVisibleInWindow else { return }
            stagedSelectionAfterSheet = selection
            model.sourceSelection = nil
            pendingModalAfterDismiss = nil
            showSettings = false
            showAccount = false
            aiOverlay.isContextSheetPresented = false
        }
        .task(id: [String(describing: scenePhase), model.catalogReadIdentity]) {
            guard scenePhase == .active else { return }
            let entering = !handledForegroundActivation
            handledForegroundActivation = true
            await model.refreshAfterActivation(entering: entering)
            model.prepareContinueWatchingStills()
            await AiringReminderScheduler.shared.refresh(from: model)
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(model.nextAutomaticRefreshDelay())) } catch { return }
                await model.refreshAfterActivation(entering: false)
            }
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase != .active else { return }
            handledForegroundActivation = false
            model.flushPendingWrites()
            model.flushSourceHealth()
        }
        .onChange(of: connectivity.online) { wasOnline, online in
            guard online, !wasOnline, scenePhase == .active else { return }
            Task { await model.refreshAfterActivation(entering: false, recoveringNetwork: true) }
        }
        .onChange(of: model.followOverrides.count) { _, _ in
            Task { await AiringReminderScheduler.shared.refresh(from: model) }
        }
        .onReceive(NotificationCenter.default.publisher(for: .dokiOpenSubjectFromNotification)) { note in
            guard let subjectID = note.object as? String else { return }
            UserDefaults.standard.removeObject(forKey: AiringNotificationDelegate.pendingSubjectKey)
            model.openSubjectFromAnyTab(subjectID)
        }
        .task {
            // Notification taps can arrive before the view subscribes on a cold launch.
            if let pending = UserDefaults.standard.string(forKey: AiringNotificationDelegate.pendingSubjectKey) {
                UserDefaults.standard.removeObject(forKey: AiringNotificationDelegate.pendingSubjectKey)
                model.openSubjectFromAnyTab(pending)
            }
        }
        .iosPlaybackPresentation(
            model: model,
            suppressPresentation: showSettings || showAccount || isSheetVisibleInWindow
        ) { close in
            IOSPlayerScreen(model: model, onClose: close)
        }
    }

    private func pushRouteOnActiveTab(_ route: AppRoute) {
        switch model.selectedTab {
        case .discover:
            model.discoverPath.append(route)
        case .calendar:
            model.calendarPath.append(route)
        case .catalog:
            model.catalogPath.append(route)
        case .profile, .library, .settings:
            model.profilePath.append(route)
        case .search:
            model.searchPath.append(route)
        }
    }

    private func isSettingsRoute(_ route: AppRoute) -> Bool {
        switch route {
        case .sourceSubscription, .sourceSettings, .sourceDetail, .aiSettings,
             .danmakuSettings, .integrationSettings, .storageSettings, .diagnostics,
             .appearanceSettings, .notificationSettings, .about, .licenses,
             .progressSyncSettings, .playbackHistory, .playbackHistoryManage,
             .offlinePacks, .bangumiAuth, .bangumiEmailLogin, .bangumiTokenLogin,
             .tmdbTokenEditor, .danmakuCredentialEditor:
            return true
        default:
            return false
        }
    }

    private func navigateToRouteFromFullScreenAI(_ route: AppRoute) {
        if isSettingsRoute(route) {
            settingsPath = [route]
            showSettings = true
            return
        }
        aiOverlay.path.append(route)
    }

    private func navigateToRouteFromContextSheetAI(_ route: AppRoute) {
        if isSettingsRoute(route) {
            pendingModalAfterDismiss = .settingsRoute(route)
            aiOverlay.isContextSheetPresented = false
            return
        }
        aiOverlay.contextSheetDetent = .large
        aiOverlay.contextSheetPath.append(route)
    }

    private func handleModalSheetDismissed() {
        guard !showSettings, !showAccount, !aiOverlay.isContextSheetPresented else { return }

        if let pending = pendingModalAfterDismiss {
            pendingModalAfterDismiss = nil
            switch pending {
            case .aiSettings:
                aiOverlay.stagedContext = nil
                model.ai.clearPageContext()
                settingsPath = [.aiSettings]
                showSettings = true
                return
            case .aiFullScreenChat:
                aiOverlay.path = []
                aiOverlay.isPresented = true
                isSheetVisibleInWindow = false
                return
            case .aiContextSheet(let context):
                aiOverlay.stagedContext = context
                aiOverlay.contextSheetPath = []
                aiOverlay.contextSheetDetent = .medium
                model.ai.stagePageContext(context)
                aiOverlay.isContextSheetPresented = true
                return
            case .settingsRoute(let route):
                aiOverlay.stagedContext = nil
                model.ai.clearPageContext()
                settingsPath = [route]
                showSettings = true
                return
            }
        }

        settingsPath = []
        isSheetVisibleInWindow = false
        if !aiOverlay.isPresented {
            aiOverlay.stagedContext = nil
            model.ai.activePageContext = nil
        }
        if let route = stagedRouteAfterSheet {
            stagedRouteAfterSheet = nil
            model.playerRoute = route
        } else if let selection = stagedSelectionAfterSheet {
            stagedSelectionAfterSheet = nil
            model.sourceSelection = selection
        }
    }
}

/// Isolated overlay & context-sheet host for AI chat so toggling either modal
/// never triggers body re-evaluation or diffing of the 5-tab `TabView` underneath.
private struct IOSAIChatOverlayHost: View {
    @Bindable var model: AppModel
    @Bindable var overlay: IOSAIChatOverlayState
    let zoomNamespace: Namespace.ID
    let zoomCoordinator: IOSZoomCoordinator
    let contextZoomNamespace: Namespace.ID
    let contextZoomCoordinator: IOSZoomCoordinator
    let onOpenSettings: () -> Void
    let onRequestPendingSettings: () -> Void
    let onNavigateRoute: (AppRoute) -> Void
    let onNavigateContextRoute: (AppRoute) -> Void
    let onPlayStarted: () -> Void
    let onSheetAppeared: () -> Void
    let onDismissed: () -> Void

    @Environment(\.dokiReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if overlay.isPresented {
                NavigationStack(path: $overlay.path) {
                    IOSAIChatView(
                        model: model,
                        initialPageContext: overlay.stagedContext,
                        isContextSheet: false,
                        zoomNamespace: zoomNamespace,
                        zoomCoordinator: zoomCoordinator,
                        canPullToDismiss: overlay.path.isEmpty,
                        deferInitialStream: true,
                        onClose: {
                            overlay.path = []
                            overlay.isPresented = false
                        },
                        onOpenSettings: onOpenSettings,
                        onNavigateRoute: onNavigateRoute,
                        onClearPageContext: {
                            overlay.stagedContext = nil
                            model.ai.clearPageContext()
                        },
                        onClearStagedContext: {
                            overlay.stagedContext = nil
                        },
                        onSelectPageContext: { context in
                            overlay.stagedContext = context
                        }
                    )
                    .background(IOSAIClearNavigationBackground())
                    .toolbar(overlay.path.isEmpty ? .hidden : .visible, for: .navigationBar)
                    .iosBrowseDestinations(
                        model: model,
                        zoomNamespace: zoomNamespace,
                        zoomCoordinator: zoomCoordinator
                    )
                }
                .tint(Color.primary)
                .environment(\.dokiPushRoute) { @MainActor route in
                    onNavigateRoute(route)
                }
                .environment(\.dokiOpenAIContext) { @MainActor context in
                    overlay.stagedContext = context
                    model.ai.activePageContext = context
                    overlay.path = []
                }
                .environment(\.dokiOnPlayStarted) { @MainActor in
                    onPlayStarted()
                }
                .dokiToastOverlay(model: model)
                .contentShape(Rectangle())
                .transition(.opacity)
            }
        }
        .animation(IOSAIMotion.animation(.stage, reduceMotion: reduceMotion), value: overlay.isPresented)
        .onChange(of: overlay.isPresented) { _, shown in
            if !shown {
                overlay.path = []
                onDismissed()
            }
        }
        .sheet(isPresented: $overlay.isContextSheetPresented, onDismiss: {
            overlay.contextSheetPath = []
            overlay.contextSheetDetent = .medium
            onDismissed()
        }) {
            NavigationStack(path: $overlay.contextSheetPath) {
                IOSAIChatView(
                    model: model,
                    initialPageContext: overlay.stagedContext,
                    isContextSheet: overlay.contextSheetDetent == .medium,
                    isPresentedInSheet: true,
                    zoomNamespace: contextZoomNamespace,
                    zoomCoordinator: contextZoomCoordinator,
                    onClose: { overlay.isContextSheetPresented = false },
                    onOpenSettings: {
                        onRequestPendingSettings()
                        overlay.isContextSheetPresented = false
                    },
                    onNavigateRoute: onNavigateContextRoute,
                    onExpandFullScreen: {
                        withAnimation(IOSAIMotion.animation(.stage, reduceMotion: reduceMotion)) {
                            overlay.contextSheetDetent = .large
                        }
                    },
                    onClearPageContext: {
                        overlay.stagedContext = nil
                        model.ai.clearPageContext()
                    },
                    onClearStagedContext: {
                        overlay.stagedContext = nil
                    },
                    onSelectPageContext: { context in
                        overlay.stagedContext = context
                    }
                )
                .background(IOSAIClearNavigationBackground())
                .toolbar(overlay.contextSheetPath.isEmpty ? .hidden : .visible, for: .navigationBar)
                .iosBrowseDestinations(
                    model: model,
                    zoomNamespace: contextZoomNamespace,
                    zoomCoordinator: contextZoomCoordinator
                )
            }
            .tint(Color.primary)
            .environment(\.dokiPushRoute) { @MainActor route in
                onNavigateContextRoute(route)
            }
            .environment(\.dokiOpenAIContext) { @MainActor context in
                overlay.stagedContext = context
                model.ai.activePageContext = context
                overlay.contextSheetPath = []
            }
            .presentationDetents([.medium, .large], selection: $overlay.contextSheetDetent)
            .presentationDragIndicator(.visible)
            .presentationBackground(.clear)
            .presentationBackgroundInteraction(.enabled(upThrough: .medium))
            .environment(\.dokiOnPlayStarted) { @MainActor in
                onPlayStarted()
            }
            .onAppear { onSheetAppeared() }
            .dokiToastOverlay(model: model)
        }
    }
}

/// Clears UIKit's opaque `UINavigationController` and root hosting-controller
/// backing inside the AI chat stack so `IOSAIGlassStage` continues sampling the
/// underlying tab while pushed detail pages stay opaque and pop smoothly back
/// onto the chat without flashing the tab underneath.
private struct IOSAIClearNavigationBackground: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> ClearBackgroundHostController {
        ClearBackgroundHostController()
    }

    func updateUIViewController(_ uiViewController: ClearBackgroundHostController, context: Context) {
        uiViewController.clearAncestorNavigationBackground()
    }

    final class ClearBackgroundHostController: UIViewController {
        override func viewDidLoad() {
            super.viewDidLoad()
            view.backgroundColor = .clear
            view.isOpaque = false
            view.isUserInteractionEnabled = false
        }

        override func didMove(toParent parent: UIViewController?) {
            super.didMove(toParent: parent)
            clearAncestorNavigationBackground()
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            clearAncestorNavigationBackground()
        }

        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            clearAncestorNavigationBackground()
        }

        func clearAncestorNavigationBackground() {
            view.backgroundColor = .clear
            view.isOpaque = false
            if let rootHost = parent {
                rootHost.view.backgroundColor = .clear
                rootHost.view.isOpaque = false
            }
            if let nav = navigationController {
                nav.view.backgroundColor = .clear
                nav.view.isOpaque = false
                for subview in nav.view.subviews {
                    if subview is UINavigationBar { continue }
                    subview.backgroundColor = .clear
                    subview.isOpaque = false
                    for inner in subview.subviews {
                        inner.backgroundColor = .clear
                        inner.isOpaque = false
                    }
                }
            }
        }
    }
}

private struct IOSRouteDestination: View {
    @Bindable var model: AppModel
    let route: AppRoute
    var zoomNamespace: Namespace.ID? = nil
    var zoomCoordinator: IOSZoomCoordinator? = nil

    var body: some View {
        switch route {
        case .subject(let id):
            IOSSubjectDetailView(model: model, subjectID: id)
                .modifier(
                    OptionalZoomDestinationModifier(
                        subjectID: id,
                        namespace: zoomNamespace,
                        coordinator: zoomCoordinator
                    )
                )
        case .credit(let id, let character):
            IOSCreditDetailView(
                model: model,
                creditID: id,
                character: character,
                zoomNamespace: zoomNamespace,
                zoomCoordinator: zoomCoordinator
            )
        case .discoveryShelf(let id):
            IOSDiscoveryShelfView(
                model: model,
                shelfID: id,
                zoomNamespace: zoomNamespace,
                zoomCoordinator: zoomCoordinator
            )
        case .discoveryCollection(let id):
            IOSDiscoveryDestinationView(
                model: model,
                destination: .collection(id),
                zoomNamespace: zoomNamespace,
                zoomCoordinator: zoomCoordinator
            )
        case .discoveryAllCollections:
            IOSDiscoveryAllCollectionsView(
                model: model,
                zoomNamespace: zoomNamespace,
                zoomCoordinator: zoomCoordinator
            )
        case .discoveryStudio(let id):
            IOSStudioProfileView(
                model: model,
                target: .curated(id),
                zoomNamespace: zoomNamespace,
                zoomCoordinator: zoomCoordinator
            )
        case .studioPerson(let personID, let fallbackName):
            IOSStudioProfileView(
                model: model,
                target: .person(id: personID, fallbackName: fallbackName),
                zoomNamespace: zoomNamespace,
                zoomCoordinator: zoomCoordinator
            )
        case .discoveryRanking(let id):
            IOSDiscoveryDestinationView(
                model: model,
                destination: .ranking(id),
                zoomNamespace: zoomNamespace,
                zoomCoordinator: zoomCoordinator
            )
        case .discoveryDarkHorses:
            IOSDiscoveryDestinationView(
                model: model,
                destination: .darkHorses,
                zoomNamespace: zoomNamespace,
                zoomCoordinator: zoomCoordinator
            )
        case .tagBrowse(let tag):
            IOSTagBrowseView(
                model: model,
                tag: tag,
                zoomNamespace: zoomNamespace,
                zoomCoordinator: zoomCoordinator
            )
        default:
            SharedRouteDestination(model: model, route: route)
                .toolbar(.visible, for: .navigationBar)
        }
    }
}

private extension View {
    func iosBrowseDestinations(
        model: AppModel,
        zoomNamespace: Namespace.ID? = nil,
        zoomCoordinator: IOSZoomCoordinator? = nil
    ) -> some View {
        navigationDestination(for: AppRoute.self) { route in
            IOSRouteDestination(
                model: model,
                route: route,
                zoomNamespace: zoomNamespace,
                zoomCoordinator: zoomCoordinator
            )
        }
    }
}

#if DEBUG
import DokiAI

@MainActor
private enum IOSDebugLaunch {
    static func apply(
        to model: AppModel,
        showAIChat: Binding<Bool>,
        showSettings: Binding<Bool>,
        settingsPath: Binding<[AppRoute]>
    ) {
        let arguments = ProcessInfo.processInfo.arguments
        let isDemoLaunch = ProcessInfo.processInfo.environment["DOKI_UI_TESTING"] == "1"
            || arguments.contains("--demo-open-ai-chat")
            || arguments.contains("--demo-open-ai-settings")
        guard isDemoLaunch else { return }

        func value(after flag: String) -> String? {
            guard let index = arguments.firstIndex(of: flag), index + 1 < arguments.count else { return nil }
            return arguments[index + 1]
        }

        if arguments.contains("--demo-open-ai-settings") {
            settingsPath.wrappedValue = [.aiSettings]
            showSettings.wrappedValue = true
            return
        }

        if arguments.contains("--demo-open-ai-chat") {
            if arguments.contains("--demo-ai-sample-messages") {
                _ = model.ai.saveAPIKey("sk-demo-fixture-preview", for: model.ai.activeProfile)
                let conv = AIConversationRecord(title: arguments.contains("--demo-ai-related-cards") ? "中二病也要谈恋爱系列补番" : "秋季新番闲聊")
                model.ai.conversations = [conv]
                model.ai.activeConversationID = conv.id
                if arguments.contains("--demo-ai-related-cards"), let subject = model.library.subjects.first {
                    model.ai.activePageContext = AIPageContext.subject(
                        id: subject.id,
                        title: subject.title,
                        year: subject.year > 0 ? subject.year : nil,
                        rating: subject.rating,
                        watchedEpisodes: 0,
                        totalEpisodes: subject.totalEpisodes > 0 ? subject.totalEpisodes : nil,
                        isFilm: SubjectSeriesPresentation.isFilm(subject)
                    )
                    model.ai.messages = [
                        AIMessageRecord(
                            conversationID: conv.id,
                            role: .user,
                            content: "按本篇→续作→剧场版的顺序帮我梳理一下补番路线"
                        ),
                        AIMessageRecord(
                            conversationID: conv.id,
                            role: .assistant,
                            content: "看的时候按「本篇 → 续作 → 剧场版」的顺序就顺啦～下方卡片按来源分组，点进详情返回会回到这里继续聊。",
                            modelID: "deepseek-flash",
                            providerKind: .deepseek,
                            toolStatusNotes: ["已梳理系列入坑路线图"],
                            richCards: [
                                .seriesRoadmap(AISeriesRoadmapCardData(seriesTitle: subject.title, steps: [
                                    .init(id: subject.id, title: subject.title, year: subject.year > 0 ? subject.year : 2012, note: "正传", status: .unwatched),
                                    .init(id: "bgm-2", title: "\(subject.title) 第二季", year: 2014, note: "续集", status: .unwatched),
                                    .init(id: "bgm-3", title: "\(subject.title) 剧场版", year: 2018, note: "剧场版", status: .unwatched)
                                ])),
                                .subject(AISubjectCardData(id: subject.id, title: subject.title, subtitle: "日常 · 搞笑", rating: subject.rating, year: subject.year > 0 ? subject.year : 2012, totalEpisodes: subject.totalEpisodes, section: .search, groupLabel: "「\(subject.title)」")),
                                .subject(AISubjectCardData(id: "bgm-2", title: "\(subject.title) 第二季", subtitle: "恋爱 · 校园", rating: 7.1, year: 2014, totalEpisodes: 13, section: .search, groupLabel: "「\(subject.title)」")),
                                .subject(AISubjectCardData(id: "bgm-3", title: "\(subject.title) 剧场版", subtitle: "恋爱 · 校园", rating: 7.4, year: 2018, totalEpisodes: 1, section: .recommendation, groupLabel: "看过的人也喜欢"))
                            ],
                            state: .completed
                        )
                    ]
                } else {
                model.ai.messages = [
                    AIMessageRecord(
                        conversationID: conv.id,
                        role: .user,
                        content: "你好呀，能用思考模式跟我聊聊挑新番的小技巧吗？"
                    ),
                    AIMessageRecord(
                        conversationID: conv.id,
                        role: .assistant,
                        content: "当然可以！挑新番其实不用纠结太久，给你 3 个很实用的小方法：\n\n1. **先看第一集前 10 分钟的节奏与作画气口**：演出舒服的作品通常下限很稳。\n2. **按制作厂牌和监督顺藤摸瓜**：喜欢一部作品，往往会连带喜欢同班底的新作。\n3. **避开剧透式评分焦虑**：先看自己当下想吃什么口味（下饭日常还是悬疑剧情）。",
                        reasoningContent: "用户希望获得轻松实用、简洁的挑新番建议，不需要罗列太长的行业术语，直接给出 3 条可落地的小技巧即可。",
                        modelID: "deepseek-flash",
                        providerKind: .deepseek,
                        state: .completed
                    )
                ]
                }
            }
            showAIChat.wrappedValue = true
            return
        }

        if let raw = value(after: "--demo-credit"), let id = Int(raw) {
            model.selectedTab = .discover
            model.discoverPath = [.credit(id, true)]
        } else if let raw = value(after: "--demo-person"), let id = Int(raw) {
            model.selectedTab = .discover
            model.discoverPath = [.credit(id, false)]
        } else if let raw = value(after: "--demo-studio"), let id = Int(raw) {
            model.selectedTab = .discover
            model.discoverPath = [
                .studioPerson(personID: id, fallbackName: value(after: "--demo-studio-name") ?? "动画厂牌")
            ]
        } else if let raw = value(after: "--demo-subject"), !raw.isEmpty {
            let demoRoute = value(after: "--demo-route")
            if demoRoute == nil || demoRoute == "detail" {
                model.selectedTab = .discover
                model.discoverPath = [.subject(raw)]
            }
        } else if value(after: "--demo-tab") == "calendar" {
            model.selectedTab = .calendar
        } else if value(after: "--demo-tab") == "catalog" {
            model.selectedTab = .catalog
        }
    }
}
#endif
