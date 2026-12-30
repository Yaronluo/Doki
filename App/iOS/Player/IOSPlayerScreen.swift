#if os(iOS)
import SwiftUI
import AVKit
import AVFoundation
import CoreImage
import MediaPlayer
import UIKit
import UniformTypeIdentifiers
import DokiCore
import DokiUI
import DokiAI
import DokiAppCore
import DokiPlayback
import DokiDanmaku
import DokiVideoEnhance

@MainActor
@Observable
private final class IOSPlayerScrubState {
    var scrub: Double = 0
    var bufferedEndTime: Double = 0
    var isScrubbing = false
    var seekID: UUID?
}

/// Unified iPhone 17 full-screen cinema player:
/// - Hosts `IOSPlaybackWaitOverlay` directly inside the same full-screen presentation (no white Form sheet).
/// - Defaults to landscape full-screen with Dynamic Island avoidance and supports pure-black portrait theater mode
///   (no duplicate `portraitDetails` mini-detail page).
/// - Uses Liquid Glass toolbar capsule groups, ADR-155 3-level `UIButton.menu` hosts, and `IOSCinemaSeekBar`.
struct IOSPlayerScreen: View {
    @Bindable var model: AppModel
    let onClose: IOSClosePlayback

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @Environment(\.dokiReduceTransparency) private var reduceTransparency

    @AppStorage("doki.ios.player.videoFill") private var videoFillRaw = IOSPlayerVideoFill.fit.rawValue
    @AppStorage(IOSPlayerStatusBadge.storageKey) private var showsStatusBadge = true

    @Namespace private var cinemaSpace
    @State private var playerModel = PlayerViewModel()
    @State private var skipCoordinator = PlayerSkipCoordinator()
    @State private var skipActionDispatcher = PlayerSkipActionDispatcher()
    @State private var enhanceStore = VideoEnhancementStore.shared
    @State private var enhanceSession = VideoEnhancementSession(store: .shared, platform: .iOS)
    @State private var audioStore = AudioEnhancementStore.shared
    @State private var scrubPreview = PlaybackScrubPreviewController()
    @State private var showSubtitleImporter = false
    @State private var showNerdStats = false
    @State private var showFineTuneSheet = false
    @State private var softSubtitleText: String?
    @State private var enhanceMenuTick = 0
    @State private var loadedRouteID: UUID?
    @State private var autoNextTask: Task<Void, Never>?
    @State private var scrubState = IOSPlayerScrubState()
    @State private var showControls = true
    @State private var controlsAutoHideTask: Task<Void, Never>?
    @State private var visibleMenuButtons: Set<ObjectIdentifier> = []
    @State private var orientation = IOSPlayerOrientation()
    @State private var pictureInPicture = IOSPictureInPicture()
    @State private var idleTimer = IOSPlaybackIdleTimerController()
    @State private var closingRoute: PlaybackRoute?
    @State private var isClosing = false
    @State private var keepVideoOnClose = false
    @State private var closingArtwork: IOSPlaybackTransitionBackdrop?
    @State private var didTearDown = false
    @State private var videoPresentationSize: CGSize = .zero
    @State private var frameCapture = IOSPlayerFrameCapture()
    @State private var episodeHandoff: (episodeID: String, frame: UIImage)?
    @State private var screenshotNote: String?
    @State private var lastScreenshotURL: URL?
    @State private var showEpisodeSheet = false
    @State private var showCollectionEditor = false
    @State private var showAICompanion = false
    @State private var aiCompanionDraft = IOSPlayerAICompanionDraftState()
    @State private var activeWatchAlongCue: AIWatchAlongCue?
    @State private var watchAlongDismissTask: Task<Void, Never>?
    @State private var watchAlongEpisodeID: String?
    @State private var shownWatchAlongCueIDs: Set<String> = []
    @State private var danmakuMenuTick = 0
    @State private var danmakuPromptKind: DanmakuPromptKind?
    @State private var danmakuPromptText = ""
    @State private var sourceMenuController = PlayerSourceMenu()
    @State private var sourceSwitchFeedback = SourceSwitchFeedback()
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
    @AppStorage("doki.ios.player.twoFingerDanmakuToggle") private var twoFingerDanmakuEnabled = true
    @State private var gestureHUD: (text: String, icon: String?, fraction: Double?)?
    @State private var gestureHUDTask: Task<Void, Never>?
    @State private var isHoldingFastForward = false
    @State private var activeHoldFastForwardRate: Double = 2.0
    @State private var holdFastForwardEpoch = 0
    @State private var topBarFrame = CGRect.null
    @State private var bottomBarFrame = CGRect.null
    @State private var transportFrame = CGRect.null
    @State private var currentRate: Double = 1.0
    @State private var dragMode: PlayerDragMode?
    @State private var dragStartValue: Double = 0
    @State private var brightnessBeforeSlide: CGFloat?
    @State private var capturedScreen: UIScreen?
    @State private var isCanvasDragging = false
    @State private var isCancellingHorizontalSeek = false
    @State private var horizontalSeekDeltaSeconds: Double = 0
    @State private var horizontalSeekSnappedIntroEnd = false
    @State private var doubleTapAccumulation: (zone: IOSPlayerCanvasGesture.DoubleTapZone, count: Int, expiresAt: Date)?
    @State private var systemVolumeController = IOSSystemVolumeController()
    @State private var isLocked = false
    @State private var keywordPromptText = ""
    @State private var showKeywordPrompt = false
    @State private var keywordPromptApply: ((String) -> Void)?
    @State private var searchRetryTick = 0

    private var holdFastForwardRate: Double {
        let configured = model.playbackPreferences.holdFastForwardSpeed
        guard configured.isFinite else { return 2.0 }
        return min(max(configured, 1.5), 2.0)
    }

    private enum PlayerDragMode {
        case horizontalSeek
        case brightness
        case volume
    }

    private enum DanmakuPromptKind {
        case keywordSearch
        case blockedKeyword
        case customOffset

        var title: String {
            switch self {
            case .keywordSearch: "按关键词搜索弹幕库"
            case .blockedKeyword: "添加弹幕屏蔽词"
            case .customOffset: "自定义弹幕时间偏移"
            }
        }

        var placeholder: String {
            switch self {
            case .keywordSearch: "输入作品别名或原名"
            case .blockedKeyword: "输入要屏蔽的关键词"
            case .customOffset: "秒数（-300 ~ +300，正值延后）"
            }
        }

        var confirmTitle: String {
            switch self {
            case .keywordSearch: "搜索"
            case .blockedKeyword: "添加"
            case .customOffset: "应用"
            }
        }
    }

    private var videoFill: IOSPlayerVideoFill {
        IOSPlayerVideoFill(rawValue: videoFillRaw) ?? .fit
    }

    private var activeRoute: PlaybackRoute? {
        isClosing ? closingRoute : model.playerRoute
    }

    private var activeSelection: DirectSourceSelection? {
        isClosing ? nil : model.sourceSelection
    }

    private var activeSubjectID: String {
        activeSelection?.subject.id ?? activeRoute?.subjectID ?? ""
    }

    private var currentSubject: Subject? {
        if let selection = activeSelection { return selection.subject }
        if let route = activeRoute { return model.playbackSubject(for: route) }
        guard !activeSubjectID.isEmpty else { return nil }
        return model.subject(id: activeSubjectID) ?? model.catalogSubjects[activeSubjectID]
    }

    private var sortedEpisodes: [Episode] {
        guard let subject = currentSubject else { return [] }
        return model.episodes(for: subject).sorted { $0.sort < $1.sort }
    }

    private var currentEpisode: Episode? {
        if let selection = activeSelection { return selection.episode }
        guard let route = activeRoute else { return nil }
        return model.playbackEpisode(for: route)
            ?? model.catalogEpisodes[route.subjectID]?.first(where: { $0.id == route.episodeID })
    }

    private var previousEpisodeItem: Episode? {
        guard let epID = activeRoute?.episodeID ?? activeSelection?.episode.id else { return nil }
        let eps = sortedEpisodes
        guard let idx = eps.firstIndex(where: { $0.id == epID }), idx > 0 else { return nil }
        return eps[idx - 1]
    }

    private var nextEpisodeItem: Episode? {
        guard let epID = activeRoute?.episodeID ?? activeSelection?.episode.id else { return nil }
        let eps = sortedEpisodes
        guard let idx = eps.firstIndex(where: { $0.id == epID }), idx + 1 < eps.count else { return nil }
        return eps[idx + 1]
    }

    private var currentTimeline: DanmakuTimeline? {
        if let ep = currentEpisode, let timeline = model.timeline(for: ep) { return timeline }
        if let route = activeRoute, let offline = model.offlinePackTimelines[route.episodeID] { return offline }
        return nil
    }

    private var mediaURL: URL? {
        guard let route = activeRoute else { return nil }
        return refreshedURL ?? route.mediaURL ?? (route.isRealSourcePreview ? nil : model.demoMediaURL)
    }

    private var activeSubjectTitle: String {
        activeSelection?.subject.title ?? activeRoute?.subjectTitle ?? currentSubject?.title ?? ""
    }

    private var activeEpisodeLine: String {
        if let selection = activeSelection {
            return model.episodeFullLine(for: selection.episode, in: selection.subject)
        }
        if let route = activeRoute {
            if let currentEpisode {
                return model.episodeFullLine(for: currentEpisode, in: currentSubject)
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
        if isClosing { return false }
        if activeSelection != nil { return true }
        guard activeRoute != nil else { return true }
        guard mediaURL != nil, playerModel.failure == nil else { return false }
        if isTransitioningSourceSwitch { return false }
        return !playerModel.hasPresentedVideo
    }

    private var acceptsCanvasGestures: Bool {
        !orientation.isOpening && !isClosing && !showsWaitOverlay && playerModel.failure == nil
    }

    private var retainedEpisodeFrame: UIImage? {
        guard activeSelection?.autoStart != false,
              activeSelection == nil || model.automaticPlaybackError == nil,
              let episodeHandoff,
              episodeHandoff.episodeID == (activeSelection?.episode.id ?? activeRoute?.episodeID)
        else { return nil }
        return episodeHandoff.frame
    }

    private var danmakuPromptBinding: Binding<Bool> {
        Binding(
            get: { danmakuPromptKind != nil },
            set: { isPresented in
                if !isPresented {
                    danmakuPromptKind = nil
                    scheduleControlsAutoHide()
                }
            }
        )
    }

    private var holdFastForwardBlocked: Bool {
        !acceptsCanvasGestures || playerModel.failure != nil
            || isLocked || scrubState.isScrubbing
            || !visibleMenuButtons.isEmpty
            || danmakuPromptKind != nil || showEpisodeSheet || showCollectionEditor
            || showAICompanion || showKeywordPrompt
    }

    private var canBeginHoldFastForward: Bool {
        !holdFastForwardBlocked && dragMode == nil && playerModel.phase == .playing
    }

    /// A 2× hold often makes AVPlayer wait for more buffer. That wait must not
    /// cancel the finger that is still down.
    private var shouldMaintainHoldFastForward: Bool {
        IOSPlayerCanvasGesture.maintainsHold(
            isPlaying: playerModel.phase == .playing,
            isBuffering: playerModel.phase == .buffering,
            blocked: holdFastForwardBlocked || dragMode != nil
        )
    }

    private var sourceSearchTaskKey: String {
        let id = activeSelection?.id.uuidString ?? "none"
        let auto = activeSelection?.autoStart ?? false
        return "\(id)-\(auto)-\(searchRetryTick)"
    }

    private var resolutionLabel: String? {
        IOSPlayerVideoFill.resolutionBadge(for: videoPresentationSize)
    }

    private var sourceMenuRevision: Int {
        let playingFlag = (playerModel.phase == .playing || playerModel.phase == .paused || playerModel.phase == .buffering || playerModel.phase == .seeking) ? 1 : 0
        return ((sourceMenuController.revision &+ model.sourceQualityRevision &+ sourceSwitchFeedback.revision) &* 2) &+ playingFlag
    }

    private var sourceAuditNetworkAllowed: Bool {
        guard !isClosing, scenePhase == .active else { return false }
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
        let isMP4 = activeRoute?.mediaType?.lowercased() == "mp4" || mediaURL?.pathExtension.lowercased() == "mp4"
        return AppModel.sourceAuditHasBuffer(
            bufferedAhead: playerModel.bufferedSecondsAhead,
            mediaTime: playerModel.currentTime,
            progressiveMP4: isMP4
        )
    }

    var body: some View {
        applyModalPresentation(playerStageWithLifecycle)
    }

    private var playerStageWithLifecycle: some View {
        GeometryReader { geo in
            let isLandscape = verticalSizeClass == .compact || geo.size.width > geo.size.height
            let horizontalSafeInset: CGFloat = isLandscape ? 12 : 16
            let topSafeInset: CGFloat = isLandscape ? 10 : 8
            let bottomSafeInset: CGFloat = isLandscape ? 10 : 12

            ZStack {
                Color.black.ignoresSafeArea()

                if activeRoute != nil {
                    cinemaStage(
                        containerWidth: geo.size.width,
                        safeAreaInsets: geo.safeAreaInsets,
                        isLandscape: isLandscape,
                        horizontalSafeInset: horizontalSafeInset,
                        topSafeInset: topSafeInset,
                        bottomSafeInset: bottomSafeInset
                    )
                    .opacity(orientation.isOpening ? 0 : 1)
                    .animation(nil, value: orientation.isOpening)
                    .accessibilityHidden(orientation.isOpening)
                }

                if showsWaitOverlay, let retainedFrame = retainedEpisodeFrame {
                    GeometryReader { viewport in
                        Image(uiImage: retainedFrame)
                            .resizable()
                            .aspectRatio(contentMode: videoFill == .fit ? .fit : .fill)
                            .frame(width: viewport.size.width, height: viewport.size.height)
                            .clipped()
                    }
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                    .transition(.identity)
                }

                DokiPlaybackWaitTransitionStage(
                    isShowing: showsWaitOverlay,
                    allowsPrismLeave: retainedEpisodeFrame == nil && !isClosing && !orientation.isOpening,
                    backdrop: {
                        IOSPlaybackWaitBackdrop(
                            subject: currentSubject,
                            hasRetainedFrame: retainedEpisodeFrame != nil,
                            selection: activeSelection,
                            automaticPlaybackError: model.automaticPlaybackError
                        )
                    },
                    chrome: {
                        IOSPlaybackWaitOverlay(
                            model: model,
                            selection: activeSelection,
                            subject: currentSubject,
                            subjectTitle: activeSubjectTitle,
                            episodeID: activeSelection?.episode.id ?? activeRoute?.episodeID ?? "",
                            episodeLine: activeEpisodeLine,
                            isFirstFrameLoading: activeSelection == nil && activeRoute != nil,
                            hasRetainedFrame: retainedEpisodeFrame != nil,
                            statusText: activeSelection == nil ? "正在缓冲首帧…" : model.automaticPlaybackStatus,
                            sourceMenuStatus: sourceMenuController.status,
                            sourceMenu: sourceMenu,
                            sourceMenuRevision: sourceMenuRevision,
                            onMenuVisibilityChanged: sourceMenuVisibilityChanged,
                            horizontalSafeInset: horizontalSafeInset,
                            topSafeInset: topSafeInset,
                            onClose: closePlayer,
                            onRetryAuto: {
                                searchRetryTick += 1
                                model.automaticPlaybackError = nil
                                if model.sourceSelection != nil {
                                    model.sourceSelection?.autoStart = true
                                }
                            },
                            onSwitchToAuto: {
                                model.automaticPlaybackError = nil
                                model.sourceSelection?.autoStart = true
                            },
                            onEditKeyword: {
                                let initial = currentSubject?.title ?? activeSubjectTitle
                                keywordPromptText = initial
                                keywordPromptApply = { newKeyword in
                                    let trimmed = newKeyword.trimmingCharacters(in: .whitespacesAndNewlines)
                                    guard !trimmed.isEmpty, let subject = currentSubject else { return }
                                    for rule in model.onlineRules where rule.supported && model.isOnlineRuleEnabled(rule.id) {
                                        model.rememberSourceKeyword(trimmed, ruleID: rule.id, subjectID: subject.id)
                                    }
                                    searchRetryTick += 1
                                    model.automaticPlaybackError = nil
                                    model.sourceSelection?.autoStart = true
                                }
                                showKeywordPrompt = true
                            },
                            onOpenSourceSettings: {
                                closePlayer()
                                model.openSourceSettings()
                            },
                            includesBackdrop: false
                        )
                    }
                )
                .opacity(orientation.isOpening ? 0 : 1)
                .animation(nil, value: orientation.isOpening)
                .accessibilityHidden(orientation.isOpening)

                if orientation.isOpening || (isClosing && !keepVideoOnClose) {
                    let artwork = closingArtwork ?? transitionBackdrop()
                    artwork
                        .overlay(alignment: .topLeading) {
                            if !isClosing {
                                Button(action: closePlayer) {
                                    Image(systemName: "chevron.backward")
                                        .font(.system(size: 16, weight: .bold))
                                }
                                .buttonStyle(IOSPlayerCircleButtonStyle(size: 40))
                                .accessibilityLabel("取消并返回")
                                .padding(.horizontal, horizontalSafeInset)
                                .padding(.top, topSafeInset)
                            }
                        }
                        .transition(.opacity)
                        .zIndex(1)
                }
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.20), value: showsWaitOverlay)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: orientation.isOpening)
        }
        .background {
            IOSPlayerOrientationHost(orientation: orientation)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .allowsHitTesting(!isClosing)
        .environment(\.colorScheme, .dark)
        .preferredColorScheme(.dark)
        .statusBarHidden(verticalSizeClass == .compact)
        .persistentSystemOverlays(verticalSizeClass == .compact ? .hidden : .automatic)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("ios-player-root")
        .userActivity(DokiHandoffActivity.playActivityType, isActive: activeRoute != nil && !isClosing) { activity in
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
        .onAppear {
            currentRate = model.playbackPreferences.initialPlaybackSpeed
            playerModel.player.defaultRate = Float(currentRate)
            playerModel.setSceneActive(scenePhase == .active)
            if let screen = activeWindowScreen() { capturedScreen = screen }
            promotePendingStates()
#if DEBUG
            if let subject = currentSubject, let ep = currentEpisode {
                model.seedSourceAuditPreview(subject: subject, episode: ep)
            }
#endif
            syncRouteIfNeeded()
            model.activePlayerSceneSnapshotProvider = {
                guard let subject = currentSubject, let ep = currentEpisodeItem else { return nil }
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
            scheduleControlsAutoHide()
            syncPlaybackIdleTimer()
        }
        .onChange(of: scenePhase) { _, phase in
            playerModel.setSceneActive(phase == .active)
            model.sourceAuditMayUseNetwork = sourceAuditNetworkAllowed
            syncPlaybackIdleTimer(isSceneActive: phase == .active)
            if phase != .active {
                cancelInterruptedCanvasDrag()
                // The player owns the most recent clock. Persist it before iOS
                // suspends the process so a drag/pause just before backgrounding
                // is not lost even when no periodic tick had fired yet.
                playerModel.checkpointNow(force: true, reason: .pause)
                model.flushPendingWrites()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.mediaServicesWereResetNotification)) { _ in
            guard !isClosing else { return }
            pictureInPicture.resetAudioForMediaServicesReset()
            pictureInPicture.prepareAudio()
            Task { @MainActor in
                _ = await playerModel.refreshVideoPipeline()
                showGestureHUD("系统媒体服务已恢复", icon: "arrow.clockwise")
            }
        }
        .onChange(of: scrubState.isScrubbing) { _, scrubbing in
            playerModel.setUserScrubbing(scrubbing)
        }
        .onChange(of: playerModel.playWhenReady) { _, _ in
            syncPlaybackIdleTimer()
        }
        .onChange(of: playerModel.isExternalPlaybackActive) { _, _ in
            syncPlaybackIdleTimer()
        }
        .onChange(of: pictureInPicture.isActive) { _, active in
            playerModel.setPictureInPicture(active)
            syncPlaybackIdleTimer()
        }
        .onChange(of: isClosing) { _, _ in
            syncPlaybackIdleTimer()
        }
        .onDisappear {
            idleTimer.release()
            if !isClosing { cleanupOnTeardown() }
        }
        .onChange(of: playerModel.hasPresentedVideo) { _, ready in
            let allowed = sourceAuditNetworkAllowed
            model.syncSourceAuditNetworkAccess(
                allowed: allowed,
                subject: currentSubject,
                episode: currentEpisode,
                startIfEligible: ready && !isClosing
            )
            if ready, !isClosing {
                isTransitioningSourceSwitch = false
                if let pending = pendingSwitchSuccess {
                    pendingSwitchSuccess = nil
                    sourceSwitchFeedback.markSucceeded(sourceName: pending.sourceName, token: pending.token, resumeSeconds: playerModel.playbackPosition)
                }
                scheduleControlsAutoHide()
            }
        }
        .onChange(of: playerModel.phase) { _, phase in
            model.syncSourceAuditNetworkAccess(
                allowed: sourceAuditNetworkAllowed,
                subject: currentSubject,
                episode: currentEpisode
            )
            syncPlaybackIdleTimer()
            if phase == .failed { episodeHandoff = nil }
            if phase == .failed || phase == .cancelled || phase == .ended {
                isTransitioningSourceSwitch = false
                if let pending = pendingSwitchSuccess {
                    pendingSwitchSuccess = nil
                    sourceSwitchFeedback.cancel(token: pending.token)
                }
            }
            if phase == .failed, !isClosing, let route = activeRoute {
                let environmentFailure = playerModel.failure.map {
                    AppModel.isEnvironmentPlaybackFailure($0.message)
                } ?? false
                if route.isRealSourcePreview, !environmentFailure {
                    if !refreshedOnce {
                        retrySameLine()
                    } else if (model.directPlaybackOrigins[route.id]?.recoveryCount ?? 0) < 2 {
                        autoSwitchAfterFailure()
                    } else if let subject = currentSubject, let ep = currentEpisode {
                        model.ensureSourceAuditStarted(subject: subject, episode: ep, allowNetwork: true)
                    }
                } else if route.isRealSourcePreview, let subject = currentSubject, let ep = currentEpisode {
                    model.ensureSourceAuditStarted(subject: subject, episode: ep, allowNetwork: true)
                }
            }
        }
        .task(id: activeSubjectID) {
            guard !activeSubjectID.isEmpty else { return }
            let missingEpisode: Bool = if let epID = activeRoute?.episodeID {
                model.episode(id: epID) == nil
            } else {
                false
            }
            if model.subject(id: activeSubjectID) == nil || missingEpisode {
                await model.refreshSubjectMetadata(activeSubjectID)
            }
        }
        .task(id: "\(activeRoute?.episodeID ?? "")|\(model.danmakuPreferences.enabled)|\(model.danmakuPreferences.textConversion.rawValue)|\(model.catalogSubjects[activeSubjectID] != nil)") {
            guard !isClosing, activeRoute != nil, let episode = currentEpisode else { return }
            await model.loadRealDanmaku(episode)
            refreshIOSSkipPlan()
        }
        .task(id: "\(activeRoute?.id.uuidString ?? "")|\(Int(PlayerSkipTiming.effectiveEpisodeDuration(playerDuration: playerModel.duration, routeDuration: activeRoute?.durationSeconds ?? 0)))") {
            prepareIOSSkipPlan()
        }
        .onChange(of: model.danmakuRevision) { _, _ in
            refreshIOSSkipPlan()
        }
        .onChange(of: model.subjectTrackPreferences[activeSubjectID]) { _, _ in
            refreshIOSSkipPlan()
        }
        .onChange(of: model.playbackPreferences) { _, _ in
            refreshIOSSkipPlan()
        }
        .onChange(of: activeSelection?.autoStart) { _, autoStart in
            if autoStart == false, let subject = currentSubject, let ep = currentEpisode {
                model.ensureSourceAuditStarted(subject: subject, episode: ep, allowNetwork: true, prioritize: true)
            }
        }
        .onChange(of: model.automaticPlaybackError != nil) { _, hasError in
            if hasError, let subject = currentSubject, let ep = currentEpisode {
                episodeHandoff = nil
                model.ensureSourceAuditStarted(subject: subject, episode: ep, allowNetwork: true, prioritize: true)
            }
        }
        .background {
            IOSSourceAuditClock(
                clock: playerModel.clock,
                episodeKey: "\(activeRoute?.id.uuidString ?? "")|\(currentEpisode?.id ?? "")",
                networkAllowed: { sourceAuditNetworkAllowed },
                onSync: { allowed in
                    model.syncSourceAuditNetworkAccess(
                        allowed: allowed,
                        subject: currentSubject,
                        episode: currentEpisode
                    )
                }
            )
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
        .onChange(of: shouldMaintainHoldFastForward) { _, allowed in
            if !allowed { endFastForward() }
        }
        .onChange(of: playerModel.phase) { _, phase in
            guard isHoldingFastForward, phase == .playing else { return }
            let target = Float(holdFastForwardRate)
            guard abs(playerModel.player.rate - target) > 0.05 else { return }
            playerModel.player.defaultRate = target
            playerModel.player.rate = target
        }
        .onChange(of: model.pendingResolvedRoute?.id) { _, _ in
            promotePendingStates()
        }
        .onChange(of: model.pendingSourceSelection?.id) { _, _ in
            promotePendingStates()
        }
        .onChange(of: model.playerRoute?.id) { _, _ in
            syncRouteIfNeeded()
        }
        .onChange(of: model.sourceSelection?.id) { _, newID in
            if !isClosing, newID != nil, model.playerRoute != nil {
                playerModel.stop(reason: .switchSource)
                loadedRouteID = nil
                model.playerRoute = nil
            }
        }
        .task(id: sourceSearchTaskKey) {
            await runSourceSelectionTask()
        }
        .task(id: "\(model.ai.watchAlongBubblesEnabled)|\(currentEpisodeItem?.id ?? "")|\(model.ai.activePersona.id)") {
            watchAlongDismissTask?.cancel()
            watchAlongDismissTask = nil
            activeWatchAlongCue = nil
            guard model.ai.watchAlongBubblesEnabled,
                  let subject = currentSubject,
                  let ep = currentEpisodeItem else {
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

    private var usesDockedEpisodeDrawer: Bool {
        verticalSizeClass == .compact
    }

    private func closeEpisodeSheet() {
        if reduceMotion {
            showEpisodeSheet = false
        } else {
            withAnimation(.snappy(duration: 0.25)) {
                showEpisodeSheet = false
            }
        }
        scheduleControlsAutoHide()
    }

    private func applyModalPresentation<Content: View>(_ content: Content) -> some View {
        let portraitEpisodeSheetBinding = Binding<Bool>(
            get: { showEpisodeSheet && !usesDockedEpisodeDrawer },
            set: { if !$0 { showEpisodeSheet = false } }
        )
        let portraitAISheetBinding = Binding<Bool>(
            get: { showAICompanion && !usesDockedEpisodeDrawer },
            set: { if !$0 { showAICompanion = false } }
        )
        return content
            .sheet(isPresented: portraitEpisodeSheetBinding, onDismiss: scheduleControlsAutoHide) {
                if let subject = currentSubject, !sortedEpisodes.isEmpty {
                    IOSPlayerEpisodesSheet(
                        model: model,
                        subject: subject,
                        episodes: sortedEpisodes,
                        currentEpisodeID: activeRoute?.episodeID ?? activeSelection?.episode.id ?? ""
                    ) { episode in
                        switchToEpisode(episode, in: subject)
                    }
                }
            }
            .sheet(isPresented: portraitAISheetBinding, onDismiss: scheduleControlsAutoHide) {
                if let subject = currentSubject, let ep = currentEpisodeItem {
                    IOSPlayerAICompanionDrawer(
                        model: model,
                        draft: aiCompanionDraft,
                        subject: subject,
                        episode: ep,
                        allEpisodes: sortedEpisodes,
                        episodeLabel: model.episodeShortLabel(for: ep, in: subject),
                        currentTimeSecondsProvider: { Int(playerModel.clock.currentTime) },
                        isDockedLandscape: false,
                        containerWidth: 400,
                        trailingSafeInset: 0,
                        onCaptureFrame: captureCleanFrameForAI,
                        onSeekToTime: { seconds in
                            Task { _ = await playerModel.seek(to: Double(seconds), exact: false) }
                        },
                        onDismiss: { showAICompanion = false }
                    )
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
                }
            }
            .onChange(of: showAICompanion) { _, shown in
                syncPlayerAIConversationContext(isOpen: shown)
            }
            .onChange(of: currentEpisodeItem?.id) { _, _ in
                if showAICompanion {
                    syncPlayerAIConversationContext(isOpen: true)
                }
            }
            .sheet(isPresented: $showCollectionEditor, onDismiss: scheduleControlsAutoHide) {
                if let subject = currentSubject {
                    SharedCollectionEditorSheet(model: model, subject: subject)
                        .dokiToastOverlay(model: model)
                }
            }
            .sheet(isPresented: $showFineTuneSheet, onDismiss: scheduleControlsAutoHide) {
                NavigationStack {
                    ScrollView {
                        VideoFineTunePanelView(
                            store: enhanceStore,
                            subjectID: activeRoute?.subjectID,
                            onChanged: { enhanceMenuTick &+= 1 },
                            onDismiss: { showFineTuneSheet = false }
                        )
                    }
                    .navigationTitle("画质微调")
                    .navigationBarTitleDisplayMode(.inline)
                }
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
            }
            .fileImporter(
                isPresented: $showSubtitleImporter,
                allowedContentTypes: [.plainText, .data],
                allowsMultipleSelection: false
            ) { result in
                guard case .success(let urls) = result, let fileURL = urls.first else { return }
                let didAccess = fileURL.startAccessingSecurityScopedResource()
                defer { if didAccess { fileURL.stopAccessingSecurityScopedResource() } }
                if let data = try? Data(contentsOf: fileURL),
                   playerModel.loadExternalSubtitle(data: data, fileName: fileURL.lastPathComponent) {
                    showGestureHUD("已载入外挂字幕「\(fileURL.lastPathComponent)」", icon: "captions.bubble")
                    enhanceMenuTick &+= 1
                } else {
                    showGestureHUD("未能解析该字幕（支持 .srt / .vtt / .ass）", icon: "exclamationmark.triangle")
                }
                scheduleControlsAutoHide()
            }
            .alert(danmakuPromptKind?.title ?? "", isPresented: danmakuPromptBinding) {
                TextField(danmakuPromptKind?.placeholder ?? "", text: $danmakuPromptText)
                Button(danmakuPromptKind?.confirmTitle ?? "确定") {
                    commitDanmakuPrompt()
                }
                Button("取消", role: .cancel) {
                    danmakuPromptKind = nil
                    scheduleControlsAutoHide()
                }
            }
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
            .alert("自定义片源搜索词", isPresented: $showKeywordPrompt) {
                TextField("输入作品别名或译名", text: $keywordPromptText)
                Button("搜索") {
                    keywordPromptApply?(keywordPromptText)
                    keywordPromptApply = nil
                }
                Button("取消", role: .cancel) {
                    keywordPromptApply = nil
                }
            }
            .overlay(alignment: .top) {
                floatingHUDs
            }
    }

    // MARK: - Unified Cinema Stage

    @ViewBuilder
    private func cinemaStage(
        containerWidth: CGFloat,
        safeAreaInsets: EdgeInsets,
        isLandscape: Bool,
        horizontalSafeInset: CGFloat,
        topSafeInset: CGFloat,
        bottomSafeInset: CGFloat
    ) -> some View {
        let showsLandscapeEpisodeDrawer = showEpisodeSheet && usesDockedEpisodeDrawer && currentSubject != nil && !sortedEpisodes.isEmpty
        let showsLandscapeAIDrawer = showAICompanion && usesDockedEpisodeDrawer && currentSubject != nil && currentEpisodeItem != nil
        let showsAnyLandscapeDrawer = showsLandscapeEpisodeDrawer || showsLandscapeAIDrawer
        ZStack {
            if mediaURL == nil {
                missingMediaView(horizontalSafeInset: horizontalSafeInset, topSafeInset: topSafeInset)
            } else {
                GeometryReader { geometry in
                    canvas(size: geometry.size, isLandscape: isLandscape, safeAreaInsets: safeAreaInsets)
                }
                .ignoresSafeArea(.container)
            }

            if let failure = playerModel.failure, recoveryTask == nil, retryTask == nil {
                playbackFailureOverlay(
                    failure: failure,
                    horizontalSafeInset: horizontalSafeInset,
                    topSafeInset: topSafeInset
                )
            } else if isLocked {
                if showControls {
                    lockedOverlay(horizontalSafeInset: horizontalSafeInset)
                }
            } else if showControls && !showsWaitOverlay && mediaURL != nil && !isClosing && !showsAnyLandscapeDrawer {
                cinemaChromeOverlay(
                    isLandscape: isLandscape,
                    horizontalSafeInset: horizontalSafeInset,
                    topSafeInset: topSafeInset,
                    bottomSafeInset: bottomSafeInset
                )
            }

            if showsLandscapeEpisodeDrawer, let subject = currentSubject {
                IOSPlayerEpisodesDrawer(
                    model: model,
                    subject: subject,
                    episodes: sortedEpisodes,
                    currentEpisodeID: activeRoute?.episodeID ?? activeSelection?.episode.id ?? "",
                    containerWidth: containerWidth,
                    trailingSafeInset: horizontalSafeInset,
                    onSelectEpisode: { episode in
                        switchToEpisode(episode, in: subject)
                    },
                    onDismiss: closeEpisodeSheet
                )
                .transition(reduceMotion ? .opacity : .move(edge: .trailing).combined(with: .opacity))
                .zIndex(5)
            }

            if showsLandscapeAIDrawer, let subject = currentSubject, let ep = currentEpisodeItem {
                IOSPlayerAICompanionDrawer(
                    model: model,
                    draft: aiCompanionDraft,
                    subject: subject,
                    episode: ep,
                    allEpisodes: sortedEpisodes,
                    episodeLabel: model.episodeShortLabel(for: ep, in: subject),
                    currentTimeSecondsProvider: { Int(playerModel.clock.currentTime) },
                    isDockedLandscape: true,
                    containerWidth: containerWidth,
                    trailingSafeInset: horizontalSafeInset,
                    onCaptureFrame: captureCleanFrameForAI,
                    onSeekToTime: { seconds in
                        Task { _ = await playerModel.seek(to: Double(seconds), exact: false) }
                    },
                    onDismiss: {
                        withAnimation(reduceMotion ? nil : .snappy(duration: 0.24)) {
                            showAICompanion = false
                        }
                        scheduleControlsAutoHide()
                    }
                )
                .zIndex(6)
            }

            if let cue = activeWatchAlongCue,
               model.ai.watchAlongBubblesEnabled,
               !showsAnyLandscapeDrawer,
               !isLocked,
               !showsWaitOverlay,
               !isClosing,
               playerModel.failure == nil,
               mediaURL != nil {
                VStack {
                    HStack {
                        Spacer()
                        IOSPlayerWatchAlongBubble(
                            cue: cue,
                            onTap: {
                                watchAlongDismissTask?.cancel()
                                watchAlongDismissTask = nil
                                if aiCompanionDraft.inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                    aiCompanionDraft.inputText = "聊聊你刚才说的「\(cue.text)」"
                                }
                                withAnimation(.easeOut(duration: 0.2)) {
                                    activeWatchAlongCue = nil
                                    showAICompanion = true
                                }
                            },
                            onDismiss: {
                                watchAlongDismissTask?.cancel()
                                watchAlongDismissTask = nil
                                withAnimation(.easeOut(duration: 0.2)) {
                                    activeWatchAlongCue = nil
                                }
                            }
                        )
                    }
                    .padding(.top, showControls ? (topSafeInset + 64) : (topSafeInset + 48))
                    .padding(.trailing, max(16, horizontalSafeInset + 8))
                    Spacer()
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
                .allowsHitTesting(true)
                .zIndex(4)
            }

            if !isLocked && !showsWaitOverlay && !isClosing && !showsAnyLandscapeDrawer && mediaURL != nil && playerModel.failure == nil {
                IOSSmartSkipFloatingObserver(
                    clock: playerModel.clock,
                    phase: playerModel.phase,
                    hasPresentedVideo: playerModel.hasPresentedVideo,
                    activeRoute: activeRoute,
                    nextEpisode: nextEpisodeItem,
                    skipCoordinator: skipCoordinator,
                    preferences: activeRoute.map { model.effectivePlaybackPreferences(for: $0.subjectID) } ?? model.playbackPreferences,
                    horizontalSafeInset: horizontalSafeInset,
                    bottomOffset: showControls ? (bottomSafeInset + (isLandscape ? 104 : 110)) : (bottomSafeInset + 20),
                    reduceTransparency: reduceTransparency,
                    onAutoAction: handleIOSSkipAutoAction,
                    onTriggerCurrent: {
                        submitIOSSkipIntent(key: "contextual-trigger") {
                            guard let action = skipCoordinator.triggerActiveSegment(currentTime: playerModel.currentTime) else { return }
                            await performIOSSkipAction(action, routeID: activeRoute?.id)
                        }
                    },
                    onUndo: {
                        let routeID = activeRoute?.id
                        submitIOSSkipIntent(key: "undo") {
                            guard !isClosing, activeRoute?.id == routeID,
                                  let prev = skipCoordinator.undoLastSkip() else { return }
                            _ = await playerModel.seek(to: prev, exact: true)
                            guard !Task.isCancelled, !isClosing, activeRoute?.id == routeID else { return }
                            showGestureHUD("已撤回跳过", icon: "arrow.uturn.backward")
                        }
                    },
                    onDismiss: {
                        skipCoordinator.dismissActivePrompt()
                    },
                    onSaveImplicit: { delta in
                        if let route = activeRoute {
                            let updated = model.adjustSubjectSkipOffset(by: delta, for: route.subjectID)
                            refreshIOSSkipPlan()
                            enhanceMenuTick &+= 1
                            showGestureHUD("已保存偏移 \(EpisodeSkipPlan.formatSignedOffset(updated))", icon: "checkmark.circle.fill")
                        }
                    }
                )
            }
        }
        .coordinateSpace(name: cinemaSpace)
    }

    private func lockedOverlay(horizontalSafeInset: CGFloat) -> some View {
        HStack {
            Button {
                isLocked = false
                revealControlsTemporarily()
            } label: {
                Image(systemName: "lock.fill")
                    .font(.system(size: 18, weight: .semibold))
            }
            .buttonStyle(IOSPlayerCircleButtonStyle(size: 44))
            .accessibilityIdentifier("ios-player-unlock")
            .accessibilityLabel("解除屏幕锁定")

            Spacer()
        }
        .padding(.horizontal, horizontalSafeInset)
    }

    private func cinemaChromeOverlay(
        isLandscape: Bool,
        horizontalSafeInset: CGFloat,
        topSafeInset: CGFloat,
        bottomSafeInset: CGFloat
    ) -> some View {
        ZStack {
            VStack(spacing: 0) {
                LinearGradient(
                    colors: [.black.opacity(0.68), .clear],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: isLandscape ? 120 : 140)
                Spacer(minLength: 0)
                LinearGradient(
                    colors: [.clear, .black.opacity(0.76)],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: isLandscape ? 148 : 164)
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)

            VStack(spacing: 0) {
                topBar(isLandscape: isLandscape)
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(cinemaSpace)) } action: {
                        topBarFrame = $0
                    }
                Spacer(minLength: 0)
                    .allowsHitTesting(false)
                bottomBar(isLandscape: isLandscape)
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(cinemaSpace)) } action: {
                        bottomBarFrame = $0
                    }
            }
            .padding(.horizontal, horizontalSafeInset)
            .padding(.top, topSafeInset)
            .padding(.bottom, bottomSafeInset)

            centerTransportButtons(isLandscape: isLandscape)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(cinemaSpace)) } action: {
                    transportFrame = $0
                }
        }
    }

    @ViewBuilder
    private func topBar(isLandscape: Bool) -> some View {
        if isLandscape {
            HStack(spacing: 12) {
                closeButton
                titleStack
                Spacer(minLength: 8)
                topRightGlassGroup(isLandscape: true)
            }
        } else {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    closeButton
                    Spacer(minLength: 8)
                    topRightGlassGroup(isLandscape: false)
                }
                titleStack
                    .padding(.leading, 4)
            }
        }
    }

    private var closeButton: some View {
        Button(action: closePlayer) {
            Image(systemName: "chevron.backward")
                .font(.system(size: 16, weight: .bold))
        }
        .buttonStyle(IOSPlayerCircleButtonStyle(size: 44))
        .accessibilityIdentifier("ios-player-close")
        .accessibilityLabel("关闭并返回")
    }

    private var titleStack: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(activeSubjectTitle)
                .font(.subheadline.weight(.bold))
                .foregroundStyle(.white)
                .lineLimit(1)
            if !activeEpisodeLine.isEmpty {
                Text(activeEpisodeLine)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.76))
                    .lineLimit(1)
            }
        }
        .shadow(color: .black.opacity(0.55), radius: 4, y: 1)
    }

    private func topRightGlassGroup(isLandscape: Bool) -> some View {
        let iconSize: CGFloat = isLandscape ? 40 : 38
        return IOSPlayerGlassGroup(horizontalPadding: 4, verticalPadding: 2) {
            if isLandscape && showsStatusBadge {
                IOSPlayerStatusBadge()
            }

            IOSGlassMenuButton(
                title: "换源",
                systemImage: "arrow.triangle.2.circlepath",
                menu: sourceMenu,
                revision: sourceMenuRevision,
                style: .embeddedIcon,
                iconSize: iconSize,
                accessibilityLabelText: "换源",
                accessibilityID: "ios-player-source-menu",
                reduceTransparency: reduceTransparency,
                onMenuVisibilityChanged: sourceMenuVisibilityChanged
            )
            .frame(width: iconSize, height: iconSize)

            IOSGlassMenuButton(
                title: "弹幕",
                systemImage: "text.bubble",
                menu: danmakuMenu,
                revision: danmakuMenuTick &+ model.danmakuRevision,
                style: .embeddedIcon,
                iconSize: iconSize,
                accessibilityLabelText: "弹幕设置",
                accessibilityID: "ios-player-danmaku-menu",
                reduceTransparency: reduceTransparency,
                onMenuVisibilityChanged: playerMenuVisibilityChanged
            )
            .frame(width: iconSize, height: iconSize)

            IOSAirPlayButton(iconSize: iconSize)
                .frame(width: iconSize, height: iconSize)

            if pictureInPicture.isSupported {
                Button {
                    pictureInPicture.start { message in
                        showGestureHUD(message, icon: "pip.enter")
                    }
                    revealControlsTemporarily()
                } label: {
                    Image(systemName: "pip.enter")
                        .font(.system(size: 15, weight: .semibold))
                }
                .buttonStyle(IOSPlayerCircleButtonStyle(size: iconSize))
                .accessibilityIdentifier("ios-player-pip")
                .accessibilityLabel("画中画")
                .accessibilityHint(pictureInPicture.canStart ? "" : "当前播放暂不可开启画中画")
                .disabled(!pictureInPicture.canStart)
            }

            if currentSubject != nil && currentEpisodeItem != nil {
                Button {
                    showEpisodeSheet = false
                    controlsAutoHideTask?.cancel()
                    controlsAutoHideTask = nil
                    withAnimation(reduceMotion ? nil : .snappy(duration: 0.24)) {
                        showAICompanion.toggle()
                    }
                    if !showAICompanion {
                        scheduleControlsAutoHide()
                    }
                } label: {
                    Image(systemName: "sparkles")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(showAICompanion ? IOSPalette.accent : .white)
                }
                .buttonStyle(IOSPlayerCircleButtonStyle(size: iconSize))
                .accessibilityIdentifier("ios-player-ai-companion")
                .accessibilityLabel("AI 陪看助手")
            }

            Button {
                orientation.set(landscape: !isLandscape)
                revealControlsTemporarily()
            } label: {
                Image(systemName: isLandscape ? "rectangle.portrait.rotate" : "rectangle.landscape.rotate")
                    .font(.system(size: 15, weight: .semibold))
            }
            .buttonStyle(IOSPlayerCircleButtonStyle(size: iconSize))
            .accessibilityIdentifier("ios-player-rotate")
            .accessibilityLabel(isLandscape ? "切换竖屏" : "切换横屏")

            moreOptionsMenu(isLandscape: isLandscape, iconSize: iconSize)
        }
    }

    private func moreOptionsMenu(isLandscape: Bool, iconSize: CGFloat) -> some View {
        var actions: [UIMenuElement] = [
            UIAction(title: "含弹幕截图", image: UIImage(systemName: "camera.viewfinder"),
                     identifier: .init("ios-player-screenshot")) { _ in captureScreenshot() },
            UIMenu(title: "画面比例", image: UIImage(systemName: "aspectratio"),
                   options: .singleSelection, children: IOSPlayerVideoFill.allCases.map { mode in
                UIAction(title: mode.title, image: UIImage(systemName: mode.systemImage),
                         state: videoFill == mode ? .on : .off) { _ in videoFillRaw = mode.rawValue }
            }),
            PlayerEnhanceMenu(
                store: enhanceStore,
                platform: .iOS,
                keepsMenuPresented: true,
                includeSplitCompare: true,
                onChanged: { enhanceMenuTick &+= 1 },
                subjectID: activeRoute?.subjectID,
                onOpenFineTune: { showFineTuneSheet = true }
            ).make(),
            iosSkipMemorySubmenu(),
            iosAudioEnhancementSubmenu(),
            iosToolsAndLoopSubmenu(),
        ]
        actions.append(contentsOf: [
            UIAction(
                title: "专业影音仪表盘（Nerd Stats）",
                image: UIImage(systemName: "waveform.path.ecg"),
                state: showNerdStats ? .on : .off
            ) { _ in
                showNerdStats.toggle()
                enhanceMenuTick &+= 1
            },
            UIAction(
                title: "双指轻点开关弹幕",
                image: UIImage(systemName: "hand.tap"),
                state: twoFingerDanmakuEnabled ? .on : .off
            ) { _ in
                twoFingerDanmakuEnabled.toggle()
                enhanceMenuTick &+= 1
            },
            UIAction(title: "锁定屏幕", image: UIImage(systemName: "lock")) { _ in
                isLocked = true
                revealControlsTemporarily()
            }
        ])
        if currentSubject != nil {
            actions.append(UIAction(title: "我的评价", image: UIImage(systemName: "star.bubble")) { _ in
                showCollectionEditor = true
            })
        }
        actions.append(UIAction(title: "重新加载当前流（代理）", image: UIImage(systemName: "arrow.clockwise")) { _ in
            loadMedia(forceProxy: true)
        })
        if isLandscape {
            actions.append(UIAction(
                title: "显示时间与电量",
                image: UIImage(systemName: "clock"),
                state: showsStatusBadge ? .on : .off
            ) { _ in
                showsStatusBadge.toggle()
            })
        }

        return IOSGlassMenuButton(
            title: "更多", systemImage: "slider.horizontal.3",
            menu: UIMenu(identifier: .init("doki.ios.player.more"), children: actions),
            revision: enhanceMenuTick,
            style: .embeddedIcon, iconSize: iconSize, accessibilityID: "ios-player-more",
            onMenuVisibilityChanged: playerMenuVisibilityChanged
        )
        .frame(width: iconSize, height: iconSize)
    }

    private func centerTransportButtons(isLandscape: Bool) -> some View {
        let stepSecs = model.playbackPreferences.doubleTapSeekSeconds
        let backSymbol = [5, 10, 15, 30].contains(stepSecs) ? "gobackward.\(stepSecs)" : "gobackward"
        let fwdSymbol = [5, 10, 15, 30].contains(stepSecs) ? "goforward.\(stepSecs)" : "goforward"
        return HStack(spacing: isLandscape ? 32 : 24) {
            Button {
                seekBy(-Double(stepSecs))
            } label: {
                Image(systemName: backSymbol)
                    .font(.system(size: 21, weight: .semibold))
            }
            .buttonStyle(IOSPlayerCircleButtonStyle(size: 52))
            .accessibilityLabel("快退 \(stepSecs) 秒")

            Button {
                togglePlayPause()
            } label: {
                Image(systemName: playerModel.phase == .playing ? "pause.fill" : "play.fill")
                    .font(.system(size: 28, weight: .bold))
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(IOSPlayerCircleButtonStyle(size: 68))
            .accessibilityIdentifier("ios-player-play-pause")
            .accessibilityLabel(playerModel.phase == .playing ? "暂停" : "播放")

            Button {
                seekBy(Double(stepSecs))
            } label: {
                Image(systemName: fwdSymbol)
                    .font(.system(size: 21, weight: .semibold))
            }
            .buttonStyle(IOSPlayerCircleButtonStyle(size: 52))
            .accessibilityLabel("快进 \(stepSecs) 秒")
        }
    }

    private func bottomBar(isLandscape: Bool) -> some View {
        let hdrBadge = playerModel.videoHDRFormatBadge
        let atmosBadge = playerModel.isDolbyAtmos ? "Dolby Atmos" : nil
        let enhanceBadge = enhanceStore.runtimeDecision.isActive
            ? enhanceStore.activeToolbarBadge
            : nil
        let loopBadge = playerModel.abLoop.badgeText
        let sleepBadge = playerModel.sleepTimer.statusBadge
        let sourceText = [activeRoute?.sourceDisplayName, resolutionLabel, hdrBadge, atmosBadge, enhanceBadge, loopBadge, sleepBadge]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
            .joined(separator: " · ")

        let totalDur = max(
            PlayerSkipTiming.effectiveEpisodeDuration(
                playerDuration: playerModel.duration,
                routeDuration: activeRoute?.durationSeconds ?? 0
            ),
            1
        )
        let energyCurve: DanmakuEnergyCurve = model.playbackPreferences.showDanmakuEnergyCurve
            ? DanmakuEnergyCurve.compute(from: currentTimeline, duration: totalDur)
            : .empty

        return IOSPlayerBottomBar(
            scrubState: scrubState,
            duration: totalDur,
            skipSegments: skipCoordinator.plan.seekBarSegments,
            energyCurve: energyCurve,
            scrubPreviewImage: scrubPreview.previewImage,
            sourceText: sourceText,
            skipIntroSeconds: skipCoordinator.plan.introSegment == nil
                ? activeRoute.flatMap { model.effectiveManualSkipIntroSeconds(for: $0.subjectID) }
                : nil,
            isActiveTick: showControls && !showsWaitOverlay && !isClosing && visibleMenuButtons.isEmpty,
            onTickReadouts: { updatePlaybackReadouts() },
            onScrubBegan: {
                controlsAutoHideTask?.cancel()
                scrubPreview.requestPreview(at: scrubState.scrub)
            },
            onScrubPositionChanged: { target in
                scrubPreview.requestPreview(at: target)
            },
            onSeekEnded: { target in
                scrubPreview.clearCurrentPreview()
                seekFromScrub(target)
            },
            onScrubCancelled: {
                scrubPreview.clearCurrentPreview()
                scrubState.seekID = nil
                scrubState.isScrubbing = false
                scrubState.scrub = playerModel.currentTime
                scheduleControlsAutoHide()
            },
            onSkipIntro: { _ in
                submitIOSSkipIntent(key: "manual-intro") {
                    guard let route = activeRoute else { return }
                    let total = PlayerSkipTiming.effectiveEpisodeDuration(
                        playerDuration: playerModel.duration,
                        routeDuration: route.durationSeconds
                    )
                    guard let result = skipCoordinator.manualSkipIntroTarget(
                        model: model,
                        subjectID: route.subjectID,
                        currentTime: playerModel.currentTime,
                        duration: total
                    ) else { return }
                    _ = await playerModel.seek(to: result.targetTime, exact: false)
                    guard activeRoute?.id == route.id else { return }
                    scrubState.scrub = result.targetTime
                    showGestureHUD(result.label, icon: "forward.end.fill")
                }
            },
            leadingAccessory: {
                EmptyView()
            },
            trailingAccessory: {
                playbackRhythmCapsule(compact: !isLandscape)
            }
        )
    }

    private func playbackRhythmCapsule(compact: Bool) -> some View {
        IOSPlayerGlassGroup(horizontalPadding: 4, verticalPadding: 1) {
            if let prevEp = previousEpisodeItem, let subject = currentSubject {
                Button {
                    switchToEpisode(prevEp, in: subject)
                } label: {
                    Image(systemName: "backward.end.fill")
                        .font(.system(size: 13, weight: .semibold))
                }
                .buttonStyle(IOSPlayerCircleButtonStyle(size: 34))
                .accessibilityIdentifier("ios-player-prev-episode")
                .accessibilityLabel("上一集")
            }

            let speedTitle = currentRate.formatted(.number.precision(.fractionLength(0...2))) + "×"
            IOSGlassMenuButton(
                title: speedTitle, systemImage: "",
                menu: UIMenu(options: .singleSelection, children: [0.5, 0.75, 1, 1.25, 1.5, 2].map { speed in
                    let title = speed.formatted(.number.precision(.fractionLength(0...2))) + "×"
                    return UIAction(title: title, state: abs(currentRate - speed) < 0.01 ? .on : .off) { _ in
                        applyRate(speed)
                    }
                }),
                style: .embeddedText,
                accessibilityLabelText: "播放速度 \(speedTitle)",
                accessibilityID: "ios-player-speed",
                onMenuVisibilityChanged: playerMenuVisibilityChanged
            )

            if !sortedEpisodes.isEmpty {
                Button {
                    if reduceMotion {
                        showEpisodeSheet = true
                    } else {
                        withAnimation(.snappy(duration: 0.28)) {
                            showEpisodeSheet = true
                        }
                    }
                    controlsAutoHideTask?.cancel()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "rectangle.stack")
                            .font(.system(size: 13, weight: .semibold))
                        if !compact {
                            Text("选集")
                                .font(.caption.weight(.semibold))
                                .lineLimit(1)
                                .fixedSize()
                        }
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, compact ? 9 : 10)
                    .frame(height: 34)
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("ios-player-episodes")
                .accessibilityLabel("选集")
            }

            if let nextEp = nextEpisodeItem, let subject = currentSubject {
                Button {
                    switchToEpisode(nextEp, in: subject)
                } label: {
                    Image(systemName: "forward.end.fill")
                        .font(.system(size: 13, weight: .semibold))
                }
                .buttonStyle(IOSPlayerCircleButtonStyle(size: 34))
                .accessibilityIdentifier("ios-player-next-episode")
                .accessibilityLabel("下一集")
            }
        }
    }

    // MARK: - Canvas & Gestures

    @ViewBuilder
    private func canvas(size: CGSize, isLandscape: Bool, safeAreaInsets: EdgeInsets) -> some View {
        let bounds = CGRect(origin: .zero, size: size)
        let videoRect = videoFill == .fit && videoPresentationSize.width > 0 && videoPresentationSize.height > 0
            ? AVMakeRect(aspectRatio: videoPresentationSize, insideRect: bounds) : bounds
        ZStack {
            IOSPlayerLayerView(
                player: playerModel.player,
                videoGravity: videoFill.gravity,
                pictureInPicture: pictureInPicture,
                onReady: { item in
                    guard !isClosing, playerModel.player.currentItem === item else { return }
                    videoPresentationSize = item.presentationSize
                    let dur = playerModel.duration > 2 ? playerModel.duration : (activeRoute?.durationSeconds ?? 0)
                    scrubPreview.attach(asset: item.asset, duration: dur, isLive: !dur.isFinite || dur <= 2)
                    playerModel.videoPresentationChanged(true)
                    if loadedRouteID == activeRoute?.id, episodeHandoff?.episodeID == activeRoute?.episodeID {
                        episodeHandoff = nil
                    }
                }
            )
            .allowsHitTesting(false)

            IOSMetalVideoOverlay(
                player: playerModel.player,
                session: enhanceSession,
                videoGravity: videoFill.gravity,
                isPictureInPicture: pictureInPicture.isActive,
                isVisible: !isClosing && !showsWaitOverlay && !pictureInPicture.isActive && scenePhase == .active,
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
                    showGestureHUD(notice, icon: "thermometer.medium")
                },
                onVideoFrameStalled: {
                    playerModel.reportExternalVideoFrameStall()
                },
                onSoftSubtitleChanged: { text in
                    softSubtitleText = text
                }
            )
            .allowsHitTesting(false)

            if let subText = playerModel.activeExternalSubtitleText(at: playerModel.clock.currentTime) ?? softSubtitleText,
               !subText.isEmpty {
                ExternalSubtitleOverlayView(text: subText, bottomPadding: showControls ? 96 : 36, fontSize: isLandscape ? 20 : 17)
                    .frame(width: videoRect.width, height: videoRect.height)
                    .position(x: videoRect.midX, y: videoRect.midY)
            }

            if showNerdStats, !isClosing, !showsWaitOverlay {
                PlayerNerdStatsOverlay(
                    playerModel: playerModel,
                    enhanceStore: enhanceStore,
                    audioStore: audioStore,
                    sourceName: activeRoute?.sourceDisplayName ?? "",
                    reduceTransparency: reduceTransparency
                )
                .padding(.top, max(safeAreaInsets.top, 16) + 58)
                .padding(.leading, max(safeAreaInsets.leading, 14) + 8)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .allowsHitTesting(false)
            }

            if !isClosing, let timeline = currentTimeline {
                IOSDanmakuOverlayHost(
                    timeline: timeline,
                    preferences: {
                        var prefs = playbackDanmakuPreferences
                        if !shouldShowDanmaku { prefs.enabled = false }
                        return prefs
                    }(),
                    reduceMotion: reduceMotion,
                    isActive: shouldShowDanmaku,
                    isSeeking: playerModel.phase == .seeking,
                    playbackRate: isHoldingFastForward ? activeHoldFastForwardRate : currentRate,
                    landscape: isLandscape,
                    player: playerModel.player
                )
                .frame(width: videoRect.width, height: videoRect.height)
                .clipped()
                .position(x: videoRect.midX, y: videoRect.midY)
                .allowsHitTesting(false)
            }

            // In front of the picture and danmaku, so gestures on the video
            // itself reach this pad. Control chrome and compare handle stay above.
            IOSPlayerHoldPad(
                canReceivePoint: { location in
                    !isPlayerChrome(at: location, safeAreaInsets: safeAreaInsets)
                        && !isCompareDividerHandle(at: location, canvasSize: size)
                },
                canStartHold: { point in
                    allowsFastForward(
                        at: CGPoint(x: point.x - safeAreaInsets.leading, y: point.y - safeAreaInsets.top)
                    )
                },
                onHoldChanged: { holding in
                    if holding {
                        guard canBeginHoldFastForward, !isTransitioningSourceSwitch else { return }
                        clearGestureHUD()
                        activeHoldFastForwardRate = holdFastForwardRate
                        isHoldingFastForward = true
                        holdFastForwardEpoch += 1
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        let targetRate = Float(activeHoldFastForwardRate)
                        playerModel.player.defaultRate = targetRate
                        playerModel.player.rate = targetRate
                    } else {
                        endFastForward()
                    }
                },
                onHoldSpeedOffsetChanged: { horizontalOffset in
                    guard isHoldingFastForward else { return }
                    let nextRate = IOSPlayerCanvasGesture.holdSpeed(
                        baseSpeed: holdFastForwardRate,
                        horizontalOffset: horizontalOffset
                    )
                    if abs(nextRate - activeHoldFastForwardRate) > 0.05 {
                        activeHoldFastForwardRate = nextRate
                        UISelectionFeedbackGenerator().selectionChanged()
                        let targetRate = Float(nextRate)
                        playerModel.player.defaultRate = targetRate
                        playerModel.player.rate = targetRate
                    }
                },
                onTap: { location, taps in
                    guard acceptsCanvasGestures, visibleMenuButtons.isEmpty,
                          !isPlayerChrome(at: location, safeAreaInsets: safeAreaInsets)
                    else { return }
                    if isLocked {
                        if taps == 1 {
                            if showControls {
                                setControlsVisible(false)
                                controlsAutoHideTask?.cancel()
                            } else {
                                revealControlsTemporarily()
                            }
                        } else {
                            showGestureHUD("已锁屏", icon: "lock.fill")
                            revealControlsTemporarily()
                        }
                        return
                    }

                    let zone = IOSPlayerCanvasGesture.doubleTapZone(x: location.x, width: size.width)
                    let now = Date()

                    // Consecutive single taps within 0.6s on the same rewind/forward side accumulate immediately.
                    if taps == 1,
                       let accum = doubleTapAccumulation,
                       accum.expiresAt > now,
                       accum.zone == zone,
                       zone != .togglePlayPause,
                       !isTransitioningSourceSwitch {
                        let nextCount = accum.count + 1
                        doubleTapAccumulation = (zone, nextCount, now.addingTimeInterval(IOSPlayerCanvasGesture.doubleTapAccumulationWindow))
                        let step = Double(model.playbackPreferences.doubleTapSeekSeconds)
                        let signedStep = zone == .rewind ? -step : step
                        seekBy(signedStep)
                        let totalSeconds = Int(step) * nextCount
                        showGestureHUD(
                            zone == .rewind ? "快退 \(totalSeconds) 秒" : "快进 \(totalSeconds) 秒",
                            icon: zone == .rewind ? "gobackward" : "goforward"
                        )
                        return
                    }

                    if taps == 2 {
                        switch zone {
                        case .togglePlayPause:
                            doubleTapAccumulation = nil
                            let willPause = playerModel.phase == .playing
                            if willPause {
                                playerModel.pause()
                            } else {
                                playerModel.play()
                            }
                            showGestureHUD(willPause ? "已暂停" : "播放", icon: willPause ? "pause.fill" : "play.fill")
                        case .rewind, .forward:
                            guard !isTransitioningSourceSwitch else { return }
                            let nextCount: Int
                            if let accum = doubleTapAccumulation, accum.expiresAt > now, accum.zone == zone {
                                nextCount = accum.count + 1
                            } else {
                                nextCount = 1
                            }
                            doubleTapAccumulation = (zone, nextCount, now.addingTimeInterval(IOSPlayerCanvasGesture.doubleTapAccumulationWindow))
                            let step = Double(model.playbackPreferences.doubleTapSeekSeconds)
                            let delta: Double = zone == .rewind ? -step : step
                            let totalSeconds = Int(step) * nextCount
                            seekBy(delta)
                            let singleIcon = [5, 10, 15].contains(totalSeconds)
                                ? (zone == .rewind ? "gobackward.\(totalSeconds)" : "goforward.\(totalSeconds)")
                                : (zone == .rewind ? "gobackward" : "goforward")
                            showGestureHUD(
                                zone == .rewind ? "快退 \(totalSeconds) 秒" : "快进 \(totalSeconds) 秒",
                                icon: singleIcon
                            )
                        }
                    } else if showControls {
                        doubleTapAccumulation = nil
                        setControlsVisible(false)
                        controlsAutoHideTask?.cancel()
                    } else {
                        doubleTapAccumulation = nil
                        revealControlsTemporarily()
                    }
                },
                onDrag: { start, translation, finished in
                    if finished {
                        isCanvasDragging = false
                        let wasCancelling = isCancellingHorizontalSeek
                        isCancellingHorizontalSeek = false
                        horizontalSeekSnappedIntroEnd = false
                        horizontalSeekDeltaSeconds = 0
                        guard let mode = dragMode else { return }
                        dragMode = nil
                        if mode == .horizontalSeek {
                            if wasCancelling {
                                scrubState.isScrubbing = false
                                scrubState.scrub = playerModel.currentTime
                            } else {
                                seekFromScrub(scrubState.scrub)
                            }
                        }
                        clearGestureHUD()
                        return
                    }
                    isCanvasDragging = true
                    guard acceptsCanvasGestures, !isHoldingFastForward,
                          visibleMenuButtons.isEmpty else { return }
                    if isLocked {
                        showGestureHUD("已锁屏", icon: "lock.fill")
                        return
                    }
                    if dragMode == nil {
                        let axis = IOSPlayerCanvasGesture.classifyDrag(
                            start: start,
                            translation: translation,
                            canvasSize: size
                        )
                        switch axis {
                        case .horizontalSeek:
                            guard !isTransitioningSourceSwitch else { return }
                            dragMode = .horizontalSeek
                            dragStartValue = playerModel.currentTime
                            scrubState.seekID = nil
                            scrubState.isScrubbing = true
                            isCancellingHorizontalSeek = false
                            horizontalSeekSnappedIntroEnd = false
                        case .brightness:
                            dragMode = .brightness
                            if let screen = activeWindowScreen() {
                                capturedScreen = screen
                                if brightnessBeforeSlide == nil { brightnessBeforeSlide = screen.brightness }
                                dragStartValue = Double(screen.brightness)
                            } else {
                                dragStartValue = 0.5
                            }
                        case .volume:
                            dragMode = .volume
                            dragStartValue = Double(systemVolumeController.currentVolume(fallbackPlayer: playerModel.player))
                        }
                    }
                    gestureHUDTask?.cancel()
                    gestureHUDTask = nil
                    switch dragMode {
                    case .horizontalSeek:
                        let cancelling = translation.height < -IOSPlayerCanvasGesture.horizontalSeekCancelUpwardDistance
                        if cancelling != isCancellingHorizontalSeek {
                            isCancellingHorizontalSeek = cancelling
                            if cancelling {
                                UISelectionFeedbackGenerator().selectionChanged()
                            }
                        }
                        let maxDur = max(playerModel.duration, activeRoute?.durationSeconds ?? 1, 1)
                        let delta = IOSPlayerCanvasGesture.horizontalSeekDelta(
                            translationX: translation.width,
                            canvasWidth: size.width,
                            duration: maxDur
                        )
                        let rawTarget = max(0, min(maxDur, dragStartValue + delta))
                        let snapped = IOSPlayerCanvasGesture.snappedSeekTarget(
                            rawTime: rawTarget,
                            segments: skipCoordinator.plan.seekBarSegments
                        )
                        if snapped.snappedIntroEnd && !horizontalSeekSnappedIntroEnd && !cancelling {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        }
                        horizontalSeekSnappedIntroEnd = snapped.snappedIntroEnd
                        let next = snapped.time
                        horizontalSeekDeltaSeconds = next - dragStartValue
                        scrubState.scrub = next
                        gestureHUD = (
                            "\(IOSCinemaSeekBar<EmptyView, EmptyView>.formatDuration(next)) / \(IOSCinemaSeekBar<EmptyView, EmptyView>.formatDuration(maxDur))",
                            delta >= 0 ? "goforward" : "gobackward",
                            next / maxDur
                        )
                    case .brightness:
                        let effectiveY = IOSPlayerCanvasGesture.effectiveAxisDelta(translation.height)
                        let delta = -Double(effectiveY / max(size.height * 0.72, 1))
                        let next = max(0, min(1, dragStartValue + delta))
                        (activeWindowScreen() ?? capturedScreen)?.brightness = CGFloat(next)
                        gestureHUD = ("亮度 \(Int((next * 100).rounded()))%", "sun.max.fill", next)
                    case .volume:
                        let effectiveY = IOSPlayerCanvasGesture.effectiveAxisDelta(translation.height)
                        let delta = -Double(effectiveY / max(size.height * 0.72, 1))
                        let next = max(0, min(1, dragStartValue + delta))
                        systemVolumeController.setVolume(Float(next), fallbackPlayer: playerModel.player)
                        gestureHUD = (
                            next < 0.01 ? "已静音" : "音量 \(Int((next * 100).rounded()))%",
                            next < 0.01 ? "speaker.slash.fill" : "speaker.wave.2.fill",
                            next
                        )
                    case nil:
                        break
                    }
                },
                onTwoFingerTap: {
                    guard acceptsCanvasGestures, twoFingerDanmakuEnabled, visibleMenuButtons.isEmpty else { return }
                    if isLocked {
                        showGestureHUD("已锁屏", icon: "lock.fill")
                        return
                    }
                    let targetEnabled = !model.danmakuPreferences.enabled
                    model.setPlayerDanmakuEnabled(targetEnabled, for: currentEpisode)
                    danmakuMenuTick &+= 1
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    showGestureHUD(
                        targetEnabled ? "弹幕已开启" : "弹幕已关闭",
                        icon: targetEnabled ? "captions.bubble.fill" : "captions.bubble"
                    )
                },
                onThreeFingerHoldChanged: { holding in
                    guard acceptsCanvasGestures, !isLocked, enhanceStore.hasAnyRequestedEnhancement else {
                        if !holding && enhanceStore.isHoldingOriginal {
                            enhanceStore.isHoldingOriginal = false
                        }
                        return
                    }
                    if enhanceStore.isHoldingOriginal != holding {
                        enhanceStore.isHoldingOriginal = holding
                        if holding {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        }
                    }
                }
            )
            .frame(width: size.width, height: size.height)
            .contentShape(Rectangle())
            .onChange(of: isCanvasDragging) { wasDragging, nowDragging in
                if wasDragging, !nowDragging, dragMode != nil {
                    cancelInterruptedCanvasDrag()
                }
            }
            .allowsHitTesting(acceptsCanvasGestures)

            if !isClosing && !showsWaitOverlay && !pictureInPicture.isActive
                && enhanceStore.hasAnyRequestedEnhancement
                && (enhanceStore.compareSplitEnabled || enhanceStore.isHoldingOriginal) {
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
        .background(Color.black)
    }

    private func allowsFastForward(at point: CGPoint) -> Bool {
        guard canBeginHoldFastForward else { return false }
        guard showControls else { return true }
        guard !topBarFrame.isNull, !bottomBarFrame.isNull, !transportFrame.isNull else { return false }
        // Protect the full toolbar rows, including the empty space between controls.
        return point.y > topBarFrame.maxY && point.y < bottomBarFrame.minY
            && !transportFrame.contains(point)
    }

    private func isPlayerChrome(at location: CGPoint, safeAreaInsets: EdgeInsets) -> Bool {
        guard showControls else { return false }
        let point = CGPoint(x: location.x - safeAreaInsets.leading, y: location.y - safeAreaInsets.top)
        return topBarFrame.contains(point) || bottomBarFrame.contains(point) || transportFrame.contains(point)
    }

    private func isCompareDividerHandle(at location: CGPoint, canvasSize: CGSize) -> Bool {
        guard enhanceStore.hasAnyRequestedEnhancement && enhanceStore.compareSplitEnabled else { return false }
        let dividerX = canvasSize.width * min(max(enhanceStore.splitPosition, 0.08), 0.92)
        return abs(location.x - dividerX) <= 28
    }

    private func endFastForward() {
        guard isHoldingFastForward else { return }
        isHoldingFastForward = false
        activeHoldFastForwardRate = holdFastForwardRate
        let restoreRate = Float(currentRate)
        playerModel.player.defaultRate = restoreRate
        if playerModel.playWhenReady, playerModel.phase == .playing || playerModel.phase == .buffering {
            playerModel.player.rate = restoreRate
        }
    }

    private func playbackFailureOverlay(
        failure: PlaybackFailure,
        horizontalSafeInset: CGFloat,
        topSafeInset: CGFloat
    ) -> some View {
        let action = PlaybackRecoveryAction(failure: failure, hasAlternateSources: activeRoute?.isRealSourcePreview == true)
        return ZStack {
            Color(dokiHex: "0A0A0C").opacity(0.90).ignoresSafeArea()

            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    closeButton
                    titleStack
                    Spacer()
                }
                .padding(.horizontal, horizontalSafeInset)
                .padding(.top, topSafeInset)

                Spacer()

                VStack(spacing: 14) {
                    Image(systemName: "play.slash.fill")
                        .font(.system(size: 32))
                        .foregroundStyle(.orange)
                    Text("暂时无法播放")
                        .font(.headline.weight(.bold))
                        .foregroundStyle(.white)
                    Text(retryError ?? failure.message)
                        .font(.footnote)
                        .foregroundStyle(.white.opacity(0.76))
                        .multilineTextAlignment(.center)
                        .lineLimit(4)
                        .frame(maxWidth: 420)

                    HStack(spacing: 10) {
                        if action != .confirmEpisode {
                            Button {
                                if action == .switchSource { autoSwitchAfterFailure(manualTrigger: true) }
                                else if activeRoute?.isRealSourcePreview == true { retrySameLine() }
                                else { loadMedia() }
                            } label: {
                                Label(action.title, systemImage: action.symbol)
                            }
                            .buttonStyle(IOSPlayerPillButtonStyle(height: 38, horizontalPadding: 14))
                            .accessibilityIdentifier(action == .switchSource ? "ios-player-failure-auto-switch" : "ios-player-failure-retry")
                        }

                        IOSGlassMenuButton(
                            title: action == .confirmEpisode ? action.title : "手动选源",
                            systemImage: action == .confirmEpisode ? action.symbol : "arrow.triangle.2.circlepath",
                            menu: sourceMenu,
                            revision: sourceMenuRevision,
                            style: .standalonePill,
                            accessibilityLabelText: action == .confirmEpisode ? action.title : "手动选源",
                            accessibilityID: "ios-player-failure-source-menu",
                            reduceTransparency: reduceTransparency,
                            onMenuVisibilityChanged: sourceMenuVisibilityChanged
                        )
                    }
                }
                .padding(.horizontal, 24)

                Spacer()
            }
        }
    }

    private func missingMediaView(horizontalSafeInset: CGFloat, topSafeInset: CGFloat) -> some View {
        ZStack {
            Color(dokiHex: "0A0A0C").ignoresSafeArea()
            VStack {
                HStack(spacing: 12) {
                    closeButton
                    titleStack
                    Spacer()
                }
                .padding(.horizontal, horizontalSafeInset)
                .padding(.top, topSafeInset)

                Spacer()
                ContentUnavailableView(
                    activeRoute?.isRealSourcePreview == true ? "地址缺失" : "演示样片未打包",
                    systemImage: "film.stack",
                    description: Text(
                        activeRoute?.isRealSourcePreview == true
                            ? "真实源没有有效媒体地址。"
                            : "请检查 App/SharedResources/DemoMedia/doki-demo-24min.mp4。"
                    )
                )
                .foregroundStyle(.white)
                Spacer()
            }
        }
    }

    // MARK: - Floating HUDs & Sheets

    private var floatingHUDs: some View {
        VStack(spacing: 8) {
            gestureFeedback

            if let switchTitle = sourceSwitchFeedback.titleText {
                sourceSwitchHUDCard(title: switchTitle)
            }

            if playerModel.silentStallNeedsBackupSwitch {
                HStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.orange)
                    Text("画面疑似卡死，可换备用源")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white)
                    Button("换备用源") {
                        playerModel.dismissSilentStallBackupBanner()
                        autoSwitchAfterFailure(manualTrigger: true)
                    }
                    .buttonStyle(IOSPlayerPillButtonStyle(height: 26, horizontalPadding: 10))
                    Button {
                        playerModel.dismissSilentStallBackupBanner()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.white.opacity(0.75))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .iosPlayerGlassSurface(in: Capsule(), interactive: true, reduceTransparency: reduceTransparency)
                .accessibilityIdentifier("ios-silent-stall-banner")
            }

            if let screenshotNote {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.green)
                    Text(screenshotNote)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.white)
                    if let fileURL = lastScreenshotURL {
                        ShareLink(item: fileURL) {
                            Image(systemName: "square.and.arrow.up")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.white)
                        }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .iosPlayerGlassSurface(in: Capsule(), interactive: true, reduceTransparency: reduceTransparency)
            }
        }
        .padding(.top, 56)
    }

    private var gestureFeedback: some View {
        ZStack {
            Color.clear
                .frame(width: 1, height: 1)
                .accessibilityElement(children: .ignore)
                .accessibilityIdentifier("player-hold-fast-forward-count")
                .accessibilityLabel("\(holdFastForwardEpoch)")
            if isHoldingFastForward {
                let speedText = activeHoldFastForwardRate == floor(activeHoldFastForwardRate)
                    ? "\(Int(activeHoldFastForwardRate))×"
                    : String(format: "%.1f×", activeHoldFastForwardRate)
                HStack(spacing: 6) {
                    Image(systemName: "forward.fill")
                        .font(.caption.weight(.semibold))
                    Text("\(speedText) 倍速")
                        .font(.caption.weight(.semibold))
                        .monospacedDigit()
                    Text("· 左右拖调速")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.white.opacity(0.72))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .iosPlayerGlassSurface(in: Capsule(), interactive: false, reduceTransparency: reduceTransparency)
                .accessibilityIdentifier("player-hold-fast-forward")
                .transition(.opacity)
            } else if dragMode == .horizontalSeek, let hud = gestureHUD {
                let signedDelta = Int(horizontalSeekDeltaSeconds.rounded())
                let deltaLabel = signedDelta >= 0 ? "+\(signedDelta)s" : "\(signedDelta)s"
                let maxDur = max(playerModel.duration, activeRoute?.durationSeconds ?? 1, 1)
                let segments = skipCoordinator.plan.seekBarSegments
                let energy = currentTimeline.map { DanmakuEnergyCurve.compute(from: $0, duration: maxDur, binCount: 48) } ?? .empty
                VStack(spacing: 6) {
                    if isCancellingHorizontalSeek {
                        Label("松手取消跳转", systemImage: "xmark.circle.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(Color(red: 1.0, green: 0.48, blue: 0.48))
                    } else {
                        HStack(spacing: 6) {
                            if let icon = hud.icon {
                                Image(systemName: icon)
                                    .font(.caption.weight(.semibold))
                            }
                            Text(hud.text)
                                .font(.caption.weight(.semibold))
                                .monospacedDigit()
                            Text(deltaLabel)
                                .font(.caption2.weight(.semibold))
                                .monospacedDigit()
                                .foregroundStyle(IOSPalette.accent)
                            if horizontalSeekSnappedIntroEnd {
                                Text("片头结束")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(Color(red: 1.0, green: 0.84, blue: 0.36))
                            }
                        }
                        .foregroundStyle(.white)
                    }

                    if !isCancellingHorizontalSeek, let fraction = hud.fraction {
                        VStack(spacing: 2) {
                            if !energy.isEmpty {
                                DanmakuEnergyCurveShape(bins: energy.bins)
                                    .fill(IOSPalette.accent.opacity(0.45))
                                    .frame(width: 156, height: 10)
                            }
                            GeometryReader { barGeo in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(.white.opacity(0.24))
                                    ForEach(segments) { seg in
                                        let s = min(max(0, seg.startTime / maxDur), 1)
                                        let e = min(max(s, seg.endTime / maxDur), 1)
                                        Capsule()
                                            .fill(seg.kind == .outro ? Color(red: 0.42, green: 0.78, blue: 1.0).opacity(0.8) : Color(red: 1.0, green: 0.80, blue: 0.30).opacity(0.85))
                                            .frame(width: max(2, barGeo.size.width * CGFloat(e - s)))
                                            .offset(x: barGeo.size.width * CGFloat(s))
                                    }
                                    Capsule()
                                        .fill(IOSPalette.accent)
                                        .frame(width: barGeo.size.width * min(1, max(0, fraction)))
                                }
                            }
                            .frame(width: 156, height: 4)
                        }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .iosPlayerGlassSurface(
                    in: RoundedRectangle(cornerRadius: 16, style: .continuous),
                    interactive: false,
                    reduceTransparency: reduceTransparency
                )
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("ios-player-gesture-hud")
                .transition(.opacity)
            } else if let hud = gestureHUD {
                HStack(spacing: 8) {
                    if let icon = hud.icon {
                        Image(systemName: icon)
                            .font(.caption.weight(.semibold))
                    }
                    Text(hud.text)
                        .font(.caption.weight(.semibold))
                        .monospacedDigit()
                    if let fraction = hud.fraction {
                        GeometryReader { barGeo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(.white.opacity(0.24))
                                Capsule()
                                    .fill(IOSPalette.accent)
                                    .frame(width: barGeo.size.width * min(1, max(0, fraction)))
                            }
                        }
                        .frame(width: 56, height: 4)
                    }
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .iosPlayerGlassSurface(in: Capsule(), interactive: false, reduceTransparency: reduceTransparency)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("ios-player-gesture-hud")
                .transition(.opacity)
            }
        }
        .allowsHitTesting(false)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: isHoldingFastForward || gestureHUD != nil || isCancellingHorizontalSeek)
    }

    @ViewBuilder
    private func sourceSwitchHUDCard(title: String) -> some View {
        let isBusy = sourceSwitchFeedback.isInProgress
        let detail = sourceSwitchFeedback.detailText
        HStack(spacing: 8) {
            if isBusy {
                DokiPrismMiniIndicator(size: 20)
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
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                if let detail {
                    Text(detail)
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.75))
                        .lineLimit(2)
                }
            }

            if isBusy {
                Button {
                    cancelActiveSourceSwitch()
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.white.opacity(0.85))
                        .frame(width: 24, height: 24)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("ios-player-source-switch-cancel")
                .accessibilityLabel("取消切换片源")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, detail == nil ? 8 : 9)
        .iosPlayerGlassSurface(
            in: RoundedRectangle(cornerRadius: detail == nil ? 20 : 16, style: .continuous),
            interactive: isBusy,
            reduceTransparency: reduceTransparency
        )
        .frame(maxWidth: 420)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("player-source-switch-hud")
        .allowsHitTesting(isBusy)
        .transition(.opacity)
    }

    private func cancelActiveSourceSwitch() {
        retryTask?.cancel()
        retryTask = nil
        recoveryTask?.cancel()
        recoveryTask = nil
        sourceMenuController.cancel()
        playerModel.cancelSourceReplacement()
        watchAlongDismissTask?.cancel()
        watchAlongDismissTask = nil
        activeWatchAlongCue = nil
        if showAICompanion {
            showAICompanion = false
            syncPlayerAIConversationContext(isOpen: false)
        }
        aiCompanionDraft.clearStaged()
        model.ai.stopStreaming()
        isTransitioningSourceSwitch = false
        pendingSwitchSuccess = nil
        sourceSwitchFeedback.reset()
    }

    // MARK: - Native Menus (ADR-155)

    private var sourceMenu: UIMenu {
        if let subject = currentSubject, let ep = currentEpisode {
            let currentSourceID = activeRoute?.sourceID ?? ""
            let isInPreparation = activeSelection != nil
            let switchingTarget: (ruleID: String, sourceID: String?, sourceName: String)? = {
                guard sourceSwitchFeedback.isInProgress,
                      let ruleID = sourceSwitchFeedback.activeTargetRuleID,
                      let name = sourceSwitchFeedback.activeSourceName else { return nil }
                return (ruleID, sourceSwitchFeedback.activeTargetSourceID, name)
            }()
            return sourceMenuController.menu(
                model: model,
                subject: subject,
                episode: ep,
                currentSourceID: currentSourceID,
                keepsMenuPresented: true,
                keepsMenuPresentedOnResolve: isInPreparation,
                switchingTarget: switchingTarget,
                onManualSelection: {
                    model.pauseSourceAudit()
                    model.playbackSearchGeneration = UUID()
                    model.automaticPlaybackBusy = false
                    if model.sourceSelection != nil {
                        model.sourceSelection?.autoStart = false
                    }
                },
                onRequestKeywordEdit: { initial, apply in
                    keywordPromptText = initial
                    keywordPromptApply = apply
                    showKeywordPrompt = true
                },
                isCurrentPlaybackActive: {
                    activeRoute != nil && (playerModel.phase == .playing || playerModel.phase == .paused || playerModel.phase == .buffering || playerModel.phase == .seeking)
                },
                onResolveStarted: { rule, item in
                    retryTask?.cancel()
                    retryTask = nil
                    recoveryTask?.cancel()
                    recoveryTask = nil
                    playerModel.cancelSourceReplacement()
                    isTransitioningSourceSwitch = false
                    pendingSwitchSuccess = nil
                    sourceSwitchFeedback.beginResolving(
                        sourceName: rule.name,
                        ruleID: rule.id,
                        sourceID: item.id
                    )
                },
                onResolveFailed: { rule, errorMessage in
                    sourceSwitchFeedback.markFailed(sourceName: rule.name, message: errorMessage)
                },
                onCancelSwitch: {
                    cancelActiveSourceSwitch()
                },
                onResolved: { nextRoute in
                    if nextRoute.sourceSwitchStart != nil,
                       nextRoute.episodeID == activeRoute?.episodeID {
                        loadMedia(route: nextRoute)
                    } else {
                        sourceSwitchFeedback.reset()
                        model.sourceSelection = nil
                        model.pendingResolvedRoute = nil
                        model.playerRoute = nextRoute
                        syncRouteIfNeeded()
                    }
                }
            )
        }
        let name = activeRoute?.sourceDisplayName ?? "当前线路"
        return UIMenu(title: "换源", children: [
            UIAction(title: "当前 · \(name)", attributes: .disabled) { _ in },
            UIAction(title: "重新加载", image: UIImage(systemName: "arrow.clockwise")) { _ in
                loadMedia(forceProxy: true)
            }
        ])
    }

    private var playbackDanmakuPreferences: DanmakuPreferences {
        var preferences = model.danmakuPreferences
        if let route = activeRoute, route.isRealSourcePreview {
            preferences.offsetSeconds = model.danmakuOffset(forSourceID: route.sourceID)
        }
        return preferences
    }

    private var shouldShowDanmaku: Bool {
        !isClosing
            && model.danmakuPreferences.enabled
            && !playerModel.isExternalPlaybackActive
            && playerModel.hasPresentedVideo
            && playerModel.phase != .failed
            && playerModel.phase != .ended
            && playerModel.phase != .cancelled
            && playerModel.phase != .idle
    }

    private func cancelInterruptedCanvasDrag() {
        guard let mode = dragMode else { return }
        dragMode = nil
        clearGestureHUD()
        if mode == .horizontalSeek {
            scrubState.isScrubbing = false
            scrubState.scrub = playerModel.currentTime
        }
    }

    private var danmakuMenu: UIMenu {
        let episode = currentEpisode
        let sourceID = activeRoute?.isRealSourcePreview == true ? activeRoute?.sourceID : nil
        return PlayerDanmakuMenu(
            model: model,
            episode: episode,
            offsetSeconds: model.danmakuOffset(forSourceID: sourceID),
            setOffset: { value in
                if let sourceID {
                    model.setDanmakuOffset(value, forSourceID: sourceID)
                } else {
                    model.danmakuPreferences.offsetSeconds = value
                }
            },
            onRefresh: {
                guard let episode else { return }
                Task {
                    await model.loadRealDanmaku(episode)
                    danmakuMenuTick &+= 1
                }
            },
            onSearchCandidates: {
                guard let episode else { return }
                Task {
                    await model.searchRealDanmaku(episode)
                    danmakuMenuTick &+= 1
                }
            },
            onChanged: { danmakuMenuTick &+= 1 },
            videoDuration: playerModel.duration > 0 ? playerModel.duration : activeRoute?.durationSeconds,
            onKeywordSearch: {
                danmakuPromptText = currentSubject?.title ?? activeSubjectTitle
                danmakuPromptKind = .keywordSearch
                controlsAutoHideTask?.cancel()
            },
            onAddBlockedKeyword: {
                danmakuPromptText = ""
                danmakuPromptKind = .blockedKeyword
                controlsAutoHideTask?.cancel()
            },
            onCustomOffset: {
                let current = model.danmakuOffset(forSourceID: sourceID)
                danmakuPromptText = abs(current) < 0.05 ? "0" : String(format: "%.1f", current)
                danmakuPromptKind = .customOffset
                controlsAutoHideTask?.cancel()
            }
        ).make()
    }

    private func commitDanmakuPrompt() {
        guard let kind = danmakuPromptKind else { return }
        let trimmed = danmakuPromptText.trimmingCharacters(in: .whitespacesAndNewlines)
        danmakuPromptKind = nil
        defer { scheduleControlsAutoHide() }
        switch kind {
        case .keywordSearch:
            guard let episode = currentEpisode else { return }
            Task {
                await model.searchRealDanmaku(episode, query: trimmed.isEmpty ? nil : trimmed, autoConfirm: false)
                danmakuMenuTick &+= 1
                let count = model.danmakuCandidates(for: episode).count
                showGestureHUD(count > 0 ? "找到 \(count) 个弹幕候选，请在弹幕菜单选择" : "未找到匹配弹幕库", icon: "magnifyingglass")
            }
        case .blockedKeyword:
            guard !trimmed.isEmpty else { return }
            let exists = model.danmakuPreferences.blockedKeywords.contains {
                $0.compare(trimmed, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
            }
            if !exists {
                model.danmakuPreferences.blockedKeywords.append(String(trimmed.prefix(60)))
                model.danmakuRevision &+= 1
                danmakuMenuTick &+= 1
            }
            showGestureHUD("已屏蔽「\(String(trimmed.prefix(20)))」", icon: "eye.slash")
        case .customOffset:
            guard let parsed = Double(trimmed), parsed.isFinite else {
                showGestureHUD("请输入 -300 到 +300 的有效秒数", icon: "exclamationmark.triangle")
                return
            }
            let clamped = min(max(parsed, DanmakuPreferences.offsetRange.lowerBound), DanmakuPreferences.offsetRange.upperBound)
            let rounded = (clamped * 10).rounded() / 10
            if let sourceID = activeRoute?.isRealSourcePreview == true ? activeRoute?.sourceID : nil {
                model.setDanmakuOffset(rounded, forSourceID: sourceID)
            } else {
                model.danmakuPreferences.offsetSeconds = rounded
            }
            model.danmakuRevision &+= 1
            danmakuMenuTick &+= 1
            showGestureHUD(abs(rounded) < 0.05 ? "弹幕时间偏移已归零" : String(format: "弹幕偏移 %+.1fs", rounded), icon: "clock.arrow.circlepath")
        }
    }

    // MARK: - Playback & State Coordination

    private func promotePendingStates() {
        guard !isClosing else { return }
        if let route = model.pendingResolvedRoute {
            model.pendingResolvedRoute = nil
            model.sourceSelection = nil
            model.playerRoute = route
        }
        if let nextSelection = model.pendingSourceSelection {
            model.pendingSourceSelection = nil
            retainFrameForEpisode(nextSelection.episode.id)
            playerModel.stop(reason: .switchSource)
            loadedRouteID = nil
            model.playerRoute = nil
            model.sourceSelection = nextSelection
        }
    }

    private func syncRouteIfNeeded() {
        guard !isClosing, let route = activeRoute, loadedRouteID != route.id else { return }
        scrubState.seekID = nil
        scrubState.isScrubbing = false
        refreshedURL = nil
        refreshedOnce = false
        retryError = nil
        videoPresentationSize = .zero
        sourceMenuController.reset()
        if !model.sourceAuditMatchesEpisode(route.episodeID) {
            model.stopSourceAudit()
        }
        loadMedia(route: route)
        prepareDanmaku()
        revealControlsTemporarily()
    }

    private func runSourceSelectionTask() async {
        guard !isClosing, let selection = model.sourceSelection else { return }
        if !selection.autoStart {
            if model.onlineRules.isEmpty { await model.loadOnlineRules() }
            guard !Task.isCancelled, !isClosing else { return }
            model.ensureSourceAuditStarted(subject: selection.subject, episode: selection.episode, allowNetwork: true, prioritize: true)
            return
        }
        if searchRetryTick > 0 {
            await model.playbackCoordinator.refresh(model.onlineRules)
        }
        guard !Task.isCancelled else { return }
        await model.automaticallyFindPlayback(selection)
    }

    private func switchToEpisode(_ episode: Episode, in subject: Subject) {
        guard episode.id != (activeSelection?.episode.id ?? activeRoute?.episodeID) else { return }
        retainFrameForEpisode(episode.id)
        aiCompanionDraft.clearStaged()
        watchAlongDismissTask?.cancel()
        watchAlongDismissTask = nil
        activeWatchAlongCue = nil
        controlsAutoHideTask?.cancel()
        retryTask?.cancel()
        retryTask = nil
        recoveryTask?.cancel()
        recoveryTask = nil
        refreshedURL = nil
        refreshedOnce = false
        retryError = nil
        sourceMenuController.cancel()
        playerModel.cancelSourceReplacement()
        watchAlongDismissTask?.cancel()
        watchAlongDismissTask = nil
        activeWatchAlongCue = nil
        if showAICompanion {
            showAICompanion = false
            syncPlayerAIConversationContext(isOpen: false)
        }
        aiCompanionDraft.clearStaged()
        model.ai.stopStreaming()
        isTransitioningSourceSwitch = false
        pendingSwitchSuccess = nil
        sourceSwitchFeedback.reset()
        autoNextTask?.cancel()
        endFastForward()
        cancelInterruptedCanvasDrag()
        clearGestureHUD()
        playerModel.stop(reason: .switchSource)
        loadedRouteID = nil
        if subject.isRealCatalog, let preResolved = model.consumePreResolvedNextEpisode(for: episode, in: subject) {
            model.sourceSelection = nil
            model.playerRoute = preResolved
            return
        }
        if subject.isRealCatalog { model.playerRoute = nil }
        model.presentPlayer(for: subject, episode: episode)
    }

    private func retainFrameForEpisode(_ episodeID: String) {
        defer { frameCapture.detach() }
        guard episodeID != activeRoute?.episodeID,
              playerModel.hasPresentedVideo, !playerModel.isExternalPlaybackActive,
              let item = playerModel.player.currentItem,
              let still = frameCapture.image(for: item) else {
            episodeHandoff = nil
            return
        }
        episodeHandoff = (episodeID, still)
    }

    private func togglePlayPause() {
        if playerModel.phase == .playing {
            playerModel.pause()
            controlsAutoHideTask?.cancel()
        } else {
            playerModel.play()
            scheduleControlsAutoHide()
        }
    }

    private func applyRate(_ speed: Double) {
        endFastForward()
        currentRate = speed
        if model.playbackPreferences.rememberPlaybackSpeed {
            model.playbackPreferences.defaultPlaybackSpeed = speed
        }
        playerModel.applyPlaybackRate(Float(speed), applyImmediately: playerModel.phase == .playing)
    }

    private static func formatClock(_ seconds: Double) -> String {
        IOSCinemaSeekBar<EmptyView, EmptyView>.formatDuration(seconds)
    }

    private func iosAudioEnhancementSubmenu() -> UIMenu {
        let statusTitle: String = if playerModel.audioTapBypassedForSpatialProtection {
            "杜比/多声道原生空间音频直通保护中"
        } else if playerModel.isDolbyAtmos {
            "Dolby Atmos · \(audioStore.spatialization.compactTitle)"
        } else {
            "\(audioStore.mode.title) · \(String(format: "%.1f×", audioStore.gain))"
        }
        let statusAction = UIAction(
            title: statusTitle,
            image: UIImage(systemName: playerModel.isDolbyAtmos ? "hifispeaker.2.fill" : "waveform"),
            attributes: [.disabled]
        ) { _ in }
        let modeActions = AudioEnhancementMode.allCases.map { mode in
            UIAction(
                title: mode.title,
                subtitle: mode.subtitle,
                attributes: [.keepsMenuPresented],
                state: audioStore.mode == mode ? .on : .off
            ) { _ in
                audioStore.mode = mode
                playerModel.applyAudioEnhancement(audioStore.configuration)
                enhanceMenuTick &+= 1
            }
        }
        let spatialActions = AudioSpatializationPreference.allCases.map { pref in
            UIAction(
                title: pref.title,
                subtitle: pref.subtitle,
                attributes: [.keepsMenuPresented],
                state: audioStore.spatialization == pref ? .on : .off
            ) { _ in
                audioStore.spatialization = pref
                playerModel.applyAudioEnhancement(audioStore.configuration)
                enhanceMenuTick &+= 1
            }
        }
        let loudnessAction = UIAction(
            title: "响度均衡（EBU R128）",
            subtitle: audioStore.autoLoudnessNormalization ? "自动拉平不同片源与对白响度" : "保持原始响度",
            image: UIImage(systemName: "waveform.badge.magnifyingglass"),
            attributes: [.keepsMenuPresented],
            state: audioStore.autoLoudnessNormalization ? .on : .off
        ) { _ in
            audioStore.autoLoudnessNormalization.toggle()
            playerModel.applyAudioEnhancement(audioStore.configuration)
            enhanceMenuTick &+= 1
        }
        let protectAtmosAction = UIAction(
            title: "杜比全景声 / 多声道原生直通保护",
            subtitle: audioStore.protectMultichannelPassthrough ? "保留 Atmos 与多声道空间音频对象" : "允许软件 DSP 介入多声道",
            image: UIImage(systemName: "shield.lefthalf.filled"),
            attributes: [.keepsMenuPresented],
            state: audioStore.protectMultichannelPassthrough ? .on : .off
        ) { _ in
            audioStore.protectMultichannelPassthrough.toggle()
            playerModel.applyAudioEnhancement(audioStore.configuration)
            enhanceMenuTick &+= 1
        }
        let gainActions = [1.0, 1.3, 1.6, 2.0].map { g in
            UIAction(
                title: String(format: "%.1f× 增益", g),
                attributes: [.keepsMenuPresented],
                state: abs(audioStore.gain - g) < 0.05 ? .on : .off
            ) { _ in
                audioStore.gain = g
                playerModel.applyAudioEnhancement(audioStore.configuration)
                enhanceMenuTick &+= 1
            }
        }
        let syncActions = [-200, -100, 0, 100, 200].map { ms in
            UIAction(
                title: ms == 0 ? "零偏移 (0 ms)" : "\(ms > 0 ? "+" : "")\(ms) ms",
                attributes: [.keepsMenuPresented],
                state: audioStore.syncOffsetMs == ms ? .on : .off
            ) { _ in
                audioStore.syncOffsetMs = ms
                playerModel.applyAudioEnhancement(audioStore.configuration)
                enhanceMenuTick &+= 1
            }
        }
        return UIMenu(
            title: "音频与空间音频",
            subtitle: "\(audioStore.mode.compactTitle) · \(audioStore.spatialization.compactTitle)",
            image: UIImage(systemName: "waveform"),
            identifier: .init("doki.ios.player.audio"),
            children: [
                statusAction,
                UIMenu(title: "声音模式", options: .displayInline, children: modeActions),
                UIMenu(title: "Apple 空间音频", children: spatialActions),
                UIMenu(title: "", options: .displayInline, children: [loudnessAction, protectAtmosAction]),
                UIMenu(title: "额外增益", children: gainActions),
                UIMenu(title: "音画偏移", children: syncActions),
            ]
        )
    }

    private func iosToolsAndLoopSubmenu() -> UIMenu {
        let sleepActions = SleepTimerOption.allOptions.map { option in
            UIAction(
                title: option.title,
                attributes: [.keepsMenuPresented],
                state: playerModel.sleepTimer.option == option ? .on : .off
            ) { _ in
                if option == .off {
                    playerModel.sleepTimer.cancel(player: playerModel.player)
                } else {
                    playerModel.sleepTimer.configure(option, player: playerModel.player)
                }
                enhanceMenuTick &+= 1
            }
        }
        let stepChildren: [UIMenuElement] = [
            UIAction(title: "后退 1 帧", image: UIImage(systemName: "backward.frame"), attributes: [.keepsMenuPresented]) { _ in
                _ = playerModel.stepFrame(forward: false)
            },
            UIAction(title: "前进 1 帧", image: UIImage(systemName: "forward.frame"), attributes: [.keepsMenuPresented]) { _ in
                _ = playerModel.stepFrame(forward: true)
            },
            UIAction(title: "设为 A 点", image: UIImage(systemName: "a.square"), attributes: [.keepsMenuPresented]) { _ in
                playerModel.abLoop.setA(playerModel.currentTime)
                showGestureHUD(playerModel.abLoop.badgeText ?? "已设 A 点", icon: "repeat")
                enhanceMenuTick &+= 1
            },
            UIAction(title: "设为 B 点并循环", image: UIImage(systemName: "b.square"), attributes: [.keepsMenuPresented]) { _ in
                playerModel.abLoop.setB(playerModel.currentTime)
                showGestureHUD(playerModel.abLoop.badgeText ?? "已开启 A-B 循环", icon: "repeat")
                enhanceMenuTick &+= 1
            },
            UIAction(
                title: "清除 A-B 循环",
                image: UIImage(systemName: "xmark.circle"),
                attributes: playerModel.abLoop.pointA == nil ? [.disabled, .keepsMenuPresented] : [.keepsMenuPresented]
            ) { _ in
                playerModel.abLoop.clear()
                enhanceMenuTick &+= 1
            },
        ]
        var subtitleActions: [UIMenuElement] = [
            UIAction(title: "导入 .srt / .vtt 外挂字幕…", image: UIImage(systemName: "captions.bubble")) { _ in
                showSubtitleImporter = true
            }
        ]
        if let sub = playerModel.externalSubtitleTrack {
            subtitleActions.append(
                UIAction(title: "移除外挂字幕（\(sub.fileName)）", attributes: [.destructive]) { _ in
                    playerModel.clearExternalSubtitle()
                    enhanceMenuTick &+= 1
                }
            )
        }
        return UIMenu(
            title: "工具与定时",
            subtitle: playerModel.sleepTimer.statusBadge ?? playerModel.abLoop.badgeText,
            image: UIImage(systemName: "wrench.and.screwdriver"),
            identifier: .init("doki.ios.player.tools"),
            children: [
                UIMenu(title: "逐帧与 A-B 循环", options: .displayInline, children: stepChildren),
                UIMenu(title: "睡眠定时（结尾渐弱）", image: UIImage(systemName: "moon.zzz"), children: sleepActions),
                UIMenu(title: "外挂字幕", options: .displayInline, children: subtitleActions),
            ]
        )
    }

    private func iosSkipMemorySubmenu() -> UIMenu {
        var items: [UIMenuElement] = []
        guard let route = activeRoute else {
            return UIMenu(
                title: "跳过片头与片尾",
                image: UIImage(systemName: "forward.end.circle"),
                children: [UIAction(title: "播放开始后可用", attributes: .disabled) { _ in }]
            )
        }

        let skipDuration = model.effectiveSkipDurationSeconds(for: route.subjectID)
        let currentPos = playerModel.currentTime
        let totalDur = PlayerSkipTiming.effectiveEpisodeDuration(
            playerDuration: playerModel.duration,
            routeDuration: route.durationSeconds
        )
        let currentPolicy = model.effectiveSkipPolicy(for: route.subjectID)
        let summary: String = {
            if currentPolicy == .manualDurationOnly {
                return "已忽略自动识别（手动 +\(skipDuration)s）"
            }
            if skipCoordinator.plan.sourceSummary.isEmpty {
                return "未检测到分集区间（手动 +\(skipDuration)s）"
            }
            var parts = ["已识别：\(skipCoordinator.plan.sourceSummary)"]
            if let intro = skipCoordinator.plan.introSegment {
                parts.append("片头 \(Self.formatClock(intro.startTime))–\(Self.formatClock(intro.endTime))")
            }
            return parts.joined(separator: " · ")
        }()
        items.append(UIAction(title: summary, attributes: .disabled) { _ in })

        let introTitle: String = {
            if let intro = skipCoordinator.plan.introSegment,
               currentPos < intro.endTime - 2,
               currentPos >= max(0, intro.startTime - 10) {
                return "跳至片头结束 (\(Self.formatClock(intro.endTime)))"
            }
            return "快进片头 (+\(skipDuration)s)"
        }()
        items.append(UIAction(
            title: introTitle,
            image: UIImage(systemName: "forward.end")
        ) { _ in
            submitIOSSkipIntent(key: "manual-intro") {
                guard activeRoute?.id == route.id else { return }
                guard let res = skipCoordinator.manualSkipIntroTarget(
                    model: model,
                    subjectID: route.subjectID,
                    currentTime: playerModel.currentTime,
                    duration: PlayerSkipTiming.effectiveEpisodeDuration(
                        playerDuration: playerModel.duration,
                        routeDuration: route.durationSeconds
                    )
                ) else { return }
                _ = await playerModel.seek(to: res.targetTime, exact: false)
                guard !Task.isCancelled, activeRoute?.id == route.id else { return }
                scrubState.scrub = res.targetTime
                showGestureHUD(res.label, icon: "forward.end.fill")
            }
        })

        let outroTitle: String = {
            if let outro = skipCoordinator.plan.outroSegment,
               currentPos >= max(0, outro.startTime - 15),
               currentPos < outro.endTime - 2 {
                if let target = skipCoordinator.plan.postCreditsTarget(for: outro, episodeDuration: totalDur) {
                    return "跳至片尾彩蛋 (\(Self.formatClock(target)))"
                }
                return nextEpisodeItem != nil ? "跳过片尾 · 下一话" : "跳至片尾结束"
            }
            return "快进片尾 (+\(skipDuration)s)"
        }()
        items.append(UIAction(
            title: outroTitle,
            image: UIImage(systemName: "forward.frame")
        ) { _ in
            submitIOSSkipIntent(key: "manual-outro") {
                guard activeRoute?.id == route.id else { return }
                guard let action = skipCoordinator.manualSkipOutroAction(
                    model: model,
                    subjectID: route.subjectID,
                    currentTime: playerModel.currentTime,
                    duration: PlayerSkipTiming.effectiveEpisodeDuration(
                        playerDuration: playerModel.duration,
                        routeDuration: route.durationSeconds
                    ),
                    hasNextEpisode: nextEpisodeItem != nil
                ) else { return }
                await performIOSSkipAction(action, routeID: route.id)
            }
        })

        let policyActions = SubjectSkipPolicy.allCases.map { policy in
            UIAction(
                title: policy == .inheritGlobal
                    ? "跟随全局（\(model.playbackPreferences.introSkipMode.title)）"
                    : policy.title,
                state: currentPolicy == policy ? .on : .off
            ) { _ in
                model.setSubjectSkipPolicy(policy, for: route.subjectID)
                refreshIOSSkipPlan()
                enhanceMenuTick &+= 1
                showGestureHUD("本番策略：\(policy.title)", icon: "checkmark.circle.fill")
            }
        }
        items.append(UIMenu(
            title: currentPolicy == .inheritGlobal ? "本番跳过策略" : "本番跳过策略（\(currentPolicy.title)）",
            image: UIImage(systemName: "slider.horizontal.3"),
            identifier: .init("doki.skip.policy"),
            children: policyActions
        ))

        let currentOffset = model.subjectSkipMemory(for: route.subjectID)?.effectiveOffsetSeconds ?? 0
        if skipCoordinator.canCalibrateOffset || abs(currentOffset) >= 1 {
            var offsetItems: [UIMenuElement] = [
                UIAction(
                    title: "当前偏移：\(EpisodeSkipPlan.formatSignedOffset(currentOffset))",
                    attributes: .disabled
                ) { _ in }
            ]
            if let align = skipCoordinator.suggestedAlignmentDelta(at: currentPos) {
                let targetOffset = min(max(currentOffset + align.delta, -30), 30).rounded()
                offsetItems.append(UIAction(
                    title: "\(align.label)（\(EpisodeSkipPlan.formatSignedOffset(targetOffset))）",
                    image: UIImage(systemName: "scope")
                ) { _ in
                    let updated = model.adjustSubjectSkipOffset(by: align.delta, for: route.subjectID)
                    refreshIOSSkipPlan()
                    enhanceMenuTick &+= 1
                    showGestureHUD("已保存偏移 \(EpisodeSkipPlan.formatSignedOffset(updated))", icon: "checkmark.circle.fill")
                })
            }
            let nudgeActions = [
                ("提前 5 秒 (-5s)", -5.0),
                ("提前 1 秒 (-1s)", -1.0),
                ("延后 1 秒 (+1s)", 1.0),
                ("延后 5 秒 (+5s)", 5.0),
            ].map { title, delta in
                UIAction(title: title, attributes: .keepsMenuPresented) { _ in
                    let updated = model.adjustSubjectSkipOffset(by: delta, for: route.subjectID)
                    refreshIOSSkipPlan()
                    enhanceMenuTick &+= 1
                    showGestureHUD("本番偏移 \(EpisodeSkipPlan.formatSignedOffset(updated))", icon: "clock.arrow.2.circlepath")
                }
            }
            offsetItems.append(UIMenu(
                title: "",
                identifier: .init("doki.skip.offset.nudge"),
                options: .displayInline,
                children: nudgeActions
            ))
            if abs(currentOffset) >= 1 {
                offsetItems.append(UIAction(
                    title: "恢复默认偏移 (0s)",
                    image: UIImage(systemName: "arrow.counterclockwise"),
                    attributes: .keepsMenuPresented
                ) { _ in
                    model.setSubjectSkipOffset(0, for: route.subjectID)
                    refreshIOSSkipPlan()
                    enhanceMenuTick &+= 1
                    showGestureHUD("已恢复默认偏移", icon: "arrow.counterclockwise")
                })
            }
            items.append(UIMenu(
                title: abs(currentOffset) >= 1
                    ? "识别时间偏移（\(EpisodeSkipPlan.formatSignedOffset(currentOffset))）"
                    : "识别时间偏移",
                image: UIImage(systemName: "clock.arrow.2.circlepath"),
                identifier: .init("doki.skip.offset"),
                children: offsetItems
            ))
        }

        let customDuration = model.subjectSkipMemory(for: route.subjectID)?.introDurationSeconds
        let globalDuration = model.playbackPreferences.opEdSkipSeconds > 0 ? model.playbackPreferences.opEdSkipSeconds : 90
        let durationNudges = [
            ("减少 5 秒 (-5s)", -5),
            ("减少 1 秒 (-1s)", -1),
            ("增加 1 秒 (+1s)", 1),
            ("增加 5 秒 (+5s)", 5),
        ].map { title, delta in
            UIAction(title: title, attributes: .keepsMenuPresented) { _ in
                let updated = model.adjustSubjectSkipDuration(by: delta, for: route.subjectID)
                enhanceMenuTick &+= 1
                showGestureHUD("本番跳过时长：\(updated) 秒", icon: "timer")
            }
        }
        var presetDurationItems: [UIMenuElement] = [
            UIAction(
                title: "跟随全局 (\(globalDuration) 秒)",
                state: customDuration == nil ? .on : .off
            ) { _ in
                model.setSubjectSkipDuration(nil, for: route.subjectID)
                enhanceMenuTick &+= 1
                showGestureHUD("跳过时长跟随全局 (\(globalDuration)s)", icon: "checkmark.circle.fill")
            }
        ]
        for secs in SubjectSkipPreference.presetSkipDurations {
            presetDurationItems.append(UIAction(
                title: "\(secs) 秒",
                state: customDuration == secs ? .on : .off
            ) { _ in
                model.setSubjectSkipDuration(secs, for: route.subjectID)
                enhanceMenuTick &+= 1
                showGestureHUD("本番跳过时长：\(secs) 秒", icon: "checkmark.circle.fill")
            })
        }
        let durationItems: [UIMenuElement] = [
            UIAction(title: "当前时长：\(skipDuration) 秒", attributes: .disabled) { _ in },
            UIMenu(
                title: "",
                identifier: .init("doki.skip.duration.nudge"),
                options: .displayInline,
                children: durationNudges
            ),
            UIMenu(
                title: "",
                identifier: .init("doki.skip.duration.presets"),
                options: .displayInline,
                children: presetDurationItems
            ),
        ]
        items.append(UIMenu(
            title: "本番跳过时长（\(skipDuration)s）",
            image: UIImage(systemName: "timer"),
            identifier: .init("doki.skip.duration"),
            children: durationItems
        ))

        if model.subjectSkipMemory(for: route.subjectID) != nil {
            items.append(UIAction(
                title: "恢复本番默认设置",
                image: UIImage(systemName: "trash"),
                attributes: .destructive
            ) { _ in
                model.clearSubjectSkipMemory(subjectID: route.subjectID)
                refreshIOSSkipPlan()
                enhanceMenuTick &+= 1
                showGestureHUD("已恢复本番默认设置", icon: "trash")
            })
        }
        return UIMenu(
            title: "跳过片头与片尾",
            image: UIImage(systemName: "forward.end.circle"),
            identifier: .init("doki.skip.root"),
            children: items
        )
    }

    private func prepareIOSSkipPlan() {
        guard !isClosing, let route = activeRoute else { return }
        let total = PlayerSkipTiming.effectiveEpisodeDuration(
            playerDuration: playerModel.duration,
            routeDuration: route.durationSeconds
        )
        let timeline = currentEpisode.flatMap { model.realTimelines[$0.id] ?? model.offlinePackTimelines[$0.id] }
        skipCoordinator.prepare(
            model: model,
            subjectID: route.subjectID,
            episodeID: route.episodeID,
            episode: currentEpisode,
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

    private func refreshIOSSkipPlan() {
        guard !isClosing, let route = activeRoute else { return }
        let total = PlayerSkipTiming.effectiveEpisodeDuration(
            playerDuration: playerModel.duration,
            routeDuration: route.durationSeconds
        )
        let timeline = currentEpisode.flatMap { model.realTimelines[$0.id] ?? model.offlinePackTimelines[$0.id] }
        skipCoordinator.recompute(
            model: model,
            subjectID: route.subjectID,
            duration: total,
            danmakuTimeline: timeline
        )
    }

    private func handleIOSSkipAutoAction(_ action: SkipAutoAction) {
        let routeID = activeRoute?.id
        skipActionDispatcher.submit(sessionID: routeID?.uuidString ?? "", action: action) {
            await performIOSSkipAction(action, routeID: routeID)
        }
    }

    private func submitIOSSkipIntent(
        key: String,
        operation: @escaping @MainActor () async -> Void
    ) {
        let routeID = activeRoute?.id
        skipActionDispatcher.submit(sessionID: routeID?.uuidString ?? "", key: key) {
            guard !isClosing, activeRoute?.id == routeID else { return }
            await operation()
        }
    }

    private func performIOSSkipAction(_ action: SkipAutoAction, routeID: UUID?) async {
        guard !isClosing, activeRoute?.id == routeID else { return }
        // Native UIMenu dismissal completes asynchronously after the action
        // callback returns. Wait for its visibility callback before mutating
        // player state or overlays so the menu host is never re-entered mid-dismissal.
        for _ in 0..<20 where !visibleMenuButtons.isEmpty {
            try? await Task.sleep(for: .milliseconds(25))
            if Task.isCancelled { return }
        }
        guard !Task.isCancelled, !isClosing, activeRoute?.id == routeID else { return }
        switch action {
        case let .seek(target, _, label, _):
            let didSeek = await playerModel.seek(to: target, exact: false)
            guard !Task.isCancelled, !isClosing, activeRoute?.id == routeID else { return }
            if didSeek || playerModel.phase != .ended {
                scrubState.scrub = target
                showGestureHUD(label, icon: "forward.end.fill")
            }
        case .playNextEpisode:
            guard !Task.isCancelled, let next = nextEpisodeItem, let subject = currentSubject else { return }
            switchToEpisode(next, in: subject)
        case let .finishEpisode(label, _):
            guard !Task.isCancelled else { return }
            playerModel.finishPlaybackFromSkip()
            showGestureHUD(label, icon: "forward.end.fill")
        }
    }

    private func seekFromScrub(_ target: Double) {
        skipCoordinator.noteManualSeek(to: target)
        let routeID = activeRoute?.id
        let seekID = UUID()
        scrubState.seekID = seekID
        scrubState.scrub = target
        scrubState.isScrubbing = true
        controlsAutoHideTask?.cancel()
        Task { @MainActor in
            _ = await playerModel.seek(to: target, exact: false)
            guard !isClosing, activeRoute?.id == routeID, scrubState.seekID == seekID else { return }
            scrubState.seekID = nil
            scrubState.isScrubbing = false
            updatePlaybackReadouts()
            scheduleControlsAutoHide()
        }
    }

    private func seekBy(_ delta: Double) {
        let target = playerModel.seekBy(delta)
        scrubState.scrub = target
        revealControlsTemporarily()
    }

    private func closePlayer() {
        guard !isClosing else { return }
        closingRoute = activeRoute
        keepVideoOnClose = playerModel.hasPresentedVideo && !showsWaitOverlay
            && playerModel.failure == nil && !playerModel.isExternalPlaybackActive
        if !keepVideoOnClose { closingArtwork = transitionBackdrop() }
        isClosing = true
        idleTimer.release()
        skipActionDispatcher.reset()
        skipCoordinator.reset()
        controlsAutoHideTask?.cancel()
        autoNextTask?.cancel()
        endFastForward()
        cancelInterruptedCanvasDrag()
        clearGestureHUD()
        episodeHandoff = nil
        if keepVideoOnClose {
            playerModel.pause()
        } else {
            playerModel.stop(reason: .close)
        }
        retryTask?.cancel()
        retryTask = nil
        recoveryTask?.cancel()
        recoveryTask = nil
        sourceMenuController.cancel()
        playerModel.cancelSourceReplacement()
        watchAlongDismissTask?.cancel()
        watchAlongDismissTask = nil
        activeWatchAlongCue = nil
        if showAICompanion {
            showAICompanion = false
            syncPlayerAIConversationContext(isOpen: false)
        }
        aiCompanionDraft.clearStaged()
        model.ai.stopStreaming()
        isTransitioningSourceSwitch = false
        pendingSwitchSuccess = nil
        sourceSwitchFeedback.reset()
        model.stopSourceAudit()
        model.playbackSearchGeneration = UUID()
        model.automaticPlaybackBusy = false
        model.sourceSelection = nil
        model.pendingResolvedRoute = nil
        model.pendingSourceSelection = nil
        if let originalBrightness = brightnessBeforeSlide {
            (activeWindowScreen() ?? capturedScreen)?.brightness = originalBrightness
            brightnessBeforeSlide = nil
        }
        pictureInPicture.stop()
        model.dismissPlayer()
        orientation.restoreBeforeDismissal {
            onClose { cleanupOnTeardown() }
        }
    }

    private func cleanupOnTeardown() {
        model.activePlayerSceneSnapshotProvider = nil
        idleTimer.release()
        guard !didTearDown else { return }
        didTearDown = true
        enhanceSession.detach()
        enhanceStore.resetEphemeralComparison()
        endFastForward()
        clearGestureHUD()
        episodeHandoff = nil
        frameCapture.detach()
        visibleMenuButtons.removeAll()
        controlsAutoHideTask?.cancel()
        controlsAutoHideTask = nil
        retryTask?.cancel()
        retryTask = nil
        recoveryTask?.cancel()
        recoveryTask = nil
        sourceMenuController.cancel()
        autoNextTask?.cancel()
        watchAlongDismissTask?.cancel()
        watchAlongDismissTask = nil
        activeWatchAlongCue = nil
        if showAICompanion {
            showAICompanion = false
            syncPlayerAIConversationContext(isOpen: false)
        }
        aiCompanionDraft.clearStaged()
        model.ai.stopStreaming()
        if let originalBrightness = brightnessBeforeSlide {
            (activeWindowScreen() ?? capturedScreen)?.brightness = originalBrightness
            brightnessBeforeSlide = nil
        }
        pictureInPicture.stop()
        if playerModel.phase != .cancelled {
            playerModel.stop(reason: .close)
            model.flushPendingWrites()
        }
    }

    private func revealControlsTemporarily() {
        updatePlaybackReadouts()
        setControlsVisible(true)
        scheduleControlsAutoHide()
    }

    private func syncPlaybackIdleTimer(isSceneActive: Bool? = nil) {
        idleTimer.sync(
            phase: playerModel.phase,
            playWhenReady: playerModel.playWhenReady,
            isExternalPlaybackActive: playerModel.isExternalPlaybackActive,
            isPictureInPicture: pictureInPicture.isActive,
            isSceneActive: isSceneActive ?? (scenePhase == .active),
            isPlayerClosing: isClosing
        )
    }

    private func setControlsVisible(_ visible: Bool) {
        guard showControls != visible else { return }
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
            showControls = visible
        }
    }

    private func transitionBackdrop() -> IOSPlaybackTransitionBackdrop {
        let subject = currentSubject
        let still = currentEpisode.flatMap {
            model.episodeStillURL(subjectID: $0.subjectID, episodeID: $0.bgmEpisodeId)
        }
        let image = still.flatMap { DokiArtworkView.cachedImage(at: $0) }
            ?? subject?.preferredCardPosterURL.flatMap { DokiArtworkView.cachedImage(at: $0) }
        return IOSPlaybackTransitionBackdrop(image: image, accent: DokiTheme.accent(hex: subject?.accentHex ?? "222530"))
    }

    private func sourceMenuVisibilityChanged(_ button: ObjectIdentifier, _ isVisible: Bool) {
        playerMenuVisibilityChanged(button, isVisible)
        guard !isClosing else { return }
        if isVisible {
            if let subject = currentSubject, let ep = currentEpisode {
                model.ensureSourceAuditStarted(subject: subject, episode: ep, allowNetwork: true, prioritize: true)
            }
        } else {
            let prioritizeAfterClose = activeSelection?.autoStart == false
                || model.automaticPlaybackError != nil
                || playerModel.phase == .failed
            if prioritizeAfterClose, let subject = currentSubject, let ep = currentEpisode {
                model.ensureSourceAuditStarted(subject: subject, episode: ep, allowNetwork: true, prioritize: true)
            } else {
                model.releaseSourceAuditPriority(
                    networkAllowed: sourceAuditNetworkAllowed,
                    subject: currentSubject,
                    episode: currentEpisode
                )
            }
        }
    }

    private func playerMenuVisibilityChanged(_ button: ObjectIdentifier, _ isVisible: Bool) {
        if isVisible {
            visibleMenuButtons.insert(button)
            controlsAutoHideTask?.cancel()
            endFastForward()
            if sourceAuditNetworkAllowed, let subject = currentSubject, let ep = currentEpisode {
                model.ensureSourceAuditStarted(subject: subject, episode: ep, allowNetwork: true)
            }
        } else if visibleMenuButtons.remove(button) != nil, visibleMenuButtons.isEmpty {
            if showControls {
                updatePlaybackReadouts()
                scheduleControlsAutoHide()
            }
            if sourceAuditNetworkAllowed, let subject = currentSubject, let ep = currentEpisode {
                model.ensureSourceAuditStarted(subject: subject, episode: ep, allowNetwork: true)
            }
        }
    }

    private func updatePlaybackReadouts() {
        let currentTime = playerModel.currentTime
        if !scrubState.isScrubbing, scrubState.scrub != currentTime {
            scrubState.scrub = currentTime
        }
        let buffered = currentTime + playerModel.bufferedSecondsAhead
        if abs(scrubState.bufferedEndTime - buffered) > 0.1 {
            scrubState.bufferedEndTime = buffered
        }
        if let size = playerModel.player.currentItem?.presentationSize, size != .zero, size != videoPresentationSize {
            videoPresentationSize = size
        }
    }

    private func scheduleControlsAutoHide() {
        controlsAutoHideTask?.cancel()
        guard !isClosing, visibleMenuButtons.isEmpty else { return }
        #if DEBUG
        // XCTest waits for Core Animation to become idle before tapping.
        // Keep fixture controls available during that wait in the motion test.
        if model.usesFixtures, ProcessInfo.processInfo.arguments.contains("--demo-keep-player-controls") { return }
        #endif
        #if DEBUG
        let delay: Double = ProcessInfo.processInfo.environment["DOKI_UI_TESTING"] == "1" ? 30.0 : 6.0
        #else
        let delay: Double = 6.0
        #endif
        controlsAutoHideTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            if playerModel.phase == .playing
                && !orientation.isOpening
                && !showsWaitOverlay
                && !scrubState.isScrubbing
                && visibleMenuButtons.isEmpty
                && danmakuPromptKind == nil
                && !showCollectionEditor
                && !showEpisodeSheet
                && !showAICompanion
                && !showKeywordPrompt {
                setControlsVisible(false)
            }
        }
    }

    private func activeWindowScreen() -> UIScreen? {
        let screen = orientation.screen
        if let screen { capturedScreen = screen }
        return screen ?? capturedScreen
    }

    private func prepareDanmaku() {
        if let episode = currentEpisode {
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
        } else if let route = activeRoute, model.offlinePackTimelines[route.episodeID] != nil {
            model.danmakuPreferences.enabled = true
        }
    }

    private func loadMedia(
        route requestedRoute: PlaybackRoute? = nil,
        forceProxy: Bool = false,
        bypassAdFilter: Bool = false,
        autoRecoveryToken: UUID? = nil
    ) {
        guard let route = requestedRoute ?? activeRoute,
              let url = (route.id == activeRoute?.id ? refreshedURL : nil) ?? route.mediaURL ?? (route.isRealSourcePreview ? nil : model.demoMediaURL) else { return }
        if enhanceStore.activeSubjectProfileID != route.subjectID {
            _ = enhanceStore.applySavedProfileIfPresent(for: route.subjectID)
        }
        softSubtitleText = nil
        autoNextTask?.cancel()
        endFastForward()
        pictureInPicture.prepareAudio()
        let startAt = loadedRouteID == route.id ? playerModel.playbackPosition : route.startAtSeconds
        let replacement: PlayerViewModel.SourceReplacement?
        if let switchStart = route.sourceSwitchStart, route.id != loadedRouteID,
           activeRoute?.episodeID == route.episodeID {
            let originalRouteID = activeRoute?.id
            let ruleID = model.directPlaybackOrigins[route.id]?.rule.id
            let keepsPlayback = playerModel.hasPresentedVideo && playerModel.phase != .failed
            let switchToken = sourceSwitchFeedback.beginBuffering(
                sourceName: route.sourceDisplayName,
                keepsCurrentPlayback: keepsPlayback,
                ruleID: ruleID,
                sourceID: route.sourceID
            )
            replacement = .init(
                sourceName: route.sourceDisplayName,
                start: switchStart,
                onCannotResume: {
                    sourceSwitchFeedback.cancel(token: switchToken)
                    if let originalRouteID {
                        pendingSourceRestart = (route, originalRouteID)
                        showSourceRestart = true
                    } else {
                        model.directPlaybackOrigins[route.id] = nil
                    }
                },
                onInstall: {
                    let hadPresented = keepsPlayback
                    isTransitioningSourceSwitch = hadPresented
                    pendingSwitchSuccess = hadPresented ? (route.sourceDisplayName, switchToken) : nil
                    model.commitInlineSourceSelection(route)
                    loadedRouteID = route.id
                    model.playerRoute = route
                    videoPresentationSize = .zero
                    if !hadPresented {
                        sourceSwitchFeedback.markSucceeded(sourceName: route.sourceDisplayName, token: switchToken, resumeSeconds: playerModel.playbackPosition)
                    }
                },
                onFailure: { message in
                    model.directPlaybackOrigins[route.id] = nil
                    if let message {
                        sourceSwitchFeedback.markFailed(
                            sourceName: route.sourceDisplayName,
                            message: message,
                            token: switchToken
                        )
                    } else {
                        sourceSwitchFeedback.cancel(token: switchToken)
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
            scrubState.scrub = startAt
            scrubState.bufferedEndTime = startAt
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
                loadedRouteID = route.id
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
                guard !isClosing, activeRoute?.id == route.id else { return }
                adFilterBypassedRouteID = route.id
                model.appendDiagnostic(
                    stage: "video-freeze",
                    sourceName: route.sourceDisplayName,
                    message: "画面疑似定格，已关闭本线路去广告自动重载（编码 \(playerModel.videoCodec ?? "未知")，丢帧 \(playerModel.droppedVideoFrames)，删广告 \(playerModel.proxyAdsRemoved) 段）",
                    isError: true
                )
                showGestureHUD("检测到画面异常，关闭去广告重载中…", icon: "arrow.clockwise")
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
                if reason == .ended || reason == .close || reason == .pause {
                    model.refreshTopShelfSnapshot()
                }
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
                guard !isClosing, activeRoute?.id == retryRoute.id else { return }
                if let refreshed { refreshedURL = refreshed.mediaURL }
                if fallbackToProxy, let origin = model.directPlaybackOrigins[retryRoute.id] {
                    model.markRuleRequiresProxy(origin.rule.id)
                }
                loadMedia(route: refreshed ?? retryRoute, forceProxy: fallbackToProxy)
            } catch is CancellationError {
            } catch {
                guard !Task.isCancelled, !isClosing, activeRoute?.id == retryRoute.id else { return }
                let message = (error as? any LocalizedError)?.errorDescription ?? "无法重新解析此线路"
                retryError = message
                if !AppModel.isEnvironmentPlaybackFailure(message),
                   retryRoute.isRealSourcePreview,
                   (model.directPlaybackOrigins[retryRoute.id]?.recoveryCount ?? 0) < 2 {
                    autoSwitchAfterFailure()
                } else if retryRoute.isRealSourcePreview, let subject = currentSubject, let ep = currentEpisode {
                    model.ensureSourceAuditStarted(subject: subject, episode: ep, allowNetwork: true, prioritize: true)
                }
            }
        }
    }

    private func autoSwitchAfterFailure(manualTrigger: Bool = false) {
        guard !isClosing, let failedRoute = activeRoute else { return }
        if !manualTrigger, recoveryTask != nil { return }
        retryTask?.cancel()
        retryTask = nil
        recoveryTask?.cancel()
        recoveryTask = nil
        let currentCount = model.directPlaybackOrigins[failedRoute.id]?.recoveryCount ?? 0
        guard currentCount < 2 else {
            if let subject = currentSubject, let ep = currentEpisode {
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
                guard !isClosing, activeRoute?.id == failedRoute.id else {
                    sourceSwitchFeedback.cancel(token: token)
                    recoveryTask = nil
                    return
                }
                recoveryTask = nil
                if let nextRoute {
                    retryError = nil
                    refreshedURL = nil
                    refreshedOnce = false
                    loadedRouteID = nil
                    model.playerRoute = nextRoute
                    loadMedia(route: nextRoute, autoRecoveryToken: token)
                } else {
                    sourceSwitchFeedback.cancel(token: token)
                    retryError = "未能自动找到其他可用片源，请点击“换源”手动选择。"
                    if let subject = currentSubject, let ep = currentEpisode {
                        model.ensureSourceAuditStarted(subject: subject, episode: ep, allowNetwork: true, prioritize: true)
                    }
                }
            } catch is CancellationError {
                recoveryTask = nil
                sourceSwitchFeedback.cancel(token: token)
            } catch {
                recoveryTask = nil
                sourceSwitchFeedback.cancel(token: token)
                guard !Task.isCancelled, !isClosing, activeRoute?.id == failedRoute.id else { return }
                retryError = (error as? any LocalizedError)?.errorDescription ?? "自动换源失败，请点击“换源”手动选择。"
                if let subject = currentSubject, let ep = currentEpisode {
                    model.ensureSourceAuditStarted(subject: subject, episode: ep, allowNetwork: true, prioritize: true)
                }
            }
        }
    }

    private func scheduleAutoNext(after route: PlaybackRoute) {
        autoNextTask?.cancel()
        guard model.playbackPreferences.autoPlayNext, let next = model.nextAutoPlayEpisode(after: route),
              let subject = model.subject(id: route.subjectID) else { return }
        autoNextTask = Task { @MainActor in
            do { try await Task.sleep(for: .seconds(5)) } catch { return }
            guard !isClosing, activeRoute?.id == route.id, playerModel.phase == .ended,
                  model.playbackPreferences.autoPlayNext else { return }
            switchToEpisode(next, in: subject)
        }
    }

    private func showGestureHUD(_ text: String, icon: String? = nil, fraction: Double? = nil) {
        gestureHUDTask?.cancel()
        gestureHUD = (text, icon, fraction)
        gestureHUDTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.6))
            guard !Task.isCancelled else { return }
            clearGestureHUD()
        }
    }

    private func clearGestureHUD() {
        gestureHUDTask?.cancel()
        gestureHUDTask = nil
        gestureHUD = nil
    }

    private var currentEpisodeItem: Episode? {
        let epID = activeRoute?.episodeID ?? activeSelection?.episode.id
        if let epID, let found = sortedEpisodes.first(where: { $0.id == epID }) {
            return found
        }
        return currentEpisode ?? activeSelection?.episode
    }

    private func captureCleanFrameForAI() async -> CGImage? {
        let fallbackFrame = playerModel.player.currentItem.flatMap { frameCapture.image(for: $0)?.cgImage }
        let enhanced = await enhanceSession.captureEnhancedCGImageAsync()
        return await IOSPlayerFrameBridge.captureCurrentFrame(
            player: playerModel.player,
            liveFrame: enhanced ?? fallbackFrame
        )
    }

    private func syncPlayerAIConversationContext(isOpen: Bool) {
        guard let subject = currentSubject, let ep = currentEpisodeItem else { return }
        if isOpen {
            let ctx = AIPageContext.player(
                subjectID: subject.id,
                subjectTitle: subject.title,
                episodeID: ep.id,
                episodeLabel: model.episodeShortLabel(for: ep, in: subject),
                episodeTitle: ep.title,
                episodeSort: ep.sort,
                currentTimeSeconds: Int(playerModel.clock.currentTime)
            )
            model.ai.openPlayerConversation(context: ctx)
        } else {
            model.ai.leavePlayerConversation(
                subjectID: subject.id,
                episodeSort: ep.sort,
                fallbackContext: model.aiPageContext(for: subject)
            )
        }
    }

    private func evaluateWatchAlongCueIfNeeded() {
        guard model.ai.watchAlongBubblesEnabled,
              playerModel.phase == .playing,
              !isClosing,
              !isLocked,
              !showAICompanion,
              !showEpisodeSheet,
              !showsWaitOverlay,
              playerModel.failure == nil,
              playerModel.duration > 30,
              let ep = currentEpisodeItem else { return }
        let cues = model.ai.watchAlongCues(for: ep.id)
        guard !cues.isEmpty else { return }
        let progress = playerModel.currentTime / max(1, playerModel.duration)
        for cue in cues where !shownWatchAlongCueIDs.contains(cue.id) {
            if abs(progress - cue.progressFraction) <= 0.025 {
                shownWatchAlongCueIDs.insert(cue.id)
                withAnimation(.easeInOut(duration: 0.25)) {
                    activeWatchAlongCue = cue
                }
                let cueID = cue.id
                watchAlongDismissTask?.cancel()
                watchAlongDismissTask = Task { @MainActor in
                    try? await Task.sleep(for: .seconds(6))
                    guard !Task.isCancelled else { return }
                    if activeWatchAlongCue?.id == cueID {
                        withAnimation(.easeOut(duration: 0.25)) {
                            activeWatchAlongCue = nil
                        }
                    }
                }
                break
            }
        }
    }

    private func captureScreenshot() {
        let fallbackFrame = playerModel.player.currentItem.flatMap { frameCapture.image(for: $0)?.cgImage }
        Task { @MainActor in
            let enhanced = await enhanceSession.captureEnhancedCGImageAsync()
            let liveFrame = enhanced ?? fallbackFrame
            let result = await PlaybackScreenshotComposer.captureResult(
                player: playerModel.player,
                includeDanmaku: model.danmakuPreferences.enabled,
                mediaTime: playerModel.currentTime,
                timeline: currentTimeline,
                preferences: playbackDanmakuPreferences,
                liveFrame: liveFrame
            )
            lastScreenshotURL = result.fileURL
            screenshotNote = result.message
            try? await Task.sleep(for: .seconds(3.5))
            if screenshotNote == result.message {
                screenshotNote = nil
            }
        }
    }
}

// MARK: - AV layer + PiP

@MainActor
@Observable
private final class IOSPictureInPicture: NSObject, AVPictureInPictureControllerDelegate {
    let isSupported = AVPictureInPictureController.isPictureInPictureSupported()
    private var isPossible = false
    private var isStarting = false
    private(set) var isActive = false
    private var audioReady = false
    var canStart: Bool { isPossible && audioReady && !isStarting && !isActive }

    @ObservationIgnored private var controller: AVPictureInPictureController?
    @ObservationIgnored private var possibilityObservation: NSKeyValueObservation?
    @ObservationIgnored private var audioTask: Task<Void, Never>?
    @ObservationIgnored private weak var host: UIView?
    @ObservationIgnored private var onFailure: ((String) -> Void)?

    func resetAudioForMediaServicesReset() {
        audioTask?.cancel()
        audioTask = nil
        audioReady = false
    }

    func prepareAudio() {
        guard audioTask == nil, !audioReady else { return }
        audioTask = Task { @MainActor [weak self] in
            let configured = await Task.detached(priority: .userInitiated) {
                let audio = AVAudioSession.sharedInstance()
                do {
                    try audio.setCategory(.playback, mode: .moviePlayback, policy: .longFormVideo)
                    // Unlock native 5.1 / 7.1 / Dolby Atmos & Spatial Audio on iPhone
                    try? audio.setSupportsMultichannelContent(true)
                    try audio.setActive(true)
                    return true
                } catch {
                    return false
                }
            }.value
            guard let self, !Task.isCancelled else { return }
            audioReady = configured
            audioTask = nil
        }
    }

    func attach(to layer: AVPlayerLayer, host: UIView) {
        self.host = host
        guard isSupported, controller == nil,
              let controller = AVPictureInPictureController(playerLayer: layer) else { return }
        self.controller = controller
        controller.delegate = self
        possibilityObservation = controller.observe(\.isPictureInPicturePossible, options: [.initial, .new]) { [weak self] _, _ in
            Task { @MainActor in
                guard let self else { return }
                self.isPossible = self.controller?.isPictureInPicturePossible ?? false
            }
        }
    }

    func detach(from host: UIView) {
        guard self.host === host, !isStarting, !isActive else { return }
        self.host = nil
        possibilityObservation?.invalidate()
        possibilityObservation = nil
        controller = nil
        isPossible = false
    }

    func start(onFailure: @escaping (String) -> Void) {
        guard canStart, let controller, controller.isPictureInPicturePossible else {
            onFailure("当前播放暂不可开启画中画")
            return
        }
        self.onFailure = onFailure
        isStarting = true
        controller.startPictureInPicture()
    }

    func stop() {
        onFailure = nil
        audioTask?.cancel()
        audioTask = nil
        if controller?.isPictureInPictureActive == true {
            controller?.stopPictureInPicture()
        }
    }

    nonisolated func pictureInPictureControllerDidStartPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        Task { @MainActor [weak self] in
            self?.isStarting = false
            self?.isActive = true
            self?.onFailure = nil
        }
    }

    nonisolated func pictureInPictureController(
        _ pictureInPictureController: AVPictureInPictureController,
        failedToStartPictureInPictureWithError error: any Error
    ) {
        let message = "画中画开启失败：\(error.localizedDescription)"
        Task { @MainActor [weak self] in
            self?.isStarting = false
            self?.onFailure?(message)
            self?.onFailure = nil
        }
    }

    nonisolated func pictureInPictureControllerDidStopPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.isStarting = false
            self.isActive = false
            if let host = self.host, host.window == nil { self.detach(from: host) }
        }
    }

    nonisolated func pictureInPictureController(
        _ pictureInPictureController: AVPictureInPictureController,
        restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completion: @escaping @Sendable (Bool) -> Void
    ) {
        Task { @MainActor [weak self] in
            // SwiftUI keeps the same full-screen cover and AVPlayer alive under PiP.
            completion(self?.host?.window != nil)
        }
    }

}

private struct IOSPlaybackTransitionBackdrop: View {
    let image: UIImage?
    let accent: Color

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                Color.black
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: geometry.size.width, height: geometry.size.height)
                        .overlay(Color.black.opacity(0.32))
                        .accessibilityHidden(true)
                } else {
                    LinearGradient(colors: [accent.opacity(0.32), .black], startPoint: .topLeading, endPoint: .bottomTrailing)
                }
            }
            .clipped()
        }
        .ignoresSafeArea()
    }
}

@MainActor
private final class IOSPlayerFrameCapture {
    private lazy var imageContext = CIContext(options: [.cacheIntermediates: false])

    /// Reads a frame ONLY if an `AVPlayerItemVideoOutput` is already attached (e.g. active
    /// video enhancement). Never permanently attaches a Metal output during plain native playback.
    func image(for item: AVPlayerItem) -> UIImage? {
        guard let output = item.outputs.compactMap({ $0 as? AVPlayerItemVideoOutput }).first,
              let buffer = output.copyPixelBuffer(forItemTime: item.currentTime(), itemTimeForDisplay: nil)
        else { return nil }
        var frame = CIImage(cvPixelBuffer: buffer)
        if let track = item.tracks.first(where: { $0.assetTrack?.mediaType == .video })?.assetTrack {
            let transform = track.preferredTransform
            if !transform.isIdentity {
                frame = frame.transformed(by: transform)
            }
        }
        guard let rendered = imageContext.createCGImage(frame, from: frame.extent) else { return nil }
        return UIImage(cgImage: rendered)
    }

    func detach() {}
}

enum IOSPlayerCanvasGesture {
    /// Low-deadzone mutual-exclusion constants:
    /// - Moving >12pt within 0.30s immediately starts a drag and cancels the pending hold timer.
    /// - Staying within <=12pt for 0.30s enters locked hold fast-forward until finger lifts.
    static let holdMinimumDuration: TimeInterval = 0.30
    static let holdAllowableMovement: CGFloat = 12
    static let dragMinimumDistance: CGFloat = 12
    static let horizontalSeekCancelUpwardDistance: CGFloat = 50
    static let doubleTapAccumulationWindow: TimeInterval = 0.60
    static let edgeExclusionTopBottom: CGFloat = 32
    static let edgeExclusionHorizontal: CGFloat = 20
    static let opSnapToleranceSeconds: Double = 3.0

    enum DoubleTapZone: Equatable {
        case rewind
        case togglePlayPause
        case forward
    }

    enum DragAxis: Equatable {
        case horizontalSeek
        case brightness
        case volume
    }

    static func maintainsHold(isPlaying: Bool, isBuffering: Bool, blocked: Bool) -> Bool {
        !blocked && (isPlaying || isBuffering)
    }

    static func isInEdgeExclusionZone(point: CGPoint, bounds: CGSize) -> Bool {
        guard bounds.width > edgeExclusionHorizontal * 2,
              bounds.height > edgeExclusionTopBottom * 2 else { return false }
        return point.y < edgeExclusionTopBottom
            || point.y > bounds.height - edgeExclusionTopBottom
            || point.x < edgeExclusionHorizontal
            || point.x > bounds.width - edgeExclusionHorizontal
    }

    static func doubleTapZone(x: CGFloat, width: CGFloat) -> DoubleTapZone {
        guard width > 0 else { return .togglePlayPause }
        let ratio = x / width
        if ratio < 0.30 { return .rewind }
        if ratio > 0.70 { return .forward }
        return .togglePlayPause
    }

    static func classifyDrag(start: CGPoint, translation: CGSize, canvasSize: CGSize) -> DragAxis {
        if abs(translation.width) >= abs(translation.height) * 1.15 {
            return .horizontalSeek
        }
        return start.x < canvasSize.width * 0.5 ? .brightness : .volume
    }

    /// Subtracts the initial activation deadzone so drag never jumps on arm.
    static func effectiveAxisDelta(_ raw: CGFloat) -> CGFloat {
        if raw > dragMinimumDistance { return raw - dragMinimumDistance }
        if raw < -dragMinimumDistance { return raw + dragMinimumDistance }
        return 0
    }

    static func horizontalSeekDelta(translationX: CGFloat, canvasWidth: CGFloat, duration: Double) -> Double {
        let effectiveX = effectiveAxisDelta(translationX)
        guard effectiveX != 0 else { return 0 }
        let safeDuration = max(duration, 1)
        let fullSpanSeconds = min(max(90.0, safeDuration * 0.15), 240.0)
        return Double(effectiveX / max(canvasWidth, 1)) * fullSpanSeconds
    }

    static func snappedSeekTarget(rawTime: Double, segments: [SkipSegment]) -> (time: Double, snappedIntroEnd: Bool) {
        if let intro = segments.first(where: { $0.kind == .intro && $0.endTime > 0 }),
           abs(rawTime - intro.endTime) <= opSnapToleranceSeconds {
            return (intro.endTime, true)
        }
        return (rawTime, false)
    }

    static func holdSpeed(baseSpeed: Double, horizontalOffset: CGFloat) -> Double {
        let clampedBase = min(max(baseSpeed.isFinite ? baseSpeed : 2.0, 1.5), 2.5)
        if horizontalOffset < -44 { return 1.5 }
        if horizontalOffset > 44 { return 3.0 }
        return clampedBase
    }
}

@MainActor
private final class IOSSystemVolumeController {
    private var volumeView: MPVolumeView?
    private weak var cachedSlider: UISlider?

    private func ensureSlider() -> UISlider? {
        if let cachedSlider { return cachedSlider }
        let view = MPVolumeView(frame: CGRect(x: -1000, y: -1000, width: 1, height: 1))
        view.alpha = 0.01
        view.isUserInteractionEnabled = false
        if let window = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.activationState == .foregroundActive })?
            .windows.first(where: { $0.isKeyWindow }) {
            window.addSubview(view)
        }
        volumeView = view
        let slider = view.subviews.compactMap { $0 as? UISlider }.first
        cachedSlider = slider
        return slider
    }

    func currentVolume(fallbackPlayer: AVPlayer) -> Float {
        if let slider = ensureSlider() {
            return slider.value
        }
        let sessionVolume = AVAudioSession.sharedInstance().outputVolume
        return sessionVolume > 0 ? sessionVolume : fallbackPlayer.volume
    }

    func setVolume(_ value: Float, fallbackPlayer: AVPlayer) {
        let clamped = min(max(0, value), 1)
        if let slider = ensureSlider() {
            slider.setValue(clamped, animated: false)
            slider.sendActions(for: .valueChanged)
        } else {
            fallbackPlayer.volume = clamped
        }
    }
}

private struct IOSPlayerHoldPad: UIViewRepresentable {
    var canReceivePoint: (CGPoint) -> Bool
    var canStartHold: (CGPoint) -> Bool
    var onHoldChanged: (Bool) -> Void
    var onHoldSpeedOffsetChanged: (CGFloat) -> Void
    var onTap: (CGPoint, Int) -> Void
    var onDrag: (_ start: CGPoint, _ translation: CGSize, _ finished: Bool) -> Void
    var onTwoFingerTap: () -> Void
    var onThreeFingerHoldChanged: (Bool) -> Void

    func makeUIView(context: Context) -> HoldView {
        let view = HoldView()
        view.isAccessibilityElement = false
        view.backgroundColor = .clear
        view.isMultipleTouchEnabled = true
        view.install()
        return view
    }

    func updateUIView(_ uiView: HoldView, context: Context) {
        uiView.canReceivePoint = canReceivePoint
        uiView.canStartHold = canStartHold
        uiView.onHoldChanged = onHoldChanged
        uiView.onHoldSpeedOffsetChanged = onHoldSpeedOffsetChanged
        uiView.onTap = onTap
        uiView.onDrag = onDrag
        uiView.onTwoFingerTap = onTwoFingerTap
        uiView.onThreeFingerHoldChanged = onThreeFingerHoldChanged
    }

    final class HoldView: UIView, UIGestureRecognizerDelegate {
        var canReceivePoint: ((CGPoint) -> Bool)?
        var canStartHold: ((CGPoint) -> Bool)?
        var onHoldChanged: ((Bool) -> Void)?
        var onHoldSpeedOffsetChanged: ((CGFloat) -> Void)?
        var onTap: ((CGPoint, Int) -> Void)?
        var onDrag: ((CGPoint, CGSize, Bool) -> Void)?
        var onTwoFingerTap: (() -> Void)?
        var onThreeFingerHoldChanged: ((Bool) -> Void)?

        private var dragArmed = false
        private var holding = false
        private var holdOrigin: CGPoint?
        private var holdWork: DispatchWorkItem?
        private var multiTouchActive = false
        private var threeFingerHolding = false

        private weak var holdRecognizer: UILongPressGestureRecognizer?
        private weak var panRecognizer: UIPanGestureRecognizer?
        private weak var singleTap: UITapGestureRecognizer?
        private weak var doubleTap: UITapGestureRecognizer?
        private weak var twoFingerTap: UITapGestureRecognizer?
        private weak var threeFingerHold: UILongPressGestureRecognizer?

        override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
            super.point(inside: point, with: event) && (canReceivePoint?(point) ?? true)
        }

        func install() {
            let hold = UILongPressGestureRecognizer(target: self, action: #selector(handleHold(_:)))
            hold.minimumPressDuration = 0
            hold.allowableMovement = 10_000
            hold.numberOfTouchesRequired = 1
            hold.cancelsTouchesInView = false
            hold.delaysTouchesBegan = false
            hold.delaysTouchesEnded = false
            hold.delegate = self
            self.holdRecognizer = hold

            let doubleTap = UITapGestureRecognizer(target: self, action: #selector(handleDoubleTap(_:)))
            doubleTap.numberOfTapsRequired = 2
            doubleTap.numberOfTouchesRequired = 1
            doubleTap.cancelsTouchesInView = false
            doubleTap.delegate = self
            self.doubleTap = doubleTap

            let singleTap = UITapGestureRecognizer(target: self, action: #selector(handleSingleTap(_:)))
            singleTap.numberOfTapsRequired = 1
            singleTap.numberOfTouchesRequired = 1
            singleTap.require(toFail: doubleTap)
            singleTap.cancelsTouchesInView = false
            singleTap.delegate = self
            self.singleTap = singleTap

            let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
            pan.minimumNumberOfTouches = 1
            pan.maximumNumberOfTouches = 1
            pan.cancelsTouchesInView = false
            pan.delegate = self
            self.panRecognizer = pan

            let twoFingerTap = UITapGestureRecognizer(target: self, action: #selector(handleTwoFingerTap(_:)))
            twoFingerTap.numberOfTapsRequired = 1
            twoFingerTap.numberOfTouchesRequired = 2
            twoFingerTap.cancelsTouchesInView = false
            twoFingerTap.delegate = self
            self.twoFingerTap = twoFingerTap

            let threeHold = UILongPressGestureRecognizer(target: self, action: #selector(handleThreeFingerHold(_:)))
            threeHold.numberOfTouchesRequired = 3
            threeHold.minimumPressDuration = 0.15
            threeHold.allowableMovement = 44
            threeHold.cancelsTouchesInView = false
            threeHold.delegate = self
            self.threeFingerHold = threeHold

            addGestureRecognizer(hold)
            addGestureRecognizer(doubleTap)
            addGestureRecognizer(singleTap)
            addGestureRecognizer(pan)
            addGestureRecognizer(twoFingerTap)
            addGestureRecognizer(threeHold)
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
        ) -> Bool {
            // Keep UIKit's gesture graph non-destructive (so doubleTap never gets cancelled
            // by sibling multi-touch recognizers); mutual exclusion is enforced explicitly
            // via `multiTouchActive`, `cancelSingleFingerActiveState()`, and `numberOfTouches`.
            true
        }

        private func cancelSingleFingerActiveState() {
            holdWork?.cancel()
            holdOrigin = nil
            if holding {
                holding = false
                onHoldChanged?(false)
            }
            if dragArmed {
                dragArmed = false
                onDrag?(.zero, .zero, true)
            }
        }

        @objc private func handleHold(_ gesture: UILongPressGestureRecognizer) {
            if gesture.numberOfTouches > 1 || multiTouchActive {
                cancelSingleFingerActiveState()
                return
            }
            switch gesture.state {
            case .began:
                let origin = gesture.location(in: self)
                guard !IOSPlayerCanvasGesture.isInEdgeExclusionZone(point: origin, bounds: bounds.size) else { return }
                holdOrigin = origin
                holdWork?.cancel()
                let work = DispatchWorkItem { [weak self] in
                    guard let self, self.holdOrigin != nil, !self.dragArmed, !self.multiTouchActive else { return }
                    guard self.canStartHold?(origin) == true else { return }
                    self.holding = true
                    self.singleTap?.isEnabled = false
                    self.singleTap?.isEnabled = true
                    self.onHoldChanged?(true)
                }
                holdWork = work
                DispatchQueue.main.asyncAfter(deadline: .now() + IOSPlayerCanvasGesture.holdMinimumDuration, execute: work)
            case .changed:
                guard let origin = holdOrigin else { return }
                let point = gesture.location(in: self)
                if holding {
                    // Once locked in fast-forward hold, horizontal movement adjusts speed tier without cancelling!
                    onHoldSpeedOffsetChanged?(point.x - origin.x)
                    return
                }
                let shift = hypot(point.x - origin.x, point.y - origin.y)
                if shift > IOSPlayerCanvasGesture.holdAllowableMovement {
                    holdWork?.cancel()
                    holdOrigin = nil
                }
            case .ended, .cancelled, .failed:
                holdWork?.cancel()
                holdOrigin = nil
                if holding {
                    holding = false
                    onHoldChanged?(false)
                }
            default:
                break
            }
        }

        @objc private func handleSingleTap(_ gesture: UITapGestureRecognizer) {
            guard gesture.state == .ended, !multiTouchActive else { return }
            onTap?(gesture.location(in: self), 1)
        }

        @objc private func handleDoubleTap(_ gesture: UITapGestureRecognizer) {
            guard gesture.state == .ended, !multiTouchActive else { return }
            onTap?(gesture.location(in: self), 2)
        }

        @objc private func handlePan(_ gesture: UIPanGestureRecognizer) {
            if gesture.numberOfTouches > 1 || multiTouchActive {
                if dragArmed {
                    dragArmed = false
                    onDrag?(.zero, .zero, true)
                }
                return
            }
            let raw = gesture.translation(in: self)
            let translation = CGSize(width: raw.x, height: raw.y)
            let current = gesture.location(in: self)
            let start = CGPoint(x: current.x - raw.x, y: current.y - raw.y)
            let distance = hypot(raw.x, raw.y)
            switch gesture.state {
            case .began, .changed:
                guard !holding else { return }
                if !dragArmed {
                    guard !IOSPlayerCanvasGesture.isInEdgeExclusionZone(point: start, bounds: bounds.size) else { return }
                    guard distance >= IOSPlayerCanvasGesture.dragMinimumDistance else { return }
                    holdWork?.cancel()
                    holdOrigin = nil
                    dragArmed = true
                }
                onDrag?(start, translation, false)
            case .ended, .cancelled, .failed:
                if dragArmed { onDrag?(start, translation, true) }
                dragArmed = false
            default:
                break
            }
        }

        @objc private func handleTwoFingerTap(_ gesture: UITapGestureRecognizer) {
            guard gesture.state == .ended else { return }
            multiTouchActive = true
            cancelSingleFingerActiveState()
            onTwoFingerTap?()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
                self?.multiTouchActive = false
            }
        }

        @objc private func handleThreeFingerHold(_ gesture: UILongPressGestureRecognizer) {
            switch gesture.state {
            case .began:
                multiTouchActive = true
                cancelSingleFingerActiveState()
                threeFingerHolding = true
                onThreeFingerHoldChanged?(true)
            case .ended, .cancelled, .failed:
                if threeFingerHolding {
                    threeFingerHolding = false
                    onThreeFingerHoldChanged?(false)
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
                    self?.multiTouchActive = false
                }
            default:
                break
            }
        }
    }
}

private struct IOSPlayerLayerView: UIViewRepresentable {
    let player: AVPlayer
    let videoGravity: AVLayerVideoGravity
    let pictureInPicture: IOSPictureInPicture
    var onReady: (AVPlayerItem) -> Void

    func makeUIView(context: Context) -> PlayerHostView {
        let view = PlayerHostView()
        view.playerLayer.player = player
        view.playerLayer.videoGravity = videoGravity
        view.onReady = onReady
        view.pictureInPicture = pictureInPicture
        return view
    }

    func updateUIView(_ uiView: PlayerHostView, context: Context) {
        if uiView.playerLayer.player !== player {
            uiView.playerLayer.player = player
        }
        if uiView.playerLayer.videoGravity != videoGravity {
            uiView.playerLayer.videoGravity = videoGravity
        }
        uiView.onReady = onReady
        uiView.scheduleReadyReport()
    }

    final class PlayerHostView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
        var onReady: ((AVPlayerItem) -> Void)?
        weak var pictureInPicture: IOSPictureInPicture?
        private var readyObservation: NSKeyValueObservation?
        private weak var lastReadyItem: AVPlayerItem?
        private var readyReportScheduled = false

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window == nil {
                pictureInPicture?.detach(from: self)
                readyObservation?.invalidate()
                readyObservation = nil
                lastReadyItem = nil
                return
            }
            pictureInPicture?.attach(to: playerLayer, host: self)
            readyObservation = playerLayer.observe(\.isReadyForDisplay, options: [.initial, .new]) { [weak self] _, _ in
                Task { @MainActor in self?.reportReadyIfNeeded() }
            }
        }

        func scheduleReadyReport() {
            guard !readyReportScheduled, window != nil, playerLayer.isReadyForDisplay,
                  let item = playerLayer.player?.currentItem, item !== lastReadyItem
            else { return }
            readyReportScheduled = true
            // Delivery can mutate SwiftUI state. Never call it inside updateUIView.
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.readyReportScheduled = false
                self.reportReadyIfNeeded()
            }
        }

        private func reportReadyIfNeeded() {
            guard window != nil, playerLayer.isReadyForDisplay, let item = playerLayer.player?.currentItem else { return }
            guard item !== lastReadyItem else { return }
            lastReadyItem = item
            onReady?(item)
        }

    }
}

private struct IOSPlayerBottomBar<LeadingAccessory: View, TrailingAccessory: View>: View {
    let scrubState: IOSPlayerScrubState
    let duration: Double
    var skipSegments: [SkipSegment] = []
    var energyCurve: DanmakuEnergyCurve = .empty
    var scrubPreviewImage: CGImage? = nil
    let sourceText: String
    let skipIntroSeconds: Int?
    let isActiveTick: Bool
    let onTickReadouts: () -> Void
    let onScrubBegan: () -> Void
    var onScrubPositionChanged: ((Double) -> Void)? = nil
    let onSeekEnded: (Double) -> Void
    var onScrubCancelled: () -> Void = {}
    let onSkipIntro: (Int) -> Void
    @ViewBuilder let leadingAccessory: () -> LeadingAccessory
    @ViewBuilder let trailingAccessory: () -> TrailingAccessory

    @State private var readoutTimer = Timer.publish(every: 0.25, on: .main, in: .common).autoconnect()

    var body: some View {
        let skipIntro = scrubState.scrub < 180 ? skipIntroSeconds : nil
        VStack(alignment: .leading, spacing: 6) {
            if !sourceText.isEmpty || skipIntro != nil {
                HStack(spacing: 8) {
                    if !sourceText.isEmpty {
                        Text(sourceText)
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.white.opacity(0.68))
                            .lineLimit(1)
                            .shadow(color: .black.opacity(0.5), radius: 3, y: 1)
                    }
                    Spacer(minLength: 8)
                    if let skip = skipIntro {
                        Button {
                            onSkipIntro(skip)
                        } label: {
                            Label("跳过片头 +\(skip)s", systemImage: "forward.end.fill")
                                .font(.caption2.weight(.semibold))
                        }
                        .buttonStyle(IOSPlayerPillButtonStyle(height: 28, horizontalPadding: 10))
                        .accessibilityIdentifier("ios-player-skip-intro")
                    }
                }
            }

            IOSCinemaSeekBar(
                currentTime: scrubState.scrub,
                duration: duration,
                bufferedTime: scrubState.bufferedEndTime,
                skipSegments: skipSegments,
                energyCurve: energyCurve,
                scrubPreviewImage: scrubPreviewImage,
                isScrubbing: scrubState.isScrubbing,
                onScrubBegan: { _ in
                    scrubState.seekID = nil
                    scrubState.isScrubbing = true
                    onScrubBegan()
                },
                onScrubChanged: { target in
                    scrubState.scrub = target
                    onScrubPositionChanged?(target)
                },
                onScrubEnded: { target in
                    scrubState.scrub = target
                    onSeekEnded(target)
                },
                onScrubCancelled: onScrubCancelled,
                leadingAccessory: leadingAccessory,
                trailingAccessory: trailingAccessory
            )
        }
        .onReceive(readoutTimer) { _ in
            guard isActiveTick else { return }
            onTickReadouts()
        }
    }
}

private struct IOSSmartSkipFloatingObserver: View {
    let clock: PlaybackClock
    let phase: PlaybackPhase
    let hasPresentedVideo: Bool
    let activeRoute: PlaybackRoute?
    let nextEpisode: Episode?
    let skipCoordinator: PlayerSkipCoordinator
    let preferences: PlaybackPreferences
    let horizontalSafeInset: CGFloat
    let bottomOffset: CGFloat
    let reduceTransparency: Bool
    let onAutoAction: (SkipAutoAction) -> Void
    let onTriggerCurrent: () -> Void
    let onUndo: () -> Void
    let onDismiss: () -> Void
    let onSaveImplicit: (Double) -> Void

    private var halfSecondTick: Int {
        Int((clock.currentTime * 2).rounded(.down))
    }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            switch skipCoordinator.activePrompt {
            case .none:
                if let delta = skipCoordinator.implicitOffsetSuggestion {
                    HStack(spacing: 8) {
                        Text("识别偏了 \(EpisodeSkipPlan.formatSignedOffset(delta))，记住偏移？")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.white)
                        Button("记住") {
                            if let val = skipCoordinator.consumeImplicitOffsetSuggestion() {
                                onSaveImplicit(val)
                            }
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(IOSPalette.accent)
                        Button {
                            _ = skipCoordinator.consumeImplicitOffsetSuggestion()
                        } label: {
                            Image(systemName: "xmark")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(.white.opacity(0.65))
                        }
                    }
                    .padding(.horizontal, 12)
                    .frame(height: 34)
                    .iosPlayerGlassSurface(in: Capsule(), interactive: true, reduceTransparency: reduceTransparency)
                    .transition(.opacity)
                }

            case let .segment(segment, _, actionTitle, subtitle, countdown, isOutroNext):
                HStack(spacing: 0) {
                    Button(action: onTriggerCurrent) {
                        HStack(spacing: 7) {
                            Image(systemName: isOutroNext ? "forward.end.fill" : "forward.fill")
                                .font(.system(size: 11.5, weight: .bold))
                            VStack(alignment: .leading, spacing: 1) {
                                Text(countdown.map { "\(actionTitle) · \($0)s" } ?? actionTitle)
                                    .font(.caption.weight(.semibold).monospacedDigit())
                                if let subtitle, !subtitle.isEmpty {
                                    Text(subtitle)
                                        .font(.caption2.weight(.medium))
                                        .opacity(0.68)
                                        .lineLimit(1)
                                }
                            }
                        }
                        .foregroundStyle(.black)
                        .padding(.leading, 14)
                        .padding(.trailing, 10)
                        .frame(minHeight: 36)
                        .padding(.vertical, subtitle == nil ? 0 : 4)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier(segment.kind == .outro ? "ios-player-skip-outro" : "ios-player-skip-intro-smart")

                    Rectangle()
                        .fill(Color.black.opacity(0.14))
                        .frame(width: 1, height: 16)

                    Button(action: onDismiss) {
                        Image(systemName: "xmark")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.black.opacity(0.62))
                            .frame(width: 30, height: 36)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("取消跳过")
                    .accessibilityIdentifier("ios-player-skip-dismiss")
                }
                .background(Color.white.opacity(0.95), in: Capsule())
                .shadow(color: .black.opacity(0.36), radius: 10, y: 3)
                .transition(.opacity)

            case let .undo(_, label):
                HStack(spacing: 0) {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(IOSPalette.accent)
                        Text(label)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.white)
                    }
                    .padding(.leading, 12)
                    .padding(.trailing, 8)
                    .frame(height: 34)

                    Rectangle()
                        .fill(Color.white.opacity(0.18))
                        .frame(width: 1, height: 14)

                    Button("撤销", action: onUndo)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(IOSPalette.accent)
                        .padding(.horizontal, 12)
                        .frame(height: 34)
                        .accessibilityIdentifier("ios-player-skip-undo")
                }
                .iosPlayerGlassSurface(in: Capsule(), interactive: true, reduceTransparency: reduceTransparency)
                .shadow(color: .black.opacity(0.36), radius: 10, y: 3)
                .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
        .padding(.trailing, horizontalSafeInset)
        .padding(.bottom, bottomOffset)
        .onChange(of: halfSecondTick) { _, _ in
            guard hasPresentedVideo, let route = activeRoute else { return }
            let total = max(clock.duration, route.durationSeconds)
            let nextTitle = nextEpisode.map { "第 \($0.number) 话 · \($0.title)" }
            if let action = skipCoordinator.tick(
                currentTime: clock.currentTime,
                duration: total,
                isPlaying: phase == .playing,
                preferences: preferences,
                hasNextEpisode: nextEpisode != nil,
                nextEpisodeTitle: nextTitle
            ) {
                onAutoAction(action)
            }
        }
    }
}

private struct IOSSourceAuditClock: View {
    let clock: PlaybackClock
    let episodeKey: String
    let networkAllowed: () -> Bool
    let onSync: (Bool) -> Void
    @State private var lastEpisodeKey: String?
    @State private var lastAllowed: Bool?

    private var wholeSecond: Int { Int(clock.currentTime.rounded(.down)) }
    private var wholeBuffered: Int { Int(clock.bufferedSecondsAhead.rounded(.down)) }

    private func evaluate(force: Bool = false) {
        let allowed = networkAllowed()
        if lastEpisodeKey != episodeKey {
            lastEpisodeKey = episodeKey
            lastAllowed = nil
        }
        if force || lastAllowed != allowed {
            lastAllowed = allowed
            onSync(allowed)
        }
    }

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .onChange(of: episodeKey) { _, _ in
                evaluate(force: true)
            }
            .onChange(of: wholeSecond) { _, _ in
                evaluate()
            }
            .onChange(of: wholeBuffered) { _, _ in
                evaluate()
            }
    }
}
#endif
