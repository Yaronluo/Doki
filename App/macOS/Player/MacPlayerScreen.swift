#if os(macOS)
import SwiftUI
import AVKit
import AppKit
import UniformTypeIdentifiers
import DokiCore
import DokiDanmaku
import DokiUI
import DokiAI
import DokiAppCore
import DokiPlayback
import DokiVideoEnhance

extension Notification.Name {
    static let dokiToggleMacFloatingPlayer = Notification.Name("dokiToggleMacFloatingPlayer")
    static let dokiMacSkipIntro = Notification.Name("dokiMacSkipIntro")
}

/// Unified macOS Netflix × 映匣 dark cinema playback stage:
/// - Hosts `MacPlaybackWaitOverlay` and `AVPlayerView` (controlsStyle = .none) in one dark window
/// - Auto-hiding translucent HUD with full-width `MacCinemaSeekBar` and `MacDanmakuInlineCapsule`
/// - Sliding right-side dark glass drawers for Episodes (16:9 stills) & Manual Sources
/// - Floating Netflix-style Skip Intro pill & Up Next episode card
struct MacPlayerScreen: View {
    @Bindable var model: AppModel
    private let fixedInitialRoute: PlaybackRoute?
    private let onCloseWindow: (() -> Void)?
    private let onUpdateChromeVisibility: ((Bool, Bool) -> Void)?
    private let onUpdateWindowTitle: ((String) -> Void)?
    private let onToggleFullScreen: (() -> Void)?
    private let onSetHiddenForFloating: ((Bool) -> Void)?
    private let debugInitialDrawer: MacPlayerDrawer?
    private let debugForceControlsVisible: Bool
    private let debugForceSkipIntro: Bool
    private let debugForceUpNext: Bool

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    @Environment(\.openURL) private var openURL
    @Environment(\.openSettings) private var openSettings

    @AppStorage("doki.mac.player.videoFill") private var videoFillRaw = MacPlayerVideoFill.fit.rawValue
    @AppStorage("doki.mac.player.singleClickTogglesPlayPause") private var singleClickTogglesPlayPause = true

    @State private var playerModel = PlayerViewModel()
    @State private var skipCoordinator = PlayerSkipCoordinator()
    @State private var skipActionDispatcher = PlayerSkipActionDispatcher()
    @State private var enhanceStore = VideoEnhancementStore.shared
    @State private var enhanceSession = VideoEnhancementSession(store: .shared, platform: .macOS)
    @State private var audioStore = AudioEnhancementStore.shared
    @State private var softSubtitleText: String?
    @State private var showNerdStats = false
    @State private var showFineTunePopover = false
    @State private var scrubPreview = PlaybackScrubPreviewController()
    @State private var isHoldingSpaceFastForward = false
    @State private var rateBeforeSpaceHold: Double?
    @State private var inputMonitorState = MacPlayerInputMonitorState()
    @State private var lastCanvasClickAt: Date = .distantPast
    @State private var pendingSingleClickTask: Task<Void, Never>?
    @State private var isFloatingMiniPlayer = false
    @State private var loadedRouteID: UUID?
    @State private var activeDrawer: MacPlayerDrawer?
    @State private var aiCompanionDraft = MacPlayerAICompanionDraftState()
    @State private var activeWatchAlongCue: AIWatchAlongCue?
    @State private var shownWatchAlongCueIDs: Set<String> = []
    @State private var watchAlongDismissTask: Task<Void, Never>?
    @State private var watchAlongEpisodeID: String?
    @State private var controlsVisible = true
    @State private var controlsHideTask: Task<Void, Never>?
    @State private var isHoveringTopBar = false
    @State private var isHoveringBottomBar = false
    @State private var isScrubbing = false
    @State private var openMenuCount = 0
    @State private var isFullScreen = false
    @State private var cachedEnergyCurve: DanmakuEnergyCurve = .empty

    @State private var volume: Float = 1.0
    @State private var isMuted = false
    @State private var currentRate: Double = 1.0
    @State private var danmakuMenuTick = 0

    @State private var statusNote: String?
    @State private var statusNoteTask: Task<Void, Never>?
    @State private var lastScreenshotURL: URL?

    @State private var sourceSwitchTask: Task<Void, Never>?
    @State private var sourceSwitchFeedback = SourceSwitchFeedback()
    @State private var sourceDrawerController = MacSourceDrawerController()
    @State private var manualResolveSwitchToken: UUID?
    @State private var isTransitioningSourceSwitch = false
    @State private var showSourceRestart = false
    @State private var pendingSourceRestart: (route: PlaybackRoute, originalRouteID: UUID)?
    @State private var pendingSwitchSuccess: (sourceName: String, token: UUID)?

    @State private var refreshedOnce = false
    @State private var refreshedURL: URL?
    @State private var adFilterBypassedRouteID: UUID?
    @State private var retryError: String?
    @State private var retryTask: Task<Void, Never>?
    @State private var recoveryTask: Task<Void, Never>?
    @State private var autoNextTask: Task<Void, Never>?
    @State private var searchRetryTick = 0

    private struct MacPlayerActionHUD: Equatable {
        let token: Int
        let systemImage: String
        let label: String
    }

    @State private var dismissedSkipIntroEpisodeID: String?
    @State private var dismissedUpNextEpisodeID: String?
    @State private var upNextCountdown: Int?
    @State private var showKeywordPrompt = false
    @State private var keywordPromptText = ""
    @State private var containerWidth: CGFloat = 1120
    @State private var lastPointerMoveAt: Date = .distantPast
    @State private var isNativeMenuTracking = false
    @State private var lastNativeMenuEndedAt: Date = .distantPast
    @State private var actionHUD: MacPlayerActionHUD?
    @State private var actionHUDTick = 0
    @State private var actionHUDTask: Task<Void, Never>?

    init(
        model: AppModel,
        onCloseWindow: (() -> Void)? = nil,
        onUpdateChromeVisibility: ((Bool, Bool) -> Void)? = nil,
        onUpdateWindowTitle: ((String) -> Void)? = nil,
        onToggleFullScreen: (() -> Void)? = nil,
        onSetHiddenForFloating: ((Bool) -> Void)? = nil,
        debugInitialDrawer: MacPlayerDrawer? = nil,
        debugForceControlsVisible: Bool = false,
        debugForceSkipIntro: Bool = false,
        debugForceUpNext: Bool = false
    ) {
        self.model = model
        self.fixedInitialRoute = nil
        self.onCloseWindow = onCloseWindow
        self.onUpdateChromeVisibility = onUpdateChromeVisibility
        self.onUpdateWindowTitle = onUpdateWindowTitle
        self.onToggleFullScreen = onToggleFullScreen
        self.onSetHiddenForFloating = onSetHiddenForFloating
        self.debugInitialDrawer = debugInitialDrawer
        self.debugForceControlsVisible = debugForceControlsVisible
        self.debugForceSkipIntro = debugForceSkipIntro
        self.debugForceUpNext = debugForceUpNext
        _activeDrawer = State(initialValue: debugInitialDrawer)
    }

    init(
        model: AppModel,
        route: PlaybackRoute,
        debugInitialDrawer: MacPlayerDrawer? = nil,
        debugForceControlsVisible: Bool = false,
        debugForceSkipIntro: Bool = false,
        debugForceUpNext: Bool = false
    ) {
        self.model = model
        self.fixedInitialRoute = route
        self.onCloseWindow = nil
        self.onUpdateChromeVisibility = nil
        self.onUpdateWindowTitle = nil
        self.onToggleFullScreen = nil
        self.onSetHiddenForFloating = nil
        self.debugInitialDrawer = debugInitialDrawer
        self.debugForceControlsVisible = debugForceControlsVisible
        self.debugForceSkipIntro = debugForceSkipIntro
        self.debugForceUpNext = debugForceUpNext
        _activeDrawer = State(initialValue: debugInitialDrawer)
    }

    // MARK: - Active Session State

    private var activeSelection: DirectSourceSelection? {
        model.sourceSelection
    }

    private var activeRoute: PlaybackRoute? {
        if activeSelection != nil { return nil }
        return model.playerRoute ?? fixedInitialRoute
    }

    private var currentSubject: Subject? {
        if let selection = activeSelection { return selection.subject }
        if let route = activeRoute { return model.playbackSubject(for: route) }
        return nil
    }

    private var episode: Episode? {
        if let selection = activeSelection { return selection.episode }
        if let route = activeRoute { return model.playbackEpisode(for: route) }
        return nil
    }

    private var episodes: [Episode] {
        guard let subject = currentSubject else { return [] }
        return model.episodes(for: subject).sorted { $0.sort < $1.sort }
    }

    private var nextEpisode: Episode? {
        guard let currentID = activeRoute?.episodeID ?? activeSelection?.episode.id else { return nil }
        let eps = episodes
        guard let idx = eps.firstIndex(where: { $0.id == currentID }), idx + 1 < eps.count else { return nil }
        return eps[idx + 1]
    }

    private var mediaURL: URL? {
        guard let route = activeRoute else { return nil }
        return refreshedURL ?? route.mediaURL ?? (route.isRealSourcePreview ? nil : model.demoMediaURL)
    }

    private var videoFill: MacPlayerVideoFill {
        MacPlayerVideoFill(rawValue: videoFillRaw) ?? .fit
    }

    private var playbackDanmakuPreferences: DanmakuPreferences {
        var preferences = model.danmakuPreferences
        if let route = activeRoute, route.isRealSourcePreview {
            preferences.offsetSeconds = model.danmakuOffset(forSourceID: route.sourceID)
        }
        return preferences
    }

    private var shouldShowDanmaku: Bool {
        model.danmakuPreferences.enabled
            && !playerModel.isExternalPlaybackActive
            && playerModel.hasPresentedVideo
            && playerModel.phase != .failed
            && playerModel.phase != .ended
            && playerModel.phase != .cancelled
            && playerModel.phase != .idle
    }

    private var currentTimeline: DanmakuTimeline? {
        if let episode, let t = model.timeline(for: episode) { return t }
        if let route = activeRoute, let offline = model.offlinePackTimelines[route.episodeID] { return offline }
        return nil
    }

    private var activeSubjectTitle: String {
        activeSelection?.subject.title ?? activeRoute?.subjectTitle ?? currentSubject?.title ?? ""
    }

    private var activeEpisodeLine: String {
        if let selection = activeSelection {
            return model.episodeFullLine(for: selection.episode, in: selection.subject)
        }
        if let route = activeRoute {
            if let episode {
                return model.episodeFullLine(for: episode, in: currentSubject)
            }
            return EpisodeDisplayFormatter.fullLine(
                sort: route.displaySort,
                title: route.episodeTitle,
                ordinal: route.episodeNumber,
                isMovie: EpisodeDisplayFormatter.isMovieSubject(currentSubject)
            )
        }
        return ""
    }

    private var showsWaitOverlay: Bool {
        if activeSelection != nil { return true }
        guard let route = activeRoute else { return true }
        guard mediaURL != nil, playerModel.failure == nil else { return false }
        if isTransitioningSourceSwitch || recoveryTask != nil { return false }
        if route.isRealSourcePreview {
            return !playerModel.hasPresentedVideo
        }
        return false
    }

    private var isHoveringControls: Bool {
        isHoveringTopBar || isHoveringBottomBar
    }

    private var showsPauseControl: Bool {
        MacPlayerCinemaLogic.shouldShowPauseControl(
            phase: playerModel.phase,
            playWhenReady: playerModel.playWhenReady
        )
    }

    private var energyCurveCacheKey: String {
        guard model.playbackPreferences.showDanmakuEnergyCurve, let route = activeRoute else { return "off" }
        let dur = Int(PlayerSkipTiming.effectiveEpisodeDuration(
            playerDuration: playerModel.duration,
            routeDuration: route.durationSeconds
        ).rounded())
        let timelineID = currentTimeline?.instanceID.uuidString ?? "none"
        return "\(timelineID)|\(dur)|\(model.danmakuRevision)"
    }

    private var isChromeVisible: Bool {
        if debugForceControlsVisible { return true }
        if showsWaitOverlay || playerModel.failure != nil { return true }
        if activeDrawer != nil || isScrubbing || openMenuCount > 0 { return true }
        // Do not flash the full HUD + traffic lights during brief buffering or OP/ED seeks.
        if MacPlayerCinemaLogic.shouldForceChromeVisible(phase: playerModel.phase) { return true }
        return controlsVisible
    }

    private var shortcutsEnabled: Bool {
        !showKeywordPrompt && activeDrawer != .danmaku && activeDrawer != .sources && activeDrawer != .ai
    }

    private var sourceSearchTaskKey: String {
        let id = activeSelection?.id.uuidString ?? "none"
        let auto = activeSelection?.autoStart ?? false
        let prev = activeSelection?.previousSourceID ?? ""
        return "\(id)-\(auto)-\(prev)-\(searchRetryTick)"
    }

    // MARK: - Body

    var body: some View {
        stageWithAlerts
    }

    private var stageWithHoverAndActivity: some View {
        stageContent
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { containerWidth = $0 }
            .onContinuousHover { phase in
                switch phase {
                case .active:
                    revealControlsAndScheduleHide()
                case .ended:
                    isHoveringTopBar = false
                    isHoveringBottomBar = false
                    scheduleControlsAutoHide()
                }
            }
            .preferredColorScheme(.dark)
            .accessibilityIdentifier("mac-player-root")
            .userActivity(DokiHandoffActivity.playActivityType, isActive: activeRoute != nil) { activity in
                guard let route = activeRoute else { return }
                let built = DokiHandoffActivity.makePlayActivity(
                    subjectID: route.subjectID,
                    episodeID: route.episodeID,
                    title: "\(route.subjectTitle) \(EpisodeDisplayFormatter.shortLabel(sort: route.displaySort))",
                    positionSeconds: playerModel.currentTime,
                    sourceID: route.sourceID,
                    danmakuOffset: model.danmakuOffset(forSourceID: route.sourceID)
                )
                activity.title = built.title
                activity.userInfo = built.userInfo
                activity.requiredUserInfoKeys = built.requiredUserInfoKeys
                activity.isEligibleForHandoff = true
                activity.isEligibleForSearch = false
                activity.targetContentIdentifier = "play:\(route.episodeID)"
            }
            .modifier(MacPlayerLifecycleModifier(
                onAppearAction: handleAppear,
                onDisappearAction: tearDownSession
            ))
    }

    private var stageWithTasks: some View {
        stageWithHoverAndActivity
            .task(id: sourceSearchTaskKey) {
                await runSourceSelectionTask()
            }
            .task(id: activeRoute?.subjectID ?? activeSelection?.subject.id ?? "") {
                let sid = activeRoute?.subjectID ?? activeSelection?.subject.id ?? ""
                guard !sid.isEmpty else { return }
                let eid = activeRoute?.episodeID ?? activeSelection?.episode.id ?? ""
                if model.subject(id: sid) == nil || (!eid.isEmpty && model.episode(id: eid) == nil) {
                    await model.refreshSubjectMetadata(sid)
                }
            }
            .task(id: "\(activeRoute?.episodeID ?? "")|\(model.danmakuPreferences.enabled)|\(model.danmakuPreferences.textConversion.rawValue)|\(model.catalogSubjects[activeRoute?.subjectID ?? ""] != nil)") {
                if activeRoute != nil, let episode {
                    await model.loadRealDanmaku(episode)
                    refreshSkipPlan()
                }
            }
            .task(id: energyCurveCacheKey) {
                if model.playbackPreferences.showDanmakuEnergyCurve, let route = activeRoute {
                    let duration = PlayerSkipTiming.effectiveEpisodeDuration(
                        playerDuration: playerModel.duration,
                        routeDuration: route.durationSeconds
                    )
                    cachedEnergyCurve = DanmakuEnergyCurve.compute(from: currentTimeline, duration: duration)
                } else {
                    cachedEnergyCurve = .empty
                }
            }
            .task(id: "\(activeRoute?.id.uuidString ?? "")|\(Int(PlayerSkipTiming.effectiveEpisodeDuration(playerDuration: playerModel.duration, routeDuration: activeRoute?.durationSeconds ?? 0)))") {
                prepareSkipPlan()
            }
            .onChange(of: model.danmakuRevision) { _, _ in
                refreshSkipPlan()
            }
            .onChange(of: model.subjectTrackPreferences[activeRoute?.subjectID ?? ""]) { _, _ in
                refreshSkipPlan()
            }
            .onChange(of: model.playbackPreferences) { _, _ in
                refreshSkipPlan()
            }
            .background {
                MacSourceAuditClock(
                    clock: playerModel.clock,
                    episodeKey: "\(activeRoute?.id.uuidString ?? "")|\(episode?.id ?? "")",
                    networkAllowed: { sourceAuditNetworkAllowed },
                    onSync: { allowed in
                        model.syncSourceAuditNetworkAccess(
                            allowed: allowed,
                            subject: currentSubject,
                            episode: episode
                        )
                    }
                )
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
    }

    private var stageWithObservers: some View {
        stageWithTasks
            .onChange(of: model.pendingResolvedRoute?.id) { _, _ in
                promotePendingResolvedRouteIfReady()
            }
            .onChange(of: model.sourceSelection?.id) { _, _ in
                promotePendingResolvedRouteIfReady()
                if let selection = model.sourceSelection, !selection.autoStart {
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                        activeDrawer = .sources
                    }
                }
                syncWindowTitle()
            }
            .onChange(of: model.playerRoute?.id) { _, _ in
                guard let next = model.playerRoute, next.id != loadedRouteID else { return }
                resetTransientRouteState()
                if !model.sourceAuditMatchesEpisode(next.episodeID) {
                    model.stopSourceAudit()
                }
                syncRouteLoaded(next)
                syncWindowTitle()
            }
            .onChange(of: isChromeVisible) { _, visible in
                onUpdateChromeVisibility?(visible, isFullScreen)
                if !visible && !showsWaitOverlay && playerModel.phase == .playing && !debugForceControlsVisible {
                    NSCursor.setHiddenUntilMouseMoves(true)
                }
            }
            .onChange(of: playerModel.hasPresentedVideo) { _, ready in
                handleVideoPresentedChanged(ready)
            }
            .onChange(of: playerModel.phase) { _, phase in
                handlePhaseChanged(phase)
            }
            .onChange(of: model.automaticPlaybackError != nil) { _, hasError in
                if hasError, let selection = activeSelection {
                    model.ensureSourceAuditStarted(subject: selection.subject, episode: selection.episode, allowNetwork: true, prioritize: true)
                }
            }
    }

    private var stageWithAlerts: some View {
        stageWithObservers
            .alert("无法接上当前进度", isPresented: $showSourceRestart, presenting: pendingSourceRestart) { request in
                Button("继续看原线路", role: .cancel) {
                    model.directPlaybackOrigins[request.route.id] = nil
                    pendingSourceRestart = nil
                }
                Button("从头播放") {
                    pendingSourceRestart = nil
                    guard activeRoute?.id == request.originalRouteID else {
                        model.directPlaybackOrigins[request.route.id] = nil
                        return
                    }
                    var route = request.route
                    route.sourceSwitchStart = .restart
                    loadMedia(route: route)
                }
            } message: { request in
                Text("「\(request.route.sourceDisplayName)」无法从当前进度继续。")
            }
            .alert("修改片源搜索词", isPresented: $showKeywordPrompt) {
                TextField("输入作品别名或译名", text: $keywordPromptText)
                Button("重新搜索") {
                    applySearchKeyword(keywordPromptText)
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("用于当前作品在各片源站点的关键词匹配")
            }
            .onReceive(NotificationCenter.default.publisher(for: .dokiToggleMacFloatingPlayer)) { _ in
                toggleFloating()
            }
            .onReceive(NotificationCenter.default.publisher(for: .dokiMacSkipIntro)) { _ in
                skipIntro()
            }
            .onReceive(NotificationCenter.default.publisher(for: .dokiMacToggleAIContextDrawer)) { _ in
                guard !showsWaitOverlay, !isFloatingMiniPlayer,
                      let playerWin = inputMonitorState.playerWindow,
                      NSApp.keyWindow === playerWin else { return }
                toggleDrawer(.ai)
            }
            .onReceive(NotificationCenter.default.publisher(for: NSMenu.didBeginTrackingNotification)) { _ in
                isNativeMenuTracking = true
            }
            .onReceive(NotificationCenter.default.publisher(for: NSMenu.didEndTrackingNotification)) { _ in
                isNativeMenuTracking = false
                lastNativeMenuEndedAt = Date()
            }
            .onReceive(NotificationCenter.default.publisher(for: .dokiMacPlayerFullScreenChanged)) { note in
                if let flag = note.object as? Bool {
                    isFullScreen = flag
                    onUpdateChromeVisibility?(isChromeVisible, flag)
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { note in
                if let resignedWindow = note.object as? NSWindow,
                   let playerWindow = inputMonitorState.playerWindow,
                   resignedWindow === playerWindow {
                    endTransientKeyHolds()
                }
            }
            .onAppear { installSpaceHoldMonitor() }
            .onDisappear { removeSpaceHoldMonitor() }
    }

    @ViewBuilder
    private var stageContent: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            // 1. Video + Danmaku Stage
            if let route = activeRoute {
                videoStage(route: route)
            }

            // 2. Immersive Preparation / First-Frame Wait Stage
            DokiPlaybackWaitTransitionStage(
                isShowing: showsWaitOverlay,
                allowsPrismLeave: activeRoute != nil && playerModel.failure == nil
            ) {
                MacPlaybackWaitOverlay(
                    model: model,
                    selection: activeSelection,
                    subject: currentSubject,
                    subjectTitle: activeSubjectTitle,
                    episodeID: activeSelection?.episode.id ?? activeRoute?.episodeID ?? "",
                    episodeLine: activeEpisodeLine,
                    isFirstFrameLoading: activeSelection == nil && activeRoute != nil,
                    statusText: activeSelection != nil ? model.automaticPlaybackStatus : "正在缓冲视频首帧",
                    isFullScreen: isFullScreen,
                    isDrawerOpen: activeDrawer == .sources,
                    onCancel: { closePlayer() },
                    onRetryAuto: { retryAutoSearch() },
                    onOpenManualSources: { toggleDrawer(.sources) },
                    onSwitchToAuto: { switchWaitToAuto() },
                    onEditKeyword: { openKeywordPrompt() },
                    onOpenSourceSettings: {
                        closePlayer()
                        MacSettingsRouter.shared.select(.playback)
                        openSettings()
                    }
                )
            }

            // 3. Playback Failure Overlay
            if !showsWaitOverlay, let route = activeRoute, let failure = playerModel.failure,
               recoveryTask == nil, retryTask == nil {
                playbackFailureOverlay(route: route, failure: failure)
            }

            // 4. Floating Cinema HUD (Top & Bottom Chrome)
            if !showsWaitOverlay, let route = activeRoute, playerModel.failure == nil {
                cinemaHUDOverlay(route: route)
                    .opacity(isChromeVisible && activeDrawer == nil ? 1 : 0)
                    .allowsHitTesting(isChromeVisible && activeDrawer == nil)
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: isChromeVisible)
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: activeDrawer != nil)
            }

            // 5. Floating Skip Intro Pill & Episode-End Up Next Card
            floatingActionOverlay

            // 6. Top-Center Non-blocking Source Switch HUD & Status Toast
            topFeedbackOverlay

            // 6.5. Centered Transient Keyboard / Action Feedback HUD
            actionHUDOverlay

            // 7. Right-Side Sliding Drawer (Episodes / Sources)
            drawerOverlay

            if let cue = activeWatchAlongCue,
               model.ai.watchAlongBubblesEnabled,
               activeDrawer == nil,
               !showsWaitOverlay {
                VStack {
                    Spacer()
                    HStack {
                        MacPlayerWatchAlongBubble(
                            persona: model.ai.activePersona,
                            text: cue.text,
                            reduceTransparency: reduceTransparency,
                            onTap: {
                                watchAlongDismissTask?.cancel()
                                activeWatchAlongCue = nil
                                toggleDrawer(.ai)
                            },
                            onDismiss: {
                                watchAlongDismissTask?.cancel()
                                activeWatchAlongCue = nil
                            }
                        )
                        Spacer()
                    }
                    .padding(.leading, 22)
                    .padding(.bottom, isChromeVisible ? 98 : 28)
                }
                .transition(.move(edge: .leading).combined(with: .opacity))
            }

            // 8. Hidden Keyboard Shortcut Bridge (keeps shortcuts active even when HUD is faded)
            keyboardShortcutBridge
        }
        .task(id: "\(model.ai.watchAlongBubblesEnabled)|\(episode?.id ?? "")|\(model.ai.activePersona.id)") {
            watchAlongDismissTask?.cancel()
            watchAlongDismissTask = nil
            activeWatchAlongCue = nil
            guard model.ai.watchAlongBubblesEnabled,
                  let subject = currentSubject,
                  let ep = episode else {
                return
            }
            if watchAlongEpisodeID != ep.id {
                watchAlongEpisodeID = ep.id
                shownWatchAlongCueIDs.removeAll()
            }
            let hotspots = AIPlayerSceneSnapshotBuilder.hotspotFractions(
                from: currentTimeline,
                duration: PlayerSkipTiming.effectiveEpisodeDuration(
                    playerDuration: playerModel.duration,
                    routeDuration: activeRoute?.durationSeconds ?? ep.durationSeconds
                )
            )
            await model.ai.prepareWatchAlongCues(
                subjectTitle: subject.title,
                episodeID: ep.id,
                episodeLabel: model.episodeShortLabel(for: ep, in: subject),
                episodeTitle: ep.title,
                episodeSynopsis: ep.synopsis,
                hotspotFractions: hotspots
            )
            while !Task.isCancelled && model.ai.watchAlongBubblesEnabled {
                evaluateWatchAlongCueIfNeeded()
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    @ViewBuilder
    private var floatingActionOverlay: some View {
        MacPlayerFloatingPromptObserver(
            clock: playerModel.clock,
            phase: playerModel.phase,
            hasPresentedVideo: playerModel.hasPresentedVideo,
            showsWaitOverlay: showsWaitOverlay,
            drawerOpen: activeDrawer != nil,
            activeRoute: activeRoute,
            nextEpisode: nextEpisode,
            skipCoordinator: skipCoordinator,
            preferences: activeRoute.map { model.effectivePlaybackPreferences(for: $0.subjectID) } ?? model.playbackPreferences,
            fallbackSkipSeconds: activeRoute.flatMap { model.effectiveManualSkipIntroSeconds(for: $0.subjectID) },
            dismissedSkipIntroEpisodeID: dismissedSkipIntroEpisodeID,
            dismissedUpNextEpisodeID: dismissedUpNextEpisodeID,
            debugForceSkipIntro: debugForceSkipIntro,
            debugForceUpNext: debugForceUpNext,
            isChromeVisible: isChromeVisible,
            onAutoAction: handleSkipAutoAction,
            upNextCard: { next in upNextFloatingCard(next: next) },
            smartSkipView: { prompt in smartSkipFloatingView(prompt: prompt) },
            skipIntroPill: { skip in skipIntroFloatingPill(seconds: skip) },
            implicitSavePill: { suggestedDelta in implicitOffsetSavePill(delta: suggestedDelta) }
        )
    }

    private var topFeedbackOverlay: some View {
        VStack(spacing: 8) {
            if let switchTitle = sourceSwitchFeedback.titleText {
                macSourceSwitchHUDCard(title: switchTitle)
            }
            if playerModel.silentStallNeedsBackupSwitch {
                HStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.orange)
                    Text("当前线路画面疑似卡死，可切备用源继续")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.94))
                    Button("换备用源") {
                        playerModel.dismissSilentStallBackupBanner()
                        if let currentRuleID = activeRoute.flatMap({ model.directPlaybackOrigins[$0.id]?.rule.id }),
                           let ep = episode,
                           let nextRule = model.onlineRules.first(where: {
                               let st = model.effectiveSourceStatus(for: $0, episode: ep)
                               return $0.supported && $0.id != currentRuleID && model.isOnlineRuleEnabled($0.id)
                               && (st == .ready || st == .played)
                           }) {
                            beginInlineSourceSwitch(to: nextRule)
                        } else {
                            toggleDrawer(.sources)
                        }
                    }
                    .buttonStyle(MacCinemaPillButtonStyle(emphasis: .primaryWhite, height: 24, horizontalPadding: 10, reduceTransparency: reduceTransparency))
                    Button("忽略") {
                        playerModel.dismissSilentStallBackupBanner()
                    }
                    .buttonStyle(.borderless)
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.75))
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .macCinemaGlass(in: Capsule(), reduceTransparency: reduceTransparency, prominent: true)
                .accessibilityIdentifier("mac-silent-stall-banner")
            }
            if isHoldingSpaceFastForward {
                let speed = min(max(model.playbackPreferences.holdFastForwardSpeed, 1.5), 2.0)
                Label("\(String(format: "%.2g×", speed)) 倍速快进中（松开恢复）", systemImage: "forward.fill")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .macCinemaGlass(in: Capsule(), reduceTransparency: reduceTransparency, prominent: true)
                    .accessibilityIdentifier("mac-space-fast-forward-hud")
            }
            if let badge = playerModel.abLoop.badgeText ?? playerModel.sleepTimer.statusBadge {
                Text(badge)
                    .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.92))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .macCinemaGlass(in: Capsule(), reduceTransparency: reduceTransparency, prominent: false)
            }
            if let statusNote {
                floatingToastPill(note: statusNote)
            }
        }
        .padding(.top, isChromeVisible ? 54 : 18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: statusNote != nil)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: sourceSwitchFeedback.titleText != nil)
    }

    private var actionHUDOverlay: some View {
        ZStack {
            if let hud = actionHUD {
                HStack(spacing: 10) {
                    Image(systemName: hud.systemImage)
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(.white)
                    if !hud.label.isEmpty {
                        Text(hud.label)
                            .font(.system(size: 14, weight: .semibold).monospacedDigit())
                            .foregroundStyle(.white)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
                .macCinemaGlass(in: Capsule(), reduceTransparency: reduceTransparency, prominent: true)
                .shadow(color: .black.opacity(0.38), radius: 14, y: 4)
                .id(hud.token)
                .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.88)))
            }
        }
        .allowsHitTesting(false)
        .animation(reduceMotion ? nil : MacMotion.micro, value: actionHUD)
    }

    @ViewBuilder
    private var drawerOverlay: some View {
        ZStack(alignment: .trailing) {
            if let drawer = activeDrawer {
                Color.black.opacity(drawer == .danmaku ? 0.06 : 0.38)
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture { closeDrawer() }
                    .transition(.opacity)

                MacPlayerDrawerHost(
                    model: model,
                    sourceController: sourceDrawerController,
                    drawer: drawer,
                    subject: currentSubject,
                    episodes: episodes,
                    currentEpisodeID: activeRoute?.episodeID ?? activeSelection?.episode.id ?? "",
                    currentEpisode: episode,
                    currentSourceID: activeRoute?.isRealSourcePreview == true ? activeRoute?.sourceID : nil,
                    currentSourceName: activeRoute?.sourceDisplayName,
                    currentResolutionText: playerModel.videoResolutionText,
                    currentSourceIsPlaying: activeRoute != nil && playerModel.hasPresentedVideo && playerModel.failure == nil,
                    videoDuration: playerModel.duration > 0 ? playerModel.duration : activeRoute?.durationSeconds,
                    switchingTargetRuleID: sourceSwitchFeedback.activeTargetRuleID,
                    switchingTargetName: sourceSwitchFeedback.activeSourceName,
                    drawerWidth: MacPlayerCinemaLogic.drawerWidth(for: containerWidth),
                    reduceTransparency: reduceTransparency,
                    onClose: { closeDrawer() },
                    onSelectEpisode: { ep in
                        closeDrawer()
                        guard ep.id != (activeRoute?.episodeID ?? activeSelection?.episode.id) else { return }
                        startEpisode(ep)
                    },
                    onSelectFallbackSourceRule: { rule in
                        handleSelectSourceRule(rule)
                    },
                    onResolveSourceStarted: { rule, item in
                        handleManualResolveStarted(rule: rule, item: item)
                    },
                    onResolveSourceFailed: { rule, message in
                        handleManualResolveFailed(rule: rule, message: message)
                    },
                    onResolvedSourceRoute: { route in
                        handleManualSourceResolved(route)
                    },
                    onCancelSourceSwitch: { cancelActiveSourceSwitch() },
                    onApplySearchKeyword: { keyword in
                        applySearchKeyword(keyword)
                    },
                    onDanmakuChanged: { danmakuMenuTick &+= 1 },
                    aiDraft: aiCompanionDraft,
                    currentTimeSecondsProvider: { Int(playerModel.currentTime) },
                    onCaptureAIFrame: {
                        await captureFrameForAI()
                    },
                    onSeekToTime: { seconds in
                        Task { _ = await playerModel.seek(to: Double(seconds), exact: false) }
                    },
                    onOpenAISettings: {
                        MacSettingsRouter.shared.select(.ai)
                        openSettings()
                    }
                )
                .ignoresSafeArea()
                .transition(.move(edge: .trailing))
            }
        }
    }

    private func handleAppear() {
        currentRate = model.playbackPreferences.initialPlaybackSpeed
        volume = playerModel.player.volume
        isMuted = playerModel.player.isMuted
        model.sourceAuditMayUseNetwork = sourceAuditNetworkAllowed
        if let selection = activeSelection, !selection.autoStart, activeDrawer == nil {
            activeDrawer = .sources
        }
        if let route = activeRoute {
            syncRouteLoaded(route)
        }
        syncWindowTitle()
        model.activePlayerSceneSnapshotProvider = { [playerModel, model] in
            guard let subject = currentSubject, let ep = episode else { return nil }
            let dur = PlayerSkipTiming.effectiveEpisodeDuration(
                playerDuration: playerModel.duration,
                routeDuration: activeRoute?.durationSeconds ?? ep.durationSeconds
            )
            return AIPlayerSceneSnapshotBuilder.build(
                subjectID: subject.id,
                subjectTitle: subject.title,
                episodeID: ep.id,
                episodeLabel: model.episodeShortLabel(for: ep, in: subject),
                currentTimeSeconds: playerModel.currentTime,
                durationSeconds: dur,
                danmakuTimeline: currentTimeline,
                externalSubtitles: playerModel.externalSubtitleTrack,
                subtitleOffsetSeconds: playerModel.externalSubtitleOffsetSeconds
            )
        }
        onUpdateChromeVisibility?(isChromeVisible, isFullScreen)
        scheduleControlsAutoHide()
    }

    private func handleVideoPresentedChanged(_ ready: Bool) {
        model.syncSourceAuditNetworkAccess(
            allowed: sourceAuditNetworkAllowed,
            subject: currentSubject,
            episode: episode,
            startIfEligible: ready
        )
        if ready {
            isTransitioningSourceSwitch = false
            if let pending = pendingSwitchSuccess {
                pendingSwitchSuccess = nil
                sourceSwitchFeedback.markSucceeded(sourceName: pending.sourceName, token: pending.token, resumeSeconds: playerModel.playbackPosition)
            }
            scheduleControlsAutoHide()
        }
    }

    private func handlePhaseChanged(_ phase: PlaybackPhase) {
        model.syncSourceAuditNetworkAccess(
            allowed: sourceAuditNetworkAllowed,
            subject: currentSubject,
            episode: episode
        )
        if phase == .failed || phase == .cancelled || phase == .ended {
            isTransitioningSourceSwitch = false
            if let pending = pendingSwitchSuccess {
                pendingSwitchSuccess = nil
                sourceSwitchFeedback.cancel(token: pending.token)
            }
        }
        if phase == .playing {
            scheduleControlsAutoHide()
        }
        if phase == .failed, let route = activeRoute {
            let environmentFailure = playerModel.failure.map {
                AppModel.isEnvironmentPlaybackFailure($0.message)
            } ?? false
            if route.isRealSourcePreview, !environmentFailure {
                if !refreshedOnce {
                    retrySameLine()
                } else if (model.directPlaybackOrigins[route.id]?.recoveryCount ?? 0) < 2 {
                    autoSwitchAfterFailure()
                } else if let subject = currentSubject, let ep = episode {
                    model.ensureSourceAuditStarted(subject: subject, episode: ep, allowNetwork: true, prioritize: true)
                }
            } else if route.isRealSourcePreview, let subject = currentSubject, let ep = episode {
                model.ensureSourceAuditStarted(subject: subject, episode: ep, allowNetwork: true, prioritize: true)
            }
        }
    }

    // MARK: - Video & Danmaku Canvas

    @ViewBuilder
    private func videoStage(route: PlaybackRoute) -> some View {
        ZStack {
            if mediaURL == nil {
                VStack(spacing: 12) {
                    Image(systemName: "film.stack")
                        .font(.system(size: 32, weight: .light))
                        .foregroundStyle(.white.opacity(0.55))
                    Text(route.isRealSourcePreview ? "地址缺失" : "演示样片未打包")
                        .font(.headline)
                        .foregroundStyle(.white.opacity(0.86))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                MacAVPlayerView(
                    player: playerModel.player,
                    videoGravity: videoFill.gravity,
                    onVideoPresentation: { playerModel.videoPresentationChanged($0) },
                    onItemReady: { item in
                        let dur = playerModel.duration > 2 ? playerModel.duration : route.durationSeconds
                        scrubPreview.attach(asset: item.asset, duration: dur, isLive: !dur.isFinite || dur <= 2)
                    }
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .allowsHitTesting(false)
                .background(MacPlayerWindowResolver { window in
                    inputMonitorState.playerWindow = window
                })
                .overlay {
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture(count: 1) {
                            guard !showsWaitOverlay else { return }
                            if activeDrawer != nil {
                                pendingSingleClickTask?.cancel()
                                pendingSingleClickTask = nil
                                lastCanvasClickAt = .distantPast
                                closeDrawer()
                                return
                            }
                            let now = Date()
                            if now.timeIntervalSince(lastCanvasClickAt) <= MacPlayerGestureLogic.doubleClickDisambiguationDelay {
                                pendingSingleClickTask?.cancel()
                                pendingSingleClickTask = nil
                                lastCanvasClickAt = .distantPast
                                toggleFullScreen()
                                return
                            }
                            lastCanvasClickAt = now
                            pendingSingleClickTask?.cancel()
                            let shouldTogglePlay = singleClickTogglesPlayPause
                            pendingSingleClickTask = Task { @MainActor in
                                try? await Task.sleep(for: .milliseconds(Int(MacPlayerGestureLogic.doubleClickDisambiguationDelay * 1000)))
                                guard !Task.isCancelled else { return }
                                if shouldTogglePlay {
                                    togglePlayPause()
                                    revealControlsAndScheduleHide()
                                } else if controlsVisible {
                                    controlsVisible = false
                                    controlsHideTask?.cancel()
                                    onUpdateChromeVisibility?(false, isFullScreen)
                                } else {
                                    revealControlsAndScheduleHide()
                                }
                            }
                        }
                }
                .overlay {
                    MacMetalVideoOverlay(
                        player: playerModel.player,
                        session: enhanceSession,
                        videoGravity: videoFill.gravity,
                        isFloatingMiniPlayer: isFloatingMiniPlayer,
                        isVisible: !showsWaitOverlay && !isFloatingMiniPlayer,
                        preset: enhanceStore.preset,
                        debandStrength: enhanceStore.debandStrength,
                        colorStyle: enhanceStore.colorStyle,
                        sdrToHDR: enhanceStore.sdrToHDR,
                        hdrStrength: enhanceStore.hdrStrength,
                        hdrDynamicMetadataEnabled: enhanceStore.hdrDynamicMetadataEnabled,
                        hdrToneMappingForSDRDisplay: enhanceStore.hdrToneMappingForSDRDisplay,
                        antiRingingEnabled: enhanceStore.antiRingingEnabled,
                        chromaMode: enhanceStore.chromaMode,
                        autoCropLetterbox: enhanceStore.autoCropLetterbox,
                        fineTune: enhanceStore.fineTune,
                        videoOutputLeadSeconds: playerModel.audioVideoLeadSeconds,
                        compareSplitEnabled: enhanceStore.compareSplitEnabled,
                        splitPosition: enhanceStore.splitPosition,
                        isHoldingOriginal: enhanceStore.isHoldingOriginal,
                        onNotice: { notice in
                            showToast(notice)
                        },
                        onVideoFrameStalled: {
                            playerModel.reportExternalVideoFrameStall()
                        },
                        onSoftSubtitleChanged: { text in
                            softSubtitleText = text
                        }
                    )
                    .allowsHitTesting(false)
                }
                .overlay {
                    if let tl = currentTimeline {
                        MacDanmakuOverlayHost(
                            timeline: tl,
                            preferences: {
                                var prefs = playbackDanmakuPreferences
                                if !shouldShowDanmaku { prefs.enabled = false }
                                return prefs
                            }(),
                            reduceMotion: reduceMotion,
                            isActive: shouldShowDanmaku && playerModel.phase == .playing,
                            playbackRate: currentRate,
                            mediaTime: { playerModel.player.currentTime().seconds }
                        )
                        .padding(.top, MacPlayerCinemaLogic.danmakuTopSafeInset(isFullScreen: isFullScreen))
                        .allowsHitTesting(false)
                    }
                }
                .overlay {
                    if playerModel.externalSubtitleTrack != nil {
                        MacExternalSubtitleObserver(
                            playerModel: playerModel,
                            clock: playerModel.clock,
                            bottomPadding: isChromeVisible ? 96 : 36
                        )
                    } else if let softText = softSubtitleText, !softText.isEmpty {
                        ExternalSubtitleOverlayView(
                            text: softText,
                            bottomPadding: isChromeVisible ? 96 : 36,
                            fontSize: 22
                        )
                    }
                }
                .overlay(alignment: .topLeading) {
                    if showNerdStats && !showsWaitOverlay && !isFloatingMiniPlayer {
                        PlayerNerdStatsOverlay(
                            playerModel: playerModel,
                            enhanceStore: enhanceStore,
                            audioStore: audioStore,
                            sourceName: route.sourceDisplayName,
                            reduceTransparency: reduceTransparency
                        )
                        .padding(.top, isFullScreen ? 68 : 82)
                        .padding(.leading, 18)
                        .allowsHitTesting(false)
                    }
                }
                .overlay {
                    if enhanceStore.hasAnyRequestedEnhancement && (enhanceStore.compareSplitEnabled || enhanceStore.isHoldingOriginal) {
                        VideoEnhanceCompareOverlay(
                            preset: enhanceStore.runtimeDecision.isRenderingMetal ? enhanceStore.runtimeDecision.effectivePreset : enhanceStore.preset,
                            isHoldingOriginal: enhanceStore.isHoldingOriginal,
                            isSplitEnabled: enhanceStore.compareSplitEnabled,
                            splitPosition: Binding(
                                get: { enhanceStore.splitPosition },
                                set: { enhanceStore.splitPosition = $0 }
                            ),
                            reduceTransparency: reduceTransparency
                        )
                    }
                }
            }

            if !showsWaitOverlay && playerModel.failure == nil
                && (playerModel.phase == .buffering || retryTask != nil)
                && !isTransitioningSourceSwitch && recoveryTask == nil {
                HStack(spacing: 8) {
                    DokiPrismMiniIndicator(size: 18)
                    Text("正在缓冲…")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.95))
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .macCinemaGlass(in: Capsule(), reduceTransparency: reduceTransparency, prominent: true)
                .shadow(color: .black.opacity(0.38), radius: 14, y: 4)
            }
        }
    }

    // MARK: - Cinema HUD Overlay (Top & Bottom)

    private func cinemaHUDOverlay(route: PlaybackRoute) -> some View {
        VStack(spacing: 0) {
            // Top Bar over smooth 4-stop gradient scrim
            ZStack(alignment: .top) {
                LinearGradient(
                    stops: [
                        .init(color: Color.black.opacity(0.68), location: 0.0),
                        .init(color: Color.black.opacity(0.34), location: 0.42),
                        .init(color: Color.black.opacity(0.10), location: 0.76),
                        .init(color: Color.clear, location: 1.0),
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 88)
                .allowsHitTesting(false)

                topBar(route: route)
            }

            Spacer(minLength: 0)

            // Bottom Split Floating Islands over smooth 4-stop gradient scrim
            ZStack(alignment: .bottom) {
                LinearGradient(
                    stops: [
                        .init(color: Color.clear, location: 0.0),
                        .init(color: Color.black.opacity(0.14), location: 0.34),
                        .init(color: Color.black.opacity(0.48), location: 0.72),
                        .init(color: Color.black.opacity(0.80), location: 1.0),
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 132)
                .allowsHitTesting(false)

                bottomBar(route: route)
            }
        }
        .ignoresSafeArea(edges: .top)
    }

    private func topBar(route: PlaybackRoute) -> some View {
        let compactTop = containerWidth < 860
        let subtitle = MacPlayerCinemaLogic.playerSubtitleLine(
            subjectTitle: route.subjectTitle,
            episodeLine: activeEpisodeLine,
            isMovie: EpisodeDisplayFormatter.isMovieSubject(currentSubject)
        )

        return HStack(alignment: .center, spacing: 10) {
            // Left: Single-row title + episode subtitle + compact source switcher aligned with traffic lights
            HStack(alignment: .center, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(route.subjectTitle)
                        .font(.system(size: 14.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.96))
                        .lineLimit(1)
                        .layoutPriority(1)

                    if !subtitle.isEmpty {
                        Text("·")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.42))
                        Text(subtitle)
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(.white.opacity(0.74))
                            .lineLimit(1)
                    }
                }
                .shadow(color: .black.opacity(0.55), radius: 4, y: 1)

                MacNativeMenuAnchor(
                    makeMenu: { buildSourceNSMenu(route: route) },
                    placement: .below,
                    onWillOpen: {
                        openMenuCount += 1
                        if let subject = currentSubject, let ep = episode {
                            model.ensureSourceAuditStarted(subject: subject, episode: ep, allowNetwork: true, prioritize: true)
                        }
                    },
                    onDidClose: {
                        openMenuCount = max(0, openMenuCount - 1)
                        let keepPriority = activeDrawer == .sources
                            || activeSelection?.autoStart == false
                            || model.automaticPlaybackError != nil
                            || playerModel.phase == .failed
                        if keepPriority, let subject = currentSubject, let ep = episode {
                            model.ensureSourceAuditStarted(
                                subject: subject,
                                episode: ep,
                                allowNetwork: true,
                                prioritize: true
                            )
                        } else {
                            model.releaseSourceAuditPriority(
                                networkAllowed: sourceAuditNetworkAllowed,
                                subject: currentSubject,
                                episode: episode
                            )
                        }
                        scheduleControlsAutoHide()
                    }
                ) {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(sourceSwitchFeedback.isInProgress ? Color.orange : Color.green)
                            .frame(width: 6, height: 6)
                        Text(route.sourceDisplayName)
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.92))
                            .lineLimit(1)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 8.5, weight: .bold))
                            .foregroundStyle(.white.opacity(0.62))
                    }
                    .padding(.horizontal, 9)
                    .frame(height: 24)
                    .macCinemaGlass(in: Capsule(), reduceTransparency: reduceTransparency)
                }
                .help("切换片源线路 (S 打开完整选源)")
                .accessibilityIdentifier("mac-player-source-menu")

                if let hdrBadge = playerModel.videoHDRFormatBadge {
                    Text(hdrBadge)
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(.yellow)
                        .padding(.horizontal, 7)
                        .frame(height: 22)
                        .macCinemaGlass(in: Capsule(), reduceTransparency: reduceTransparency)
                }
                if playerModel.isDolbyAtmos {
                    Text("Dolby Atmos")
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(.cyan)
                        .padding(.horizontal, 7)
                        .frame(height: 22)
                        .macCinemaGlass(in: Capsule(), reduceTransparency: reduceTransparency)
                }
            }

            Spacer(minLength: 12)

            // Right: Unified floating glass pill for AirPlay, Episodes, Floating Mini-Player, and More
            MacCinemaGlassGroup(height: 32, horizontalPadding: 6, spacing: 3, reduceTransparency: reduceTransparency) {
                MacAirPlayRoutePicker(player: playerModel.player)
                    .help("隔空播放")
                    .accessibilityIdentifier("mac-player-airplay")

                if episodes.count > 1 {
                    MacCinemaGroupDivider(height: 12)

                    Button {
                        toggleDrawer(.episodes)
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "rectangle.stack")
                                .font(.system(size: 12, weight: .semibold))
                            if !compactTop {
                                Text("选集")
                                    .font(.system(size: 12, weight: .semibold))
                            }
                        }
                    }
                    .buttonStyle(MacCinemaIslandButtonStyle(isActive: activeDrawer == .episodes, height: 26, horizontalPadding: compactTop ? 7 : 9))
                    .help("展开选集抽屉 (E)")
                    .accessibilityIdentifier("mac-player-episodes")
                }

                if currentSubject != nil && episode != nil {
                    MacCinemaGroupDivider(height: 12)

                    Button {
                        toggleDrawer(.ai)
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "sparkles")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(activeDrawer == .ai ? SharedAITheme.accent : .white)
                            if !compactTop {
                                Text("陪看")
                                    .font(.system(size: 12, weight: .semibold))
                            }
                        }
                    }
                    .buttonStyle(MacCinemaIslandButtonStyle(isActive: activeDrawer == .ai, height: 26, horizontalPadding: compactTop ? 7 : 9))
                    .help("打开看板娘陪看抽屉 (A)")
                    .accessibilityIdentifier("mac-player-ai-button")
                }

                MacCinemaGroupDivider(height: 12)

                Button {
                    toggleFloating()
                } label: {
                    Image(systemName: "pip.enter")
                        .font(.system(size: 12.5, weight: .semibold))
                }
                .buttonStyle(MacCinemaIconButtonStyle(size: 28, isActive: isFloatingMiniPlayer, showsGlassBackground: false))
                .help("置顶弹幕悬浮窗 (P)")
                .accessibilityIdentifier("mac-player-float")

                MacNativeMenuAnchor(
                    makeMenu: { buildMoreNSMenu(route: route) },
                    placement: .below,
                    onWillOpen: { openMenuCount += 1 },
                    onDidClose: {
                        openMenuCount = max(0, openMenuCount - 1)
                        scheduleControlsAutoHide()
                    }
                ) {
                    MacCinemaIslandMenuLabel(height: 26, horizontalPadding: 7) {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(.white.opacity(0.90))
                    }
                }
                .help("更多播放操作")
                .accessibilityIdentifier("mac-player-more-menu")
            }
        }
        .frame(height: 32)
        .padding(.leading, MacPlayerCinemaLogic.trafficLightLeadingInset(isFullScreen: isFullScreen))
        .padding(.trailing, 18)
        .padding(.top, isFullScreen ? 14 : 2)
        .onHover { inside in
            isHoveringTopBar = inside
            if !inside { scheduleControlsAutoHide() }
        }
    }

    private func bottomBar(route: PlaybackRoute) -> some View {
        let compactTransport = containerWidth < 860
        let compactTools = containerWidth < 960
        let hudActive = isChromeVisible && activeDrawer == nil

        return VStack(spacing: 8) {
            MacPlayerSeekBarObserver(
                clock: playerModel.clock,
                fallbackDuration: route.durationSeconds,
                skipSegments: skipCoordinator.plan.seekBarSegments,
                energyCurve: cachedEnergyCurve,
                scrubPreviewImage: scrubPreview.previewImage,
                onPreviewTimeChanged: { target in
                    if let target {
                        scrubPreview.requestPreview(at: target)
                    } else {
                        scrubPreview.clearCurrentPreview()
                    }
                },
                isActive: hudActive,
                reduceMotion: reduceMotion,
                reduceTransparency: reduceTransparency,
                onScrubStateChanged: { dragging in
                    isScrubbing = dragging
                    playerModel.setUserScrubbing(dragging)
                    if !dragging {
                        scrubPreview.clearCurrentPreview()
                        scheduleControlsAutoHide()
                    }
                },
                onCommitSeek: { target in
                    scrubPreview.clearCurrentPreview()
                    skipCoordinator.noteManualSeek(to: target)
                    Task { _ = await playerModel.seek(to: target, exact: false) }
                }
            )

            // Split Left & Right Floating Cinema Islands — center stays 100% open for bottom subtitles
            HStack(alignment: .center, spacing: 12) {
                // Left Island: Primary transport + Volume + Time
                MacCinemaGlassGroup(height: 36, horizontalPadding: 6, spacing: 2, reduceTransparency: reduceTransparency) {
                    Button {
                        togglePlayPause()
                    } label: {
                        Image(systemName: showsPauseControl ? "pause.fill" : "play.fill")
                            .font(.system(size: 14.5, weight: .bold))
                            .contentTransition(.symbolEffect(.replace))
                    }
                    .buttonStyle(MacCinemaIconButtonStyle(size: 30, showsGlassBackground: false))
                    .help(showsPauseControl ? "暂停 (Space)" : "播放 (Space)")
                    .accessibilityIdentifier("mac-player-play-pause")

                    if !compactTransport {
                        Button {
                            seekByDelta(-5)
                        } label: {
                            Image(systemName: "gobackward.5")
                                .font(.system(size: 13, weight: .semibold))
                        }
                        .buttonStyle(MacCinemaIconButtonStyle(size: 28, showsGlassBackground: false))
                        .help("快退 5 秒 (←)")

                        Button {
                            seekByDelta(5)
                        } label: {
                            Image(systemName: "goforward.5")
                                .font(.system(size: 13, weight: .semibold))
                        }
                        .buttonStyle(MacCinemaIconButtonStyle(size: 28, showsGlassBackground: false))
                        .help("快进 5 秒 (→)")
                    }

                    MacPlayerVolumeControl(
                        volume: $volume,
                        isMuted: $isMuted,
                        reduceMotion: reduceMotion
                    ) { newVol, muted in
                        playerModel.player.volume = newVol
                        playerModel.player.isMuted = muted
                    }

                    MacCinemaGroupDivider(height: 14)

                    MacPlayerTimeReadout(
                        clock: playerModel.clock,
                        fallbackDuration: route.durationSeconds,
                        isActive: hudActive
                    )
                }

                Spacer(minLength: 16)

                // Right Island: Danmaku + Super-Resolution + Speed + Next Episode + Fullscreen
                MacCinemaGlassGroup(height: 36, horizontalPadding: 6, spacing: 2, reduceTransparency: reduceTransparency) {
                    MacDanmakuInlineCapsule(
                        model: model,
                        isDanmakuDrawerOpen: activeDrawer == .danmaku,
                        compact: compactTools,
                        reduceTransparency: reduceTransparency,
                        onToggleEnabled: {
                            model.setPlayerDanmakuEnabled(!model.danmakuPreferences.enabled, for: episode)
                        },
                        onToggleDanmakuDrawer: {
                            toggleDrawer(.danmaku)
                        }
                    )

                    MacCinemaGroupDivider(height: 14)

                    MacNativeMenuAnchor(
                        makeMenu: { buildEnhanceNSMenu() },
                        placement: .above,
                        onWillOpen: { openMenuCount += 1 },
                        onDidClose: {
                            openMenuCount = max(0, openMenuCount - 1)
                            scheduleControlsAutoHide()
                        }
                    ) {
                        let isEnhanced = enhanceStore.hasAnyRequestedEnhancement
                        let badge = isEnhanced ? enhanceStore.activeToolbarBadge : "画质"
                        MacCinemaIslandMenuLabel(isHighlighted: isEnhanced, height: 26, horizontalPadding: 9) {
                            HStack(spacing: 4) {
                                Image(systemName: isEnhanced ? "sparkles" : "wand.and.sparkles")
                                    .font(.system(size: 11, weight: .semibold))
                                Text(badge)
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .lineLimit(1)
                            }
                            .foregroundStyle(isEnhanced ? MacPlayerCinemaLogic.brandAccent : .white.opacity(0.88))
                        }
                    }
                    .padding(.trailing, 2)
                    .help("实时画质增强 / 超分 (V 对比原画)")
                    .accessibilityIdentifier("mac-player-enhance")
                    .popover(isPresented: $showFineTunePopover, arrowEdge: .top) {
                        VideoFineTunePanelView(
                            store: enhanceStore,
                            subjectID: activeRoute?.subjectID,
                            onDismiss: { showFineTunePopover = false }
                        )
                    }

                    MacNativeMenuAnchor(
                        makeMenu: { buildSpeedNSMenu() },
                        placement: .above,
                        onWillOpen: { openMenuCount += 1 },
                        onDidClose: {
                            openMenuCount = max(0, openMenuCount - 1)
                            scheduleControlsAutoHide()
                        }
                    ) {
                        let isCustomRate = abs(currentRate - 1.0) > 0.01
                        MacCinemaIslandMenuLabel(isHighlighted: isCustomRate, height: 28, horizontalPadding: 8) {
                            Text(String(format: "%.2g×", currentRate))
                                .font(.system(size: 12, weight: .semibold).monospacedDigit())
                                .foregroundStyle(isCustomRate ? MacPlayerCinemaLogic.brandAccent : .white.opacity(0.90))
                        }
                    }
                    .help("播放倍速")
                    .accessibilityIdentifier("mac-player-speed")

                    MacCinemaGroupDivider(height: 14)

                    if nextEpisode != nil {
                        Button {
                            switchRelativeEpisode(offset: 1)
                        } label: {
                            Image(systemName: "forward.end.fill")
                                .font(.system(size: 12.5, weight: .semibold))
                        }
                        .buttonStyle(MacCinemaIconButtonStyle(size: 28, showsGlassBackground: false))
                        .help("下一话 (])")
                    }

                    Button {
                        toggleFullScreen()
                    } label: {
                        Image(systemName: isFullScreen
                              ? "arrow.down.right.and.arrow.up.left"
                              : "arrow.up.left.and.arrow.down.right")
                            .font(.system(size: 12.5, weight: .semibold))
                    }
                    .buttonStyle(MacCinemaIconButtonStyle(size: 28, showsGlassBackground: false))
                    .help(isFullScreen ? "退出全屏 (F)" : "进入全屏 (F)")
                    .accessibilityIdentifier("mac-player-fullscreen")
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.bottom, 14)
        .padding(.top, 8)
        .onHover { inside in
            isHoveringBottomBar = inside
            if !inside { scheduleControlsAutoHide() }
        }
    }

    // MARK: - Netflix-style Floating Skip Intro & Up Next Cards

    @ViewBuilder
    private func smartSkipFloatingView(prompt: ActiveSkipPrompt) -> some View {
        switch prompt {
        case .none:
            EmptyView()
        case let .segment(segment, _, actionTitle, subtitle, countdown, isOutroNext):
            HStack(spacing: 0) {
                Button {
                    if let action = skipCoordinator.triggerActiveSegment(currentTime: playerModel.currentTime) {
                        handleSkipAutoAction(action)
                    }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: isOutroNext ? "forward.end.fill" : "forward.fill")
                            .font(.system(size: 11.5, weight: .bold))
                        VStack(alignment: .leading, spacing: 1) {
                            HStack(spacing: 6) {
                                Text(countdown.map { "\(actionTitle) · \($0)s" } ?? actionTitle)
                                    .font(.system(size: 13, weight: .semibold).monospacedDigit())
                            }
                            if let subtitle, !subtitle.isEmpty {
                                Text(subtitle)
                                    .font(.system(size: 10.5, weight: .medium))
                                    .opacity(0.66)
                                    .lineLimit(1)
                            }
                        }
                    }
                    .foregroundStyle(.black)
                    .padding(.leading, 16)
                    .padding(.trailing, 12)
                    .frame(minHeight: 38)
                    .padding(.vertical, subtitle == nil ? 0 : 4)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier(segment.kind == .outro ? "mac-player-skip-outro" : "mac-player-skip-intro")

                Rectangle()
                    .fill(Color.black.opacity(0.14))
                    .frame(width: 1, height: 18)

                Button {
                    skipCoordinator.dismissActivePrompt()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.black.opacity(0.62))
                        .frame(width: 32, height: 38)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(countdown != nil ? "取消自动跳过" : "本集隐藏此提示")
                .accessibilityIdentifier("mac-player-skip-dismiss")
            }
            .background(Color.white.opacity(0.95), in: Capsule())
            .shadow(color: .black.opacity(0.36), radius: 12, y: 4)

        case let .undo(_, label):
            HStack(spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(MacPlayerCinemaLogic.brandAccent)
                    Text(label)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.white)
                }
                .padding(.leading, 14)
                .padding(.trailing, 10)
                .frame(height: 36)

                Rectangle()
                    .fill(Color.white.opacity(0.16))
                    .frame(width: 1, height: 16)

                Button {
                    let routeID = activeRoute?.id
                    submitSkipIntent(key: "undo") {
                        guard activeRoute?.id == routeID,
                              let prev = skipCoordinator.undoLastSkip() else { return }
                        _ = await playerModel.seek(to: prev, exact: true)
                        guard !Task.isCancelled, activeRoute?.id == routeID else { return }
                        showToast("已撤回至 \(MacPlayerCinemaLogic.formatTime(prev))")
                    }
                } label: {
                    Text("撤销")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(MacPlayerCinemaLogic.brandAccent)
                        .padding(.horizontal, 13)
                        .frame(height: 36)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("mac-player-skip-undo")
            }
            .macCinemaGlass(in: Capsule(), reduceTransparency: reduceTransparency, prominent: true)
            .shadow(color: .black.opacity(0.36), radius: 12, y: 4)
        }
    }

    private func implicitOffsetSavePill(delta: Double) -> some View {
        let formatted = EpisodeSkipPlan.formatSignedOffset(delta)
        return HStack(spacing: 0) {
            Text("识别偏了 \(formatted)，保存本番偏移？")
                .font(.system(size: 12, weight: .medium).monospacedDigit())
                .foregroundStyle(.white.opacity(0.92))
                .padding(.leading, 14)
                .padding(.trailing, 8)
                .frame(height: 34)

            Button {
                if let route = activeRoute,
                   let suggested = skipCoordinator.consumeImplicitOffsetSuggestion() {
                    let updated = model.adjustSubjectSkipOffset(by: suggested, for: route.subjectID)
                    refreshSkipPlan()
                    showToast("已保存本番时间偏移 \(EpisodeSkipPlan.formatSignedOffset(updated))")
                }
            } label: {
                Text("保存")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(MacPlayerCinemaLogic.brandAccent)
                    .padding(.horizontal, 10)
                    .frame(height: 34)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button {
                _ = skipCoordinator.consumeImplicitOffsetSuggestion()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.white.opacity(0.6))
                    .frame(width: 28, height: 34)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .macCinemaGlass(in: Capsule(), reduceTransparency: reduceTransparency, prominent: true)
        .shadow(color: .black.opacity(0.36), radius: 10, y: 4)
    }

    private func skipIntroFloatingPill(seconds: Int) -> some View {
        HStack(spacing: 0) {
            Button {
                skipIntro()
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: "forward.end.fill")
                        .font(.system(size: 11.5, weight: .bold))
                    Text("跳过片头 (+\(seconds)s)")
                        .font(.system(size: 13, weight: .semibold).monospacedDigit())
                }
                .foregroundStyle(.black)
                .padding(.leading, 16)
                .padding(.trailing, 12)
                .frame(height: 36)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("mac-player-skip-intro")

            Rectangle()
                .fill(Color.black.opacity(0.14))
                .frame(width: 1, height: 16)

            Button {
                dismissedSkipIntroEpisodeID = activeRoute?.episodeID
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.black.opacity(0.62))
                    .frame(width: 30, height: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("本集隐藏跳过片头提示")
        }
        .background(Color.white.opacity(0.95), in: Capsule())
        .shadow(color: .black.opacity(0.36), radius: 12, y: 4)
    }

    private func upNextFloatingCard(next: Episode) -> some View {
        let stillURL = currentSubject.flatMap { model.episodeStillURL(subjectID: $0.id, episodeID: next.bgmEpisodeId) }
        return HStack(spacing: 12) {
            ZStack {
                if let stillURL {
                    DokiArtworkView(
                        assetName: nil,
                        title: next.title,
                        accentHex: currentSubject?.accentHex ?? "#FB7299",
                        remoteURL: stillURL,
                        retainWhileLoading: true,
                        pixelLimit: 320,
                        animateTransition: false
                    )
                } else {
                    LinearGradient(
                        colors: [Color.white.opacity(0.12), Color.white.opacity(0.05)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    Text(model.episodeBadge(for: next, in: currentSubject))
                        .font(.system(size: 13, weight: .bold).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.55))
                }
            }
            .frame(width: 112, height: 63)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

            VStack(alignment: .leading, spacing: 4) {
                Text(upNextCountdown.map { "下一话 · \($0)s 后连播" } ?? "即将播放下一话")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(MacPlayerCinemaLogic.brandAccent)

                Text(model.episodeFullLine(for: next, in: currentSubject))
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.white)
                    .lineLimit(2)

                HStack(spacing: 8) {
                    Button("立即播放") {
                        autoNextTask?.cancel()
                        upNextCountdown = nil
                        startEpisode(next)
                    }
                    .buttonStyle(MacCinemaPillButtonStyle(emphasis: .primaryWhite, height: 26, horizontalPadding: 12, reduceTransparency: reduceTransparency))

                    Button("取消") {
                        autoNextTask?.cancel()
                        upNextCountdown = nil
                        dismissedUpNextEpisodeID = activeRoute?.episodeID
                    }
                    .buttonStyle(MacCinemaPillButtonStyle(emphasis: .glass, height: 26, horizontalPadding: 10, reduceTransparency: reduceTransparency))
                }
                .padding(.top, 2)
            }
            .frame(maxWidth: 210, alignment: .leading)
        }
        .padding(12)
        .macCinemaGlass(
            in: RoundedRectangle(cornerRadius: 16, style: .continuous),
            reduceTransparency: reduceTransparency,
            prominent: true
        )
        .accessibilityIdentifier("mac-player-up-next-card")
    }

    // MARK: - Playback Failure & Floating Toast

    private func playbackFailureOverlay(route: PlaybackRoute, failure: PlaybackFailure) -> some View {
        let action = PlaybackRecoveryAction(failure: failure, hasAlternateSources: route.isRealSourcePreview)
        return ZStack {
            Color.black.opacity(0.76).ignoresSafeArea()

            VStack(spacing: 16) {
                Image(systemName: "play.slash.fill")
                    .font(.system(size: 32))
                    .foregroundStyle(.white.opacity(0.86))

                Text("暂时无法播放")
                    .font(.system(size: 19, weight: .bold))
                    .foregroundStyle(.white)

                Text(retryError ?? failure.message)
                    .font(.system(size: 13))
                    .foregroundStyle(.white.opacity(0.76))
                    .multilineTextAlignment(.center)
                    .lineLimit(4)
                    .frame(maxWidth: 400)

                HStack(spacing: 10) {
                    if action != .confirmEpisode {
                        Button(action.title) {
                            if action == .switchSource { autoSwitchAfterFailure(manualTrigger: true) }
                            else if route.isRealSourcePreview { retrySameLine() }
                            else { loadMedia() }
                        }
                        .buttonStyle(MacCinemaPillButtonStyle(emphasis: .primaryWhite, height: 34, horizontalPadding: 16, reduceTransparency: reduceTransparency))
                        .accessibilityIdentifier(action == .switchSource ? "mac-player-failure-auto-switch" : "mac-player-failure-retry")
                    }

                    if route.isRealSourcePreview {
                        Button(action == .confirmEpisode ? action.title : "手动选源") {
                            toggleDrawer(.sources)
                        }
                        .buttonStyle(MacCinemaPillButtonStyle(emphasis: action == .confirmEpisode ? .primaryWhite : .glass, height: 34, horizontalPadding: 16, reduceTransparency: reduceTransparency))
                    }

                    Button("关闭") { closePlayer() }
                        .buttonStyle(MacCinemaPillButtonStyle(emphasis: .glass, height: 34, horizontalPadding: 14, reduceTransparency: reduceTransparency))
                }
                .padding(.top, 4)
            }
            .padding(28)
            .macCinemaGlass(
                in: RoundedRectangle(cornerRadius: 20, style: .continuous),
                reduceTransparency: reduceTransparency,
                prominent: true
            )
        }
    }

    private func floatingToastPill(note: String) -> some View {
        HStack(spacing: 8) {
            Text(note)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(.white.opacity(0.94))
                .lineLimit(1)
            if let url = lastScreenshotURL {
                ShareLink(item: url) {
                    Image(systemName: "square.and.arrow.up")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(MacPlayerCinemaLogic.brandAccent)
                }
                .buttonStyle(.plain)
                .help("分享截图")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .macCinemaGlass(in: Capsule(), reduceTransparency: reduceTransparency, prominent: true)
        .transition(.opacity.combined(with: .move(edge: .top)))
    }

    @ViewBuilder
    private func macSourceSwitchHUDCard(title: String) -> some View {
        let isBusy = sourceSwitchFeedback.isInProgress
        let detail = sourceSwitchFeedback.detailText
        HStack(spacing: 8) {
            if isBusy {
                ProgressView()
                    .controlSize(.small)
                    .tint(.white)
            } else if case .succeeded = sourceSwitchFeedback.phase {
                Image(systemName: "checkmark.circle.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.green)
            } else if case .failed = sourceSwitchFeedback.phase {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.orange)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                if let detail {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.75))
                        .lineLimit(2)
                }
            }

            if isBusy {
                Button("取消") {
                    cancelActiveSourceSwitch()
                }
                .buttonStyle(.borderless)
                .font(.caption.weight(.semibold))
                .foregroundStyle(MacPlayerCinemaLogic.brandAccent)
                .accessibilityIdentifier("mac-player-source-switch-cancel")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .macCinemaGlass(
            in: RoundedRectangle(cornerRadius: detail == nil ? 20 : 14, style: .continuous),
            reduceTransparency: reduceTransparency,
            prominent: true
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("player-source-switch-hud")
        .allowsHitTesting(isBusy)
    }

    // MARK: - Hidden Keyboard Shortcuts Bridge

    private var keyboardShortcutBridge: some View {
        Group {
            // Note: Spacebar, RightArrow (tap +5s / hold 2x), V (tap split / hold original),
            // and Enter (confirm skip/up-next) are handled by `installSpaceHoldMonitor()`.
            Button("") {
                seekByDelta(-5)
                revealControlsAndScheduleHide()
                showActionHUD(systemImage: "gobackward.5", label: "-5 秒")
            }
                .modifier(MacConditionalShortcut(key: .leftArrow, enabled: shortcutsEnabled && !showsWaitOverlay))
            Button("") { skipIntro() }
                .keyboardShortcut(.rightArrow, modifiers: [.option])
            Button("") { adjustVolume(delta: 0.1) }
                .modifier(MacConditionalShortcut(key: .upArrow, enabled: shortcutsEnabled && !showsWaitOverlay))
            Button("") { adjustVolume(delta: -0.1) }
                .modifier(MacConditionalShortcut(key: .downArrow, enabled: shortcutsEnabled && !showsWaitOverlay))
            Button("") {
                isMuted.toggle()
                playerModel.player.isMuted = isMuted
                showActionHUD(systemImage: isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill", label: isMuted ? "已静音" : "取消静音")
            }
            .modifier(MacConditionalShortcut(key: "m", enabled: shortcutsEnabled && !showsWaitOverlay))
            Button("") {
                model.setPlayerDanmakuEnabled(!model.danmakuPreferences.enabled, for: episode)
                let enabled = model.danmakuPreferences.enabled
                showActionHUD(systemImage: enabled ? "captions.bubble.fill" : "captions.bubble", label: enabled ? "弹幕开" : "弹幕关")
            }
            .modifier(MacConditionalShortcut(key: "d", enabled: shortcutsEnabled && !showsWaitOverlay))
            Button("") { toggleDrawer(.sources) }
                .modifier(MacConditionalShortcut(key: "s", enabled: shortcutsEnabled))
            Button("") {
                if episodes.count > 1 { toggleDrawer(.episodes) }
            }
            .modifier(MacConditionalShortcut(key: "e", enabled: shortcutsEnabled && !showsWaitOverlay))
            Button("") {
                if currentSubject != nil && episode != nil { toggleDrawer(.ai) }
            }
            .modifier(MacConditionalShortcut(key: "a", enabled: shortcutsEnabled && !showsWaitOverlay))
            Button("") { switchRelativeEpisode(offset: -1) }
                .modifier(MacConditionalShortcut(key: "[", enabled: shortcutsEnabled && episodes.count > 1))
            Button("") { switchRelativeEpisode(offset: 1) }
                .modifier(MacConditionalShortcut(key: "]", enabled: shortcutsEnabled && episodes.count > 1))
            Button("") { toggleFloating() }
                .modifier(MacConditionalShortcut(key: "p", enabled: shortcutsEnabled && !showsWaitOverlay))
            Button("") { toggleFullScreen() }
                .modifier(MacConditionalShortcut(key: "f", enabled: shortcutsEnabled))
            Button("") {
                if playerModel.stepFrame(forward: false) {
                    showActionHUD(systemImage: "backward.frame", label: "后退 1 帧")
                }
            }
            .modifier(MacConditionalShortcut(key: ",", enabled: shortcutsEnabled && !showsWaitOverlay))
            Button("") {
                if playerModel.stepFrame(forward: true) {
                    showActionHUD(systemImage: "forward.frame", label: "前进 1 帧")
                }
            }
            .modifier(MacConditionalShortcut(key: ".", enabled: shortcutsEnabled && !showsWaitOverlay))
            Button("") {
                playerModel.abLoop.setA(playerModel.currentTime)
                showActionHUD(systemImage: "repeat", label: playerModel.abLoop.badgeText ?? "已设 A 点")
            }
            .modifier(MacConditionalShortcut(key: "i", enabled: shortcutsEnabled && !showsWaitOverlay))
            Button("") {
                playerModel.abLoop.setB(playerModel.currentTime)
                showActionHUD(systemImage: "repeat", label: playerModel.abLoop.badgeText ?? "A-B 循环")
            }
            .modifier(MacConditionalShortcut(key: "o", enabled: shortcutsEnabled && !showsWaitOverlay))
            Button("") {
                playerModel.abLoop.clear()
                showActionHUD(systemImage: "xmark.circle", label: "已清除 A-B")
            }
            .modifier(MacConditionalShortcut(key: "\\", enabled: shortcutsEnabled && !showsWaitOverlay && playerModel.abLoop.pointA != nil))
            Button("") { captureScreenshot() }
                .keyboardShortcut("s", modifiers: [.command, .shift])
            Button("") {
                showNerdStats.toggle()
                showActionHUD(
                    systemImage: "waveform.path.ecg",
                    label: showNerdStats ? "影音仪表盘开" : "影音仪表盘关"
                )
            }
            .keyboardShortcut("i", modifiers: [.command])
            Button("") { handleEscapeKey() }
                .modifier(MacConditionalShortcut(key: .escape, enabled: !showKeywordPrompt))
        }
        .frame(width: 0, height: 0)
        .opacity(0.001)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    // MARK: - Native NSMenu Builders

    private func buildEnhanceNSMenu() -> NSMenu {
        let menu = NSMenu(title: "画质增强")
        let status = NSMenuItem(
            title: "状态：\(enhanceStore.runtimeDecision.statusSummary)",
            action: nil,
            keyEquivalent: ""
        )
        status.isEnabled = false
        menu.addItem(status)
        menu.addItem(.separator())

        for preset in VideoEnhancementPreset.allCases {
            let title = preset == .off ? preset.title : "\(preset.title) · \(preset.menuSubtitle(for: .macOS))"
            let item = MacActionMenuItem(title: title) {
                enhanceStore.preset = preset
                showActionHUD(
                    systemImage: preset == .off ? "eye" : "sparkles",
                    label: preset == .off ? "清晰度增强已关闭" : "画质：\(preset.compactTitle)"
                )
            }
            item.state = enhanceStore.preset == preset ? .on : .off
            menu.addItem(item)
        }

        menu.addItem(.separator())

        let hdrSupported = enhanceStore.isHDRDisplayAvailable
        if hdrSupported {
            let hdrSubmenu = NSMenu(title: "HDR 高光增强（EDR）")
            let hdrOff = MacActionMenuItem(title: "关闭（SDR 原生直出）") {
                enhanceStore.sdrToHDR = false
                showActionHUD(systemImage: "sun.max", label: "HDR 已关闭")
            }
            hdrOff.state = !enhanceStore.sdrToHDR ? .on : .off
            hdrSubmenu.addItem(hdrOff)
            for level in HDRStrength.allCases {
                let item = MacActionMenuItem(title: "\(level.title) · \(level.menuSubtitle(for: .macOS))") {
                    enhanceStore.hdrStrength = level
                    enhanceStore.sdrToHDR = true
                    showActionHUD(systemImage: "sun.max.fill", label: "EDR HDR · \(level.compactTitle)")
                }
                item.state = (enhanceStore.sdrToHDR && enhanceStore.hdrStrength == level) ? .on : .off
                hdrSubmenu.addItem(item)
            }
            let hdrRoot = NSMenuItem(title: "HDR 高光增强（\(enhanceStore.sdrToHDR ? enhanceStore.hdrStrength.compactTitle : "关")）", action: nil, keyEquivalent: "")
            hdrRoot.submenu = hdrSubmenu
            menu.addItem(hdrRoot)
        } else {
            let hdrUnavailable = NSMenuItem(
                title: "HDR 高光增强（当前屏幕无 HDR 余量，外接 HDR 屏可用）",
                action: nil,
                keyEquivalent: ""
            )
            hdrUnavailable.isEnabled = false
            menu.addItem(hdrUnavailable)

            let hdrTMItem = MacActionMenuItem(title: "HDR 片源动态映射至 SDR（BT.2390）") {
                enhanceStore.hdrToneMappingForSDRDisplay.toggle()
            }
            hdrTMItem.state = enhanceStore.hdrToneMappingForSDRDisplay ? .on : .off
            menu.addItem(hdrTMItem)
        }

        let colorSubmenu = NSMenu(title: "色彩风格")
        for style in VideoColorStyle.allCases {
            let item = MacActionMenuItem(title: "\(style.title) · \(style.subtitle)") {
                enhanceStore.colorStyle = style
                showActionHUD(systemImage: "paintpalette", label: "色彩：\(style.compactTitle)")
            }
            item.state = enhanceStore.colorStyle == style ? .on : .off
            colorSubmenu.addItem(item)
        }
        let colorRoot = NSMenuItem(title: "色彩风格（\(enhanceStore.colorStyle.compactTitle)）", action: nil, keyEquivalent: "")
        colorRoot.submenu = colorSubmenu
        menu.addItem(colorRoot)

        let debandSubmenu = NSMenu(title: "动漫去色带（Deband）")
        for level in DebandStrength.allCases {
            let item = MacActionMenuItem(title: "\(level.title) · \(level.subtitle)") {
                enhanceStore.debandStrength = level
                showActionHUD(systemImage: "checkerboard.rectangle", label: "去色带：\(level.compactTitle)")
            }
            item.state = enhanceStore.debandStrength == level ? .on : .off
            debandSubmenu.addItem(item)
        }
        let debandRoot = NSMenuItem(title: "动漫去色带（\(enhanceStore.debandStrength.compactTitle)）", action: nil, keyEquivalent: "")
        debandRoot.submenu = debandSubmenu
        menu.addItem(debandRoot)

        let fineTuneItem = MacActionMenuItem(
            title: enhanceStore.fineTune.isNeutral ? "画质与色彩微调面板…" : "画质与色彩微调面板（已自定义）…"
        ) {
            showFineTunePopover = true
        }
        menu.addItem(fineTuneItem)

        menu.addItem(.separator())

        let antiRingItem = MacActionMenuItem(title: "边缘抗振铃 / 去白边（De-Halo）") {
            enhanceStore.antiRingingEnabled.toggle()
        }
        antiRingItem.state = enhanceStore.antiRingingEnabled ? .on : .off
        menu.addItem(antiRingItem)

        let chromaItem = MacActionMenuItem(title: "高质量色度重建（4:2:0 协方差引导）") {
            enhanceStore.chromaMode = enhanceStore.chromaMode == .highCovariance ? .standard : .highCovariance
        }
        chromaItem.state = enhanceStore.chromaMode == .highCovariance ? .on : .off
        menu.addItem(chromaItem)

        let autoCropItem = MacActionMenuItem(title: "自动裁切影院黑边") {
            enhanceStore.autoCropLetterbox.toggle()
            showActionHUD(systemImage: "crop", label: enhanceStore.autoCropLetterbox ? "自动去黑边开" : "自动去黑边关")
        }
        autoCropItem.state = enhanceStore.autoCropLetterbox ? .on : .off
        menu.addItem(autoCropItem)

        menu.addItem(.separator())

        let splitItem = MacActionMenuItem(title: "左右分屏对比") {
            enhanceStore.isHoldingOriginal = false
            enhanceStore.compareSplitEnabled.toggle()
        }
        splitItem.state = enhanceStore.compareSplitEnabled ? .on : .off
        splitItem.isEnabled = enhanceStore.hasAnyRequestedEnhancement
        menu.addItem(splitItem)

        let holdItem = MacActionMenuItem(title: "查看原画对比", keyEquivalent: "v", modifiers: []) {
            enhanceStore.toggleHoldOriginal()
        }
        holdItem.state = enhanceStore.isHoldingOriginal ? .on : .off
        holdItem.isEnabled = enhanceStore.hasAnyRequestedEnhancement
        menu.addItem(holdItem)

        menu.addItem(.separator())

        if let subjectID = activeRoute?.subjectID, !subjectID.isEmpty {
            let saved = enhanceStore.hasSavedProfile(for: subjectID)
            let profileItem = MacActionMenuItem(title: saved ? "清除本作品记忆画质" : "为本作品记住当前画质") {
                if saved {
                    enhanceStore.clearSavedProfile(for: subjectID)
                    showToast("已清除本作品独立画质记忆")
                } else {
                    enhanceStore.saveCurrentProfile(for: subjectID)
                    showToast("已为本作品记住当前画质配置")
                }
            }
            profileItem.state = saved ? .on : .off
            menu.addItem(profileItem)
        }

        let thermalItem = MacActionMenuItem(title: "自动温控与掉帧保护") {
            enhanceStore.autoThermalProtection.toggle()
        }
        thermalItem.state = enhanceStore.autoThermalProtection ? .on : .off
        menu.addItem(thermalItem)

        return menu
    }

    private func buildSpeedNSMenu() -> NSMenu {
        let menu = NSMenu(title: "播放倍速")
        for rate in [0.5, 0.75, 1.0, 1.25, 1.5, 2.0] {
            let item = MacActionMenuItem(title: String(format: "%.2g×", rate)) {
                applySpeed(rate)
            }
            item.state = abs(currentRate - rate) < 0.01 ? .on : .off
            menu.addItem(item)
        }
        return menu
    }

    private func buildMoreNSMenu(route: PlaybackRoute) -> NSMenu {
        let menu = NSMenu(title: "更多操作")

        menu.addItem(MacActionMenuItem(title: "含弹幕截图", keyEquivalent: "s", modifiers: [.command, .shift]) {
            captureScreenshot()
        })

        let skipMenu = NSMenu(title: "跳过片头与片尾")
        let skipDuration = model.effectiveSkipDurationSeconds(for: route.subjectID)
        let currentPos = playerModel.currentTime
        let totalDur = PlayerSkipTiming.effectiveEpisodeDuration(
            playerDuration: playerModel.duration,
            routeDuration: route.durationSeconds
        )
        let currentPolicy = model.effectiveSkipPolicy(for: route.subjectID)
        let makeStatusTitle: (Int) -> String = { durationSecs in
            if currentPolicy == .manualDurationOnly {
                return "已忽略自动识别（手动 +\(durationSecs)s）"
            }
            if skipCoordinator.plan.sourceSummary.isEmpty {
                return "未检测到分集区间（手动 +\(durationSecs)s）"
            }
            var parts = ["已识别：\(skipCoordinator.plan.sourceSummary)"]
            if let intro = skipCoordinator.plan.introSegment {
                parts.append("片头 \(MacPlayerCinemaLogic.formatTime(intro.startTime))–\(MacPlayerCinemaLogic.formatTime(intro.endTime))")
            }
            return parts.joined(separator: " · ")
        }
        let statusItem = NSMenuItem(title: makeStatusTitle(skipDuration), action: nil, keyEquivalent: "")
        statusItem.isEnabled = false
        skipMenu.addItem(statusItem)
        skipMenu.addItem(.separator())

        let makeIntroTitle: (Int) -> String = { durationSecs in
            if let intro = skipCoordinator.plan.introSegment,
               currentPos < intro.endTime - 2,
               currentPos >= max(0, intro.startTime - 10) {
                return "跳至片头结束 (\(MacPlayerCinemaLogic.formatTime(intro.endTime)))"
            }
            return "快进片头 (+\(durationSecs)s)"
        }
        let introJumpItem = MacActionMenuItem(title: makeIntroTitle(skipDuration)) {
            skipIntro()
        }
        skipMenu.addItem(introJumpItem)

        let makeOutroTitle: (Int) -> String = { durationSecs in
            if let outro = skipCoordinator.plan.outroSegment,
               currentPos >= max(0, outro.startTime - 15),
               currentPos < outro.endTime - 2 {
                if let target = skipCoordinator.plan.postCreditsTarget(for: outro, episodeDuration: totalDur) {
                    return "跳至片尾彩蛋 (\(MacPlayerCinemaLogic.formatTime(target)))"
                }
                return nextEpisode != nil ? "跳过片尾 · 下一话" : "跳至片尾结束"
            }
            return "快进片尾 (+\(durationSecs)s)"
        }
        let outroJumpItem = MacActionMenuItem(title: makeOutroTitle(skipDuration)) {
            skipOutro()
        }
        skipMenu.addItem(outroJumpItem)

        skipMenu.addItem(.separator())

        let policySubmenu = NSMenu(title: "本番跳过策略")
        for policy in SubjectSkipPolicy.allCases {
            let label = policy == .inheritGlobal
                ? "跟随全局（\(model.playbackPreferences.introSkipMode.title)）"
                : policy.title
            let item = MacActionMenuItem(title: label) {
                model.setSubjectSkipPolicy(policy, for: route.subjectID)
                refreshSkipPlan()
                showToast("本番策略：\(policy.title)")
            }
            item.state = currentPolicy == policy ? .on : .off
            policySubmenu.addItem(item)
        }
        let policyRoot = NSMenuItem(
            title: currentPolicy == .inheritGlobal ? "本番跳过策略" : "本番跳过策略（\(currentPolicy.title)）",
            action: nil,
            keyEquivalent: ""
        )
        policyRoot.submenu = policySubmenu
        skipMenu.addItem(policyRoot)

        let currentOffset = model.subjectSkipMemory(for: route.subjectID)?.effectiveOffsetSeconds ?? 0
        if skipCoordinator.canCalibrateOffset || abs(currentOffset) >= 1 {
            let offsetSubmenu = NSMenu(title: "识别时间偏移")
            let offsetRoot = NSMenuItem(
                title: abs(currentOffset) >= 1
                    ? "识别时间偏移（\(EpisodeSkipPlan.formatSignedOffset(currentOffset))）"
                    : "识别时间偏移",
                action: nil,
                keyEquivalent: ""
            )
            if let align = skipCoordinator.suggestedAlignmentDelta(at: currentPos) {
                let targetOffset = min(max(currentOffset + align.delta, -30), 30).rounded()
                offsetSubmenu.addItem(MacActionMenuItem(
                    title: "\(align.label)（\(EpisodeSkipPlan.formatSignedOffset(targetOffset))）"
                ) {
                    let updated = model.adjustSubjectSkipOffset(by: align.delta, for: route.subjectID)
                    refreshSkipPlan()
                    showToast("已保存本番时间偏移 \(EpisodeSkipPlan.formatSignedOffset(updated))")
                })
                offsetSubmenu.addItem(.separator())
            }
            let offsetStepperItem = NSMenuItem()
            let offsetStepperView = MacNativeMenuStepperView(
                initialValue: Int(currentOffset.rounded()),
                range: -30...30,
                formatter: { EpisodeSkipPlan.formatSignedOffset(Double($0)) }
            ) { [weak offsetRoot, weak statusItem, weak introJumpItem, weak outroJumpItem] delta in
                let updated = Int(model.adjustSubjectSkipOffset(by: Double(delta), for: route.subjectID).rounded())
                refreshSkipPlan()
                let durNow = model.effectiveSkipDurationSeconds(for: route.subjectID)
                offsetRoot?.title = abs(updated) >= 1
                    ? "识别时间偏移（\(EpisodeSkipPlan.formatSignedOffset(Double(updated)))）"
                    : "识别时间偏移"
                statusItem?.title = makeStatusTitle(durNow)
                introJumpItem?.title = makeIntroTitle(durNow)
                outroJumpItem?.title = makeOutroTitle(durNow)
                showToast("本番时间偏移：\(EpisodeSkipPlan.formatSignedOffset(Double(updated)))")
                return updated
            }
            offsetStepperItem.view = offsetStepperView
            offsetSubmenu.addItem(offsetStepperItem)
            if abs(currentOffset) >= 1 {
                offsetSubmenu.addItem(.separator())
                offsetSubmenu.addItem(MacActionMenuItem(title: "恢复默认偏移 (0s)") {
                    model.setSubjectSkipOffset(0, for: route.subjectID)
                    refreshSkipPlan()
                    showToast("已恢复本番默认偏移")
                })
            }
            offsetRoot.submenu = offsetSubmenu
            skipMenu.addItem(offsetRoot)
        }

        let customDuration = model.subjectSkipMemory(for: route.subjectID)?.introDurationSeconds
        let globalDuration = model.playbackPreferences.opEdSkipSeconds > 0 ? model.playbackPreferences.opEdSkipSeconds : 90
        let durationSubmenu = NSMenu(title: "本番跳过时长")
        let durationRoot = NSMenuItem(
            title: "本番跳过时长（\(skipDuration)s）",
            action: nil,
            keyEquivalent: ""
        )

        let inheritDurationItem = MacActionMenuItem(title: "跟随全局 (\(globalDuration) 秒)") {
            model.setSubjectSkipDuration(nil, for: route.subjectID)
            showToast("本番跳过时长已跟随全局 (\(globalDuration)s)")
        }
        inheritDurationItem.state = customDuration == nil ? .on : .off

        var presetItemsBySeconds: [(Int, MacActionMenuItem)] = []
        for secs in SubjectSkipPreference.presetSkipDurations {
            let item = MacActionMenuItem(title: "\(secs) 秒") {
                model.setSubjectSkipDuration(secs, for: route.subjectID)
                showToast("本番跳过时长：\(secs) 秒")
            }
            item.state = customDuration == secs ? .on : .off
            presetItemsBySeconds.append((secs, item))
        }

        let durationStepperItem = NSMenuItem()
        let durationStepperView = MacNativeMenuStepperView(
            initialValue: skipDuration,
            range: 15...180,
            formatter: { "\($0)s" }
        ) { [weak durationRoot, weak statusItem, weak introJumpItem, weak outroJumpItem, weak inheritDurationItem] delta in
            let updated = model.adjustSubjectSkipDuration(by: delta, for: route.subjectID)
            durationRoot?.title = "本番跳过时长（\(updated)s）"
            statusItem?.title = makeStatusTitle(updated)
            introJumpItem?.title = makeIntroTitle(updated)
            outroJumpItem?.title = makeOutroTitle(updated)
            inheritDurationItem?.state = .off
            for (secs, item) in presetItemsBySeconds {
                item.state = updated == secs ? .on : .off
            }
            showToast("本番跳过时长：\(updated) 秒")
            return updated
        }
        durationStepperItem.view = durationStepperView
        durationSubmenu.addItem(durationStepperItem)
        durationSubmenu.addItem(.separator())
        durationSubmenu.addItem(inheritDurationItem)
        durationSubmenu.addItem(.separator())
        for (_, item) in presetItemsBySeconds {
            durationSubmenu.addItem(item)
        }
        durationRoot.submenu = durationSubmenu
        skipMenu.addItem(durationRoot)

        if model.subjectSkipMemory(for: route.subjectID) != nil {
            skipMenu.addItem(.separator())
            skipMenu.addItem(MacActionMenuItem(title: "恢复本番默认设置") {
                model.clearSubjectSkipMemory(subjectID: route.subjectID)
                refreshSkipPlan()
                showToast("已恢复本番默认跳过设置")
            })
        }
        let skipRoot = NSMenuItem(title: "跳过片头与片尾", action: nil, keyEquivalent: "")
        skipRoot.submenu = skipMenu
        menu.addItem(skipRoot)

        menu.addItem(.separator())

        let fillSubmenu = NSMenu(title: "画面比例")
        for mode in MacPlayerVideoFill.allCases {
            let item = MacActionMenuItem(title: mode.title) {
                videoFillRaw = mode.rawValue
            }
            item.state = videoFill == mode ? .on : .off
            fillSubmenu.addItem(item)
        }
        let fillRoot = NSMenuItem(title: "画面比例", action: nil, keyEquivalent: "")
        fillRoot.submenu = fillSubmenu
        menu.addItem(fillRoot)

        let clickBehavior = MacActionMenuItem(title: "单击画面暂停 / 播放") {
            singleClickTogglesPlayPause.toggle()
        }
        clickBehavior.state = singleClickTogglesPlayPause ? .on : .off
        menu.addItem(clickBehavior)

        // Audio DSP & Spatial Audio submenu
        let audioMenu = NSMenu(title: "音频与空间音频")
        let audioStatusTitle: String = if playerModel.audioTapBypassedForSpatialProtection {
            "状态：杜比全景声 / 多声道原生直通保护中（已绕过软件 DSP）"
        } else if playerModel.audioTapActive {
            "状态：实时音频 DSP 生效中"
        } else if audioStore.configuration.requiresAudioTap {
            "状态：当前在线流受系统限制不支持音频 DSP（本地/离线视频可用）"
        } else if playerModel.isDolbyAtmos {
            "状态：Dolby Atmos 原生直出"
        } else {
            "状态：标准直出 · 空间音频 \(audioStore.spatialization.compactTitle)"
        }
        let audioStatusItem = NSMenuItem(title: audioStatusTitle, action: nil, keyEquivalent: "")
        audioStatusItem.isEnabled = false
        audioMenu.addItem(audioStatusItem)
        audioMenu.addItem(.separator())
        for mode in AudioEnhancementMode.allCases {
            let item = MacActionMenuItem(title: "\(mode.title) · \(mode.subtitle)") {
                audioStore.mode = mode
                playerModel.applyAudioEnhancement(audioStore.configuration)
                showActionHUD(systemImage: "waveform", label: "音频：\(mode.compactTitle)")
            }
            item.state = audioStore.mode == mode ? .on : .off
            audioMenu.addItem(item)
        }
        audioMenu.addItem(.separator())

        let spatialMenu = NSMenu(title: "Apple 空间音频")
        for pref in AudioSpatializationPreference.allCases {
            let item = MacActionMenuItem(title: "\(pref.title) · \(pref.subtitle)") {
                audioStore.spatialization = pref
                playerModel.applyAudioEnhancement(audioStore.configuration)
                showActionHUD(systemImage: "hifispeaker.2", label: "空间音频：\(pref.compactTitle)")
            }
            item.state = audioStore.spatialization == pref ? .on : .off
            spatialMenu.addItem(item)
        }
        let spatialRoot = NSMenuItem(title: "Apple 空间音频（\(audioStore.spatialization.compactTitle)）", action: nil, keyEquivalent: "")
        spatialRoot.submenu = spatialMenu
        audioMenu.addItem(spatialRoot)

        let loudnessItem = MacActionMenuItem(title: "响度均衡（EBU R128）") {
            audioStore.autoLoudnessNormalization.toggle()
            playerModel.applyAudioEnhancement(audioStore.configuration)
            showActionHUD(systemImage: "waveform.badge.magnifyingglass", label: audioStore.autoLoudnessNormalization ? "响度均衡开" : "响度均衡关")
        }
        loudnessItem.state = audioStore.autoLoudnessNormalization ? .on : .off
        audioMenu.addItem(loudnessItem)

        let protectAtmosItem = MacActionMenuItem(title: "杜比全景声 / 多声道原生直通保护") {
            audioStore.protectMultichannelPassthrough.toggle()
            playerModel.applyAudioEnhancement(audioStore.configuration)
        }
        protectAtmosItem.state = audioStore.protectMultichannelPassthrough ? .on : .off
        audioMenu.addItem(protectAtmosItem)

        audioMenu.addItem(.separator())
        let gainMenu = NSMenu(title: "软件额外增益")
        for g in [1.0, 1.3, 1.6, 2.0] {
            let item = MacActionMenuItem(title: String(format: "%.1f×", g)) {
                audioStore.gain = g
                playerModel.applyAudioEnhancement(audioStore.configuration)
            }
            item.state = abs(audioStore.gain - g) < 0.05 ? .on : .off
            gainMenu.addItem(item)
        }
        let gainRoot = NSMenuItem(title: "额外增益（\(String(format: "%.1f×", audioStore.gain))）", action: nil, keyEquivalent: "")
        gainRoot.submenu = gainMenu
        audioMenu.addItem(gainRoot)

        let syncMenu = NSMenu(title: "音画偏移微调")
        for ms in [-300, -200, -100, 0, 100, 200, 300] {
            let label = ms == 0 ? "零偏移 (0 ms)" : "\(ms > 0 ? "+" : "")\(ms) ms"
            let item = MacActionMenuItem(title: label) {
                audioStore.syncOffsetMs = ms
                playerModel.applyAudioEnhancement(audioStore.configuration)
                showToast("音画偏移：\(label)")
            }
            item.state = audioStore.syncOffsetMs == ms ? .on : .off
            syncMenu.addItem(item)
        }
        let syncRoot = NSMenuItem(title: "音画偏移（\(audioStore.syncOffsetMs) ms）", action: nil, keyEquivalent: "")
        syncRoot.submenu = syncMenu
        audioMenu.addItem(syncRoot)
        let audioRoot = NSMenuItem(title: "音频增强（\(audioStore.mode.compactTitle)）", action: nil, keyEquivalent: "")
        audioRoot.submenu = audioMenu
        menu.addItem(audioRoot)

        // Frame Step & A-B Loop
        let stepLoopMenu = NSMenu(title: "逐帧与 A-B 循环")
        stepLoopMenu.addItem(MacActionMenuItem(title: "后退 1 帧", keyEquivalent: ",", modifiers: []) {
            _ = playerModel.stepFrame(forward: false)
        })
        stepLoopMenu.addItem(MacActionMenuItem(title: "前进 1 帧", keyEquivalent: ".", modifiers: []) {
            _ = playerModel.stepFrame(forward: true)
        })
        stepLoopMenu.addItem(.separator())
        stepLoopMenu.addItem(MacActionMenuItem(title: "设为 A 点", keyEquivalent: "i", modifiers: []) {
            playerModel.abLoop.setA(playerModel.currentTime)
        })
        stepLoopMenu.addItem(MacActionMenuItem(title: "设为 B 点并循环", keyEquivalent: "o", modifiers: []) {
            playerModel.abLoop.setB(playerModel.currentTime)
        })
        let clearAB = MacActionMenuItem(title: "清除 A-B 循环", keyEquivalent: "\\", modifiers: []) {
            playerModel.abLoop.clear()
        }
        clearAB.isEnabled = playerModel.abLoop.pointA != nil
        stepLoopMenu.addItem(clearAB)
        let stepLoopRoot = NSMenuItem(title: playerModel.abLoop.badgeText ?? "逐帧与 A-B 循环", action: nil, keyEquivalent: "")
        stepLoopRoot.submenu = stepLoopMenu
        menu.addItem(stepLoopRoot)

        // Sleep Timer
        let sleepMenu = NSMenu(title: "睡眠定时")
        for option in SleepTimerOption.allOptions {
            let item = MacActionMenuItem(title: option.title) {
                if option == .off {
                    playerModel.sleepTimer.cancel(player: playerModel.player)
                } else {
                    playerModel.sleepTimer.configure(option, player: playerModel.player)
                }
            }
            item.state = playerModel.sleepTimer.option == option ? .on : .off
            sleepMenu.addItem(item)
        }
        let sleepRoot = NSMenuItem(title: playerModel.sleepTimer.statusBadge ?? "睡眠定时", action: nil, keyEquivalent: "")
        sleepRoot.submenu = sleepMenu
        menu.addItem(sleepRoot)

        // External Subtitle loader (.srt / .vtt / .ass / .ssa)
        let subMenu = NSMenu(title: "外挂字幕")
        subMenu.addItem(MacActionMenuItem(title: "载入本地 .srt / .vtt / .ass 字幕…") {
            pickExternalSubtitleFile()
        })
        if let track = playerModel.externalSubtitleTrack {
            subMenu.addItem(MacActionMenuItem(title: "移除字幕（\(track.fileName)）") {
                playerModel.clearExternalSubtitle()
                showToast("已移除外挂字幕")
            })
        }
        let subRoot = NSMenuItem(title: playerModel.externalSubtitleTrack?.fileName ?? "外挂字幕 (.srt/.vtt/.ass)", action: nil, keyEquivalent: "")
        subRoot.submenu = subMenu
        menu.addItem(subRoot)

        let nerdStatsItem = MacActionMenuItem(title: "专业影音仪表盘（Nerd Stats）", keyEquivalent: "i", modifiers: [.command]) {
            showNerdStats.toggle()
        }
        nerdStatsItem.state = showNerdStats ? .on : .off
        menu.addItem(nerdStatsItem)

        menu.addItem(.separator())

        menu.addItem(MacActionMenuItem(title: "完整选源抽屉…", keyEquivalent: "s", modifiers: []) {
            toggleDrawer(.sources)
        })

        if let subject = currentSubject, subject.bgmSubjectId > 0,
           let url = URL(string: "https://bgm.tv/subject/\(subject.bgmSubjectId)") {
            menu.addItem(.separator())
            menu.addItem(MacActionMenuItem(title: "在 Bangumi 查看条目") {
                openURL(url)
            })
        }

        return menu
    }

    private func buildSourceNSMenu(route: PlaybackRoute) -> NSMenu {
        let menu = NSMenu(title: "换源")

        if let switchingTargetName = sourceSwitchFeedback.activeSourceName {
            menu.addItem(MacActionMenuItem(title: "取消切换到「\(switchingTargetName)」") {
                cancelActiveSourceSwitch()
            })
            menu.addItem(.separator())
        }

        if !model.usesFixtures {
            let progressTitle = model.sourceAuditKey == nil ? "尚未检测本集" : model.sourceAuditProgress
            let progress = NSMenuItem(title: progressTitle, action: nil, keyEquivalent: "")
            progress.isEnabled = false
            menu.addItem(progress)

            menu.addItem(MacActionMenuItem(title: "重新检测本集") {
                guard let subject = currentSubject, let ep = episode else { return }
                model.sourceAuditMayUseNetwork = true
                model.startSourceAudit(subject: subject, episode: ep, force: true, prioritize: true)
            })
            menu.addItem(.separator())
        }

        let enabledRules = model.onlineRules.filter { $0.supported && model.isOnlineRuleEnabled($0.id) }
        if let episode {
            let statusOf: (OnlineSourceRule) -> EpisodeSourceStatus = { rule in
                model.effectiveSourceStatus(for: rule, episode: episode)
            }
            let sorted = enabledRules.sorted { lhs, rhs in
                let lb = Self.menuBucket(for: statusOf(lhs)), rb = Self.menuBucket(for: statusOf(rhs))
                if lb != rb { return lb < rb }
                return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            }
            let originRuleID = model.activePlaybackRouteID.flatMap { model.directPlaybackOrigins[$0]?.rule.id }
            let untestedTitle = model.sourceAuditRunning ? "等待检测" : "尚未检测"
            var addedGroup = false
            for (bucket, groupTitle) in [
                (0, "本集可用"),
                (1, "检测中"),
                (2, "待确认或可重试"),
                (3, untestedTitle),
                (4, "本集不可用"),
            ] {
                let members = sorted.filter { Self.menuBucket(for: statusOf($0)) == bucket }
                guard !members.isEmpty else { continue }
                if addedGroup { menu.addItem(.separator()) }
                addedGroup = true
                let header = NSMenuItem(title: "\(groupTitle)（\(members.count)）", action: nil, keyEquivalent: "")
                header.isEnabled = false
                menu.addItem(header)
                for rule in members {
                    let check = model.sourceCheck(for: rule, episode: episode)
                    let outcome = model.sourceSearchOutcome(for: rule.id, episodeID: episode.id)
                    let isSwitching = sourceSwitchFeedback.activeTargetRuleID == rule.id
                    let isCurrent = originRuleID == rule.id
                    let statusText: String
                    if isSwitching {
                        statusText = "正在切换…"
                    } else if isCurrent {
                        statusText = "正在播放 · 查看线路…"
                    } else {
                        statusText = check.status == .untested ? (outcome?.summary ?? check.summary) : check.summary
                    }
                    let item = MacActionMenuItem(title: "\(rule.name) · \(statusText)") {
                        if isCurrent || bucket != 0 {
                            openSourceDrawer(for: rule)
                        } else if let subject = currentSubject,
                                  let candidate = check.candidate,
                                  !check.episodes.isEmpty {
                            sourceDrawerController.resolve(
                                rule: rule,
                                work: candidate.subject,
                                item: candidate.episode,
                                confirmedEpisodes: check.episodes,
                                model: model,
                                subject: subject,
                                episode: episode,
                                currentSourceID: route.isRealSourcePreview ? route.sourceID : "",
                                onResolveStarted: { r, epItem in handleManualResolveStarted(rule: r, item: epItem) },
                                onResolveFailed: { r, msg in handleManualResolveFailed(rule: r, message: msg) },
                                onResolved: { resolvedRoute in handleManualSourceResolved(resolvedRoute) }
                            )
                        } else {
                            beginInlineSourceSwitch(to: rule)
                        }
                    }
                    if isSwitching { item.isEnabled = false }
                    if isCurrent { item.state = .on }
                    menu.addItem(item)
                }
            }
        } else {
            for rule in enabledRules {
                let suffix = model.sourceHealth[rule.id].map { " · \($0.qualitySummary)" } ?? ""
                menu.addItem(MacActionMenuItem(title: rule.name + suffix) {
                    beginInlineSourceSwitch(to: rule)
                })
            }
        }

        if !enabledRules.isEmpty {
            menu.addItem(.separator())
            let continueItem = MacActionMenuItem(title: "切源时沿用当前进度") {
                sourceDrawerController.continuePosition.toggle()
            }
            continueItem.state = sourceDrawerController.continuePosition ? .on : .off
            menu.addItem(continueItem)

            if !model.usesFixtures, currentSubject != nil, episode != nil {
                let fineMenu = NSMenu(title: "精细选择（作品 / 线路 / 分集）")
                for rule in enabledRules {
                    fineMenu.addItem(MacActionMenuItem(title: rule.name) {
                        openSourceDrawer(for: rule)
                    })
                }
                let fineRoot = NSMenuItem(title: "精细选择（作品 / 线路 / 分集）", action: nil, keyEquivalent: "")
                fineRoot.submenu = fineMenu
                menu.addItem(fineRoot)
            }
        }
        menu.addItem(MacActionMenuItem(title: "打开完整选源抽屉…") {
            toggleDrawer(.sources)
        })

        return menu
    }

    private static func menuBucket(for status: EpisodeSourceStatus) -> Int {
        if status.group == 0 { return 0 }
        if status == .checking { return 1 }
        if status == .untested { return 3 }
        if status.group == 1 { return 2 }
        return 4
    }

    // MARK: - Preparation / Source Selection Coordination

    private func runSourceSelectionTask() async {
        guard let selection = activeSelection else { return }
        if !selection.autoStart {
            if model.onlineRules.isEmpty { await model.loadOnlineRules() }
            guard !Task.isCancelled else { return }
            model.ensureSourceAuditStarted(subject: selection.subject, episode: selection.episode, allowNetwork: true, prioritize: true)
            return
        }
        if searchRetryTick > 0 {
            await model.playbackCoordinator.refresh(model.onlineRules)
        }
        guard !Task.isCancelled else { return }
        await model.automaticallyFindPlayback(selection)
        promotePendingResolvedRouteIfReady()
    }

    private func promotePendingResolvedRouteIfReady() {
        if let resolved = model.pendingResolvedRoute {
            model.pendingResolvedRoute = nil
            model.sourceSelection = nil
            model.playerRoute = resolved
            if activeDrawer == .sources {
                activeDrawer = nil
            }
        }
    }

    private func retryAutoSearch() {
        model.automaticPlaybackError = nil
        if model.sourceSelection != nil {
            model.sourceSelection?.autoStart = true
        }
        searchRetryTick += 1
    }

    private func switchWaitToAuto() {
        model.automaticPlaybackError = nil
        if model.sourceSelection != nil {
            model.sourceSelection?.autoStart = true
        }
        if activeDrawer == .sources {
            activeDrawer = nil
        }
    }

    private func openKeywordPrompt() {
        keywordPromptText = currentSubject?.title ?? activeSubjectTitle
        showKeywordPrompt = true
    }

    private func applySearchKeyword(_ raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let subject = currentSubject else { return }
        for rule in model.onlineRules where rule.supported && model.isOnlineRuleEnabled(rule.id) {
            model.rememberSourceKeyword(trimmed, ruleID: rule.id, subjectID: subject.id)
        }
        if let selection = activeSelection {
            model.automaticPlaybackError = nil
            model.sourceSelection = DirectSourceSelection(
                id: selection.id,
                subject: selection.subject,
                episode: selection.episode,
                startAt: selection.startAt,
                autoStart: true,
                excludedCandidates: selection.excludedCandidates,
                recoveryCount: selection.recoveryCount,
                previousSourceID: selection.previousSourceID,
                resumePolicy: selection.resumePolicy
            )
            searchRetryTick += 1
            activeDrawer = nil
        } else if let ep = episode {
            model.sourceAuditMayUseNetwork = true
            model.startSourceAudit(subject: subject, episode: ep, force: true, prioritize: true)
            showToast("已按「\(trimmed)」重新检索站点")
        }
    }

    private func handleSelectSourceRule(_ rule: OnlineSourceRule) {
        if let selection = activeSelection {
            var ordered = model.sourceSelectionPreferences.orderedRuleIDs.filter { $0 != rule.id }
            ordered.insert(rule.id, at: 0)
            model.sourceSelectionPreferences.orderedRuleIDs = ordered
            model.automaticPlaybackError = nil
            model.sourceSelection = DirectSourceSelection(
                id: selection.id,
                subject: selection.subject,
                episode: selection.episode,
                startAt: selection.startAt,
                autoStart: true,
                excludedCandidates: selection.excludedCandidates,
                recoveryCount: selection.recoveryCount,
                previousSourceID: rule.id,
                resumePolicy: selection.resumePolicy
            )
            closeDrawer()
        } else {
            closeDrawer()
            beginInlineSourceSwitch(to: rule)
        }
    }

    // MARK: - Playback Controls & Actions

    private func syncRouteLoaded(_ route: PlaybackRoute) {
        dismissedSkipIntroEpisodeID = nil
        dismissedUpNextEpisodeID = nil
        upNextCountdown = nil
        softSubtitleText = nil
        if enhanceStore.activeSubjectProfileID != route.subjectID {
            _ = enhanceStore.applySavedProfileIfPresent(for: route.subjectID)
        }
        // Let loadMedia see the previously installed route first. Updating
        // loadedRouteID before the load would make a next-episode route look
        // like a same-route reload and inherit the old episode's clock.
        loadMedia(route: route)
        loadedRouteID = route.id
        prepareDanmaku(for: route)
    }

    private func syncWindowTitle() {
        if !activeSubjectTitle.isEmpty {
            let subtitle = MacPlayerCinemaLogic.playerSubtitleLine(
                subjectTitle: activeSubjectTitle,
                episodeLine: activeEpisodeLine,
                isMovie: EpisodeDisplayFormatter.isMovieSubject(currentSubject)
            )
            let suffix = subtitle.isEmpty ? "" : " · \(subtitle)"
            onUpdateWindowTitle?("\(activeSubjectTitle)\(suffix)")
        }
    }

    private func revealControlsAndScheduleHide() {
        lastPointerMoveAt = .now
        if !controlsVisible {
            controlsVisible = true
        }
        if controlsHideTask == nil {
            scheduleControlsAutoHide()
        }
    }

    private func scheduleControlsAutoHide() {
        controlsHideTask?.cancel()
        controlsHideTask = nil
        guard !debugForceControlsVisible,
              !showsWaitOverlay,
              playerModel.phase == .playing,
              activeDrawer == nil,
              !isHoveringControls,
              !isScrubbing,
              openMenuCount == 0 else { return }
        lastPointerMoveAt = .now
        controlsHideTask = Task { @MainActor in
            defer { controlsHideTask = nil }
            let hideDelay: TimeInterval = 2.8
            while !Task.isCancelled {
                let elapsed = Date.now.timeIntervalSince(lastPointerMoveAt)
                let remaining = hideDelay - elapsed
                if remaining <= 0.05 { break }
                do { try await Task.sleep(for: .seconds(remaining)) } catch { return }
            }
            guard !Task.isCancelled,
                  !showsWaitOverlay,
                  playerModel.phase == .playing,
                  activeDrawer == nil,
                  !isHoveringControls,
                  !isScrubbing,
                  openMenuCount == 0 else { return }
            controlsVisible = false
        }
    }

    private func toggleDrawer(_ drawer: MacPlayerDrawer) {
        let wasSources = activeDrawer == .sources
        withAnimation(reduceMotion ? nil : MacMotion.drawer) {
            if activeDrawer == drawer {
                activeDrawer = nil
            } else {
                activeDrawer = drawer
                // Clear bar hover flags before HUD hit-testing turns off so they never stick true.
                isHoveringTopBar = false
                isHoveringBottomBar = false
                endTransientKeyHolds()
                if drawer == .sources, let subject = currentSubject, let ep = episode {
                    model.ensureSourceAuditStarted(subject: subject, episode: ep, allowNetwork: true, prioritize: true)
                }
            }
        }
        if wasSources && activeDrawer != .sources {
            releaseSourceAuditPriorityAfterDrawerClose()
        }
        if activeDrawer == nil {
            scheduleControlsAutoHide()
        }
    }

    private func closeDrawer() {
        let wasSources = activeDrawer == .sources
        withAnimation(reduceMotion ? nil : MacMotion.drawer) {
            activeDrawer = nil
        }
        isHoveringTopBar = false
        isHoveringBottomBar = false
        if wasSources {
            releaseSourceAuditPriorityAfterDrawerClose()
        }
        scheduleControlsAutoHide()
    }

    private func releaseSourceAuditPriorityAfterDrawerClose() {
        let keepPriority = activeSelection?.autoStart == false
            || model.automaticPlaybackError != nil
            || playerModel.phase == .failed
        if !keepPriority {
            model.releaseSourceAuditPriority(
                networkAllowed: sourceAuditNetworkAllowed,
                subject: currentSubject,
                episode: episode
            )
        }
    }

    private func showActionHUD(systemImage: String, label: String) {
        actionHUDTick &+= 1
        let hud = MacPlayerActionHUD(token: actionHUDTick, systemImage: systemImage, label: label)
        actionHUD = hud
        actionHUDTask?.cancel()
        actionHUDTask = Task { @MainActor in
            do { try await Task.sleep(for: .milliseconds(720)) } catch { return }
            guard !Task.isCancelled, actionHUD?.token == hud.token else { return }
            actionHUD = nil
        }
    }

    private func openSourceDrawer(for rule: OnlineSourceRule) {
        guard let subject = currentSubject, let ep = episode else {
            toggleDrawer(.sources)
            return
        }
        withAnimation(reduceMotion ? nil : MacMotion.drawer) {
            activeDrawer = .sources
        }
        sourceDrawerController.openRule(
            rule,
            model: model,
            subject: subject,
            episode: ep,
            currentSourceID: activeRoute?.isRealSourcePreview == true ? (activeRoute?.sourceID ?? "") : ""
        )
    }

    private func handleEscapeKey() {
        if isNativeMenuTracking || openMenuCount > 0 || Date().timeIntervalSince(lastNativeMenuEndedAt) < 0.25 {
            return
        }
        if let textView = NSApp.keyWindow?.firstResponder as? NSTextView, textView.hasMarkedText() {
            return
        }
        if activeDrawer == .sources, sourceDrawerController.isInSubPage {
            sourceDrawerController.goBack()
            return
        }
        if activeDrawer != nil {
            closeDrawer()
            return
        }
        if isFullScreen {
            toggleFullScreen()
            return
        }
        if showsWaitOverlay {
            closePlayer()
        }
    }

    private func toggleFullScreen() {
        if let onToggleFullScreen {
            onToggleFullScreen()
        } else {
            NSApp.keyWindow?.toggleFullScreen(nil)
        }
    }

    private func seekByDelta(_ delta: Double) {
        let target = playerModel.seekBy(delta)
        skipCoordinator.noteManualSeek(to: target)
    }

    private func togglePlayPause() {
        if showsPauseControl {
            playerModel.pause()
        } else {
            playerModel.applyPlaybackRate(Float(currentRate), applyImmediately: false)
            playerModel.play()
        }
    }

    private func adjustVolume(delta: Float) {
        let next = min(max(0, (isMuted ? 0 : volume) + delta), 1)
        volume = next
        isMuted = next <= 0.001
        playerModel.player.volume = next
        playerModel.player.isMuted = isMuted
        let pct = Int((next * 100).rounded())
        let icon = isMuted ? "speaker.slash.fill" : (next < 0.35 ? "speaker.wave.1.fill" : (next < 0.70 ? "speaker.wave.2.fill" : "speaker.wave.3.fill"))
        showActionHUD(systemImage: icon, label: "\(pct)%")
    }

    private func prepareSkipPlan() {
        guard let route = activeRoute else { return }
        let total = PlayerSkipTiming.effectiveEpisodeDuration(
            playerDuration: playerModel.duration,
            routeDuration: route.durationSeconds
        )
        let timeline = episode.flatMap { model.realTimelines[$0.id] ?? model.offlinePackTimelines[$0.id] }
        skipCoordinator.prepare(
            model: model,
            subjectID: route.subjectID,
            episodeID: route.episodeID,
            episode: episode,
            asset: playerModel.player.currentItem?.asset,
            duration: total,
            danmakuTimeline: timeline
        )
#if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--demo-skip-segments"),
           total.isFinite, total >= 60 {
            let demoPostCredits = ProcessInfo.processInfo.arguments.contains("--demo-skip-postcredits")
            let outroEnd = max(60, total - 10)
            let outroStart = max(0, min(outroEnd, total * 0.55))
            skipCoordinator.applyDebugSkipSegments([
                SkipSegment(kind: .intro, startTime: 0, endTime: min(90, max(0, total * 0.25)), source: .theIntroDB, confidence: 1.0),
                SkipSegment(kind: .outro, startTime: outroStart, endTime: outroEnd, source: .theIntroDB, confidence: 1.0),
            ], duration: total, hasPostCreditsScene: demoPostCredits, postCreditsStartTime: demoPostCredits ? outroEnd : nil)
        }
#endif
    }

    private func refreshSkipPlan() {
        guard let route = activeRoute else { return }
        let total = PlayerSkipTiming.effectiveEpisodeDuration(
            playerDuration: playerModel.duration,
            routeDuration: route.durationSeconds
        )
        let timeline = episode.flatMap { model.realTimelines[$0.id] ?? model.offlinePackTimelines[$0.id] }
        skipCoordinator.recompute(
            model: model,
            subjectID: route.subjectID,
            duration: total,
            danmakuTimeline: timeline
        )
    }

    private func handleSkipAutoAction(_ action: SkipAutoAction) {
        let routeID = activeRoute?.id
        skipActionDispatcher.submit(sessionID: routeID?.uuidString ?? "", action: action) {
            await performSkipAction(action, routeID: routeID)
        }
    }

    private func submitSkipIntent(
        key: String,
        operation: @escaping @MainActor () async -> Void
    ) {
        let routeID = activeRoute?.id
        skipActionDispatcher.submit(sessionID: routeID?.uuidString ?? "", key: key) {
            guard activeRoute?.id == routeID else { return }
            await operation()
        }
    }

    private func performSkipAction(_ action: SkipAutoAction, routeID: UUID?) async {
        guard activeRoute?.id == routeID else { return }
        // NSMenu tracking can outlive a single Task.yield; wait for the menuDidClose
        // callback before mutating player state or SwiftUI overlays.
        for _ in 0..<24 where openMenuCount > 0 {
            try? await Task.sleep(for: .milliseconds(25))
            if Task.isCancelled { return }
        }
        guard !Task.isCancelled, activeRoute?.id == routeID else { return }
        switch action {
        case let .seek(target, _, label, _):
            let didSeek = await playerModel.seek(to: target, exact: false)
            guard !Task.isCancelled, activeRoute?.id == routeID else { return }
            if didSeek || playerModel.phase != .ended {
                showActionHUD(systemImage: "forward.end.fill", label: label)
            }
        case .playNextEpisode:
            guard !Task.isCancelled else { return }
            switchRelativeEpisode(offset: 1)
        case let .finishEpisode(label, _):
            guard !Task.isCancelled else { return }
            playerModel.finishPlaybackFromSkip()
            showActionHUD(systemImage: "forward.end.fill", label: label)
        }
    }

    private func skipIntro() {
        guard let route = activeRoute else { return }
        let routeID = route.id
        submitSkipIntent(key: "manual-intro") {
            guard activeRoute?.id == routeID else { return }
            let total = PlayerSkipTiming.effectiveEpisodeDuration(
                playerDuration: playerModel.duration,
                routeDuration: route.durationSeconds
            )
            if let result = skipCoordinator.manualSkipIntroTarget(
                model: model,
                subjectID: route.subjectID,
                currentTime: playerModel.currentTime,
                duration: total
            ) {
                _ = await playerModel.seek(to: result.targetTime, exact: false)
                guard activeRoute?.id == routeID else { return }
                dismissedSkipIntroEpisodeID = route.episodeID
                showToast(result.label)
                return
            }
            showToast("跳过片头已关闭（设置中可调整）")
        }
    }

    private func skipOutro() {
        guard let route = activeRoute else { return }
        let routeID = route.id
        submitSkipIntent(key: "manual-outro") {
            guard activeRoute?.id == routeID else { return }
            let total = PlayerSkipTiming.effectiveEpisodeDuration(
                playerDuration: playerModel.duration,
                routeDuration: route.durationSeconds
            )
            guard let action = skipCoordinator.manualSkipOutroAction(
                model: model,
                subjectID: route.subjectID,
                currentTime: playerModel.currentTime,
                duration: total,
                hasNextEpisode: nextEpisode != nil
            ) else { return }
            await performSkipAction(action, routeID: routeID)
        }
    }

    private func applySpeed(_ rate: Double) {
        currentRate = rate
        playerModel.applyPlaybackRate(Float(rate), applyImmediately: playerModel.phase == .playing)
        if model.playbackPreferences.rememberPlaybackSpeed {
            model.playbackPreferences.defaultPlaybackSpeed = rate
        }
        showActionHUD(systemImage: "gauge.with.dots.needle.67percent", label: String(format: "%.2g×", rate))
    }

    private func showToast(_ message: String, keepScreenshot: Bool = false) {
        if !keepScreenshot { lastScreenshotURL = nil }
        statusNote = message
        statusNoteTask?.cancel()
        statusNoteTask = Task { @MainActor in
            do { try await Task.sleep(for: .seconds(3.2)) } catch { return }
            guard !Task.isCancelled else { return }
            statusNote = nil
            lastScreenshotURL = nil
        }
    }

    private func switchRelativeEpisode(offset: Int) {
        guard let currentID = activeRoute?.episodeID ?? activeSelection?.episode.id,
              let idx = episodes.firstIndex(where: { $0.id == currentID }) else { return }
        let nextIdx = idx + offset
        guard episodes.indices.contains(nextIdx) else { return }
        startEpisode(episodes[nextIdx])
    }

    private func startEpisode(_ episode: Episode) {
        guard let subject = currentSubject else { return }
        resetTransientRouteState()
        autoNextTask?.cancel()
        upNextCountdown = nil
        playerModel.cancelSourceReplacement()

        if subject.isRealCatalog {
            if let preResolved = model.consumePreResolvedNextEpisode(for: episode, in: subject) {
                if model.sourceAuditKey?.contains("|\(episode.id)|") != true {
                    model.stopSourceAudit()
                }
                model.sourceSelection = nil
                model.playerRoute = preResolved
                syncRouteLoaded(preResolved)
                syncWindowTitle()
                return
            }
            // In-place episode transition inside the same cinema window (no closing!)
            playerModel.stop(reason: .close)
            loadedRouteID = nil
            model.playerRoute = nil
            model.sourceSelection = DirectSourceSelection(subject: subject, episode: episode, startAt: nil)
            syncWindowTitle()
        } else {
            let route = PlaybackRoute(
                subject: subject,
                episode: episode,
                sourceID: activeRoute?.sourceID ?? "demo",
                startAtSeconds: model.savedResumeSeconds(for: episode)
            )
            model.sourceSelection = nil
            model.playerRoute = route
            syncRouteLoaded(route)
            syncWindowTitle()
        }
    }

    private func beginInlineSourceSwitch(to rule: OnlineSourceRule) {
        sourceSwitchTask?.cancel()
        sourceDrawerController.cancelResolve()
        manualResolveSwitchToken = nil
        retryTask?.cancel()
        retryTask = nil
        recoveryTask?.cancel()
        recoveryTask = nil
        autoNextTask?.cancel()
        playerModel.cancelSourceReplacement()
        isTransitioningSourceSwitch = false
        pendingSwitchSuccess = nil
        sourceSwitchTask = Task { await switchSource(to: rule) }
    }

    private func handleManualResolveStarted(rule: OnlineSourceRule, item: OnlineSourceEpisode) {
        sourceSwitchTask?.cancel()
        sourceSwitchTask = nil
        retryTask?.cancel()
        retryTask = nil
        recoveryTask?.cancel()
        recoveryTask = nil
        autoNextTask?.cancel()
        playerModel.cancelSourceReplacement()
        isTransitioningSourceSwitch = false
        pendingSwitchSuccess = nil

        if activeRoute != nil {
            let label = item.title.isEmpty ? rule.name : "\(rule.name) · \(item.title)"
            manualResolveSwitchToken = sourceSwitchFeedback.beginResolving(
                sourceName: label,
                ruleID: rule.id,
                sourceID: item.id
            )
        } else {
            model.playbackSearchGeneration = UUID()
            model.automaticPlaybackBusy = false
            model.automaticPlaybackError = nil
            manualResolveSwitchToken = nil
        }
    }

    private func handleManualResolveFailed(rule: OnlineSourceRule, message: String) {
        if let token = manualResolveSwitchToken {
            manualResolveSwitchToken = nil
            sourceSwitchFeedback.markFailed(
                sourceName: rule.name,
                message: message,
                token: token
            )
        }
    }

    private func handleManualSourceResolved(_ route: PlaybackRoute) {
        let token = manualResolveSwitchToken
        manualResolveSwitchToken = nil
        if activeRoute != nil {
            closeDrawer()
            loadMedia(route: route, switchToken: token)
        } else {
            model.playbackSearchGeneration = UUID()
            model.automaticPlaybackBusy = false
            model.automaticPlaybackError = nil
            model.pendingResolvedRoute = nil
            model.sourceSelection = nil
            model.playerRoute = route
            model.activatePlaybackRoute(route)
            closeDrawer()
        }
    }

    private func cancelActiveSourceSwitch() {
        sourceSwitchTask?.cancel()
        sourceSwitchTask = nil
        sourceDrawerController.cancelResolve()
        manualResolveSwitchToken = nil
        retryTask?.cancel()
        retryTask = nil
        recoveryTask?.cancel()
        recoveryTask = nil
        playerModel.cancelSourceReplacement()
        isTransitioningSourceSwitch = false
        pendingSwitchSuccess = nil
        sourceSwitchFeedback.reset()
    }

    private func switchSource(to rule: OnlineSourceRule) async {
        guard let subject = currentSubject, let ep = episode, let originalRoute = activeRoute else { return }
        let switchToken = sourceSwitchFeedback.beginResolving(sourceName: rule.name, ruleID: rule.id)
        let context = model.sourceMatchContext(for: subject, episode: ep)
        do {
            let result = try await model.playbackCoordinator.find(
                titles: [subject.title, subject.originalTitle],
                number: ep.sort,
                rules: [rule],
                preferredRuleIDs: [rule.id],
                health: model.sourceHealth,
                context: context,
                selectionPreferences: model.sourceSelectionPreferences
            )
            try Task.checkCancellation()
            guard activeRoute?.id == originalRoute.id else {
                sourceSwitchFeedback.cancel(token: switchToken)
                return
            }
            let selection = DirectSourceSelection(subject: subject, episode: ep, startAt: nil)
            var route = model.makeInlineSourceRoute(
                asset: result.asset,
                selection: selection,
                candidate: result.candidate,
                confirmedEpisodes: [result.candidate.episode],
                startAt: 0,
                deferSelection: true
            )
            route.sourceSwitchStart = sourceDrawerController.continuePosition ? .resume : .restart
            loadMedia(route: route, switchToken: switchToken)
        } catch is CancellationError {
            sourceSwitchFeedback.cancel(token: switchToken)
        } catch {
            guard !Task.isCancelled, activeRoute?.id == originalRoute.id else {
                sourceSwitchFeedback.cancel(token: switchToken)
                return
            }
            sourceSwitchFeedback.markFailed(
                sourceName: rule.name,
                message: "该站点未命中当前分集，可打开完整选源抽屉",
                token: switchToken
            )
        }
    }

    private func resetTransientRouteState() {
        sourceSwitchTask?.cancel()
        sourceSwitchTask = nil
        sourceDrawerController.reset()
        manualResolveSwitchToken = nil
        retryTask?.cancel()
        retryTask = nil
        recoveryTask?.cancel()
        recoveryTask = nil
        refreshedURL = nil
        refreshedOnce = false
        retryError = nil
        isTransitioningSourceSwitch = false
        pendingSwitchSuccess = nil
        sourceSwitchFeedback.reset()
    }

    private func tearDownSession() {
        model.activePlayerSceneSnapshotProvider = nil
        if let subject = currentSubject, let ep = episode {
            model.ai.leavePlayerConversation(
                subjectID: subject.id,
                episodeSort: ep.sort,
                fallbackContext: model.aiPageContext(for: subject)
            )
        }
        controlsHideTask?.cancel()
        statusNoteTask?.cancel()
        resetTransientRouteState()
        skipActionDispatcher.reset()
        skipCoordinator.reset()
        autoNextTask?.cancel()
        model.playbackSearchGeneration = UUID()
        model.automaticPlaybackBusy = false
        model.stopSourceAudit()
        playerModel.stop(reason: .close)
        enhanceSession.detach()
        enhanceStore.resetEphemeralComparison()
        isFloatingMiniPlayer = false
        MacFloatingPlayerController.shared.close()
        model.flushSourceHealth()
    }

    private func closePlayer() {
        tearDownSession()
        model.sourceSelection = nil
        model.pendingSourceSelection = nil
        model.pendingResolvedRoute = nil
        model.dismissPlayer()
        if let onCloseWindow {
            onCloseWindow()
        } else {
            dismiss()
        }
    }

    private func prepareDanmaku(for route: PlaybackRoute) {
        if let episode {
            model.ensureFixtureDanmakuMapping(for: episode)
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("--demo-enable-danmaku") || model.usesFixtures {
                model.danmakuPreferences.enabled = true
            }
            #else
            if model.usesFixtures {
                model.danmakuPreferences.enabled = true
            }
            #endif
            Task { await model.loadRealDanmaku(episode) }
        } else if model.offlinePackTimelines[route.episodeID] != nil {
            model.danmakuPreferences.enabled = true
        }
    }

    private var sourceAuditNetworkAllowed: Bool {
        if activeSelection?.autoStart == false || model.automaticPlaybackError != nil {
            return true
        }
        if playerModel.phase == .failed, recoveryTask == nil, retryTask == nil {
            return true
        }
        guard playerModel.hasPresentedVideo else { return false }
        switch playerModel.phase {
        case .playing, .paused: break
        default: return false
        }
        let isMP4 = activeRoute?.mediaType?.lowercased() == "mp4"
            || mediaURL?.pathExtension.lowercased() == "mp4"
        return AppModel.sourceAuditHasBuffer(
            bufferedAhead: playerModel.bufferedSecondsAhead,
            mediaTime: playerModel.currentTime,
            progressiveMP4: isMP4
        )
    }

    private func loadMedia(
        route requestedRoute: PlaybackRoute? = nil,
        switchToken: UUID? = nil,
        forceProxy: Bool = false,
        bypassAdFilter: Bool = false,
        autoRecoveryToken: UUID? = nil
    ) {
        guard let route = requestedRoute ?? activeRoute else { return }
        guard let url = (route.id == activeRoute?.id ? refreshedURL : nil) ?? route.mediaURL ?? (route.isRealSourcePreview ? nil : model.demoMediaURL) else { return }
        autoNextTask?.cancel()
        upNextCountdown = nil
        playerModel.applyPlaybackRate(Float(currentRate), applyImmediately: false)
        let startAt = MacPlayerCinemaLogic.playbackStartPosition(
            routeID: route.id,
            loadedRouteID: loadedRouteID,
            routeStartAt: route.startAtSeconds,
            phase: playerModel.phase,
            livePosition: playerModel.playbackPosition
        )
        let replacement: PlayerViewModel.SourceReplacement?
        if let switchStart = route.sourceSwitchStart, let current = activeRoute,
           route.id != current.id, route.episodeID == current.episodeID {
            let originalRouteID = current.id
            let ruleID = model.directPlaybackOrigins[route.id]?.rule.id
            let keepsPlayback = playerModel.hasPresentedVideo && playerModel.phase != .failed
            let token = sourceSwitchFeedback.beginBuffering(
                sourceName: route.sourceDisplayName,
                keepsCurrentPlayback: keepsPlayback,
                ruleID: ruleID,
                sourceID: route.sourceID,
                token: switchToken
            )
            replacement = .init(
                sourceName: route.sourceDisplayName,
                start: switchStart,
                onCannotResume: {
                    sourceSwitchFeedback.cancel(token: switchToken)
                    pendingSourceRestart = (route, originalRouteID)
                    showSourceRestart = true
                },
                onInstall: {
                    let hadPresented = keepsPlayback
                    isTransitioningSourceSwitch = hadPresented
                    pendingSwitchSuccess = hadPresented ? (route.sourceDisplayName, token) : nil
                    model.commitInlineSourceSelection(route)
                    loadedRouteID = route.id
                    model.playerRoute = route
                    refreshedURL = nil
                    refreshedOnce = false
                    retryError = nil
                    model.activatePlaybackRoute(route)
                    if !hadPresented {
                        sourceSwitchFeedback.markSucceeded(sourceName: route.sourceDisplayName, token: token, resumeSeconds: playerModel.playbackPosition)
                    }
                },
                onFailure: { message in
                    model.directPlaybackOrigins[route.id] = nil
                    if let message {
                        sourceSwitchFeedback.markFailed(
                            sourceName: route.sourceDisplayName,
                            message: message,
                            token: token
                        )
                    } else {
                        sourceSwitchFeedback.cancel(token: token)
                    }
                }
            )
        } else {
            replacement = nil
            isTransitioningSourceSwitch = false
            if let autoRecoveryToken {
                let bufferingToken = sourceSwitchFeedback.beginBuffering(
                    sourceName: route.sourceDisplayName,
                    keepsCurrentPlayback: false,
                    ruleID: model.directPlaybackOrigins[route.id]?.rule.id,
                    sourceID: route.sourceID,
                    token: autoRecoveryToken
                )
                pendingSwitchSuccess = (route.sourceDisplayName, bufferingToken)
            } else {
                pendingSwitchSuccess = nil
            }
        }
        let rememberedProxy = model.directPlaybackOrigins[route.id].map { model.ruleRequiresProxy($0.rule.id) } ?? false
        let effectiveAdFilterMode: HLSAdFilteringMode = (bypassAdFilter || adFilterBypassedRouteID == route.id)
            ? .off
            : model.playbackPreferences.hlsAdFilteringMode
        playerModel.watchThresholdPercent = model.bangumiSyncPolicy.watchThresholdPercent
        playerModel.load(
            url: url,
            startAt: startAt,
            userAgent: route.mediaUserAgent,
            headers: route.mediaHeaders,
            mediaTypeHint: route.mediaType,
            durationHint: route.durationSeconds,
            forceProxy: forceProxy || rememberedProxy || route.requiresMediaProxy,
            hlsAdFilteringMode: effectiveAdFilterMode,
            parallelRangeMP4: model.playbackPreferences.parallelRangeMP4,
            preloadedPlaylists: model.takePreloadedPlaylists(for: url),
            sourceReplacement: replacement,
            onInstall: {
                playerModel.applyAudioEnhancement(audioStore.configuration)
                model.activatePlaybackRoute(route)
            },
            trackPreference: model.trackPreference(for: route.subjectID),
            onTrackPreferenceChanged: { pref in
                model.saveTrackPreference(
                    subjectID: route.subjectID,
                    audioCode: pref.audioLanguageCode,
                    audioName: pref.audioDisplayName,
                    subtitleCode: pref.subtitleLanguageCode,
                    subtitleName: pref.subtitleDisplayName,
                    subtitlesDisabled: pref.preferSubtitlesDisabled
                )
            },
            onAbnormalShortEnd: route.isRealSourcePreview ? { _, shortDuration in
                model.appendDiagnostic(
                    stage: "short-end",
                    sourceName: route.sourceDisplayName,
                    message: "媒体异常短片结束（\(Int(shortDuration)) s），尝试切换备用线路",
                    isError: true
                )
                autoSwitchAfterFailure()
            } : nil,
            onRequestAdFilterBypassReload: {
                guard activeRoute?.id == route.id else { return }
                adFilterBypassedRouteID = route.id
                model.appendDiagnostic(
                    stage: "video-freeze",
                    sourceName: route.sourceDisplayName,
                    message: "画面疑似定格，已关闭本线路去广告自动重载（编码 \(playerModel.videoCodec ?? "未知")，丢帧 \(playerModel.droppedVideoFrames)，删广告 \(playerModel.proxyAdsRemoved) 段）",
                    isError: true
                )
                showToast("检测到画面异常，关闭去广告重载中…")
                loadMedia(route: route, forceProxy: forceProxy, bypassAdFilter: true)
            },
            onVideoFreezeRecovered: { attempt in
                model.appendDiagnostic(
                    stage: "video-freeze",
                    sourceName: route.sourceDisplayName,
                    message: "检测到画面定格并自动微调恢复（第 \(attempt) 次，编码 \(playerModel.videoCodec ?? "未知")，丢帧 \(playerModel.droppedVideoFrames)，代理 \(playerModel.usingProxy ? "是" : "否")，增强 \(enhanceStore.hasAnyRequestedEnhancement ? enhanceStore.preset.rawValue : "关")）"
                )
            },
            onQuality: { report in model.recordSourcePlayback(report, route: route) },
            onCheckpoint: { position, duration, reason in
                model.recordPlayback(route: route, position: position, duration: duration, reason: reason)
                if reason == .ended { scheduleAutoNext(after: route) }
            }
        )
        if replacement == nil {
            model.preResolveNextEpisode(after: route)
        }
    }

    private func retrySameLine(forceProxyOverride: Bool = false) {
        guard let retryRoute = activeRoute else { return }
        retryTask?.cancel()
        refreshedOnce = true
        let fallbackToProxy: Bool
        if forceProxyOverride {
            fallbackToProxy = true
        } else if MediaProxyPolicy.requiresProxy(headers: retryRoute.mediaHeaders) || playerModel.hasPresentedVideo {
            fallbackToProxy = false
        } else {
            switch playerModel.failure?.stage {
            case .preparing, .firstFrame, .none:
                fallbackToProxy = true
            case .resolving, .playback, .expiredAsset, .wrongEpisode:
                fallbackToProxy = false
            }
        }
        retryTask = Task { @MainActor in
            defer { retryTask = nil }
            do {
                retryError = nil
                let refreshed = retryRoute.isRealSourcePreview ? try await model.refreshDirectMediaRoute(retryRoute) : nil
                try Task.checkCancellation()
                guard activeRoute?.id == retryRoute.id else { return }
                if let refreshed { refreshedURL = refreshed.mediaURL }
                if fallbackToProxy, let origin = model.directPlaybackOrigins[retryRoute.id] {
                    model.markRuleRequiresProxy(origin.rule.id)
                }
                loadMedia(route: refreshed ?? retryRoute, forceProxy: fallbackToProxy)
            } catch is CancellationError {
            } catch {
                guard !Task.isCancelled, activeRoute?.id == retryRoute.id else { return }
                let message = (error as? any LocalizedError)?.errorDescription ?? "无法重新解析此线路"
                retryError = message
                if !AppModel.isEnvironmentPlaybackFailure(message),
                   retryRoute.isRealSourcePreview,
                   (model.directPlaybackOrigins[retryRoute.id]?.recoveryCount ?? 0) < 2 {
                    autoSwitchAfterFailure()
                } else if retryRoute.isRealSourcePreview, let subject = currentSubject, let ep = episode {
                    model.ensureSourceAuditStarted(subject: subject, episode: ep, allowNetwork: true, prioritize: true)
                }
            }
        }
    }

    private func autoSwitchAfterFailure(manualTrigger: Bool = false) {
        guard let failedRoute = activeRoute else { return }
        if !manualTrigger, recoveryTask != nil { return }
        retryTask?.cancel()
        retryTask = nil
        recoveryTask?.cancel()
        recoveryTask = nil
        let currentCount = model.directPlaybackOrigins[failedRoute.id]?.recoveryCount ?? 0
        guard currentCount < 2 else {
            if let subject = currentSubject, let ep = episode {
                model.ensureSourceAuditStarted(subject: subject, episode: ep, allowNetwork: true, prioritize: true)
            }
            return
        }
        let preservedStartAt = playerModel.playbackPosition > 0 ? playerModel.playbackPosition : failedRoute.startAtSeconds
        let token = sourceSwitchFeedback.beginAutoRecovery(
            attempt: min(2, currentCount + 1),
            maxAttempts: 2,
            detail: "正在寻找其他可用片源"
        )
        model.sourceAuditMayUseNetwork = false
        recoveryTask = Task { @MainActor in
            do {
                let nextRoute = try await model.findAlternativeRouteInPlace(
                    after: failedRoute,
                    startAt: preservedStartAt
                )
                try Task.checkCancellation()
                guard activeRoute?.id == failedRoute.id else {
                    sourceSwitchFeedback.cancel(token: token)
                    recoveryTask = nil
                    return
                }
                recoveryTask = nil
                if let nextRoute {
                    retryError = nil
                    refreshedURL = nil
                    refreshedOnce = false
                    loadedRouteID = nextRoute.id
                    model.playerRoute = nextRoute
                    loadMedia(route: nextRoute, autoRecoveryToken: token)
                } else {
                    sourceSwitchFeedback.cancel(token: token)
                    retryError = "未能自动找到其他可用片源，请点击「手动选源」切换线路。"
                    if let subject = currentSubject, let ep = episode {
                        model.ensureSourceAuditStarted(subject: subject, episode: ep, allowNetwork: true, prioritize: true)
                    }
                }
            } catch is CancellationError {
                recoveryTask = nil
                sourceSwitchFeedback.cancel(token: token)
            } catch {
                recoveryTask = nil
                sourceSwitchFeedback.cancel(token: token)
                guard !Task.isCancelled, activeRoute?.id == failedRoute.id else { return }
                retryError = (error as? any LocalizedError)?.errorDescription ?? "自动换源失败，请手动选择其他线路。"
                if let subject = currentSubject, let ep = episode {
                    model.ensureSourceAuditStarted(subject: subject, episode: ep, allowNetwork: true, prioritize: true)
                }
            }
        }
    }

    private func scheduleAutoNext(after route: PlaybackRoute) {
        autoNextTask?.cancel()
        guard model.playbackPreferences.autoPlayNext, let next = model.nextAutoPlayEpisode(after: route) else { return }
        autoNextTask = Task { @MainActor in
            for remaining in stride(from: 5, through: 1, by: -1) {
                upNextCountdown = remaining
                do { try await Task.sleep(for: .seconds(1)) } catch {
                    upNextCountdown = nil
                    return
                }
                guard activeRoute?.id == route.id, playerModel.phase == .ended,
                      model.playbackPreferences.autoPlayNext else {
                    upNextCountdown = nil
                    return
                }
            }
            upNextCountdown = nil
            startEpisode(next)
        }
    }

    private func toggleFloating() {
        guard let route = activeRoute else { return }
        if MacFloatingPlayerController.shared.isPresented {
            MacFloatingPlayerController.shared.close()
            isFloatingMiniPlayer = false
            volume = playerModel.player.volume
            isMuted = playerModel.player.isMuted
            onSetHiddenForFloating?(false)
            showToast("已返回主播放窗口")
            return
        }
        endTransientKeyHolds()
        isFloatingMiniPlayer = true
        let isMovie = EpisodeDisplayFormatter.isMovieSubject(currentSubject)
        MacFloatingPlayerController.shared.present(
            player: playerModel.player,
            title: "\(route.subjectTitle) · \(EpisodeDisplayFormatter.shortLabel(sort: route.displaySort, isMovie: isMovie))",
            timeline: { currentTimeline },
            preferences: { playbackDanmakuPreferences },
            reduceMotion: reduceMotion,
            isActive: { shouldShowDanmaku && playerModel.phase == .playing },
            playbackRate: { currentRate },
            mediaTime: { playerModel.player.currentTime().seconds },
            model: model,
            playerModel: playerModel,
            skipIntroSeconds: { model.playbackPreferences.skipIntroSeconds },
            onTogglePlayPause: { togglePlayPause() },
            onSkipIntro: { skipIntro() },
            onToggleDanmaku: { model.setPlayerDanmakuEnabled(!model.danmakuPreferences.enabled, for: episode) },
            onReturnToMain: {
                isFloatingMiniPlayer = false
                volume = playerModel.player.volume
                isMuted = playerModel.player.isMuted
                onSetHiddenForFloating?(false)
                NSApp.activate(ignoringOtherApps: true)
            },
            onClosePlayback: {
                isFloatingMiniPlayer = false
                closePlayer()
            }
        )
        onSetHiddenForFloating?(true)
    }

    private func captureFrameForAI() async -> CGImage? {
        let enhancedFrame = await enhanceSession.captureEnhancedCGImageAsync()
        return await PlaybackScreenshotComposer.captureRawCGImage(
            player: playerModel.player,
            mediaTime: playerModel.currentTime,
            liveFrame: enhancedFrame
        )
    }

    private func evaluateWatchAlongCueIfNeeded() {
        guard model.ai.watchAlongBubblesEnabled,
              playerModel.phase == .playing,
              activeDrawer == nil,
              !showsWaitOverlay,
              playerModel.failure == nil,
              playerModel.duration > 30,
              let ep = episode else { return }
        let cues = model.ai.watchAlongCues(for: ep.id)
        guard !cues.isEmpty else { return }
        let progress = playerModel.currentTime / max(1, playerModel.duration)
        for cue in cues where !shownWatchAlongCueIDs.contains(cue.id) {
            if abs(progress - cue.progressFraction) <= 0.025 {
                shownWatchAlongCueIDs.insert(cue.id)
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.25)) {
                    activeWatchAlongCue = cue
                }
                let cueID = cue.id
                watchAlongDismissTask?.cancel()
                watchAlongDismissTask = Task { @MainActor in
                    try? await Task.sleep(for: .seconds(6))
                    guard !Task.isCancelled else { return }
                    if activeWatchAlongCue?.id == cueID {
                        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) {
                            activeWatchAlongCue = nil
                        }
                    }
                }
                break
            }
        }
    }

    private func captureScreenshot() {
        Task { @MainActor in
            let enhancedFrame = await enhanceSession.captureEnhancedCGImageAsync()
            let result = await PlaybackScreenshotComposer.captureResult(
                player: playerModel.player,
                includeDanmaku: model.danmakuPreferences.enabled,
                mediaTime: playerModel.currentTime,
                timeline: currentTimeline,
                preferences: playbackDanmakuPreferences,
                liveFrame: enhancedFrame
            )
            lastScreenshotURL = result.fileURL
            showToast(result.message, keepScreenshot: true)
        }
    }
}

extension MacPlayerScreen {
    private func installSpaceHoldMonitor() {
        removeSpaceHoldMonitor()
        let state = inputMonitorState
        state.keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { [self] event in
            guard shortcutsEnabled,
                  !showsWaitOverlay,
                  !isFloatingMiniPlayer,
                  !(NSApp.keyWindow?.firstResponder is NSTextView) else {
                return event
            }
            if let playerWindow = state.playerWindow,
               let eventWindow = event.window ?? NSApp.keyWindow,
               eventWindow !== playerWindow {
                return event
            }
            let cleanMods = event.modifierFlags.intersection([.command, .option, .control, .shift])

            // Spacebar (49) & RightArrow (124): independent 0.28s timer for 2x fast-forward; short tap = play/pause or +5s.
            if (event.keyCode == 49 || event.keyCode == 124), cleanMods.isEmpty {
                let keyCode = event.keyCode
                if event.type == .keyDown {
                    guard !event.isARepeat else { return nil }
                    state.activeHoldFastForwardKeyCode = keyCode
                    state.holdFastForwardWork?.cancel()
                    let work = DispatchWorkItem { [self] in
                        guard state.activeHoldFastForwardKeyCode == keyCode,
                              !isHoldingSpaceFastForward,
                              playerModel.phase == .playing else { return }
                        rateBeforeSpaceHold = currentRate
                        let fast = min(max(model.playbackPreferences.holdFastForwardSpeed, 1.5), 2.0)
                        isHoldingSpaceFastForward = true
                        playerModel.applyPlaybackRate(Float(fast), applyImmediately: true)
                    }
                    state.holdFastForwardWork = work
                    DispatchQueue.main.asyncAfter(deadline: .now() + MacPlayerGestureLogic.holdFastForwardDelay, execute: work)
                    return nil
                } else {
                    state.holdFastForwardWork?.cancel()
                    state.holdFastForwardWork = nil
                    let wasActiveKey = (state.activeHoldFastForwardKeyCode == keyCode)
                    if wasActiveKey { state.activeHoldFastForwardKeyCode = nil }
                    if isHoldingSpaceFastForward {
                        isHoldingSpaceFastForward = false
                        let restore = rateBeforeSpaceHold ?? model.playbackPreferences.defaultPlaybackSpeed
                        rateBeforeSpaceHold = nil
                        playerModel.applyPlaybackRate(Float(restore), applyImmediately: playerModel.phase == .playing)
                    } else if wasActiveKey {
                        if keyCode == 49 {
                            let willPause = showsPauseControl
                            togglePlayPause()
                            revealControlsAndScheduleHide()
                            showActionHUD(systemImage: willPause ? "pause.fill" : "play.fill", label: willPause ? "已暂停" : "播放")
                        } else {
                            seekByDelta(5)
                            revealControlsAndScheduleHide()
                            showActionHUD(systemImage: "goforward.5", label: "+5 秒")
                        }
                    }
                    return nil
                }
            }

            // V (9): hold 0.25s = live original comparison; short tap = toggle split-screen compare.
            if event.keyCode == 9, cleanMods.isEmpty, enhanceStore.hasAnyRequestedEnhancement {
                if event.type == .keyDown {
                    guard !event.isARepeat else { return nil }
                    state.isVKeyDown = true
                    state.didTriggerVHold = false
                    state.holdOriginalWork?.cancel()
                    let work = DispatchWorkItem { [self] in
                        guard state.isVKeyDown, enhanceStore.hasAnyRequestedEnhancement else { return }
                        state.didTriggerVHold = true
                        enhanceStore.isHoldingOriginal = true
                    }
                    state.holdOriginalWork = work
                    DispatchQueue.main.asyncAfter(deadline: .now() + MacPlayerGestureLogic.holdOriginalCompareDelay, execute: work)
                    return nil
                } else {
                    state.holdOriginalWork?.cancel()
                    state.holdOriginalWork = nil
                    let wasDown = state.isVKeyDown
                    state.isVKeyDown = false
                    if state.didTriggerVHold {
                        state.didTriggerVHold = false
                        enhanceStore.isHoldingOriginal = false
                    } else if wasDown {
                        enhanceStore.compareSplitEnabled.toggle()
                        showActionHUD(
                            systemImage: enhanceStore.compareSplitEnabled ? "rectangle.split.2x1" : "sparkles",
                            label: enhanceStore.compareSplitEnabled ? "分屏对比开" : "分屏对比关"
                        )
                    }
                    return nil
                }
            }

            // Enter / Return (36 / 76): confirm visible Skip Intro or Up Next floating pill.
            if (event.keyCode == 36 || event.keyCode == 76), cleanMods.isEmpty, event.type == .keyDown {
                if handleEnterConfirmFloatingPrompt() {
                    return nil
                }
            }

            return event
        }

        state.gestureMonitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel, .magnify]) { [self] event in
            guard !showsWaitOverlay, openMenuCount == 0, !isFloatingMiniPlayer else { return event }
            if let playerWindow = state.playerWindow, let eventWindow = event.window, eventWindow !== playerWindow {
                return event
            }
            if event.type == .magnify {
                guard activeDrawer == nil else { return event }
                if event.phase == .began {
                    state.magnifyAccum = 0
                    state.magnifyTriggered = false
                }
                state.magnifyAccum += event.magnification
                if !state.magnifyTriggered, let targetFill = MacPlayerGestureLogic.pinchTargetFill(magnification: state.magnifyAccum) {
                    state.magnifyTriggered = true
                    if videoFill != targetFill {
                        videoFillRaw = targetFill.rawValue
                        showActionHUD(
                            systemImage: targetFill == .fill ? "arrow.up.left.and.arrow.down.right" : "rectangle.arrowtriangle.2.inward",
                            label: targetFill.title
                        )
                    }
                }
                if event.phase == .ended || event.phase == .cancelled {
                    state.magnifyAccum = 0
                    state.magnifyTriggered = false
                }
                return nil
            }

            // .scrollWheel
            if event.momentumPhase != [] { return event }
            let natural = event.isDirectionInvertedFromDevice
            let normalizedX = natural ? event.scrollingDeltaX : -event.scrollingDeltaX
            let normalizedY = natural ? -event.scrollingDeltaY : event.scrollingDeltaY
            let shiftPressed = event.modifierFlags.contains(.shift)

            if activeDrawer != nil {
                if event.hasPreciseScrollingDeltas {
                    if event.phase == .began { state.drawerSwipeAccumX = 0 }
                    if normalizedX > 0 && abs(normalizedX) > abs(normalizedY) * 1.4 {
                        state.drawerSwipeAccumX += normalizedX
                        if state.drawerSwipeAccumX >= MacPlayerGestureLogic.drawerSwipeDismissThreshold {
                            state.drawerSwipeAccumX = 0
                            closeDrawer()
                            return nil
                        }
                    }
                    if event.phase == .ended || event.phase == .cancelled {
                        state.drawerSwipeAccumX = 0
                    }
                }
                return event
            }

            let action = MacPlayerGestureLogic.classifyScroll(
                deltaX: normalizedX,
                deltaY: normalizedY,
                hasPreciseDeltas: event.hasPreciseScrollingDeltas,
                isDrawerOpen: false,
                shiftPressed: shiftPressed
            )

            if event.hasPreciseScrollingDeltas {
                if event.phase == .began {
                    state.lockedTrackpadAxis = nil
                    state.trackpadSeekStart = playerModel.currentTime
                    state.trackpadSeekAccumSeconds = 0
                }
                if state.lockedTrackpadAxis == nil {
                    switch action {
                    case .seekDelta:
                        state.lockedTrackpadAxis = .horizontal
                        state.trackpadSeekStart = playerModel.currentTime
                        state.trackpadSeekAccumSeconds = 0
                    case .volumeDelta:
                        state.lockedTrackpadAxis = .vertical
                    case .dismissDrawer, .none:
                        break
                    }
                }
                if state.lockedTrackpadAxis == .horizontal {
                    if case let .seekDelta(delta) = action {
                        let maxDur = max(playerModel.duration, activeRoute?.durationSeconds ?? 1, 1)
                        state.trackpadSeekAccumSeconds += delta
                        let target = max(0, min(maxDur, state.trackpadSeekStart + state.trackpadSeekAccumSeconds))
                        showActionHUD(
                            systemImage: state.trackpadSeekAccumSeconds >= 0 ? "goforward" : "gobackward",
                            label: "\(MacPlayerCinemaLogic.formatTime(target)) / \(MacPlayerCinemaLogic.formatTime(maxDur))"
                        )
                    }
                    if event.phase == .ended || event.phase == .cancelled {
                        let maxDur = max(playerModel.duration, activeRoute?.durationSeconds ?? 1, 1)
                        if abs(state.trackpadSeekAccumSeconds) >= 0.5 {
                            let target = max(0, min(maxDur, state.trackpadSeekStart + state.trackpadSeekAccumSeconds))
                            skipCoordinator.noteManualSeek(to: target)
                            Task { _ = await playerModel.seek(to: target, exact: false) }
                        }
                        state.lockedTrackpadAxis = nil
                        state.trackpadSeekAccumSeconds = 0
                    }
                    return nil
                } else if state.lockedTrackpadAxis == .vertical {
                    if case let .volumeDelta(delta) = action {
                        adjustVolume(delta: delta)
                    }
                    if event.phase == .ended || event.phase == .cancelled {
                        state.lockedTrackpadAxis = nil
                    }
                    return nil
                }
            } else {
                // Discrete external mouse wheel
                switch action {
                case let .seekDelta(delta):
                    seekByDelta(delta)
                    revealControlsAndScheduleHide()
                    showActionHUD(
                        systemImage: delta >= 0 ? "goforward" : "gobackward",
                        label: delta >= 0 ? "+\(Int(delta.rounded())) 秒" : "\(Int(delta.rounded())) 秒"
                    )
                    return nil
                case let .volumeDelta(delta):
                    adjustVolume(delta: delta)
                    return nil
                case .dismissDrawer, .none:
                    break
                }
            }
            return event
        }
    }

    private func handleEnterConfirmFloatingPrompt() -> Bool {
        guard !showsWaitOverlay, activeDrawer == nil, let route = activeRoute else { return false }
        let total = PlayerSkipTiming.effectiveEpisodeDuration(
            playerDuration: playerModel.duration,
            routeDuration: route.durationSeconds
        )
        if let action = skipCoordinator.triggerActiveSegment(currentTime: playerModel.currentTime) {
            handleSkipAutoAction(action)
            return true
        }
        if let fallback = model.effectiveManualSkipIntroSeconds(for: route.subjectID),
           skipCoordinator.plan.introSegment == nil,
           MacPlayerCinemaLogic.shouldShowSkipIntro(
               currentTime: playerModel.currentTime,
               duration: total,
               skipSeconds: fallback,
               dismissed: dismissedSkipIntroEpisodeID == route.episodeID,
               hasPresentedVideo: playerModel.hasPresentedVideo
           ) {
            skipIntro()
            return true
        }
        if nextEpisode != nil,
           MacPlayerCinemaLogic.shouldShowUpNext(
               currentTime: playerModel.currentTime,
               duration: total,
               phase: playerModel.phase,
               hasNextEpisode: true,
               dismissed: dismissedUpNextEpisodeID == route.episodeID
           ) {
            switchRelativeEpisode(offset: 1)
            return true
        }
        return false
    }

    private func endTransientKeyHolds() {
        inputMonitorState.holdFastForwardWork?.cancel()
        inputMonitorState.holdFastForwardWork = nil
        inputMonitorState.activeHoldFastForwardKeyCode = nil
        inputMonitorState.holdOriginalWork?.cancel()
        inputMonitorState.holdOriginalWork = nil
        inputMonitorState.isVKeyDown = false
        inputMonitorState.didTriggerVHold = false
        if isHoldingSpaceFastForward {
            isHoldingSpaceFastForward = false
            let restore = rateBeforeSpaceHold ?? currentRate
            rateBeforeSpaceHold = nil
            playerModel.applyPlaybackRate(Float(restore), applyImmediately: playerModel.phase == .playing)
        }
        if enhanceStore.isHoldingOriginal {
            enhanceStore.isHoldingOriginal = false
        }
    }

    private func removeSpaceHoldMonitor() {
        pendingSingleClickTask?.cancel()
        pendingSingleClickTask = nil
        endTransientKeyHolds()
        inputMonitorState.tearDown()
    }

    private func pickExternalSubtitleFile() {
        let panel = NSOpenPanel()
        panel.title = "选择外挂字幕文件"
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [
            UTType(filenameExtension: "srt") ?? .plainText,
            UTType(filenameExtension: "vtt") ?? .plainText,
            UTType(filenameExtension: "ass") ?? .plainText,
            UTType(filenameExtension: "ssa") ?? .plainText,
            .plainText,
        ]
        if panel.runModal() == .OK, let url = panel.url {
            if let data = try? Data(contentsOf: url),
               playerModel.loadExternalSubtitle(data: data, fileName: url.lastPathComponent) {
                showToast("已载入外挂字幕「\(url.lastPathComponent)」")
            } else {
                showToast("未能解析外挂字幕（支持 .srt / .vtt / .ass）")
            }
        }
    }
}
#endif
