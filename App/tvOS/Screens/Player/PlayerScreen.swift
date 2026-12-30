import AVKit
import UIKit
import SwiftUI
import DokiCore
import DokiDanmaku
import DokiPlayback
import DokiUI
import DokiAI
import DokiAppCore
import DokiVideoEnhance

/// Pure start-position rule for tvOS media loads. A route that is not the one
/// already installed is a new episode/source and must use its own resume
/// point; only reloading the installed route may inherit the live clock.
enum TVPlayerGesturePolicy {
    static let holdFastForwardMinimumDuration: TimeInterval = 0.35
}

enum TVPlayerPlaybackStart {
    static func position(
        routeID: UUID,
        loadedRouteID: UUID?,
        routeStartAt: Double,
        phase: PlaybackPhase,
        livePosition: Double
    ) -> Double {
        let candidate = routeID == loadedRouteID && phase != .idle ? livePosition : routeStartAt
        return candidate.isFinite ? max(0, candidate) : 0
    }
}

struct PlayerScreen: View {
    @Bindable var model: AppModel
    let route: PlaybackRoute
    @Environment(\.dismiss) private var dismiss
    @State private var playerModel = PlayerViewModel()
    @State private var audioCoordinator = TVAudioSessionCoordinator()
    @State private var idleTimer = TVPlaybackIdleTimerController()
    @State private var skipCoordinator = PlayerSkipCoordinator()
    @State private var skipActionDispatcher = PlayerSkipActionDispatcher()
    @State private var skipMenuRevision = 0
    @State private var skipOutroMenuBucket = ""
    @State private var enhanceStore = VideoEnhancementStore.shared
    @State private var enhanceSession = VideoEnhancementSession(store: .shared, platform: .tvOS)
    @State private var audioStore = AudioEnhancementStore.shared
    @State private var enhanceMenuRevision = 0
    @State private var displayCriteriaRevision: UInt64 = 0
    @State private var softSubtitleText: String?
    /// Mirrors AVKit chrome so SwiftUI title layers can hide without poking menus.
    @State private var transportChromeVisible = false
    @State private var isToolbarHiddenByBack = false
    @FocusState private var hiddenToolbarWakeFocused: Bool
    @State private var transportChromeBridge = PlayerTransportChromeBridge()
    @State private var danmakuMenuRevision = 0
    @State private var didLoad = false
    @State private var activeRoute: PlaybackRoute?
    @State private var loadedRouteID: UUID?
    @State private var sourceResolveTask: Task<Void, Never>?
    @AppStorage("doki.tv.player.showsPlaybackInfo") private var showsPlaybackInfo = false
    @State private var showsPlaybackDiagnostics = false
    @State private var sourceSwitchFeedback = SourceSwitchFeedback()
    @State private var playerSourceMenu = PlayerSourceMenu()
    @State private var showsSourceKeywordSheet = false
    @State private var sourceKeywordDraft = ""
    @State private var sourceKeywordCompletion: ((String) -> Void)?
    @State private var pendingResetSourceMenuOnDismiss = false
    @State private var isTransitioningSourceSwitch = false
    @State private var showSourceRestart = false
    @State private var pendingSourceRestart: (route: PlaybackRoute, originalRouteID: UUID)?
    @State private var pendingSwitchSuccess: (sourceName: String, token: UUID)?
    @State private var showingFailureRecovery = false
    @State private var refreshedURL: URL?
    @State private var adFilterBypassedRouteID: UUID?
    @State private var refreshedOnce = false
    @State private var retryError: String?
    @State private var retryTask: Task<Void, Never>?
    @State private var recoveryTask: Task<Void, Never>?
    @State private var activeDanmakuSheet: TVDanmakuSheet?

    private enum TVDanmakuSheet: String, Identifiable {
        case keywordSearch
        case blockKeyword
        case customOffset
        var id: String { rawValue }
    }
#if DEBUG
    @State private var debugFailure = ProcessInfo.processInfo.arguments.contains("--demo-force-failure")
#else
    @State private var debugFailure = false
#endif
    @State private var pictureFill = false
    @State private var playbackSpeed: Double = 1
    @State private var toolbarRevision = 0
    @State private var titleVisible = true
    @State private var titleHideTask: Task<Void, Never>?
    @State private var episodePreparationTask: Task<Void, Never>?
    @State private var episodePreparationGeneration = UUID()
    @State private var preparingEpisodeTitle: String?
    @State private var isHoldFastForwarding = false
    @State private var rateBeforeHoldFastForward: Double = 1
    @State private var autoNextRemainingSeconds: Int?
    @State private var autoNextCountdownTask: Task<Void, Never>?
    @State private var activeWatchAlongCue: AIWatchAlongCue?
    @State private var shownWatchAlongCueIDs: Set<String> = []
    @State private var watchAlongDismissTask: Task<Void, Never>?
    @State private var watchAlongEpisodeID: String?
    @FocusState private var overlayFocus: String?
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    @Environment(\.scenePhase) private var scenePhase

    private var currentRoute: PlaybackRoute { activeRoute ?? route }

    private var episode: Episode? {
        model.playbackEpisode(for: currentRoute)
    }

    private var subject: Subject? {
        model.playbackSubject(for: currentRoute)
    }

    private var sourceName: String {
        if currentRoute.isRealSourcePreview {
            return currentRoute.sourceDisplayName
        }
        return model.sources.first { $0.id == currentRoute.sourceID }?.name
            ?? model.selectedSource?.name
            ?? currentRoute.sourceDisplayName
    }

    private var playbackURL: URL? {
#if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--demo-fail-media") {
            return URL(fileURLWithPath: "/nonexistent/doki-fail.mp4")
        }
#endif
        return currentRoute.isRealSourcePreview ? (refreshedURL ?? currentRoute.mediaURL) : model.demoMediaURL
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if playbackURL != nil {
                PlayerViewControllerRepresentable(
                    player: playerModel.player,
                    onVideoPresentation: { playerModel.videoPresentationChanged($0) },
                    onTransportChromeVisible: { visible in
                        transportChromeVisible = visible
                        if visible {
                            isToolbarHiddenByBack = false
                        }
                        if !visible, sourceAuditNetworkAllowed, let subject, let episode {
                            model.ensureSourceAuditStarted(subject: subject, episode: episode, allowNetwork: true)
                        }
                    },
                    onDismissTransportChromeByBack: {
                        isToolbarHiddenByBack = true
                        hiddenToolbarWakeFocused = true
                        titleHideTask?.cancel()
                        titleVisible = false
                        if case .segment = skipCoordinator.activePrompt {
                            skipCoordinator.dismissActivePrompt()
                        }
                    },
                    chromeBridge: transportChromeBridge,
                    isModalSheetPresented: activeDanmakuSheet != nil || showsPlaybackDiagnostics || showsSourceKeywordSheet,
                    showsPlaybackControls: (showingFailureRecovery || isPlaybackControlPhase(playerModel.phase)) && !debugFailure,
                    terminalOverlayOwnsFocus: playerModel.phase == .ended || isToolbarHiddenByBack,
                    menuContext: currentRoute.id.uuidString,
                    contextualSkipPrompt: skipCoordinator.activePrompt,
                    onContextualSkipTrigger: {
                        submitTVSkipIntent(key: "contextual-trigger") {
                            guard let action = skipCoordinator.triggerActiveSegment(currentTime: playerModel.currentTime) else { return }
                            await performTVSkipAction(action, routeID: currentRoute.id)
                        }
                    },
                    onContextualSkipUndo: {
                        let routeID = currentRoute.id
                        submitTVSkipIntent(key: "contextual-undo") {
                            guard currentRoute.id == routeID,
                                  let prev = skipCoordinator.undoLastSkip() else { return }
                            dismissOverlayForSkipTransition()
                            await Task.yield()
                            guard !Task.isCancelled, currentRoute.id == routeID else { return }
                            _ = await playerModel.seek(to: prev, exact: true)
                            guard !Task.isCancelled, currentRoute.id == routeID else { return }
                            model.showToast("已撤回跳过")
                        }
                    },
                    onContextualSkipDismiss: {
                        skipCoordinator.dismissActivePrompt()
                    },
                    enhanceSession: enhanceSession,
                    displayCriteriaRevision: displayCriteriaRevision,
                    enhancePreset: enhanceStore.preset,
                    enhanceDebandStrength: enhanceStore.debandStrength,
                    enhanceColorStyle: enhanceStore.colorStyle,
                    enhanceSDRToHDR: enhanceStore.sdrToHDR,
                    enhanceHDRStrength: enhanceStore.hdrStrength,
                    enhanceHDRDynamicMetadata: enhanceStore.hdrDynamicMetadataEnabled,
                    enhanceAntiRinging: enhanceStore.antiRingingEnabled,
                    enhanceChromaMode: enhanceStore.chromaMode,
                    enhanceAutoCropLetterbox: enhanceStore.autoCropLetterbox,
                    videoOutputLeadSeconds: playerModel.audioVideoLeadSeconds,
                    enhanceHoldingOriginal: enhanceStore.isHoldingOriginal,
                    onEnhanceNotice: { notice in
                        model.showToast(notice)
                    },
                    onSoftSubtitleChanged: { text in
                        softSubtitleText = text
                    },
                    onNext: model.nextDirectEpisode(after: currentRoute).map { next in
                        { playNext(next) }
                    },
                    episodeInfo: episodeInfoSnapshot,
                    infoChaptersData: makeInfoChaptersData(),
                    infoEpisodesData: makeInfoEpisodesData(),
                    infoAIGuideData: makeInfoAIGuideData(),
                    onRestart: { playerModel.replay() },
                    videoGravity: pictureFill ? .resizeAspectFill : .resizeAspect,
                    matchContentFrameRate: model.playbackPreferences.matchContentFrameRate,
                    matchDynamicRangeHDROnly: model.playbackPreferences.matchDynamicRangeHDROnly,
                    onHoldFastForwardChanged: handleHoldFastForward,
                    transportMenuBuilder: { makeTransportMenuItems() },
                    transportMenuSignature: transportMenuSignature,
                    sourceMenu: makePlayerSourceMenuForPlayer(),
                    sourceMenuSignature: playerSourceMenuSignature,
                    onSourceMenuDismissed: handlePlayerSourceMenuDismissed,
                    danmakuOverlay: danmakuOverlayConfiguration
                )
                .ignoresSafeArea()

                titleScrim
                    .opacity(transportChromeVisible ? 0 : 1)
                    .animation(nil, value: transportChromeVisible)
                titleCardOverlay
                    .opacity(transportChromeVisible ? 0 : 1)
                    .animation(nil, value: transportChromeVisible)
                if let cue = activeWatchAlongCue,
                   model.ai.watchAlongBubblesEnabled,
                   !transportChromeVisible,
                   playerModel.hasPresentedVideo,
                   playerModel.phase == .playing {
                    VStack {
                        Spacer()
                        HStack {
                            TVPlayerWatchAlongBubble(
                                personaName: model.ai.activePersona.name,
                                text: cue.text
                            )
                            Spacer()
                        }
                        .padding(.leading, 64)
                        .padding(.bottom, 64)
                    }
                    .allowsHitTesting(false)
                    .transition(reduceMotion ? .identity : .opacity)
                }
                if let subText = softSubtitleText, !subText.isEmpty, playerModel.hasPresentedVideo {
                    VStack {
                        Spacer(minLength: 0)
                        Text(subText)
                            .font(.system(size: 38, weight: .semibold, design: .rounded))
                            .multilineTextAlignment(.center)
                            .foregroundStyle(.white)
                            .shadow(color: .black.opacity(0.92), radius: 3, x: 0, y: 1.5)
                            .shadow(color: .black.opacity(0.6), radius: 8, x: 0, y: 2)
                            .padding(.horizontal, 24)
                            .padding(.vertical, 10)
                            .background(Color.black.opacity(0.46), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .padding(.horizontal, 96)
                            .padding(.bottom, transportChromeVisible ? 168 : 64)
                    }
                    .allowsHitTesting(false)
                    .accessibilityIdentifier("tv-player-soft-subtitle-overlay")
                }
                if showsPlaybackInfo, transportChromeVisible, playerModel.hasPresentedVideo,
                   playerModel.phase != .failed, !showingFailureRecovery, !debugFailure {
                    TVPlayerPlaybackInfoHUD(
                        model: model,
                        playerModel: playerModel,
                        audioCoordinator: audioCoordinator,
                        sourceName: sourceName,
                        danmakuStatus: danmakuStatus,
                        enhanceStore: enhanceStore
                    )
                    .padding(.horizontal, 56)
                    .padding(.top, 44)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .allowsHitTesting(false)
                    .transition(reduceMotion ? .identity : .opacity)
                }
                testStateOverlay
                TVSkipClockObserver(
                    clock: playerModel.clock,
                    phase: playerModel.phase,
                    hasPresentedVideo: playerModel.hasPresentedVideo,
                    route: currentRoute,
                    nextEpisode: model.nextDirectEpisode(after: currentRoute),
                    skipCoordinator: skipCoordinator,
                    preferences: model.effectivePlaybackPreferences(for: currentRoute.subjectID),
                    onMenuContextTick: { position, total in
                        updateSkipOutroMenuBucket(currentTime: position, totalDuration: total)
                    },
                    onAutoAction: handleTVSkipAutoAction
                )
                .allowsHitTesting(false)
                .accessibilityHidden(true)

                // Isolate the 4 Hz clock from the player body: observing currentTime here
                // would rebuild the AVKit representable (and fight UIMenu scrolling).
                PlayerSourceAuditClock(
                    clock: playerModel.clock,
                    episodeKey: "\(route.id.uuidString)|\(episode?.id ?? "")",
                    networkAllowed: { sourceAuditNetworkAllowed },
                    onSync: { [model, subject, episode] allowed in
                        model.syncSourceAuditNetworkAccess(
                            allowed: allowed,
                            subject: subject,
                            episode: episode
                        )
                    }
                )

                DokiPlaybackWaitTransitionStage(
                    isShowing: playerModel.phase == .preparing && !playerModel.hasPresentedVideo && !isTransitioningSourceSwitch,
                    allowsPrismLeave: playerModel.hasPresentedVideo
                ) {
                    preparingOverlay
                }

                if sourceSwitchFeedback.titleText != nil || model.toast != nil || isHoldFastForwarding || playerModel.silentStallNeedsBackupSwitch {
                    VStack(spacing: 10) {
                        if let switchTitle = sourceSwitchFeedback.titleText {
                            sourceSwitchHUDCard(title: switchTitle)
                        }
                        if playerModel.silentStallNeedsBackupSwitch {
                            HStack(spacing: 12) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .foregroundStyle(.orange)
                                Text("当前线路画面疑似卡死，可换备用源继续")
                                    .font(.system(size: 18, weight: .semibold))
                                    .foregroundStyle(.white)
                                Button("换备用源") {
                                    playerModel.dismissSilentStallBackupBanner()
                                    autoSwitchAfterFailure(manualTrigger: true)
                                }
                                .buttonStyle(.borderedProminent)
                                Button("忽略") {
                                    playerModel.dismissSilentStallBackupBanner()
                                }
                                .buttonStyle(.bordered)
                            }
                            .padding(.horizontal, 18)
                            .padding(.vertical, 10)
                            .background(Color.black.opacity(0.82), in: Capsule())
                        }
                        if let toast = model.toast {
                            ToastBanner(message: toast.message)
                                .transition(.opacity)
                        }
                        if isHoldFastForwarding {
                            let clampedHoldSpeed = min(max(model.playbackPreferences.holdFastForwardSpeed, 1.5), 2.0)
                            HStack(spacing: 8) {
                                Image(systemName: "forward.fill")
                                Text("\(clampedHoldSpeed.formatted(.number.precision(.fractionLength(0...2))))× 快进中")
                            }
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 20)
                            .padding(.vertical, 10)
                            .background {
                                if reduceTransparency {
                                    Capsule().fill(Color.black.opacity(0.88))
                                } else {
                                    Capsule().fill(.ultraThinMaterial)
                                }
                            }
                            .accessibilityIdentifier("player-hold-fast-forward")
                        }
                        Spacer()
                    }
                    .padding(.top, 44)
                    .transition(reduceMotion ? .identity : .opacity)
                    .allowsHitTesting(false)
                }

                if playerModel.phase == .ended, let remaining = autoNextRemainingSeconds,
                   let next = model.nextAutoPlayEpisode(after: currentRoute) {
                    VStack {
                        Spacer()
                        HStack(spacing: 18) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("即将自动播放下一集（\(remaining) s）")
                                    .font(.system(size: 22, weight: .semibold))
                                    .foregroundStyle(.white)
                                Text("第 \(next.number) 话 · \(next.title)")
                                    .font(.system(size: 16))
                                    .foregroundStyle(.white.opacity(0.75))
                                    .lineLimit(1)
                            }
                            Button("立即播放") {
                                cancelAutoNextCountdown()
                                playNext(next)
                            }
                            .buttonStyle(.borderedProminent)
                            .focused($overlayFocus, equals: "player-autonext-now")
                            Button("取消") {
                                cancelAutoNextCountdown()
                            }
                            .buttonStyle(.bordered)
                        }
                        .padding(.horizontal, 28)
                        .padding(.vertical, 18)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                        .padding(.bottom, 64)
                    }
                    .defaultFocus($overlayFocus, "player-autonext-now", priority: .userInitiated)
                    .onAppear { overlayFocus = "player-autonext-now" }
                }

                if let preparingEpisodeTitle {
                    nextEpisodeStatus(preparingEpisodeTitle)
                }

                if (playerModel.phase == .failed || debugFailure) && !showingFailureRecovery && recoveryTask == nil && retryTask == nil {
                    failureOverlay
                }

                if showingFailureRecovery, playerModel.phase == .failed {
                    recoveryHint
                }

                if playerModel.phase == .ended, autoNextRemainingSeconds == nil {
                    endedOverlay
                }

                if isToolbarHiddenByBack && !showingFailureRecovery && !debugFailure {
                    Button(action: wakeControlsAfterBackDismiss) {
                        Color.clear.frame(width: 2, height: 2)
                    }
                    .buttonStyle(InvisiblePlayerWakeButtonStyle())
                    .focusEffectDisabled(true)
                    .focused($hiddenToolbarWakeFocused)
                    .onMoveCommand { _ in
                        wakeControlsAfterBackDismiss()
                    }
                    .onPlayPauseCommand {
                        wakeControlsAfterBackDismiss()
                        if playerModel.phase == .paused {
                            playerModel.play()
                        } else {
                            playerModel.pause()
                        }
                    }
                    .onAppear {
                        hiddenToolbarWakeFocused = true
                    }
                    .accessibilityHidden(true)
                }

            } else {
                missingMedia
            }
        }
        .onAppear {
            defer { syncPlaybackIdleTimer() }
            enhanceSession.onDisplayCriteriaChanged = {
                displayCriteriaRevision &+= 1
            }
            enhanceSession.onVideoFrameStalled = {
                playerModel.reportExternalVideoFrameStall()
            }
            // Re-apply any criteria that were already ready before the callback
            // was attached (the session may have produced its first frame during
            // the representable's first update).
            displayCriteriaRevision &+= 1
            wireAudioSessionCoordinator()
            audioCoordinator.start()
            playerModel.setSceneActive(scenePhase == .active)
            // A system sheet can make the cover content disappear momentarily.
            // In that case the player was stopped onDisappear and must resume
            // from the last known position instead of showing a dead frame.
            guard !didLoad || playerModel.phase == .cancelled else { return }
            didLoad = true
#if DEBUG
            if let subject, let episode { model.seedSourceAuditPreview(subject: subject, episode: episode) }
#endif
            titleVisible = true
            loadMedia(route: currentRoute)
        }
        .onChange(of: enhanceStore.runtimeDecision.statusSummary) { _, _ in
            enhanceMenuRevision &+= 1
        }
        .task(id: currentRoute.subjectID) {
            if model.subject(id: currentRoute.subjectID) == nil || model.episode(id: currentRoute.episodeID) == nil {
                await model.refreshSubjectMetadata(currentRoute.subjectID)
            }
        }
        .task(id: [currentRoute.subjectID, model.wideArtworkTriggerKey(for: currentRoute.subjectID)]) {
            await model.prepareWideArtwork(currentRoute.subjectID)
        }
        .task(id: "\(currentRoute.episodeID)|\(model.danmakuPreferences.enabled)|\(model.danmakuPreferences.textConversion.rawValue)|\(model.catalogSubjects[currentRoute.subjectID] != nil)") {
            // Keyed by episode, not route: switching the media line for the
            // same episode must not refetch danmaku or reset the timeline.
            if let episode {
                await model.loadRealDanmaku(episode)
                refreshTVSkipPlan()
            }
        }
        .task(id: "\(currentRoute.id.uuidString)|\(Int(PlayerSkipTiming.effectiveEpisodeDuration(playerDuration: playerModel.duration, routeDuration: currentRoute.durationSeconds)))") {
            prepareTVSkipPlan()
        }
        .onChange(of: model.danmakuRevision) { _, _ in
            refreshTVSkipPlan()
        }
        .onChange(of: model.subjectTrackPreferences[currentRoute.subjectID]) { _, _ in
            refreshTVSkipPlan()
        }
        .onChange(of: model.playbackPreferences) { _, _ in
            refreshTVSkipPlan()
        }
        .alert("无法接上当前进度", isPresented: $showSourceRestart, presenting: pendingSourceRestart) { request in
            Button("继续看原线路", role: .cancel) {
                model.directPlaybackOrigins[request.route.id] = nil
                pendingSourceRestart = nil
            }
            Button("从头播放") {
                pendingSourceRestart = nil
                guard currentRoute.id == request.originalRouteID else {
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
        .task(id: "\(model.ai.watchAlongBubblesEnabled)|\(episode?.id ?? "")|\(model.ai.activePersona.id)") {
            watchAlongDismissTask?.cancel()
            watchAlongDismissTask = nil
            activeWatchAlongCue = nil
            guard model.ai.watchAlongBubblesEnabled,
                  model.ai.isActiveProviderReady,
                  let subject,
                  let ep = episode else {
                return
            }
            if watchAlongEpisodeID != ep.id {
                watchAlongEpisodeID = ep.id
                shownWatchAlongCueIDs.removeAll()
            }
            await model.ai.prepareWatchAlongCues(
                subjectTitle: subject.title,
                episodeID: ep.id,
                episodeLabel: model.episodeShortLabel(for: ep, in: subject),
                episodeTitle: ep.title,
                episodeSynopsis: ep.synopsis
            )
            while !Task.isCancelled && model.ai.watchAlongBubblesEnabled {
                evaluateWatchAlongCueIfNeeded()
                try? await Task.sleep(for: .seconds(2))
            }
        }
        .onDisappear {
            watchAlongDismissTask?.cancel()
            watchAlongDismissTask = nil
            activeWatchAlongCue = nil
            idleTimer.release()
            enhanceSession.onDisplayCriteriaChanged = nil
            enhanceSession.onVideoFrameStalled = nil
            handleHoldFastForward(false)
            cancelTVSourceResolveTask()
            showsPlaybackDiagnostics = false
            playerModel.cancelSourceReplacement()
            isTransitioningSourceSwitch = false
            pendingSwitchSuccess = nil
            sourceSwitchFeedback.reset()
            retryTask?.cancel()
            retryTask = nil
            recoveryTask?.cancel()
            recoveryTask = nil
            titleHideTask?.cancel()
            episodePreparationTask?.cancel()
            episodePreparationGeneration = UUID()
            if let episode {
                model.playerDanmakuEnableRequests.remove(episode.id)
                model.danmakuRequests[episode.id] = nil
                model.danmakuLoading.remove(episode.id)
            }
            playerModel.stop()
            audioCoordinator.stop()
            skipActionDispatcher.reset()
            skipCoordinator.reset()
            model.flushSourceHealth()
            model.stopSourceAudit()
        }
        .onChange(of: scenePhase) { _, phase in
            playerModel.setSceneActive(phase == .active)
            model.sourceAuditMayUseNetwork = sourceAuditNetworkAllowed
            syncPlaybackIdleTimer(isSceneActive: phase == .active)
            if phase == .active {
                audioCoordinator.requestActivateSession(reason: "scene-active")
            } else {
                playerModel.checkpointNow(force: true, reason: .periodic)
                model.flushSourceHealth()
            }
        }
        .onChange(of: playerModel.playWhenReady) { _, _ in
            syncPlaybackIdleTimer()
        }
        .onChange(of: playerModel.isExternalPlaybackActive) { _, _ in
            syncPlaybackIdleTimer()
        }
        .onChange(of: playerModel.hasPresentedVideo) { _, ready in
            model.syncSourceAuditNetworkAccess(
                allowed: sourceAuditNetworkAllowed,
                subject: subject,
                episode: episode,
                startIfEligible: ready
            )
            if ready {
                applyTVNavigationMarkers()
            }
            if ready {
                isTransitioningSourceSwitch = false
                if let pending = pendingSwitchSuccess {
                    pendingSwitchSuccess = nil
                    sourceSwitchFeedback.markSucceeded(sourceName: pending.sourceName, token: pending.token, resumeSeconds: playerModel.playbackPosition)
                }
            }
        }
        .onChange(of: currentRoute.id) { _, _ in
            if !model.sourceAuditMatchesEpisode(currentRoute.episodeID) {
                model.stopSourceAudit()
            }
            cancelTVSourceResolveTask()
            skipOutroMenuBucket = ""
            showingFailureRecovery = false
            retryTask?.cancel()
            retryError = nil
            episodePreparationTask?.cancel()
            episodePreparationGeneration = UUID()
            preparingEpisodeTitle = nil
            playerSourceMenu.reset()
            pendingResetSourceMenuOnDismiss = false
            showsSourceKeywordSheet = false
            sourceKeywordCompletion = nil
            toolbarRevision &+= 1
            showTitleTemporarily()
        }
        .onChange(of: playerModel.phase) { _, phase in
            syncPlaybackIdleTimer()
            if phase != .playing {
                handleHoldFastForward(false)
            }
            updateTitleVisibility(for: phase)
            model.syncSourceAuditNetworkAccess(
                allowed: sourceAuditNetworkAllowed,
                subject: subject,
                episode: episode
            )
            if phase == .failed || phase == .cancelled || phase == .ended {
                isTransitioningSourceSwitch = false
                if let pending = pendingSwitchSuccess {
                    pendingSwitchSuccess = nil
                    sourceSwitchFeedback.cancel(token: pending.token)
                }
            }
            if phase == .failed {
                showingFailureRecovery = false
                overlayFocus = "player-retry"
                let environmentFailure = playerModel.failure.map { AppModel.isEnvironmentPlaybackFailure($0.message) } ?? false
                if currentRoute.isRealSourcePreview, !environmentFailure {
                    if !refreshedOnce {
                        retrySameLine()
                    } else if (model.directPlaybackOrigins[currentRoute.id]?.recoveryCount ?? 0) < 2 {
                        autoSwitchAfterFailure()
                    } else if let subject, let episode {
                        model.ensureSourceAuditStarted(subject: subject, episode: episode, allowNetwork: true, prioritize: true)
                    }
                } else if currentRoute.isRealSourcePreview, let subject, let episode {
                    model.ensureSourceAuditStarted(subject: subject, episode: episode, allowNetwork: true, prioritize: true)
                }
            } else if phase != .ended {
                cancelAutoNextCountdown()
                if overlayFocus == "player-retry" || overlayFocus == "player-replay" {
                    overlayFocus = nil
                }
            }
        }
        .interactiveDismissDisabled(true)
        .onExitCommand {
            handleExitCommand()
        }
        .sheet(item: $activeDanmakuSheet) { sheet in
            let sourceID = currentRoute.isRealSourcePreview ? currentRoute.sourceID : nil
            switch sheet {
            case .keywordSearch:
                if let episode {
                    PlayerDanmakuKeywordSearchSheet(
                        model: model,
                        episode: episode,
                        initialKeyword: subject?.title ?? ""
                    ) {
                        danmakuMenuRevision &+= 1
                    }
                }
            case .blockKeyword:
                PlayerDanmakuBlockKeywordSheet(model: model) {
                    danmakuMenuRevision &+= 1
                }
            case .customOffset:
                PlayerDanmakuCustomOffsetSheet(
                    currentOffset: model.danmakuOffset(forSourceID: sourceID)
                ) { value in
                    if let sourceID {
                        model.setDanmakuOffset(value, forSourceID: sourceID)
                    } else {
                        model.danmakuPreferences.offsetSeconds = value
                    }
                    danmakuMenuRevision &+= 1
                }
            }
        }
        .sheet(isPresented: $showsSourceKeywordSheet, onDismiss: {
            sourceKeywordCompletion = nil
        }) {
            PlayerSourceKeywordSheet(initialKeyword: sourceKeywordDraft) { value in
                sourceKeywordCompletion?(value)
                sourceKeywordCompletion = nil
                showsSourceKeywordSheet = false
            }
        }
        .sheet(isPresented: $showsPlaybackDiagnostics) {
            TVPlayerDiagnosticsSheet(
                playerModel: playerModel,
                audioCoordinator: audioCoordinator,
                displayTitle: displayTitle,
                episodeLine: episodeLine,
                sourceName: sourceName,
                danmakuStatus: danmakuStatus,
                enhanceSummary: enhanceStore.runtimeDecision.statusSummary,
                transportSummary: transportSummaryText,
                onRefreshAudio: { refreshAudioManually() }
            )
        }
    }

    private var playbackDanmakuPreferences: DanmakuPreferences {
        var preferences = model.danmakuPreferences
        if currentRoute.isRealSourcePreview {
            preferences.offsetSeconds = model.danmakuOffset(forSourceID: currentRoute.sourceID)
        }
        return preferences
    }

    // MARK: - Native Transport Bar Menus (映匣-style)

    private var transportSummaryText: String {
        if playerModel.usingProxy {
            if playerModel.proxyAdsRemoved > 0 {
                return "本地代理 · 已过滤 \(playerModel.proxyAdsRemoved) 段广告"
            }
            return "本地代理 · \(model.playbackPreferences.hlsAdFilteringMode.title)"
        }
        return "原生直连"
    }

    private func makeInfoEpisodesData() -> TVPlayerEpisodesPanelData? {
        guard let subject else { return nil }
        let episodes = model.episodes(for: subject)
        guard !episodes.isEmpty else { return nil }
        return TVPlayerEpisodesPanelData(
            model: model,
            subject: subject,
            episodes: episodes,
            currentEpisodeID: currentRoute.episodeID,
            previousEpisode: previousEpisode(in: episodes),
            nextEpisode: model.nextDirectEpisode(after: currentRoute),
            onSelectEpisode: { selectEpisodeFromRail($0) }
        )
    }

    private func makeInfoAIGuideData() -> TVPlayerAIGuidePanelData? {
        guard model.ai.isActiveProviderReady,
              let subject,
              let ep = episode else { return nil }
        let episodes = model.episodes(for: subject)
        return TVPlayerAIGuidePanelData(
            model: model,
            subject: subject,
            episode: ep,
            allEpisodes: episodes,
            episodeLabel: model.episodeShortLabel(for: ep, in: subject),
            currentTimeSecondsProvider: { Int(playerModel.clock.currentTime) }
        )
    }

    private func evaluateWatchAlongCueIfNeeded() {
        guard model.ai.watchAlongBubblesEnabled,
              playerModel.phase == .playing,
              !transportChromeVisible,
              playerModel.failure == nil,
              playerModel.clock.duration > 30,
              let ep = episode else { return }
        let cues = model.ai.watchAlongCues(for: ep.id)
        guard !cues.isEmpty else { return }
        let progress = playerModel.clock.currentTime / max(1, playerModel.clock.duration)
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

    private var skipPlanSignature: String {
        let plan = skipCoordinator.plan
        let segments = plan.segments
            .map { "\($0.kind.title):\($0.startTime):\($0.endTime):\($0.source.title)" }
            .joined(separator: ",")
        return "\(segments)|\(plan.hasPostCreditsScene)|\(plan.postCreditsStartTime ?? -1)|\(plan.sourceSummary)|\(plan.appliedUserOffsetSeconds)"
    }

    /// Only menu-visible state is included so 4 Hz playback ticks never rebuild
    /// the AVKit transport-bar menus.
    private var transportMenuSignature: String {
        let sourceID = currentRoute.isRealSourcePreview ? currentRoute.sourceID : ""
        let dm = model.danmakuPreferences
        let decision = enhanceStore.runtimeDecision
        let subjectEpisodeCount = subject.map { model.episodes(for: $0).count } ?? 0
        return [
            currentRoute.id.uuidString,
            sourceID,
            episode?.id ?? "",
            "\(toolbarRevision)",
            "\(danmakuMenuRevision)",
            "\(enhanceMenuRevision)",
            "\(skipMenuRevision)",
            "\(playbackSpeed)",
            "\(pictureFill)",
            "\(showsPlaybackInfo)",
            "\(sourceSwitchFeedback.revision)",
            "\(model.sourceQualityRevision)",
            model.sourceAuditKey ?? "",
            model.sourceAuditProgress,
            model.sourceAuditRunning ? "1" : "0",
            skipPlanSignature,
            skipOutroMenuBucket,
            "\(model.danmakuRevision)",
            "\(dm.enabled)-\(dm.fontScale)-\(dm.opacity)-\(dm.density.rawValue)-\(dm.area.rawValue)-\(dm.offsetSeconds)-\(dm.speedScale)-\(dm.strokeWidth)-\(dm.fontWeight.rawValue)-\(dm.textConversion.rawValue)-\(dm.showsColor)-\(dm.showsScroll)-\(dm.showsTop)-\(dm.showsBottom)-\(dm.avoidsSubtitleArea)-\(dm.blockedKeywords.count)-\(dm.matchingPreset?.rawValue ?? "")",
            "\(enhanceStore.preset.rawValue)-\(enhanceStore.sdrToHDR)-\(enhanceStore.hdrStrength.rawValue)-\(enhanceStore.hdrDynamicMetadataEnabled)-\(enhanceStore.colorStyle.rawValue)-\(enhanceStore.debandStrength.rawValue)-\(enhanceStore.antiRingingEnabled)-\(enhanceStore.autoCropLetterbox)-\(enhanceStore.autoThermalProtection)-\(enhanceStore.isHoldingOriginal)-\(enhanceStore.hasSavedProfile(for: currentRoute.subjectID))-\(decision.statusSummary)",
            "\(audioStore.mode.rawValue)-\(audioStore.gain)-\(audioStore.syncOffsetMs)-\(audioStore.spatialization.rawValue)-\(audioStore.autoLoudnessNormalization)-\(audioStore.protectMultichannelPassthrough)-\(playerModel.audioTapBypassedForSpatialProtection)",
            playerModel.abLoop.badgeText ?? "",
            playerModel.sleepTimer.option.id,
            "\(subjectEpisodeCount)",
            model.nextDirectEpisode(after: currentRoute)?.id ?? "",
            sourceName,
        ].joined(separator: "|")
    }

    private func updateSkipOutroMenuBucket(currentTime: Double, totalDuration: Double) {
        let bucket: String
        if let outro = skipCoordinator.plan.outroSegment {
            let inWindow = currentTime >= max(0, outro.startTime - 15) && currentTime < outro.endTime - 2
            if inWindow {
                if let target = skipCoordinator.plan.postCreditsTarget(for: outro, episodeDuration: totalDuration) {
                    bucket = "postcredits-\(Int(target.rounded()))"
                } else {
                    bucket = model.nextDirectEpisode(after: currentRoute) != nil ? "next" : "end"
                }
            } else {
                bucket = "default"
            }
        } else {
            bucket = ""
        }
        if skipOutroMenuBucket != bucket { skipOutroMenuBucket = bucket }
    }

    private func makePlayerSourceMenuForPlayer() -> UIMenu? {
        guard let subject, let episode else { return nil }
        let currentSourceID = currentRoute.isRealSourcePreview ? currentRoute.sourceID : ""
        let switchingTarget: (ruleID: String, sourceID: String?, sourceName: String)? = {
            guard sourceSwitchFeedback.isInProgress, let name = sourceSwitchFeedback.activeSourceName else { return nil }
            return (
                ruleID: sourceSwitchFeedback.activeTargetRuleID ?? "",
                sourceID: sourceSwitchFeedback.activeTargetSourceID,
                sourceName: name
            )
        }()
        let sources = playerSourceMenu.menu(
            model: model,
            subject: subject,
            episode: episode,
            currentSourceID: currentSourceID,
            keepsMenuPresented: true,
            keepsMenuPresentedOnResolve: false,
            switchingTarget: switchingTarget,
            onManualSelection: {
                model.sourceAuditMayUseNetwork = true
                model.sourceAuditPriorityRequested = true
            },
            onRequestKeywordEdit: { initial, completion in
                sourceKeywordDraft = initial
                sourceKeywordCompletion = completion
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                    showsSourceKeywordSheet = true
                }
            },
            isCurrentPlaybackActive: {
                playerModel.hasPresentedVideo && playerModel.phase != .failed && !debugFailure
            },
            onCancelSwitch: {
                cancelTVSourceSwitch()
            },
            onSelectLine: { rule, work, item, confirmedEpisodes, continuePosition in
                pendingResetSourceMenuOnDismiss = true
                startTVSourceSwitch(
                    rule: rule,
                    subject: subject,
                    episode: episode,
                    work: work,
                    item: item,
                    confirmedEpisodes: confirmedEpisodes,
                    continuePosition: continuePosition
                )
            },
            onResolved: { route in
                pendingResetSourceMenuOnDismiss = true
                loadMedia(route: route, startAt: route.startAtSeconds)
            }
        )
        let retryAction = UIAction(
            title: "重新查找",
            image: UIImage(systemName: "arrow.clockwise"),
            identifier: .init("doki.tv.source.retry")
        ) { _ in
            playerSourceMenu.reset()
            model.pauseSourceAudit()
            model.sourceAuditMayUseNetwork = true
            model.sourceAuditPriorityRequested = true
            model.startSourceAudit(subject: subject, episode: episode, force: true, prioritize: true)
            model.showToast("正在重新检测本集片源…")
            toolbarRevision &+= 1
        }
        var children: [UIMenuElement] = [retryAction]
        children.append(contentsOf: sources.children)
        return UIMenu(
            title: "",
            identifier: .init("doki.tv.source.root"),
            children: children
        )
    }

    private var playerSourceMenuSignature: String {
        [
            currentRoute.id.uuidString,
            episode?.id ?? "",
            currentRoute.isRealSourcePreview ? currentRoute.sourceID : "",
            "\(playerSourceMenu.revision)",
            "\(playerSourceMenu.statusRevision)",
            "\(sourceSwitchFeedback.revision)",
            sourceSwitchFeedback.isInProgress ? "1" : "0",
            sourceSwitchFeedback.activeTargetRuleID ?? "",
            sourceSwitchFeedback.activeTargetSourceID ?? "",
            sourceSwitchFeedback.activeSourceName ?? "",
            "\(model.sourceQualityRevision)",
            model.sourceAuditKey ?? "",
            model.sourceAuditProgress,
            model.sourceAuditRunning ? "1" : "0",
            model.sourceRulesSignature,
            model.sourceBindings[episode?.id ?? ""]?.ruleID ?? "",
            sourceName,
            showsSourceKeywordSheet ? "1" : "0"
        ].joined(separator: "|")
    }

    private func handlePlayerSourceMenuDismissed() {
        if pendingResetSourceMenuOnDismiss {
            pendingResetSourceMenuOnDismiss = false
            playerSourceMenu.reset()
        } else {
            playerSourceMenu.cancelResolveIfNeeded()
        }
        let keepPriority = playerModel.phase == .failed && !sourceSwitchFeedback.isInProgress
        if keepPriority, let subject, let episode {
            model.ensureSourceAuditStarted(subject: subject, episode: episode, allowNetwork: true, prioritize: true)
        } else {
            model.releaseSourceAuditPriority(
                networkAllowed: sourceSwitchFeedback.isInProgress ? false : sourceAuditNetworkAllowed,
                subject: subject,
                episode: episode
            )
        }
    }

    private func makeInfoChaptersData() -> TVPlayerChaptersPanelData? {
        let segments = skipCoordinator.plan.seekBarSegments
        guard !segments.isEmpty else { return nil }
        return TVPlayerChaptersPanelData(
            items: segments.map {
                TVPlayerChapterItem(
                    id: $0.id,
                    title: $0.kind.title,
                    startTime: $0.startTime,
                    endTime: $0.endTime
                )
            },
            onSelect: { startTime in
                Task { @MainActor in
                    _ = await playerModel.seek(to: startTime, exact: true)
                }
            }
        )
    }

    private func startTVSourceSwitch(
        rule: OnlineSourceRule,
        subject: Subject,
        episode: Episode,
        work: OnlineSourceSubject,
        item: OnlineSourceEpisode,
        confirmedEpisodes: [OnlineSourceEpisode],
        continuePosition: Bool = true
    ) {
        guard !sourceSwitchFeedback.isInProgress else { return }
        sourceResolveTask?.cancel()
        retryTask?.cancel()
        retryTask = nil
        recoveryTask?.cancel()
        recoveryTask = nil
        playerModel.cancelSourceReplacement()
        isTransitioningSourceSwitch = false
        pendingSwitchSuccess = nil
        showingFailureRecovery = false
        model.pauseSourceAudit()

        let token = sourceSwitchFeedback.beginResolving(
            sourceName: rule.name,
            ruleID: rule.id,
            sourceID: item.id
        )
        toolbarRevision &+= 1
        let context = model.sourceMatchContext(for: subject, episode: episode)
        let verdict = SourceTitleMatcher(context: context).identify(work.name, aliases: work.aliases ?? [])
        let matchesEpisode = SourceEpisodeMapper().map(confirmedEpisodes, context: context, verdict: verdict)
            .exact.contains { $0.episode == item }
        let switchStart: SourceSwitchStart = !continuePosition
            ? .restart
            : (matchesEpisode ? .resume : .confirmRestart)
        let routeID = currentRoute.id
        let confirmed = confirmedEpisodes

        sourceResolveTask = Task { @MainActor in
            do {
                try Task.checkCancellation()
                let selection = DirectSourceSelection(
                    subject: subject,
                    episode: episode,
                    startAt: 0,
                    autoStart: false
                )
                var route = try await model.resolveInlineSource(
                    selection: selection,
                    rule: rule,
                    startAt: 0,
                    subject: work,
                    sourceEpisode: item,
                    confirmedEpisodes: confirmed,
                    deferSelection: true
                )
                try Task.checkCancellation()
                guard currentRoute.id == routeID,
                      sourceSwitchFeedback.isCurrentTokenValid(token) else { return }
                route.sourceSwitchStart = switchStart
                sourceResolveTask = nil
                loadMedia(route: route, startAt: route.startAtSeconds)
            } catch is CancellationError {
                return
            } catch {
                guard sourceSwitchFeedback.isCurrentTokenValid(token) else { return }
                sourceResolveTask = nil
                let detail = (error as? any LocalizedError)?.errorDescription ?? ""
                let message = EpisodeSourceStatus.mediaFailed.userMessage(detail: detail)
                sourceSwitchFeedback.markFailed(sourceName: rule.name, message: message)
                model.syncSourceAuditNetworkAccess(
                    allowed: sourceAuditNetworkAllowed,
                    subject: subject,
                    episode: episode
                )
                toolbarRevision &+= 1
            }
        }
    }

    private func cancelTVSourceResolveTask() {
        sourceResolveTask?.cancel()
        sourceResolveTask = nil
    }

    private func cancelTVSourceSwitch() {
        cancelTVSourceResolveTask()
        retryTask?.cancel()
        retryTask = nil
        recoveryTask?.cancel()
        recoveryTask = nil
        playerModel.cancelSourceReplacement()
        isTransitioningSourceSwitch = false
        pendingSwitchSuccess = nil
        sourceSwitchFeedback.reset()
        model.syncSourceAuditNetworkAccess(
            allowed: sourceAuditNetworkAllowed,
            subject: subject,
            episode: episode
        )
        toolbarRevision &+= 1
    }

    private func openManualTVSourceSelection(subject: Subject, episode: Episode) {
        let resume = playerModel.playbackPosition > 0 ? playerModel.playbackPosition : currentRoute.startAtSeconds
        cancelTVSourceResolveTask()
        model.pendingSourceSelection = DirectSourceSelection(
            subject: subject,
            episode: episode,
            startAt: resume > 0 ? resume : nil,
            autoStart: false
        )
        sourceSwitchFeedback.reset()
        close()
    }

    private func makeDanmakuMenu(episode: Episode?) -> UIMenu {
        let sourceID = currentRoute.isRealSourcePreview ? currentRoute.sourceID : nil
        let offset = sourceID.map { model.danmakuOffset(forSourceID: $0) } ?? model.danmakuPreferences.offsetSeconds
        let menu = PlayerDanmakuMenu(
            model: model,
            episode: episode,
            offsetSeconds: offset,
            setOffset: { value in
                if let sourceID {
                    model.setDanmakuOffset(value, forSourceID: sourceID)
                } else {
                    model.danmakuPreferences.offsetSeconds = value
                }
            },
            onRefresh: {
                guard let episode else { return }
                danmakuMenuRevision &+= 1
                Task { @MainActor in
                    if model.isDanmakuMapped(episode) {
                        await model.loadRealDanmaku(episode)
                    } else {
                        await model.searchRealDanmaku(episode, autoConfirm: true)
                    }
                    danmakuMenuRevision &+= 1
                }
            },
            onSearchCandidates: {
                guard let episode else { return }
                danmakuMenuRevision &+= 1
                Task { @MainActor in
                    await model.searchRealDanmaku(episode, autoConfirm: false)
                    danmakuMenuRevision &+= 1
                }
            },
            onChanged: { danmakuMenuRevision &+= 1 },
            videoDuration: playerModel.duration > 0 ? playerModel.duration : currentRoute.durationSeconds,
            onKeywordSearch: { activeDanmakuSheet = .keywordSearch },
            onAddBlockedKeyword: { activeDanmakuSheet = .blockKeyword },
            onCustomOffset: { activeDanmakuSheet = .customOffset },
            keepsMenuPresented: false
        )
        let title = episode == nil ? "弹幕 · 关" : "弹幕 · \(menu.shortStatusTitle)"
        return menu.make(title: title)
    }

    private func makeTransportMenuItems() -> [UIMenuElement] {
        var items: [UIMenuElement] = []

        let episodes = subject.map { model.episodes(for: $0) } ?? []
        items.append(TVPlayerSettingsMenus.episodesMenu(
            episodes: episodes,
            currentEpisodeID: currentRoute.episodeID,
            titleFor: { item in
                let display = subject.map { model.displayEpisodeTitle(for: item, subjectID: $0.id) } ?? item.title
                return EpisodeDisplayFormatter.fullLine(for: item, displayTitle: display)
            },
            onSelect: { selectEpisodeFromRail($0) }
        ))

        let nextEpisode = model.nextDirectEpisode(after: currentRoute)
        items.append(TVPlayerSettingsMenus.nextEpisodeAction(next: nextEpisode) {
            if let nextEpisode { playNext(nextEpisode) }
        })

        if let subject, let episode {
            let badgeName = sourceName.trimmingCharacters(in: .whitespacesAndNewlines)
            let title = badgeName.isEmpty ? "换源" : "换源 · \(badgeName)"
            let bridge = transportChromeBridge
            items.append(UIAction(
                title: title,
                image: UIImage(systemName: "antenna.radiowaves.left.and.right"),
                identifier: .init("doki.player.source")
            ) { action in
                model.ensureSourceAuditStarted(subject: subject, episode: episode, allowNetwork: true, prioritize: true)
                bridge.presentSourceMenu(from: action.sender as? UIView)
            })
        }

        items.append(makeDanmakuMenu(episode: episode))

        items.append(PlayerEnhanceMenu(
            store: enhanceStore,
            platform: .tvOS,
            keepsMenuPresented: false,
            includeSplitCompare: false,
            onChanged: {
                enhanceMenuRevision &+= 1
                toolbarRevision &+= 1
            },
            title: "画面 · \(pictureFill ? "填充" : "适应")",
            includePictureControls: true,
            pictureFill: pictureFill,
            onTogglePicture: { togglePicture() },
            subjectID: currentRoute.subjectID
        ).make())

        items.append(TVPlayerSettingsMenus.speedMenu(current: playbackSpeed, onSet: { setPlaybackSpeed($0) }))

        if model.ai.isActiveProviderReady {
            let bubblesOn = model.ai.watchAlongBubblesEnabled
            items.append(UIAction(
                title: bubblesOn ? "微吐槽 · 开" : "微吐槽 · 关",
                image: UIImage(systemName: "sparkles"),
                state: bubblesOn ? .on : .off
            ) { _ in
                model.ai.watchAlongBubblesEnabled.toggle()
                toolbarRevision &+= 1
            })
        }

        items.append(TVPlayerSettingsMenus.moreMenu(
            model: model,
            playerModel: playerModel,
            skipCoordinator: skipCoordinator,
            audioStore: audioStore,
            route: currentRoute,
            hasNextEpisode: nextEpisode != nil,
            showsPlaybackInfo: showsPlaybackInfo,
            onTogglePlaybackInfo: {
                showsPlaybackInfo.toggle()
                toolbarRevision &+= 1
            },
            onOpenDiagnostics: { showsPlaybackDiagnostics = true },
            onAudioChanged: {
                playerModel.applyAudioEnhancement(audioStore.configuration)
                toolbarRevision &+= 1
            },
            onRefreshAudioPipeline: { refreshAudioManually() },
            onRefreshSkipPlan: { refreshTVSkipPlan() },
            onSkipIntro: { triggerManualSkipIntro() },
            onSkipOutro: { triggerManualSkipOutro() },
            onStateChanged: { toolbarRevision &+= 1 }
        ))

        return items
    }

    private func wireAudioSessionCoordinator() {
        audioCoordinator.onDiagnostic = { [model, sourceName] message, isError in
            model.appendDiagnostic(stage: "audio", sourceName: sourceName, message: message, isError: isError)
        }
        audioCoordinator.onShouldResumeAfterInterruption = { [playerModel] in
            if playerModel.playWhenReady || playerModel.phase == .playing || playerModel.phase == .buffering {
                playerModel.play()
            }
        }
        audioCoordinator.onRouteChangeRecovered = { [playerModel] _, needsPipelineNudge in
            guard playerModel.phase == .playing || playerModel.phase == .buffering else { return }
            if playerModel.player.isMuted { playerModel.player.isMuted = false }
            if playerModel.player.volume < 0.01 { playerModel.player.volume = 1.0 }
            if needsPipelineNudge {
                Task { @MainActor in
                    _ = await playerModel.refreshAudioPipeline()
                }
            }
        }
        audioCoordinator.onMediaServicesReset = { [playerModel, model] in
            Task { @MainActor in
                _ = await playerModel.refreshAudioPipeline()
                model.showToast("系统音频服务已自动恢复")
            }
        }
    }

    private func refreshAudioManually() {
        Task { @MainActor in
            _ = await audioCoordinator.activateSession(reason: "manual-refresh")
            _ = await playerModel.refreshAudioPipeline()
            audioCoordinator.refreshDiagnostics()
            model.showToast("已刷新音频输出")
        }
    }

    private func triggerManualSkipIntro() {
        let routeID = currentRoute.id
        submitTVSkipIntent(key: "manual-intro") {
            let total = PlayerSkipTiming.effectiveEpisodeDuration(
                playerDuration: playerModel.duration,
                routeDuration: currentRoute.durationSeconds
            )
            guard let res = skipCoordinator.manualSkipIntroTarget(
                model: model,
                subjectID: currentRoute.subjectID,
                currentTime: playerModel.currentTime,
                duration: total
            ) else { return }
            _ = await playerModel.seek(to: res.targetTime, exact: false)
            guard currentRoute.id == routeID else { return }
            model.showToast(res.label)
        }
    }

    private func triggerManualSkipOutro() {
        let routeID = currentRoute.id
        submitTVSkipIntent(key: "manual-outro") {
            let total = PlayerSkipTiming.effectiveEpisodeDuration(
                playerDuration: playerModel.duration,
                routeDuration: currentRoute.durationSeconds
            )
            let hasNext = model.nextDirectEpisode(after: currentRoute) != nil
            guard let action = skipCoordinator.manualSkipOutroAction(
                model: model,
                subjectID: currentRoute.subjectID,
                currentTime: playerModel.currentTime,
                duration: total,
                hasNextEpisode: hasNext
            ) else { return }
            await performTVSkipAction(action, routeID: routeID)
        }
    }

    private var currentSourceIsPlaying: Bool {
        playerModel.phase == .playing || playerModel.phase == .paused || playerModel.phase == .buffering || playerModel.phase == .seeking
    }

    private var danmakuIsActive: Bool {
        playerModel.phase == .playing
    }

    private var danmakuOverlayConfiguration: PlayerDanmakuOverlayConfiguration? {
        guard shouldShowDanmaku, let episode, let timeline = model.timeline(for: episode) else { return nil }
        return PlayerDanmakuOverlayConfiguration(
            timeline: timeline,
            preferences: playbackDanmakuPreferences,
            reduceMotion: reduceMotion,
            isActive: danmakuIsActive,
            playbackRate: isHoldFastForwarding ? model.playbackPreferences.holdFastForwardSpeed : playbackSpeed,
            mediaTime: { playerModel.player.currentTime().seconds }
        )
    }

    private var shouldShowDanmaku: Bool {
        guard model.danmakuPreferences.enabled,
              !playerModel.isExternalPlaybackActive,
              playerModel.hasPresentedVideo,
              playerModel.phase != .failed,
              playerModel.phase != .ended,
              playerModel.phase != .cancelled,
              playerModel.phase != .idle,
              let episode else { return false }
        return model.isDanmakuMapped(episode)
    }

    private var debugTitlePreview: (title: String, episodeTitle: String, logoURL: URL)? {
#if DEBUG
        guard ProcessInfo.processInfo.arguments.contains("--demo-player-real-title") else { return nil }
        return (
            "学生会也有洞！",
            "雄小鬼也有洞呢…",
            URL(string: "https://image.tmdb.org/t/p/w500/snstmsNtOLla33P5z67jU1PFuIy.png")!
        )
#else
        return nil
#endif
    }

    private var displayTitle: String {
        debugTitlePreview?.title ?? subject?.title ?? currentRoute.subjectTitle
    }

    private var displayEpisodeTitle: String {
        if let override = debugTitlePreview?.episodeTitle { return override }
        if let episode {
            return model.displayEpisodeTitle(for: episode, subjectID: currentRoute.subjectID)
        }
        return currentRoute.episodeTitle
    }

    private var displayLogoURL: URL? {
        debugTitlePreview?.logoURL ?? subject?.titleLogoURL
    }

    private var displayLogoSubject: Subject? {
        guard var copy = subject else { return nil }
        if let displayLogoURL, displayLogoURL != subject?.titleLogoURL {
            copy.titleLogoURL = displayLogoURL
            copy.titleLogoAspect = 1.547
        }
        return copy
    }

    private var episodeLine: String {
        PlayerTitleCard.episodeLine(sort: currentRoute.displaySort, title: displayEpisodeTitle)
    }

    private var titleCardOverlay: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 24) {
                PlayerTitleCard(
                    subject: displayLogoSubject,
                    title: displayTitle,
                    episodeNumber: currentRoute.episodeNumber,
                    episodeSort: currentRoute.displaySort,
                    episodeTitle: displayEpisodeTitle,
                    logoOverrideURL: debugTitlePreview?.logoURL
                )
                Spacer(minLength: 24)
            }
            .padding(.horizontal, 56)
            .padding(.top, 44)
            Spacer(minLength: 0)
        }
        .opacity(titleVisible ? 1 : 0)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.35), value: titleVisible)
        .allowsHitTesting(false)
    }

    private var titleScrim: some View {
        VStack(spacing: 0) {
            LinearGradient(
                colors: [.black.opacity(reduceTransparency ? 0.86 : 0.62), .clear],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: 360)
            Spacer(minLength: 0)
        }
        .ignoresSafeArea()
        .opacity(titleVisible ? 1 : 0)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.35), value: titleVisible)
        .allowsHitTesting(false)
    }

    private func playerStatusPanel<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        content()
            .padding(40)
            .frame(width: 820, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: 30, style: .continuous)
                    .fill(.thinMaterial)
                RoundedRectangle(cornerRadius: 30, style: .continuous)
                    .fill(Color.white.opacity(0.10))
            }
            .overlay {
                RoundedRectangle(cornerRadius: 30, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.22), lineWidth: 1)
            }
            .clipShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
            .shadow(color: .black.opacity(0.40), radius: 30, y: 12)
            .environment(\.colorScheme, .dark)
    }

    private func statusAction(_ title: String, systemImage: String, focusID: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: systemImage)
                    .font(.system(size: 20, weight: .semibold))
                Text(title)
                    .font(.system(size: 24, weight: .medium))
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(PlayerStatusActionButtonStyle())
        .focused($overlayFocus, equals: focusID)
        .accessibilityLabel(title)
    }

    @ViewBuilder
    private func sourceSwitchHUDCard(title: String) -> some View {
        let isBusy = sourceSwitchFeedback.isInProgress
        let detail = sourceSwitchFeedback.detailText
        HStack(spacing: 12) {
            if isBusy {
                DokiPrismMiniIndicator(size: 22)
            } else if case .succeeded = sourceSwitchFeedback.phase {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(.green)
            } else if case .failed = sourceSwitchFeedback.phase {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(.orange)
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                if let detail {
                    Text(detail)
                        .font(.system(size: 15, weight: .regular))
                        .foregroundStyle(.white.opacity(0.75))
                        .lineLimit(2)
                }
            }
        }
        .padding(.horizontal, 22)
        .padding(.vertical, detail == nil ? 12 : 13)
        .background {
            let shape = RoundedRectangle(cornerRadius: detail == nil ? 28 : 20, style: .continuous)
            if reduceTransparency {
                shape.fill(Color.black.opacity(0.88))
            } else {
                shape.fill(.thinMaterial)
                shape.fill(Color.white.opacity(0.10))
            }
        }
        .overlay {
            RoundedRectangle(cornerRadius: detail == nil ? 28 : 20, style: .continuous)
                .strokeBorder(Color.white.opacity(0.20), lineWidth: 1)
        }
        .environment(\.colorScheme, .dark)
        .frame(maxWidth: 760)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("player-source-switch-hud")
    }

    private var preparingOverlay: some View {
        ZStack {
            Color.black.opacity(0.86)
            DokiPrismFieldView(
                accentHex: subject?.accentHex ?? "FB7299",
                opacity: 0.55
            )
            RadialGradient(
                colors: [
                    Color.black.opacity(0.62),
                    Color.black.opacity(0.22),
                    .clear
                ],
                center: .center,
                startRadius: 40,
                endRadius: 360
            )
            VStack(spacing: 14) {
                DokiPrismMiniIndicator(size: 38)
                Text("正在准备视频…")
                    .font(.system(size: 22, weight: .medium))
                Text("按返回取消")
                    .font(.system(size: 15))
                    .foregroundStyle(.white.opacity(0.5))
            }
            .foregroundStyle(.white.opacity(0.92))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea()
        .environment(\.colorScheme, .dark)
        .allowsHitTesting(false)
    }

    /// Keeps the existing UI-test/state contract without drawing the old HUD.
    /// The clock lives in a child view so its 4 Hz tick does not invalidate the
    /// whole player body (which would rebuild the AVKit representable and all
    /// transport menus several times per second).
    @ViewBuilder private var testStateOverlay: some View {
        #if DEBUG
        if ProcessInfo.processInfo.environment["DOKI_UI_TESTING"] == "1" {
            PlayerHiddenStateOverlay(
                playerModel: playerModel,
                danmakuStatus: danmakuStatus,
                transportChromeVisible: transportChromeVisible
            )
        }
        #endif
    }

    private func isPlaybackControlPhase(_ phase: PlaybackPhase) -> Bool {
        switch phase {
        case .playing, .paused, .buffering, .seeking: true
        default: false
        }
    }

    private func updateTitleVisibility(for phase: PlaybackPhase) {
        titleHideTask?.cancel()
        switch phase {
        case .failed, .ended, .cancelled, .idle:
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.3)) { titleVisible = false }
        case .preparing, .paused, .buffering, .seeking:
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.3)) { titleVisible = true }
        case .playing:
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.3)) { titleVisible = true }
            titleHideTask = Task { @MainActor in
                try? await Task.sleep(for: .seconds(4.5))
                guard !Task.isCancelled else { return }
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.35)) { titleVisible = false }
            }
        }
    }

    private func showTitleTemporarily() {
        updateTitleVisibility(for: playerModel.phase)
    }

    private func previousEpisode(in episodes: [Episode]) -> Episode? {
        let sorted = episodes.sorted { $0.sort < $1.sort }
        guard let index = sorted.firstIndex(where: { $0.id == currentRoute.episodeID }), index > 0 else { return nil }
        return sorted[index - 1]
    }

    private func playEpisode(_ item: Episode) {
        startEpisodeInPlace(item)
    }

    private func selectEpisodeFromRail(_ item: Episode) {
        if item.id == currentRoute.episodeID, currentSourceIsPlaying {
            return
        }
        startEpisodeInPlace(item)
    }

    private func startEpisodeInPlace(_ item: Episode) {
        guard let subject else { return }
        cancelAutoNextCountdown()
        cancelTVSourceResolveTask()
        retryTask?.cancel()
        retryTask = nil
        recoveryTask?.cancel()
        recoveryTask = nil
        playerModel.cancelSourceReplacement()
        isTransitioningSourceSwitch = false
        pendingSwitchSuccess = nil
        sourceSwitchFeedback.reset()
        episodePreparationTask?.cancel()
        episodePreparationGeneration = UUID()
        let generation = episodePreparationGeneration
        if !currentRoute.isRealSourcePreview {
            let resume = model.savedResumeSeconds(for: item)
            let route = PlaybackRoute(
                subject: subject,
                episode: item,
                sourceID: currentRoute.sourceID,
                startAtSeconds: resume
            )
            activeRoute = route
            refreshedURL = nil
            refreshedOnce = false
            loadMedia(route: route, startAt: resume)
            return
        }

        if let preResolved = model.consumePreResolvedNextEpisode(for: item, in: subject) {
            activeRoute = preResolved
            refreshedURL = nil
            refreshedOnce = false
            loadMedia(route: preResolved, startAt: preResolved.startAtSeconds)
            return
        }

        preparingEpisodeTitle = item.title
        episodePreparationTask = Task { @MainActor in
            defer { if episodePreparationGeneration == generation { preparingEpisodeTitle = nil } }
            do {
                let route = try await model.resolveNextEpisodeInPlace(subject: subject, episode: item, from: episode ?? item)
                try Task.checkCancellation()
                guard episodePreparationGeneration == generation else { return }
                guard let route else {
                    model.pendingSourceSelection = DirectSourceSelection(subject: subject, episode: item, startAt: nil)
                    close()
                    return
                }
                activeRoute = route
                refreshedURL = nil
                refreshedOnce = false
                loadMedia(route: route, startAt: route.startAtSeconds)
            } catch is CancellationError {
            } catch {
                guard !Task.isCancelled, episodePreparationGeneration == generation else { return }
                model.pendingSourceSelection = DirectSourceSelection(subject: subject, episode: item, startAt: nil)
                close()
            }
        }
    }

    private func nextEpisodeStatus(_ title: String) -> some View {
        VStack {
            Spacer()
            HStack(spacing: 10) {
                ProgressView()
                Text("正在准备下一集 · \(title)…")
                    .font(.system(size: 15, weight: .medium))
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
            .background(.black.opacity(0.55), in: Capsule())
            .foregroundStyle(.white.opacity(0.9))
            Spacer().frame(height: 220)
        }
        .allowsHitTesting(false)
    }

    private func prepareTVSkipPlan() {
        let total = PlayerSkipTiming.effectiveEpisodeDuration(
            playerDuration: playerModel.duration,
            routeDuration: currentRoute.durationSeconds
        )
        let timeline = episode.flatMap { model.realTimelines[$0.id] ?? model.offlinePackTimelines[$0.id] }
        skipCoordinator.prepare(
            model: model,
            subjectID: currentRoute.subjectID,
            episodeID: currentRoute.episodeID,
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
        applyTVNavigationMarkers()
    }

    private func refreshTVSkipPlan() {
        let total = PlayerSkipTiming.effectiveEpisodeDuration(
            playerDuration: playerModel.duration,
            routeDuration: currentRoute.durationSeconds
        )
        let timeline = episode.flatMap { model.realTimelines[$0.id] ?? model.offlinePackTimelines[$0.id] }
        skipCoordinator.recompute(
            model: model,
            subjectID: currentRoute.subjectID,
            duration: total,
            danmakuTimeline: timeline
        )
        skipMenuRevision &+= 1
        applyTVNavigationMarkers()
    }

    /// Chapters are rendered by our custom Info-panel 章节 tab (sharing card
    /// chrome and bottom alignment with 本集/选集). Clear AVKit's built-in
    /// navigation markers so no duplicate system 章节 tab appears.
    private func applyTVNavigationMarkers() {
        guard let item = playerModel.player.currentItem else { return }
        if !item.navigationMarkerGroups.isEmpty {
            item.navigationMarkerGroups = []
        }
    }

    private func handleTVSkipAutoAction(_ action: SkipAutoAction) {
        let routeID = currentRoute.id
        skipActionDispatcher.submit(sessionID: routeID.uuidString, action: action) {
            await performTVSkipAction(action, routeID: routeID)
        }
    }

    private func submitTVSkipIntent(
        key: String,
        operation: @escaping @MainActor () async -> Void
    ) {
        let routeID = currentRoute.id
        skipActionDispatcher.submit(sessionID: routeID.uuidString, key: key) {
            guard currentRoute.id == routeID else { return }
            await operation()
        }
    }

    private func performTVSkipAction(_ action: SkipAutoAction, routeID: UUID) async {
        guard currentRoute.id == routeID else { return }
        switch action {
        case let .seek(target, _, label, _):
            dismissOverlayForSkipTransition()
            await Task.yield()
            guard !Task.isCancelled, currentRoute.id == routeID else { return }
            let didSeek = await playerModel.seek(to: target, exact: false)
            guard !Task.isCancelled, currentRoute.id == routeID else { return }
            if didSeek || playerModel.phase != .ended {
                model.showToast(label)
            }
        case let .playNextEpisode(_, _):
            dismissOverlayForSkipTransition()
            await Task.yield()
            guard !Task.isCancelled,
                  currentRoute.id == routeID,
                  let next = model.nextDirectEpisode(after: currentRoute) else { return }
            playNext(next)
        case let .finishEpisode(label, _):
            dismissOverlayForSkipTransition()
            await Task.yield()
            guard !Task.isCancelled, currentRoute.id == routeID else { return }
            playerModel.finishPlaybackFromSkip()
            model.showToast(label)
        }
    }

    private func dismissOverlayForSkipTransition() {
        cancelTVSourceResolveTask()
        _ = transportChromeBridge.dismissTransportBarIfVisible()
    }

    private func togglePicture() {
        pictureFill.toggle()
        toolbarRevision &+= 1
    }

    private func setPlaybackSpeed(_ rate: Double) {
        playbackSpeed = rate
        playerModel.applyPlaybackRate(Float(rate), applyImmediately: playerModel.phase == .playing)
        if model.playbackPreferences.rememberPlaybackSpeed {
            model.playbackPreferences.defaultPlaybackSpeed = rate
        }
        toolbarRevision &+= 1
    }

    private var danmakuStatus: String {
        guard currentRoute.isRealSourcePreview else { return model.danmakuPreferences.enabled ? "弹幕演示" : "弹幕关闭" }
        guard let episode else { return "弹幕待匹配" }
        if model.isDanmakuLoading(episode) { return "弹幕正在读取" }
        if model.timeline(for: episode) != nil { return "弹幕已加载" }
        return model.danmakuErrors[episode.id] == nil ? "弹幕待匹配" : "弹幕不可用"
    }

    private var recoveryHint: some View {
        VStack {
            Spacer()
            Text("请用底部“换源”选择新的线路")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(.white.opacity(0.85))
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
                .background(.thinMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.20), lineWidth: 1))
                .environment(\.colorScheme, .dark)
            Spacer().frame(height: 220)
        }
        .allowsHitTesting(false)
    }

    private var endedOverlay: some View {
        playerStatusPanel {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 12) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 24, weight: .medium))
                        .foregroundStyle(DokiTheme.accent)
                    Text(currentRoute.isRealSourcePreview ? "本集播放完毕" : "本集样片播放完毕")
                        .font(.system(size: 34, weight: .semibold))
                }
                Text(currentRoute.isRealSourcePreview
                     ? "续播位置已保存到本机。登录后，已看状态可同步到 Bangumi。"
                     : "续播位置已保存到本机，已看状态可同步到 Bangumi。")
                    .font(.system(size: 22, weight: .regular))
                    .foregroundStyle(.white.opacity(0.64))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 14)
                VStack(spacing: 12) {
                    if currentRoute.isRealSourcePreview, let next = model.nextDirectEpisode(after: currentRoute) {
                        statusAction("下一集", systemImage: "forward.end.fill", focusID: "player-ended-next") {
                            playNext(next)
                        }
                    }
                    statusAction("重新播放", systemImage: "arrow.counterclockwise", focusID: "player-replay") {
                        playerModel.replay()
                    }
                }
                .padding(.top, 30)
            }
        }
        .defaultFocus($overlayFocus, "player-replay", priority: .userInitiated)
        .onAppear { overlayFocus = "player-replay" }
        .transition(.opacity)
    }

    private var failureStageTitle: String? {
        if debugFailure { return "准备播放" }
        return playerModel.failure?.stage.title
    }

    private var failureMessage: String {
        if debugFailure { return "视频长时间无法准备，请检查网络后重试。" }
        return retryError ?? playerModel.failure?.message ?? "视频暂时无法播放。"
    }

    private var failureOverlay: some View {
        let action = PlaybackRecoveryAction(failure: playerModel.failure, hasAlternateSources: currentRoute.isRealSourcePreview)
        return playerStatusPanel {
            VStack(alignment: .leading, spacing: 0) {
                if let stage = failureStageTitle {
                    Text(stage)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(.white.opacity(0.45))
                        .padding(.bottom, 8)
                }
                Text("无法播放")
                    .font(.system(size: 34, weight: .semibold))
                Text(failureMessage)
                    .font(.system(size: 22, weight: .regular))
                    .foregroundStyle(.white.opacity(0.64))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 14)
                VStack(spacing: 12) {
                    statusAction(action.title, systemImage: action.symbol, focusID: "player-retry") {
                        switch action {
                        case .switchSource: autoSwitchAfterFailure(manualTrigger: true)
                        case .confirmEpisode: switchAfterFailure()
                        case .reconnect, .retry: retrySameLine()
                        }
                    }
                    if currentRoute.isRealSourcePreview && action != .confirmEpisode {
                        statusAction("手动选源", systemImage: "arrow.triangle.2.circlepath", focusID: "player-source-retry") {
                            switchAfterFailure()
                        }
                    }
                }
                .padding(.top, 30)
            }
        }
    }

    private var missingMedia: some View {
        VStack(spacing: 18) {
            Image(systemName: "film.stack")
                .font(.system(size: 48, weight: .light))
                .foregroundStyle(DokiTheme.accent)
            Text(currentRoute.isRealSourcePreview ? "电视直连 地址缺失" : "演示样片没有打包")
                .font(.system(size: 34, weight: .bold, design: .rounded))
            Text(currentRoute.isRealSourcePreview
                 ? "真实源计划没有有效媒体地址。请重新选择线路，此状态不会被伪装成可播放。"
                 : "请检查 App/SharedResources/DemoMedia/doki-demo-24min.mp4，重新执行 xcodegen 与构建。此状态不会被伪装成可播放。")
                .font(DokiType.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 680)
        }
        .padding(DokiTheme.pagePadding)
    }

    private var playbackSpeedLabel: String {
        let value = playbackSpeed.formatted(.number.precision(.fractionLength(0...2)))
        return "\(value)×"
    }

    private var artworkURL: URL? {
        guard let subject, let episode else { return nil }
        return model.episodeStillURL(subjectID: subject.id, episodeID: episode.bgmEpisodeId)
            ?? model.wideArtworkState(for: subject).previewURL
            ?? subject.posterURL
    }

    private var episodeInfoSnapshot: PlayerEpisodeInfoSnapshot? {
        guard let subject, let episode else { return nil }
        let next = model.nextDirectEpisode(after: currentRoute)
        let synopsis = model.displayEpisodeSynopsis(for: episode, subjectID: subject.id)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let fallback = model.displaySynopsis(for: subject)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return PlayerEpisodeInfoSnapshot(
            id: episode.id,
            subjectTitle: displayTitle,
            episodeLine: episodeLine,
            synopsis: synopsis.isEmpty ? fallback : synopsis,
            workSynopsis: fallback,
            metadata: "\(subject.year) · \(max(1, Int((episode.durationSeconds / 60).rounded()))) 分钟",
            artworkAsset: subject.backdropAsset ?? subject.posterAsset,
            artworkURL: artworkURL,
            accentHex: subject.accentHex,
            totalEpisodes: max(subject.totalEpisodes, model.episodes(for: subject).count),
            nextSubtitle: next.map {
                let nextTitle = model.displayEpisodeTitle(for: $0, subjectID: subject.id)
                return nextTitle.isEmpty ? "第 \($0.number) 话" : "第 \($0.number) 话 · \(nextTitle)"
            },
            canNext: next != nil
        )
    }

    /// Background source checks may use the network once the player has a
    /// picture and is not stuck on the initial load. A fixed 5 second forward
    /// buffer requirement could never be met by progressive MP4 sources whose
    /// preferred forward buffer is one second, leaving the menu on "检测中".
    private var sourceAuditNetworkAllowed: Bool {
        guard scenePhase == .active else { return false }
        if playerModel.phase == .failed, recoveryTask == nil, retryTask == nil {
            return true
        }
        guard playerModel.hasPresentedVideo else { return false }
        switch playerModel.phase {
        case .playing, .paused: break
        default: return false
        }
        let isMP4 = currentRoute.mediaType?.lowercased() == "mp4"
            || playbackURL?.pathExtension.lowercased() == "mp4"
        return AppModel.sourceAuditHasBuffer(bufferedAhead: playerModel.bufferedSecondsAhead,
            mediaTime: playerModel.currentTime,
            progressiveMP4: isMP4)
    }

    private func loadMedia(
        route: PlaybackRoute,
        startAt requestedStartAt: Double? = nil,
        forceProxy: Bool = false,
        bypassAdFilter: Bool = false,
        autoRecoveryToken: UUID? = nil
    ) {
        guard let url = (route.id == currentRoute.id ? refreshedURL : nil) ?? route.mediaURL ?? (route.isRealSourcePreview ? nil : model.demoMediaURL) else { return }
        if enhanceStore.activeSubjectProfileID != route.subjectID {
            _ = enhanceStore.applySavedProfileIfPresent(for: route.subjectID)
        }
        softSubtitleText = nil
        cancelAutoNextCountdown()
        if model.playbackPreferences.rememberPlaybackSpeed {
            playbackSpeed = model.playbackPreferences.defaultPlaybackSpeed
        }
        // Retrying after a failure must not rewind to the old resume point.
        let startAt = requestedStartAt ?? TVPlayerPlaybackStart.position(
            routeID: route.id,
            loadedRouteID: loadedRouteID,
            routeStartAt: route.startAtSeconds,
            phase: playerModel.phase,
            livePosition: playerModel.playbackPosition
        )
        let replacement: PlayerViewModel.SourceReplacement?
        if let switchStart = route.sourceSwitchStart, route.id != currentRoute.id,
           route.episodeID == currentRoute.episodeID {
            let originalRouteID = currentRoute.id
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
                    pendingSourceRestart = (route, originalRouteID)
                    showSourceRestart = true
                },
                onInstall: {
                    let hadPresented = keepsPlayback
                    isTransitioningSourceSwitch = hadPresented
                    pendingSwitchSuccess = hadPresented ? (route.sourceDisplayName, switchToken) : nil
                    model.commitInlineSourceSelection(route)
                    activeRoute = route
                    refreshedURL = nil
                    refreshedOnce = false
                    model.activatePlaybackRoute(route)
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
        }
        let rememberedProxy = model.directPlaybackOrigins[route.id].map { model.ruleRequiresProxy($0.rule.id) } ?? false
        model.appendDiagnostic(
            stage: "load",
            sourceName: route.sourceDisplayName,
            message: "加载\(EpisodeDisplayFormatter.shortLabel(sort: route.displaySort))（\(url.pathExtension.isEmpty ? "stream" : url.pathExtension.lowercased())）"
        )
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
                model.showToast("检测到异常短片（\(Int(shortDuration)) s），尝试切换其他线路")
                autoSwitchAfterFailure()
            } : nil,
            onRequestAdFilterBypassReload: {
                guard currentRoute.id == route.id else { return }
                adFilterBypassedRouteID = route.id
                model.appendDiagnostic(
                    stage: "video-freeze",
                    sourceName: route.sourceDisplayName,
                    message: "画面疑似定格，已关闭本线路去广告自动重载（编码 \(playerModel.videoCodec ?? "未知")，丢帧 \(playerModel.droppedVideoFrames)，删广告 \(playerModel.proxyAdsRemoved) 段）",
                    isError: true
                )
                model.showToast("检测到画面异常，关闭去广告重载中…")
                loadMedia(route: route, startAt: playerModel.playbackPosition, forceProxy: forceProxy, bypassAdFilter: true)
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
                if reason == .ended {
                    model.refreshTopShelfSnapshot()
                    startAutoNextCountdownIfEnabled(for: route)
                }
            }
        )
        if playbackSpeed != 1 {
            playerModel.applyPlaybackRate(Float(playbackSpeed), applyImmediately: false)
        }
        model.preResolveNextEpisode(after: route)
    }

    private func handleHoldFastForward(_ active: Bool) {
        if active {
            guard !isHoldFastForwarding,
                  playerModel.phase == .playing,
                  !transportChromeVisible,
                  !showsPlaybackDiagnostics,
                  activeDanmakuSheet == nil else { return }
            rateBeforeHoldFastForward = playbackSpeed
            isHoldFastForwarding = true
            let holdSpeed = Float(min(max(model.playbackPreferences.holdFastForwardSpeed, 1.5), 2.0))
            playerModel.applyPlaybackRate(holdSpeed, applyImmediately: true)
        } else {
            guard isHoldFastForwarding else { return }
            isHoldFastForwarding = false
            let restoreRate = Float(rateBeforeHoldFastForward)
            playerModel.applyPlaybackRate(
                restoreRate,
                applyImmediately: playerModel.phase == .playing || playerModel.phase == .buffering
            )
        }
    }

    private func startAutoNextCountdownIfEnabled(for endedRoute: PlaybackRoute) {
        guard model.playbackPreferences.autoPlayNext,
              let next = model.nextAutoPlayEpisode(after: endedRoute) else { return }
        cancelAutoNextCountdown()
        autoNextRemainingSeconds = 5
        overlayFocus = "player-autonext-now"
        autoNextCountdownTask = Task { @MainActor in
            for sec in stride(from: 4, through: 0, by: -1) {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled, currentRoute.id == endedRoute.id, playerModel.phase == .ended else {
                    autoNextRemainingSeconds = nil
                    return
                }
                if sec == 0 {
                    autoNextRemainingSeconds = nil
                    playNext(next)
                } else {
                    autoNextRemainingSeconds = sec
                }
            }
        }
    }

    private func cancelAutoNextCountdown() {
        autoNextCountdownTask?.cancel()
        autoNextCountdownTask = nil
        autoNextRemainingSeconds = nil
    }

    private func syncPlaybackIdleTimer(isSceneActive: Bool? = nil) {
        idleTimer.sync(
            phase: playerModel.phase,
            playWhenReady: playerModel.playWhenReady,
            isExternalPlaybackActive: playerModel.isExternalPlaybackActive,
            isSceneActive: isSceneActive ?? (scenePhase == .active)
        )
    }

    private func playNext(_ next: Episode) {
        startEpisodeInPlace(next)
    }
    private func switchAfterFailure() {
        guard let subject, let targetEpisode = episode else { return }
        let resume = playerModel.playbackPosition > 0 ? playerModel.playbackPosition : currentRoute.startAtSeconds
        model.pendingSourceSelection = DirectSourceSelection(
            subject: subject,
            episode: targetEpisode,
            startAt: resume > 0 ? resume : nil
        )
        showingFailureRecovery = false
        overlayFocus = nil
        close()
    }

    private func autoSwitchAfterFailure(manualTrigger: Bool = false) {
        if !manualTrigger, recoveryTask != nil { return }
        retryTask?.cancel()
        retryTask = nil
        recoveryTask?.cancel()
        recoveryTask = nil
        let failedRoute = currentRoute
        let currentCount = model.directPlaybackOrigins[failedRoute.id]?.recoveryCount ?? 0
        guard currentCount < 2 else {
            if manualTrigger {
                switchAfterFailure()
            } else if let subject, let episode {
                model.ensureSourceAuditStarted(subject: subject, episode: episode, allowNetwork: true, prioritize: true)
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
                guard currentRoute.id == failedRoute.id else {
                    sourceSwitchFeedback.cancel(token: token)
                    recoveryTask = nil
                    return
                }
                recoveryTask = nil
                if let nextRoute {
                    showingFailureRecovery = false
                    retryError = nil
                    refreshedURL = nil
                    refreshedOnce = false
                    activeRoute = nextRoute
                    loadMedia(route: nextRoute, startAt: preservedStartAt, autoRecoveryToken: token)
                } else {
                    sourceSwitchFeedback.cancel(token: token)
                    retryError = "未能自动找到其他可用片源，请打开底部“换源”手动选择。"
                    if manualTrigger {
                        showingFailureRecovery = true
                        overlayFocus = nil
                    }
                    if let subject, let episode {
                        model.ensureSourceAuditStarted(subject: subject, episode: episode, allowNetwork: true, prioritize: true)
                    }
                }
            } catch is CancellationError {
                recoveryTask = nil
                sourceSwitchFeedback.cancel(token: token)
            } catch {
                recoveryTask = nil
                sourceSwitchFeedback.cancel(token: token)
                guard !Task.isCancelled, currentRoute.id == failedRoute.id else { return }
                retryError = (error as? any LocalizedError)?.errorDescription ?? "自动换源失败，请手动选择其他线路。"
                if manualTrigger {
                    showingFailureRecovery = true
                    overlayFocus = nil
                }
                if let subject, let episode {
                    model.ensureSourceAuditStarted(subject: subject, episode: episode, allowNetwork: true, prioritize: true)
                }
            }
        }
    }
    static func shouldFallbackToProxyOnRetry(
        hasPresentedVideo: Bool,
        failureStage: PlaybackFailureStage?,
        requiresPolicyProxy: Bool
    ) -> Bool {
        guard !requiresPolicyProxy, !hasPresentedVideo else { return false }
        switch failureStage {
        case .preparing, .firstFrame, .none:
            return true
        case .resolving, .playback, .expiredAsset, .wrongEpisode:
            return false
        }
    }

    private func retrySameLine() {
        retryTask?.cancel()
        refreshedOnce = true
        let retryRoute = currentRoute
        let fallbackToProxy = Self.shouldFallbackToProxyOnRetry(
            hasPresentedVideo: playerModel.hasPresentedVideo,
            failureStage: playerModel.failure?.stage,
            requiresPolicyProxy: MediaProxyPolicy.requiresProxy(headers: retryRoute.mediaHeaders)
        )
        retryTask = Task {
            defer { retryTask = nil }
            do {
                retryError = nil
                let refreshed = retryRoute.isRealSourcePreview ? try await model.refreshDirectMediaRoute(retryRoute) : nil
                try Task.checkCancellation()
                guard currentRoute.id == retryRoute.id else { return }
                if let refreshed { refreshedURL = refreshed.mediaURL }
                if fallbackToProxy, let origin = model.directPlaybackOrigins[retryRoute.id] {
                    model.markRuleRequiresProxy(origin.rule.id)
                }
                loadMedia(route: refreshed ?? retryRoute, forceProxy: fallbackToProxy)
            } catch is CancellationError { } catch {
                guard !Task.isCancelled, currentRoute.id == retryRoute.id else { return }
                let message = (error as? any LocalizedError)?.errorDescription ?? "无法重新解析此线路"
                retryError = message
                // A browser challenge, a blocked address or an unsupported
                // rule affects every source the same way. Retrying/switching
                // would only hide the real reason behind more failures.
                if !AppModel.isEnvironmentPlaybackFailure(message),
                   currentRoute.isRealSourcePreview,
                   (model.directPlaybackOrigins[currentRoute.id]?.recoveryCount ?? 0) < 2 {
                    autoSwitchAfterFailure()
                } else if currentRoute.isRealSourcePreview, let subject, let episode {
                    model.ensureSourceAuditStarted(subject: subject, episode: episode, allowNetwork: true, prioritize: true)
                }
            }
        }
    }
    private func handleExitCommand() {
        if transportChromeBridge.isInfoPanelVisible {
            return
        }
        if isPlaybackControlPhase(playerModel.phase),
           !debugFailure,
           !showingFailureRecovery {
            if transportChromeBridge.consumeExitOrDismissTransportBar() {
                titleHideTask?.cancel()
                titleVisible = false
                return
            }
            if skipCoordinator.activePrompt != .none {
                skipCoordinator.dismissActivePrompt()
                return
            }
        }
        close()
    }

    private func wakeControlsAfterBackDismiss() {
        guard isToolbarHiddenByBack else { return }
        isToolbarHiddenByBack = false
        hiddenToolbarWakeFocused = false
        transportChromeBridge.restorePlaybackControlsOnInteraction()
    }

    private func close() {
        idleTimer.release()
        isToolbarHiddenByBack = false
        hiddenToolbarWakeFocused = false
        cancelTVSourceResolveTask()
        playerSourceMenu.cancel()
        pendingResetSourceMenuOnDismiss = false
        sourceKeywordCompletion = nil
        showsSourceKeywordSheet = false
        showsPlaybackDiagnostics = false
        skipActionDispatcher.reset()
        skipCoordinator.reset()
        retryTask?.cancel()
        retryTask = nil
        recoveryTask?.cancel()
        recoveryTask = nil
        playerModel.stop()
        audioCoordinator.stop()
        isTransitioningSourceSwitch = false
        pendingSwitchSuccess = nil
        sourceSwitchFeedback.reset()
        model.directPlaybackOrigins[currentRoute.id] = nil
        dismiss()
    }
}

enum DanmakuOverlayGeometry {
    static func videoRect(in bounds: CGRect, presentationSize: CGSize,
                          gravity: AVLayerVideoGravity) -> CGRect {
        guard bounds.width > 0, bounds.height > 0,
              presentationSize.width > 0, presentationSize.height > 0,
              gravity == .resizeAspect else { return bounds }
        let scale = min(bounds.width / presentationSize.width,
                        bounds.height / presentationSize.height)
        let size = CGSize(width: presentationSize.width * scale,
                          height: presentationSize.height * scale)
        return CGRect(x: bounds.midX - size.width / 2,
                      y: bounds.midY - size.height / 2,
                      width: size.width, height: size.height)
    }
}

private struct PlayerHiddenStateOverlay: View {
    @Bindable var playerModel: PlayerViewModel
    let danmakuStatus: String
    let transportChromeVisible: Bool

    var body: some View {
        VStack(spacing: 0) {
            Text("\(PlaybackProgressPolicy.displayTime(playerModel.currentTime)) / \(PlaybackProgressPolicy.displayTime(playerModel.duration))")
                .accessibilityIdentifier("player-clock")
            Text(danmakuStatus)
            Text(playerModel.phase.rawValue).accessibilityIdentifier("player-phase")
            Text(transportChromeVisible ? "visible" : "hidden").accessibilityIdentifier("player-transport-chrome")
        }
        .font(.system(size: 1))
        .foregroundStyle(.clear)
        .frame(width: 1, height: 1)
        .opacity(0.02)
        .allowsHitTesting(false)
    }
}

private struct PlayerStatusActionButtonStyle: ButtonStyle {
    @Environment(\.isFocused) private var focused
    @Environment(\.dokiReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(focused ? Color.black : Color.white)
            .background(
                focused ? Color.white : Color.white.opacity(0.08),
                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
            )
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .scaleEffect(configuration.isPressed ? 0.985 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: focused)
    }
}

private struct InvisiblePlayerWakeButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
    }
}

@MainActor
final class PlayerTransportChromeBridge {
    weak var coordinator: PlayerViewControllerRepresentable.Coordinator?

    func dismissTransportBarIfVisible() -> Bool {
        coordinator?.dismissTransportBarIfVisible() ?? false
    }

    func consumeExitOrDismissTransportBar() -> Bool {
        coordinator?.consumeExitOrDismissTransportBar() ?? false
    }

    var isInfoPanelVisible: Bool {
        coordinator?.isInfoPanelVisible ?? false
    }

    func restorePlaybackControlsOnInteraction() {
        coordinator?.restorePlaybackControlsOnInteraction()
    }

    func presentSourceMenu(from source: UIView? = nil) {
        coordinator?.presentSourceMenu(from: source)
    }
}

struct PlayerViewControllerRepresentable: UIViewControllerRepresentable {
    let player: AVPlayer
    var onVideoPresentation: ((Bool) -> Void)?
    var onTransportChromeVisible: ((Bool) -> Void)?
    var onDismissTransportChromeByBack: (() -> Void)?
    var chromeBridge: PlayerTransportChromeBridge?
    var isModalSheetPresented: Bool = false
    var showsPlaybackControls: Bool = true
    var terminalOverlayOwnsFocus: Bool = false
    var menuContext = ""
    var contextualSkipPrompt: ActiveSkipPrompt = .none
    var onContextualSkipTrigger: (() -> Void)?
    var onContextualSkipUndo: (() -> Void)?
    var onContextualSkipDismiss: (() -> Void)?
    var enhanceSession: VideoEnhancementSession?
    var displayCriteriaRevision: UInt64 = 0
    var enhancePreset: VideoEnhancementPreset = .off
    var enhanceDebandStrength: DebandStrength = .off
    var enhanceColorStyle: VideoColorStyle = .natural
    var enhanceSDRToHDR: Bool = false
    var enhanceHDRStrength: HDRStrength = .medium
    var enhanceHDRDynamicMetadata: Bool = true
    var enhanceAntiRinging: Bool = true
    var enhanceChromaMode: ChromaUpscaleMode = .highCovariance
    var enhanceAutoCropLetterbox: Bool = false
    var videoOutputLeadSeconds: Double = 0
    var enhanceHoldingOriginal = false
    var onEnhanceNotice: ((String) -> Void)?
    var onSoftSubtitleChanged: ((String?) -> Void)?
    var onNext: (() -> Void)?
    var episodeInfo: PlayerEpisodeInfoSnapshot?
    var infoChaptersData: TVPlayerChaptersPanelData?
    var infoEpisodesData: TVPlayerEpisodesPanelData?
    var infoAIGuideData: TVPlayerAIGuidePanelData?
    var onRestart: (() -> Void)?
    var videoGravity: AVLayerVideoGravity = .resizeAspect
    var matchContentFrameRate: Bool = true
    var matchDynamicRangeHDROnly: Bool = false
    var onHoldFastForwardChanged: ((Bool) -> Void)?
    var transportMenuBuilder: (() -> [UIMenuElement])?
    var transportMenuSignature: String = ""
    var sourceMenu: UIMenu?
    var sourceMenuSignature: String = ""
    var onSourceMenuDismissed: (() -> Void)?
    var danmakuOverlay: PlayerDanmakuOverlayConfiguration?

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let controller = DokiAVPlayerViewController()
        controller.player = player
        context.coordinator.presentation = controller.observe(\.isReadyForDisplay, options: [.initial, .new]) { controller, _ in
            let ready = controller.isReadyForDisplay
            let item = controller.player?.currentItem
            Task { @MainActor in
                guard controller.player?.currentItem === item else { return }
                onVideoPresentation?(ready)
            }
        }
        controller.delegate = context.coordinator.transportChrome
        context.coordinator.allowsPlaybackControls = showsPlaybackControls
        controller.showsPlaybackControls = showsPlaybackControls
        controller.view.isUserInteractionEnabled = !terminalOverlayOwnsFocus
        controller.allowsPictureInPicturePlayback = true
        controller.transportBarIncludesTitleView = false
        controller.speeds = []
        controller.videoGravity = videoGravity
        context.coordinator.displayCriteriaCoordinator.update(
            controller: controller,
            player: player,
            matchContentFrameRate: matchContentFrameRate,
            matchDynamicRangeHDROnly: matchDynamicRangeHDROnly,
            isSourceHDR: enhanceSession?.isSourceHDR ?? false,
            enhancementRequest: enhanceSession?.activeDisplayCriteriaRequest
        )
        context.coordinator.lastMenuContext = menuContext
        wireTransportChrome(controller, coordinator: context.coordinator)
        updateCoordinator(context.coordinator)
        updateActions(controller, coordinator: context.coordinator)
        updateContextualSkipActions(controller, coordinator: context.coordinator)
        updateInfoPanel(controller, coordinator: context.coordinator)
        updateSourceMenu(context.coordinator)
        updateEnhanceOverlay(controller, coordinator: context.coordinator)
        updateDanmakuOverlay(controller, coordinator: context.coordinator)
        context.coordinator.transportChrome.overlay = context.coordinator.danmakuOverlayView
        let coordinator = context.coordinator
        DispatchQueue.main.async { [weak controller, weak coordinator] in
            guard let controller, let coordinator else { return }
            coordinator.installMenuPressRecognizerIfNeeded(on: controller)
        }
        return controller
    }

    func updateUIViewController(_ controller: AVPlayerViewController, context: Context) {
        if controller.player !== player {
            controller.player = player
        }
        context.coordinator.transportChrome.overlay = context.coordinator.danmakuOverlayView
        if controller.delegate !== context.coordinator.transportChrome {
            controller.delegate = context.coordinator.transportChrome
        }
        wireTransportChrome(controller, coordinator: context.coordinator)
        updateCoordinator(context.coordinator)
        if context.coordinator.lastMenuContext != menuContext {
            context.coordinator.lastMenuContext = menuContext
            context.coordinator.isTemporarilyHidingControls = false
            context.coordinator.menuPresenter.dismiss()
        }
        context.coordinator.allowsPlaybackControls = showsPlaybackControls
        if !showsPlaybackControls {
            context.coordinator.isTemporarilyHidingControls = false
        }
        if !context.coordinator.isTemporarilyHidingControls,
           controller.showsPlaybackControls != showsPlaybackControls {
            controller.showsPlaybackControls = showsPlaybackControls
        }
        controller.view.isUserInteractionEnabled = !terminalOverlayOwnsFocus
        controller.transportBarIncludesTitleView = false
        controller.speeds = []
        if controller.videoGravity != videoGravity {
            controller.videoGravity = videoGravity
        }
        context.coordinator.displayCriteriaCoordinator.update(
            controller: controller,
            player: player,
            matchContentFrameRate: matchContentFrameRate,
            matchDynamicRangeHDROnly: matchDynamicRangeHDROnly,
            isSourceHDR: enhanceSession?.isSourceHDR ?? false,
            enhancementRequest: enhanceSession?.activeDisplayCriteriaRequest
        )
        if controller.isReadyForDisplay { onVideoPresentation?(true) }
        updateActions(controller, coordinator: context.coordinator)
        updateContextualSkipActions(controller, coordinator: context.coordinator)
        updateInfoPanel(controller, coordinator: context.coordinator)
        updateSourceMenu(context.coordinator)
        updateEnhanceOverlay(controller, coordinator: context.coordinator)
        updateDanmakuOverlay(controller, coordinator: context.coordinator)
    }

    private func menuSignature() -> String {
        "\(menuContext)|\(transportMenuSignature)"
    }

    private func wireTransportChrome(_ controller: AVPlayerViewController, coordinator: Coordinator) {
        coordinator.playerViewController = controller
        if let dokiController = controller as? DokiAVPlayerViewController {
            dokiController.shouldInterceptBackForTransportBar = { [weak coordinator] in
                coordinator?.shouldInterceptMenuPressAtRecognizer() ?? false
            }
            dokiController.onInterceptBackForTransportBar = { [weak coordinator] in
                _ = coordinator?.dismissTransportBarIfVisible(forceAfterCommittedMenuPress: true)
            }
        }
        chromeBridge?.coordinator = coordinator
        coordinator.isModalSheetPresented = isModalSheetPresented
        coordinator.transportChrome.owner = coordinator
        coordinator.transportChrome.onChromeVisible = onTransportChromeVisible
        coordinator.onDismissTransportChromeByBack = onDismissTransportChromeByBack
        coordinator.onHoldFastForwardChanged = onHoldFastForwardChanged
        coordinator.installMenuPressRecognizerIfNeeded(on: controller)
        coordinator.menuPresenter.onMenuDismissed = { [weak coordinator] name in
            guard let coordinator, name == "source" else { return }
            coordinator.onSourceMenuDismissed?()
        }
        coordinator.flushMenus = { [self, weak coordinator] in
            guard let coordinator, let controller = coordinator.playerViewController else { return }
            updateActions(controller, coordinator: coordinator)
        }
        coordinator.onTransportBarShown = { [weak coordinator] in
            if let coordinator, let controller = coordinator.playerViewController {
                coordinator.installMenuPressRecognizerIfNeeded(on: controller)
            }
            coordinator?.flushDeferredInfoRebuildIfClosed()
        }
        coordinator.onChromeVisibilityChanged = { [weak coordinator] in
            coordinator?.syncTransportEscapeCommand()
        }
    }

    static func dismantleUIViewController(_ controller: AVPlayerViewController, coordinator: Coordinator) {
        if let dokiController = controller as? DokiAVPlayerViewController {
            dokiController.shouldInterceptBackForTransportBar = nil
            dokiController.onInterceptBackForTransportBar = nil
        }
        coordinator.isTemporarilyHidingControls = false
        coordinator.isHandlingMenuPressToDismiss = false
        coordinator.detachTransportEscapeCommand()
        if let recognizer = coordinator.menuPressRecognizer {
            recognizer.view?.removeGestureRecognizer(recognizer)
            coordinator.menuPressRecognizer = nil
        }
        if let wakeRecognizer = coordinator.interactionWakeRecognizer {
            wakeRecognizer.view?.removeGestureRecognizer(wakeRecognizer)
            coordinator.interactionWakeRecognizer = nil
        }
        if let holdRecognizer = coordinator.holdRightRecognizer {
            controller.viewIfLoaded?.removeGestureRecognizer(holdRecognizer)
            coordinator.holdRightRecognizer = nil
        }
        coordinator.menuGestureDelegate.owner = nil
        coordinator.onDismissTransportChromeByBack = nil
        coordinator.onHoldFastForwardChanged = nil
        coordinator.presentation?.invalidate()
        coordinator.presentation = nil
        coordinator.danmakuOverlayView?.setTransportChromeVisible(false)
        coordinator.danmakuOverlayView?.removeFromSuperview()
        coordinator.danmakuOverlayView = nil
        coordinator.displayCriteriaCoordinator.teardown(controller: controller)
        coordinator.enhanceOverlayView?.tearDown()
        coordinator.enhanceOverlayView?.removeFromSuperview()
        coordinator.enhanceOverlayView = nil
        coordinator.transportActionsSignature = ""
        coordinator.menuPresenter.dismiss()
        coordinator.menuPresenter.onMenuDismissed = nil
        coordinator.onSourceMenuDismissed = nil
        coordinator.latestSourceMenu = nil
        coordinator.latestSourceMenuRevision = 0
        coordinator.sourceMenuSignature = ""
        coordinator.chaptersHost = nil
        coordinator.chaptersRevision = nil
        coordinator.infoHost = nil
        coordinator.infoRevision = nil
        coordinator.episodesHost = nil
        coordinator.episodesRevision = nil
        coordinator.aiGuideHost = nil
        coordinator.aiGuideRevision = nil
        coordinator.infoTabsSignature = ""
        coordinator.rebuildInfo = nil
        coordinator.onNext = nil
        coordinator.onRestart = nil
        coordinator.flushMenus = nil
        controller.delegate = nil
        controller.transportBarCustomMenuItems = []
        controller.customInfoViewControllers = []
        controller.player = nil
    }

    func updateEnhanceOverlay(_ controller: AVPlayerViewController, coordinator: Coordinator) {
        guard let session = enhanceSession else { return }
        controller.loadViewIfNeeded()
        guard let host = controller.contentOverlayView else { return }

        if !session.store.hasAnyRequestedEnhancement {
            if let existing = coordinator.enhanceOverlayView {
                existing.configure(
                    player: player,
                    videoGravity: videoGravity,
                    isVisible: false,
                    preset: .off,
                    debandStrength: .off,
                    colorStyle: .natural,
                    sdrToHDR: false,
                    hdrStrength: enhanceHDRStrength,
                    hdrDynamicMetadataEnabled: enhanceHDRDynamicMetadata,
                    antiRingingEnabled: enhanceAntiRinging,
                    chromaMode: enhanceChromaMode,
                    autoCropLetterbox: false,
                    videoOutputLeadSeconds: videoOutputLeadSeconds,
                    isHoldingOriginal: false,
                    onNotice: { _ in },
                    onSoftSubtitleChanged: nil
                )
            }
            return
        }

        let view: TVMetalVideoOverlayView
        if let existing = coordinator.enhanceOverlayView {
            view = existing
        } else {
            view = TVMetalVideoOverlayView(session: session)
            view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            coordinator.enhanceOverlayView = view
        }
        if view.superview !== host {
            host.insertSubview(view, at: 0)
        } else if host.subviews.first !== view {
            host.sendSubviewToBack(view)
        }
        view.frame = host.bounds
        view.configure(
            player: player,
            videoGravity: videoGravity,
            isVisible: !isModalSheetPresented,
            preset: enhancePreset,
            debandStrength: enhanceDebandStrength,
            colorStyle: enhanceColorStyle,
            sdrToHDR: enhanceSDRToHDR,
            hdrStrength: enhanceHDRStrength,
            hdrDynamicMetadataEnabled: enhanceHDRDynamicMetadata,
            antiRingingEnabled: enhanceAntiRinging,
            chromaMode: enhanceChromaMode,
            autoCropLetterbox: enhanceAutoCropLetterbox,
            videoOutputLeadSeconds: videoOutputLeadSeconds,
            isHoldingOriginal: enhanceHoldingOriginal,
            onNotice: { notice in
                onEnhanceNotice?(notice)
            },
            onSoftSubtitleChanged: onSoftSubtitleChanged
        )
    }

    func updateDanmakuOverlay(_ controller: AVPlayerViewController, coordinator: Coordinator) {
        guard let config = danmakuOverlay else {
            coordinator.danmakuOverlayView?.removeFromSuperview()
            coordinator.danmakuOverlayView = nil
            return
        }
        controller.loadViewIfNeeded()
        guard let host = controller.contentOverlayView else { return }

        let view: DanmakuOverlayView
        if let existing = coordinator.danmakuOverlayView {
            view = existing
        } else {
            view = DanmakuOverlayView()
            view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            coordinator.danmakuOverlayView = view
        }
        if view.superview !== host {
            host.addSubview(view)
        }
        // Danmaku follow the visible video rectangle, not the letterbox bars.
        // AVPlayerViewController.videoBounds is unavailable on tvOS, so the
        // aspect-fit rectangle is derived from the item's presentation size.
        view.frame = DanmakuOverlayGeometry.videoRect(
            in: host.bounds,
            presentationSize: controller.player?.currentItem?.presentationSize ?? .zero,
            gravity: controller.videoGravity
        )
        coordinator.transportChrome.overlay = view
        view.setTransportChromeVisible(coordinator.transportChrome.isVisible)
        view.configure(
            timeline: config.timeline,
            preferences: config.preferences,
            reduceMotion: config.reduceMotion,
            isActive: config.isActive,
            playbackRate: config.playbackRate,
            mediaTime: config.mediaTime
        )
    }

    private func updateCoordinator(_ coordinator: Coordinator) {
        coordinator.onNext = onNext
        coordinator.onRestart = onRestart
        coordinator.onSourceMenuDismissed = onSourceMenuDismissed
    }

    private func updateSourceMenu(_ coordinator: Coordinator) {
        if coordinator.sourceMenuSignature != sourceMenuSignature {
            coordinator.sourceMenuSignature = sourceMenuSignature
            coordinator.latestSourceMenu = sourceMenu
            coordinator.latestSourceMenuRevision += 1
        } else if coordinator.latestSourceMenu == nil, let sourceMenu {
            coordinator.latestSourceMenu = sourceMenu
            coordinator.latestSourceMenuRevision += 1
        }
        if coordinator.menuPresenter.presentingName == "source",
           let menu = coordinator.latestSourceMenu {
            coordinator.menuPresenter.updateVisible(
                menu,
                named: "source",
                revision: coordinator.latestSourceMenuRevision
            )
        }
    }

    func updateActions(_ controller: AVPlayerViewController, coordinator: Coordinator) {
        let signature = menuSignature()
        guard coordinator.signature != signature else { return }
        coordinator.signature = signature
        coordinator.transportActionsSignature = signature
        controller.transportBarCustomMenuItems = transportMenuBuilder?() ?? []
    }

    private func updateContextualSkipActions(_ controller: AVPlayerViewController, coordinator: Coordinator) {
        coordinator.onContextualSkipTrigger = onContextualSkipTrigger
        coordinator.onContextualSkipUndo = onContextualSkipUndo
        coordinator.onContextualSkipDismiss = onContextualSkipDismiss

        let sig: String
        let actions: [UIAction]
        switch contextualSkipPrompt {
        case .none:
            sig = "none"
            actions = []
        case let .segment(segment, _, actionTitle, _, countdown, isOutroNext):
            let title = countdown.map { "\(actionTitle) · \($0)s" } ?? actionTitle
            sig = "seg|\(segment.id)|\(title)"
            let primary = UIAction(
                title: title,
                image: UIImage(systemName: isOutroNext ? "forward.end.fill" : "forward.fill"),
                identifier: .init("doki.contextual.skip.primary")
            ) { [weak coordinator] _ in
                coordinator?.onContextualSkipTrigger?()
            }
            if countdown != nil {
                let cancel = UIAction(
                    title: "取消",
                    image: UIImage(systemName: "xmark"),
                    identifier: .init("doki.contextual.skip.cancel")
                ) { [weak coordinator] _ in
                    coordinator?.onContextualSkipDismiss?()
                }
                actions = [primary, cancel]
            } else {
                actions = [primary]
            }
        case let .undo(_, label):
            sig = "undo|\(label)"
            let undo = UIAction(
                title: "撤销跳过",
                image: UIImage(systemName: "arrow.uturn.backward"),
                identifier: .init("doki.contextual.skip.undo")
            ) { [weak coordinator] _ in
                coordinator?.onContextualSkipUndo?()
            }
            actions = [undo]
        }

        if coordinator.contextualSkipSignature != sig {
            let previousSignature = coordinator.contextualSkipSignature
            coordinator.contextualSkipSignature = sig
            let shouldDeferForMenuDismissal = previousSignature.hasPrefix("seg|") || previousSignature.hasPrefix("undo|")
            coordinator.applyContextualSkipActions(
                actions,
                signature: sig,
                to: controller,
                deferred: shouldDeferForMenuDismissal
            )
        }
    }

    func updateInfoPanel(_ controller: AVPlayerViewController, coordinator: Coordinator) {
        coordinator.suppressInfoRebuild = episodeInfo == nil && infoEpisodesData == nil && infoChaptersData == nil
        coordinator.rebuildInfo = { [weak controller, weak coordinator] in
            guard let controller, let coordinator else { return }
            updateInfoPanel(controller, coordinator: coordinator)
        }

        if let infoChaptersData {
            let revision = chaptersPanelRevision(infoChaptersData)
            if coordinator.chaptersHost == nil {
                let host = TVPlayerChaptersPanelHost(
                    rootView: TVPlayerChaptersPanel(data: infoChaptersData)
                )
                host.title = "章节"
                host.view.backgroundColor = .clear
                host.preferredContentSize = CGSize(width: 1_600, height: 308)
                coordinator.chaptersHost = host
                coordinator.chaptersRevision = revision
            } else if coordinator.chaptersRevision != revision,
                      let host = coordinator.chaptersHost {
                host.rootView = TVPlayerChaptersPanel(data: infoChaptersData)
                coordinator.chaptersRevision = revision
            }
        } else if coordinator.chaptersHost != nil {
            coordinator.chaptersHost = nil
            coordinator.chaptersRevision = nil
        }

        if let episodeInfo {
            let revision = episodeInfoRevision(episodeInfo)
            if coordinator.infoHost == nil {
                let host = PlayerEpisodeInfoPanelHost(
                    rootView: makeEpisodeInfoView(episodeInfo, coordinator: coordinator)
                )
                host.title = "本集"
                host.view.backgroundColor = .clear
                host.preferredContentSize = CGSize(width: 1_600, height: 308)
                host.onAppear = { [weak host, weak controller, weak coordinator] in
                    guard let host, let controller, let coordinator,
                          !coordinator.suppressInfoRebuild,
                          coordinator.infoHost === host else { return }
                    // On tvOS AVKit, closing the bottom Info Panel via Up/Menu runs a rapid
                    // `viewDidDisappear` -> `viewDidAppear` (~15-30ms apart) as AVKit moves
                    // the tab controller back into the collapsed transport bar. Switching
                    // from「本集」to sibling tabs ONLY fires `viewDidDisappear` (never
                    // this immediate re-appear). Rebuilding ONLY after that close-to-collapsed
                    // re-appear eliminates the「本集」tab vanish /「章节」jump while still
                    // keeping reopened「本集」cards anchored at the bottom.
                    if let lastDisappear = host.lastDisappearAt,
                       ContinuousClock.now - lastDisappear < .milliseconds(200) {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak host, weak controller, weak coordinator] in
                            guard let host, let controller, let coordinator,
                                  !coordinator.suppressInfoRebuild,
                                  coordinator.infoHost === host else { return }
                            coordinator.replaceInfoHostAtomically(in: controller)
                        }
                        return
                    }
                    coordinator.infoHostDeferredRebuild = true
                }
                host.onDisappear = nil
                host.onDetachedFromParent = nil
                coordinator.infoHost = host
                coordinator.infoRevision = revision
                coordinator.infoHostDeferredRebuild = false
            } else if coordinator.infoRevision != revision,
                      let host = coordinator.infoHost as? PlayerEpisodeInfoPanelHost {
                host.rootView = makeEpisodeInfoView(episodeInfo, coordinator: coordinator)
                coordinator.infoRevision = revision
            }
        } else if coordinator.infoHost != nil {
            coordinator.infoHost = nil
            coordinator.infoRevision = nil
            coordinator.infoHostDeferredRebuild = false
        }

        if let infoEpisodesData {
            let revision = episodesPanelRevision(infoEpisodesData)
            if coordinator.episodesHost == nil {
                let host = TVPlayerEpisodesPanelHost(
                    rootView: TVPlayerEpisodesPanel(data: infoEpisodesData)
                )
                host.title = "选集"
                host.view.backgroundColor = .clear
                host.preferredContentSize = CGSize(width: 1_600, height: 308)
                coordinator.episodesHost = host
                coordinator.episodesRevision = revision
            } else if coordinator.episodesRevision != revision,
                      let host = coordinator.episodesHost {
                host.rootView = TVPlayerEpisodesPanel(data: infoEpisodesData)
                coordinator.episodesRevision = revision
            }
        } else if coordinator.episodesHost != nil {
            coordinator.episodesHost = nil
            coordinator.episodesRevision = nil
        }

        if let infoAIGuideData {
            let revision = "\(infoAIGuideData.subject.id)|\(infoAIGuideData.episode.id)|\(infoAIGuideData.model.ai.activePersonaID)"
            if coordinator.aiGuideHost == nil {
                let host = TVPlayerAIGuidePanelHost(
                    rootView: TVPlayerAIGuidePanel(data: infoAIGuideData)
                )
                host.title = "AI 导览"
                host.view.backgroundColor = .clear
                host.preferredContentSize = CGSize(width: 1_600, height: 308)
                coordinator.aiGuideHost = host
                coordinator.aiGuideRevision = revision
            } else if coordinator.aiGuideRevision != revision,
                      let host = coordinator.aiGuideHost {
                host.rootView = TVPlayerAIGuidePanel(data: infoAIGuideData)
                coordinator.aiGuideRevision = revision
            }
        } else if coordinator.aiGuideHost != nil {
            coordinator.aiGuideHost = nil
            coordinator.aiGuideRevision = nil
        }

        var tabs: [UIViewController] = []
        if let chaptersHost = coordinator.chaptersHost { tabs.append(chaptersHost) }
        if let infoHost = coordinator.infoHost { tabs.append(infoHost) }
        if let episodesHost = coordinator.episodesHost { tabs.append(episodesHost) }
        if let aiGuideHost = coordinator.aiGuideHost { tabs.append(aiGuideHost) }
        let tabsSignature = [
            coordinator.chaptersHost.map { "chapters:\(ObjectIdentifier($0).hashValue)" } ?? "",
            coordinator.infoHost.map { "info:\(ObjectIdentifier($0).hashValue)" } ?? "",
            coordinator.episodesHost.map { "episodes:\(ObjectIdentifier($0).hashValue)" } ?? "",
            coordinator.aiGuideHost.map { "ai:\(ObjectIdentifier($0).hashValue)" } ?? "",
        ].joined(separator: "|")
        if coordinator.infoTabsSignature != tabsSignature {
            coordinator.infoTabsSignature = tabsSignature
            controller.customInfoViewControllers = tabs
        }
    }

    private func chaptersPanelRevision(_ data: TVPlayerChaptersPanelData) -> String {
        data.items.map { "\($0.id):\($0.startTime):\($0.endTime)" }.joined(separator: "|")
    }

    private func episodesPanelRevision(_ data: TVPlayerEpisodesPanelData) -> String {
        "\(data.subject.id)|\(data.episodes.map(\.id).joined(separator: ","))|\(data.currentEpisodeID)|\(data.previousEpisode?.id ?? "")|\(data.nextEpisode?.id ?? "")"
    }

    private func episodeInfoRevision(_ info: PlayerEpisodeInfoSnapshot) -> String {
        "\(info.id)|\(info.subjectTitle)|\(info.episodeLine)|\(info.synopsis)|\(info.workSynopsis)|\(info.artworkURL?.absoluteString ?? "")|\(info.totalEpisodes)|\(info.nextSubtitle ?? "")|\(info.canNext)"
    }

    private func makeEpisodeInfoView(_ info: PlayerEpisodeInfoSnapshot, coordinator: Coordinator) -> PlayerEpisodeInfoPanel {
        PlayerEpisodeInfoPanel(
            snapshot: info,
            onRestart: { [weak coordinator] in coordinator?.onRestart?() },
            onNext: { [weak coordinator] in coordinator?.onNext?() }
        )
    }

    private func speedLabel(_ rate: Double) -> String {
        switch rate {
        case 0.5: "0.5×"
        case 0.75: "0.75×"
        case 1: "1×"
        case 1.25: "1.25×"
        case 1.5: "1.5×"
        case 2: "2×"
        default: "\(rate)×"
        }
    }

    final class Coordinator: NSObject {
        let menuPresenter: PlayerMenuPresenter
        let menuGestureDelegate: MenuPressGestureDelegate
        let displayCriteriaCoordinator: TVDisplayCriteriaCoordinator
        @MainActor override init() {
            self.menuPresenter = PlayerMenuPresenter()
            self.menuGestureDelegate = MenuPressGestureDelegate()
            self.displayCriteriaCoordinator = TVDisplayCriteriaCoordinator()
            super.init()
        }
        var transportActionsSignature = ""
        var onNext: (() -> Void)?
        var onRestart: (() -> Void)?
        var onSourceMenuDismissed: (() -> Void)?
        var latestSourceMenu: UIMenu?
        var latestSourceMenuRevision = 0
        var sourceMenuSignature = ""
        var onContextualSkipTrigger: (() -> Void)?
        var onContextualSkipUndo: (() -> Void)?
        var onContextualSkipDismiss: (() -> Void)?
        var contextualSkipSignature = ""
        var contextualSkipApplyTask: Task<Void, Never>?
        var chaptersHost: TVPlayerChaptersPanelHost?
        var chaptersRevision: String?
        var infoHost: UIViewController?
        var infoRevision: String?
        var episodesHost: TVPlayerEpisodesPanelHost?
        var episodesRevision: String?
        var aiGuideHost: TVPlayerAIGuidePanelHost?
        var aiGuideRevision: String?
        var infoTabsSignature = ""
        var rebuildInfo: (() -> Void)?
        var suppressInfoRebuild = false
        var infoHostDeferredRebuild = false

        @MainActor
        func presentSourceMenu(from source: UIView? = nil) {
            guard let controller = playerViewController,
                  controller.presentedViewController == nil,
                  let menu = latestSourceMenu else { return }
            menuPresenter.present(
                menu,
                named: "source",
                revision: latestSourceMenuRevision,
                in: controller,
                from: source
            )
        }

        @MainActor
        func applyContextualSkipActions(
            _ actions: [UIAction],
            signature: String,
            to controller: AVPlayerViewController,
            deferred: Bool
        ) {
            contextualSkipApplyTask?.cancel()
            contextualSkipApplyTask = nil
            guard deferred else {
                controller.contextualActions = actions
                return
            }
            contextualSkipApplyTask = Task { @MainActor [weak self, weak controller] in
                try? await Task.sleep(for: .milliseconds(320))
                guard !Task.isCancelled, let self, let controller,
                      self.contextualSkipSignature == signature else { return }
                self.contextualSkipApplyTask = nil
                controller.contextualActions = actions
            }
        }

        @MainActor
        func replaceInfoHostAtomically(in controller: AVPlayerViewController) {
            guard !suppressInfoRebuild else { return }
            infoHostDeferredRebuild = false
            infoHost = nil
            infoRevision = nil
            // Directly install a fresh host (without an intermediate empty `[]` frame)
            // so the「本集」tab pill never vanishes while AVKit resets its layout state.
            rebuildInfo?()
        }

        @MainActor
        func flushDeferredInfoRebuildIfClosed() {
            guard infoHostDeferredRebuild,
                  !suppressInfoRebuild,
                  let controller = playerViewController,
                  let host = infoHost as? PlayerEpisodeInfoPanelHost,
                  !host.isPanelVisible else { return }
            replaceInfoHostAtomically(in: controller)
        }
        var presentation: NSKeyValueObservation?
        var danmakuOverlayView: DanmakuOverlayView?
        var enhanceOverlayView: TVMetalVideoOverlayView?
        var signature = ""
        var lastMenuContext = ""
        let transportChrome = TransportChromeDelegate()
        weak var playerViewController: AVPlayerViewController?
        var flushMenus: (() -> Void)?
        var onTransportBarShown: (() -> Void)?
        var onChromeVisibilityChanged: (() -> Void)?
        var onDismissTransportChromeByBack: (() -> Void)?
        var onHoldFastForwardChanged: ((Bool) -> Void)?
        var holdRightRecognizer: UILongPressGestureRecognizer?
        var isModalSheetPresented = false
        var allowsPlaybackControls = true
        var isTemporarilyHidingControls = false
        var isHandlingMenuPressToDismiss = false
        var menuPressRecognizer: MenuPressDismissGestureRecognizer?
        var interactionWakeRecognizer: UITapGestureRecognizer?
        var lastToolbarDismissTime: ContinuousClock.Instant?
        private weak var escapeAttachedRoot: UIViewController?
        private var transportEscapeCommand: UIKeyCommand?

        @MainActor
        func syncTransportEscapeCommand() {
            let shouldAttach = canDismissTransportBarOnMenuPress()
            if !shouldAttach {
                detachTransportEscapeCommand()
                return
            }
            guard let controller = playerViewController,
                  let modalRoot = Self.resolveModalRoot(from: controller),
                  modalRoot.presentedViewController == nil
            else {
                detachTransportEscapeCommand()
                return
            }
            if escapeAttachedRoot !== modalRoot {
                detachTransportEscapeCommand()
                escapeAttachedRoot = modalRoot
            }
            let command: UIKeyCommand
            if let existing = transportEscapeCommand {
                command = existing
            } else {
                let created = UIKeyCommand(
                    input: UIKeyCommand.inputEscape,
                    modifierFlags: [],
                    action: #selector(UIViewController.dokiHandleTransportBarEscape(_:))
                )
                created.wantsPriorityOverSystemBehavior = true
                transportEscapeCommand = created
                command = created
            }
            TVTransportBarEscapeDispatcher.register(modalRoot) { [weak self] in
                _ = self?.dismissTransportBarIfVisible(forceAfterCommittedMenuPress: true)
            }
            if modalRoot.keyCommands?.contains(where: { $0 === command }) != true {
                modalRoot.addKeyCommand(command)
            }
        }

        @MainActor
        func detachTransportEscapeCommand() {
            if let root = escapeAttachedRoot {
                if let command = transportEscapeCommand {
                    root.removeKeyCommand(command)
                }
                TVTransportBarEscapeDispatcher.unregister(root)
            }
            escapeAttachedRoot = nil
        }

        @MainActor
        func installMenuPressRecognizerIfNeeded(on controller: AVPlayerViewController) {
            controller.loadViewIfNeeded()
            menuGestureDelegate.owner = self
            let modalRoot = Self.resolveModalRoot(from: controller)
            modalRoot?.isModalInPresentation = true
            let menuHostView = modalRoot?.viewIfLoaded ?? controller.view
            if let existing = menuPressRecognizer {
                if existing.view !== menuHostView {
                    existing.view?.removeGestureRecognizer(existing)
                    menuHostView?.addGestureRecognizer(existing)
                }
            } else {
                let recognizer = MenuPressDismissGestureRecognizer(target: self, action: #selector(handleMenuPress(_:)))
                recognizer.allowedPressTypes = [NSNumber(value: UIPress.PressType.menu.rawValue)]
                recognizer.allowedTouchTypes = []
                recognizer.cancelsTouchesInView = true
                recognizer.delaysTouchesBegan = false
                recognizer.delaysTouchesEnded = false
                recognizer.canInterceptMenuPress = { [weak self] in
                    self?.shouldInterceptMenuPressAtRecognizer() ?? false
                }
                recognizer.delegate = menuGestureDelegate
                menuHostView?.addGestureRecognizer(recognizer)
                menuPressRecognizer = recognizer
            }

            let wakeHostView = controller.view.window ?? modalRoot?.viewIfLoaded ?? controller.view
            if let existingWake = interactionWakeRecognizer {
                if existingWake.view !== wakeHostView {
                    existingWake.view?.removeGestureRecognizer(existingWake)
                    wakeHostView?.addGestureRecognizer(existingWake)
                }
            } else {
                // Non-menu remote presses/touches must re-enable AVKit playback controls
                // after Menu hid the transport bar, without ever consuming the input.
                // Attached to the window so presses still reach it even when
                // `showsPlaybackControls = false` leaves AVPlayerViewController unfocused.
                let wake = UITapGestureRecognizer(target: nil, action: nil)
                wake.allowedPressTypes = [
                    UIPress.PressType.upArrow,
                    .downArrow,
                    .leftArrow,
                    .rightArrow,
                    .select,
                    .playPause,
                ].map { NSNumber(value: $0.rawValue) }
                wake.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.indirect.rawValue)]
                wake.cancelsTouchesInView = false
                wake.delegate = menuGestureDelegate
                wakeHostView?.addGestureRecognizer(wake)
                interactionWakeRecognizer = wake
            }

            if let existingHold = holdRightRecognizer {
                if existingHold.view !== controller.view {
                    controller.view.addGestureRecognizer(existingHold)
                }
            } else {
                let hold = UILongPressGestureRecognizer(target: self, action: #selector(handleHoldRightFastForward(_:)))
                hold.allowedPressTypes = [NSNumber(value: UIPress.PressType.rightArrow.rawValue)]
                hold.allowedTouchTypes = []
                hold.minimumPressDuration = TVPlayerGesturePolicy.holdFastForwardMinimumDuration
                hold.cancelsTouchesInView = false
                controller.view.addGestureRecognizer(hold)
                holdRightRecognizer = hold
            }
            syncTransportEscapeCommand()
        }

        @MainActor
        @objc private func handleHoldRightFastForward(_ gesture: UILongPressGestureRecognizer) {
            switch gesture.state {
            case .began:
                guard !transportChrome.isVisible, !isModalSheetPresented else { return }
                onHoldFastForwardChanged?(true)
            case .ended, .cancelled, .failed:
                onHoldFastForwardChanged?(false)
            default:
                break
            }
        }

        private static func resolveModalRoot(from start: UIViewController) -> UIViewController? {
            var current: UIViewController? = start
            var topmost: UIViewController = start
            while let vc = current {
                if vc.presentingViewController != nil {
                    return vc
                }
                topmost = vc
                current = vc.parent
            }
            return topmost
        }

        @MainActor
        func restorePlaybackControlsOnInteraction() {
            guard isTemporarilyHidingControls else { return }
            isTemporarilyHidingControls = false
            if let controller = playerViewController,
               controller.showsPlaybackControls != allowsPlaybackControls {
                controller.showsPlaybackControls = allowsPlaybackControls
                controller.setNeedsFocusUpdate()
            }
        }

        @MainActor
        @objc private func handleMenuPress(_ recognizer: MenuPressDismissGestureRecognizer) {
            switch recognizer.state {
            case .ended, .recognized:
                isHandlingMenuPressToDismiss = false
                _ = dismissTransportBarIfVisible(forceAfterCommittedMenuPress: true)
            case .cancelled, .failed:
                isHandlingMenuPressToDismiss = false
            default:
                break
            }
        }

        @MainActor
        var isInfoPanelVisible: Bool {
            guard !transportChrome.isVisible else { return false }
            var hosts: [any TVPlayerInfoPanelHosting] = []
            if let chaptersHost { hosts.append(chaptersHost) }
            if let infoHost = infoHost as? any TVPlayerInfoPanelHosting { hosts.append(infoHost) }
            if let episodesHost { hosts.append(episodesHost) }
            return hosts.contains { $0.isInfoPanelPresentedOnScreen }
        }

        @MainActor
        func shouldInterceptMenuPressAtRecognizer() -> Bool {
            guard canDismissTransportBarOnMenuPress(),
                  let controller = playerViewController
            else {
                return false
            }
            // Yield only to external windows (e.g. system UIMenu popups or alerts
            // presented in another window). Inside the player window, intercept `.menu`
            // for ANY focus (toolbar buttons hosted in AVKit overlay layers OR
            // full-screen scrubber/container) so Back while the toolbar is open always
            // hides only the toolbar.
            if let focusedView = controller.view.window?.windowScene?.focusSystem?.focusedItem as? UIView,
               let playerWindow = controller.view.window,
               focusedView.window !== playerWindow {
                return false
            }
            return true
        }

        @MainActor
        func canDismissTransportBarOnMenuPress() -> Bool {
            guard let controller = playerViewController,
                  allowsPlaybackControls,
                  !isModalSheetPresented,
                  controller.presentedViewController == nil,
                  menuPresenter.presentingName == nil,
                  transportChrome.isVisible
            else {
                return false
            }
            return true
        }

        @MainActor
        func consumeExitOrDismissTransportBar() -> Bool {
            isHandlingMenuPressToDismiss = false
            if dismissTransportBarIfVisible() {
                return true
            }
            if let last = lastToolbarDismissTime,
               ContinuousClock.now - last < .milliseconds(220) {
                return true
            }
            if let lastHidden = transportChrome.lastHiddenAt,
               ContinuousClock.now - lastHidden < .milliseconds(220) {
                return true
            }
            return false
        }

        @MainActor
        func dismissTransportBarIfVisible(forceAfterCommittedMenuPress: Bool = false) -> Bool {
            guard let controller = playerViewController else {
                return false
            }
            if !forceAfterCommittedMenuPress {
                guard canDismissTransportBarOnMenuPress() else {
                    return false
                }
            } else {
                guard allowsPlaybackControls,
                      !isModalSheetPresented,
                      controller.presentedViewController == nil,
                      menuPresenter.presentingName == nil
                else {
                    return false
                }
            }
            lastToolbarDismissTime = ContinuousClock.now
            isTemporarilyHidingControls = true
            // Ensure wake recognizer is attached to the active UIWindow before controls hide.
            installMenuPressRecognizerIfNeeded(on: controller)
            controller.showsPlaybackControls = false
            transportChrome.setChromeVisible(false)
            onDismissTransportChromeByBack?()
            return true
        }
    }
}

@MainActor
final class DokiAVPlayerViewController: AVPlayerViewController {
    var shouldInterceptBackForTransportBar: (() -> Bool)?
    var onInterceptBackForTransportBar: (() -> Void)?
    private var swallowedBackPressOnBegan = false
    private var cachedEscapeCommand: UIKeyCommand?

    private var escapeDismissCommand: UIKeyCommand {
        if let cachedEscapeCommand { return cachedEscapeCommand }
        let cmd = UIKeyCommand(
            input: UIKeyCommand.inputEscape,
            modifierFlags: [],
            action: #selector(handleEscapeDismissKeyCommand(_:))
        )
        cmd.wantsPriorityOverSystemBehavior = true
        cachedEscapeCommand = cmd
        return cmd
    }

    override var keyCommands: [UIKeyCommand]? {
        var commands = super.keyCommands ?? []
        if shouldInterceptBackForTransportBar?() == true {
            commands.insert(escapeDismissCommand, at: 0)
        }
        return commands
    }

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        if action == #selector(handleEscapeDismissKeyCommand(_:)) {
            return shouldInterceptBackForTransportBar?() == true
        }
        return super.canPerformAction(action, withSender: sender)
    }

    @objc private func handleEscapeDismissKeyCommand(_ sender: UIKeyCommand) {
        onInterceptBackForTransportBar?()
    }

    private static func isBackPress(_ press: UIPress) -> Bool {
        press.type == .menu || press.key?.keyCode == .keyboardEscape
    }

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        if presses.contains(where: Self.isBackPress),
           shouldInterceptBackForTransportBar?() == true {
            swallowedBackPressOnBegan = true
            onInterceptBackForTransportBar?()
            return
        }
        super.pressesBegan(presses, with: event)
    }

    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        if swallowedBackPressOnBegan, presses.contains(where: Self.isBackPress) {
            swallowedBackPressOnBegan = false
            return
        }
        super.pressesEnded(presses, with: event)
    }

    override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        if swallowedBackPressOnBegan, presses.contains(where: Self.isBackPress) {
            swallowedBackPressOnBegan = false
            return
        }
        super.pressesCancelled(presses, with: event)
    }
}

/// Recognizes remote `.menu` presses at the `AVPlayerViewController` host level
/// so closing an open transport bar beats internal bar focus-reset recognizers.
@MainActor
final class MenuPressDismissGestureRecognizer: UIGestureRecognizer {
    var canInterceptMenuPress: (() -> Bool)?

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent) {
        super.pressesBegan(presses, with: event)
        guard presses.contains(where: { $0.type == .menu }) else {
            state = .failed
            return
        }
        guard canInterceptMenuPress?() == true else {
            state = .failed
            return
        }
        state = .began
    }

    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent) {
        super.pressesEnded(presses, with: event)
        guard presses.contains(where: { $0.type == .menu }) else { return }
        if state == .began || state == .changed {
            // Once pressesBegan committed to dismissing the open transport bar,
            // never downgrade to .failed on finger-up if AVKit flipped visibility
            // mid-press — failing here would release .menu to exit the video.
            state = .ended
        }
    }

    override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent) {
        super.pressesCancelled(presses, with: event)
        if state == .began || state == .changed {
            state = .cancelled
        } else {
            state = .failed
        }
    }

    override func canPrevent(_ preventedGestureRecognizer: UIGestureRecognizer) -> Bool {
        guard canInterceptMenuPress?() == true else { return false }
        return preventedGestureRecognizer !== self
    }

    override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool {
        false
    }

    override func shouldBeRequiredToFail(by otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        guard canInterceptMenuPress?() == true else { return false }
        return otherGestureRecognizer !== self
    }
}

/// Coordinates `.menu` press interception when the bottom transport bar is open.
@MainActor
final class MenuPressGestureDelegate: NSObject, UIGestureRecognizerDelegate {
    weak var owner: PlayerViewControllerRepresentable.Coordinator?

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        if let owner, gestureRecognizer === owner.interactionWakeRecognizer {
            owner.restorePlaybackControlsOnInteraction()
        }
        return false
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive press: UIPress) -> Bool {
        guard let owner else { return false }
        if gestureRecognizer === owner.interactionWakeRecognizer {
            if press.type != .menu {
                owner.restorePlaybackControlsOnInteraction()
            }
            return false
        }
        guard gestureRecognizer === owner.menuPressRecognizer,
              press.type == .menu
        else {
            return false
        }
        let shouldIntercept = owner.shouldInterceptMenuPressAtRecognizer()
        owner.isHandlingMenuPressToDismiss = shouldIntercept
        return shouldIntercept
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard let owner, gestureRecognizer === owner.menuPressRecognizer else { return false }
        return owner.shouldInterceptMenuPressAtRecognizer()
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        false
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        guard let owner,
              gestureRecognizer === owner.menuPressRecognizer,
              owner.shouldInterceptMenuPressAtRecognizer()
        else {
            return false
        }
        return otherGestureRecognizer !== gestureRecognizer
    }
}

/// Tracks transport bar visibility to defer background menu replacement while keeping danmaku visible.
final class TransportChromeDelegate: NSObject, AVPlayerViewControllerDelegate {
    weak var overlay: DanmakuOverlayView?
    weak var owner: PlayerViewControllerRepresentable.Coordinator?
    /// Mirror chrome visibility to the title layer and source audit.
    var onChromeVisible: ((Bool) -> Void)?
    /// Mirrored to the overlay; writable for unit tests that simulate chrome.
    var isVisible = false
    /// Timestamp of the last visible -> hidden transition, used to guard against
    /// AVKit native dismissal / fade-out racing an incoming `.onExitCommand`.
    private(set) var lastHiddenAt: ContinuousClock.Instant?

    func playerViewController(
        _ playerViewController: AVPlayerViewController,
        willTransitionToVisibilityOfTransportBar visible: Bool,
        with coordinator: any AVPlayerViewControllerAnimationCoordinator
    ) {
        // AVKit invokes this on the main thread; apply immediately so the first
        // remote Down does not race a still-ticking overlay / decoder.
        applyChromeVisibility(visible)
        coordinator.addCoordinatedAnimations({ [weak self] in
            self?.applyChromeVisibility(visible)
        }, completion: { [weak self] _ in
            guard let self else { return }
            if visible {
                self.owner?.onTransportBarShown?()
            } else {
                self.owner?.flushMenus?()
            }
        })
    }

    func setChromeVisible(_ visible: Bool) {
        applyChromeVisibility(visible)
    }

    private func applyChromeVisibility(_ visible: Bool) {
        let wasVisible = isVisible
        isVisible = visible
        if wasVisible && !visible {
            lastHiddenAt = ContinuousClock.now
        }
        overlay?.setTransportChromeVisible(visible)
        onChromeVisible?(visible)
        owner?.onChromeVisibilityChanged?()
        if visible {
            owner?.onTransportBarShown?()
        } else {
            owner?.flushMenus?()
        }
    }
}

@MainActor
private enum TVTransportBarEscapeDispatcher {
    private static var handlers: [ObjectIdentifier: () -> Void] = [:]

    static func register(_ root: UIViewController, handler: @escaping () -> Void) {
        handlers[ObjectIdentifier(root)] = handler
    }

    static func unregister(_ root: UIViewController) {
        handlers.removeValue(forKey: ObjectIdentifier(root))
    }

    static func perform(for root: UIViewController) {
        handlers[ObjectIdentifier(root)]?()
    }
}

private extension UIViewController {
    @objc func dokiHandleTransportBarEscape(_ sender: Any?) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            TVTransportBarEscapeDispatcher.perform(for: self)
        }
    }
}

/// Observes playback time & forward buffer changes without invalidating the
/// player body, keeping `sourceAuditMayUseNetwork` in sync across buffering/seek
/// transitions so background audits never deadlock.
private struct PlayerSourceAuditClock: View {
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
            .accessibilityHidden(true)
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

/// Evaluates the shared `PlayerSkipCoordinator` at 2 Hz without re-rendering `PlayerScreen` body
/// unless the active prompt itself changes.
private struct TVSkipClockObserver: View {
    let clock: PlaybackClock
    let phase: PlaybackPhase
    let hasPresentedVideo: Bool
    let route: PlaybackRoute
    let nextEpisode: Episode?
    let skipCoordinator: PlayerSkipCoordinator
    let preferences: PlaybackPreferences
    let onMenuContextTick: (Double, Double) -> Void
    let onAutoAction: (SkipAutoAction) -> Void

    private var halfSecondTick: Int {
        Int((clock.currentTime * 2).rounded(.down))
    }

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .onChange(of: halfSecondTick) { _, _ in
                guard hasPresentedVideo else { return }
                let total = max(clock.duration, route.durationSeconds)
                onMenuContextTick(clock.currentTime, total)
                let nextTitle = nextEpisode.map { EpisodeDisplayFormatter.fullLine(for: $0) }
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
