import AVFoundation
import Foundation
import Observation
import DokiCore
import DokiPlayback

/// Isolated high-frequency playback clock so HUD scrubbers and time labels can
/// observe 4 Hz time updates without invalidating the full player view tree.
@MainActor
@Observable
public final class PlaybackClock {
    public var currentTime: Double = 0
    public var duration: Double = 0
    public var bufferedSecondsAhead: Double = 0
    public init() {}
}

@MainActor
@Observable
public final class PlayerViewModel {
    public struct SourceReplacement {
        public let sourceName: String
        public let start: SourceSwitchStart
        public let onCannotResume: () -> Void
        public let onInstall: () -> Void
        public let onFailure: (String?) -> Void

        public init(
            sourceName: String = "",
            start: SourceSwitchStart,
            onCannotResume: @escaping () -> Void,
            onInstall: @escaping () -> Void,
            onFailure: @escaping (String?) -> Void
        ) {
            self.sourceName = sourceName
            self.start = start
            self.onCannotResume = onCannotResume
            self.onInstall = onInstall
            self.onFailure = onFailure
        }
    }

    public let player = AVPlayer()
    public let clock = PlaybackClock()

    public private(set) var phase: PlaybackPhase = .idle
    public private(set) var currentTime: Double = 0 {
        didSet {
            if clock.currentTime != currentTime { clock.currentTime = currentTime }
        }
    }
    public private(set) var duration: Double = 0 {
        didSet {
            if clock.duration != duration { clock.duration = duration }
        }
    }
    @ObservationIgnored private var lastAccessLogSampleAt: Date = .distantPast
    @ObservationIgnored private var cachedAccessLogBytes: Int64 = 0
    @ObservationIgnored private var cachedAccessLogBitrate: Double?
    @ObservationIgnored private var cachedAccessLogDroppedFrames: Int = 0
    @ObservationIgnored private var errorLogEntryCount: Int = 0
    @ObservationIgnored private var lastEvaluatedErrorLogEntryCount: Int = 0
    public private(set) var isPlaying = false
    public private(set) var failure: PlaybackFailure?
    public private(set) var isLoadingMedia = false
    public private(set) var isExternalPlaybackActive = false
    public private(set) var replacingSourceName: String?
    public var isReplacingSource: Bool { replacingSourceName != nil }
    /// The user's playback intent. `isPlaying` is derived from the player's
    /// time control status and is unreliable while waiting for data; a pause
    /// during buffering must not be interpreted as "keep playing".
    public private(set) var playWhenReady = false

    @ObservationIgnored private var ticker: Task<Void, Never>?
    @ObservationIgnored private var loadGeneration = UUID()
    @ObservationIgnored private var seekGeneration = UUID()
    @ObservationIgnored private var replacementTask: Task<Void, Never>?
    @ObservationIgnored private var installingReplacement: InstallingReplacement?
    @ObservationIgnored private var replacementGeneration = UUID()
    @ObservationIgnored private var reportedWatched = false
    /// Mirrors `bangumiSyncPolicy.watchThresholdPercent` (0 disables auto-mark,
    /// 80 or 90 sets the percentage threshold) so playback checkpoints respect
    /// the user's configured watch threshold instead of hardcoding 90%.
    @ObservationIgnored public var watchThresholdPercent: Int = 90
    @ObservationIgnored private var mediaProxy: MediaProxyServer?
    @ObservationIgnored private var localPackServer: LocalPackHTTPServer?
    @ObservationIgnored private var onCheckpoint: ((Double, Double, PlaybackCheckpointReason) -> Void)?
    @ObservationIgnored private var lastCheckpoint: Double = -1_000
    @ObservationIgnored private var durationHint: Double = 0
    @ObservationIgnored private var hasEnded = false
    /// The newest user-committed seek target. While a seek is in flight the
    /// player clock is still the old position, so the journal must use this
    /// target instead of silently keeping the previous checkpoint.
    @ObservationIgnored private var committedSeekTarget: Double?
    /// Non-nil while the current seek call owns the player. A superseded seek
    /// must not clear the newer seek's ownership or write its old target.
    @ObservationIgnored private var activeSeekID: UUID?
    /// Wall time of the last media-time advancement. Used to distinguish a
    /// natural end (the timeline moved recently) from a paused seek to the
    /// tail, which must not auto-mark the episode as watched.
    @ObservationIgnored private var lastAdvanceAt: Date?
    /// Checkpoints are only meaningful once the item is ready and the initial
    /// resume seek has completed; otherwise the first tick would save 0 seconds
    /// over an existing continue-watching position.
    @ObservationIgnored private var readyForPlayback = false
    public var hasPresentedVideo: Bool { firstFrameSeen }
    /// Retry can use the last valid clock reading even when the item has failed.
    public var playbackPosition: Double {
        if let installingReplacement { return installingReplacement.oldPosition }
        // A seek is a deliberate position write. Keep reporting the committed
        // target while AVPlayer is still seeking so close/background checkpoints
        // cannot roll the journal back to the pre-seek clock.
        if activeSeekID != nil { return currentTime }
        let seconds = player.currentTime().seconds
        guard readyForPlayback, phase != .failed, seconds.isFinite else { return currentTime }
        return max(0, seconds)
    }
    public var bufferedSecondsAhead: Double {
        let time = player.currentTime().seconds
        guard time.isFinite else { return 0 }
        return player.currentItem?.loadedTimeRanges.map(\.timeRangeValue).filter {
            $0.start.seconds <= time && CMTimeRangeGetEnd($0).seconds >= time
        }.map { CMTimeRangeGetEnd($0).seconds - time }.max() ?? 0
    }

    public init() {
        #if os(macOS)
        displaySleepController = MacProcessDisplaySleepController()
        #endif
        player.allowsExternalPlayback = true
        // AVPlayer defaults preventsDisplaySleepDuringVideoPlayback to NO on macOS
        // (YES on iOS/tvOS). Set it explicitly so active video playback cannot
        // let the display idle-sleep, regardless of platform defaults.
        player.preventsDisplaySleepDuringVideoPlayback = true
        #if os(iOS)
        player.usesExternalPlaybackWhileExternalScreenIsActive = true
        #endif
    }

    #if os(macOS)
    init(displaySleepController: any PlaybackDisplaySleepControlling) {
        self.displaySleepController = displaySleepController
        player.allowsExternalPlayback = true
        player.preventsDisplaySleepDuringVideoPlayback = true
    }

    @ObservationIgnored private let displaySleepController: any PlaybackDisplaySleepControlling

    var appliedDisplaySleepMode: PlaybackDisplaySleepMode {
        displaySleepController.currentMode
    }

    private func syncDisplaySleepMode() {
        let mode = PlaybackDisplaySleepPolicy.mode(
            phase: phase,
            playWhenReady: playWhenReady,
            isExternalPlaybackActive: isExternalPlaybackActive
        )
        displaySleepController.apply(mode)
    }

    deinit {
        displaySleepController.release()
    }
    #endif

    private static var shouldAllowLANProxy: Bool {
        #if os(iOS) || os(macOS)
        return true
        #else
        return false
        #endif
    }

    public func videoPresentationChanged(_ ready: Bool) {
        guard ready, let item = player.currentItem else { return }
        if !firstFrameSeen { DokiPerformance.signposter.emitEvent("First video frame") }
        firstFrameSeen = true
        stallEvaluator.firstFrameWaitSeconds = 0
        if videoCodec == nil || audioCodec == nil {
            Task { @MainActor [weak self, weak item] in
                guard let self, let item, self.player.currentItem === item else { return }
                await self.inspectMediaTracks(for: item)
            }
        }
    }

    public func setSceneActive(_ active: Bool) {
        guard isSceneActive != active else { return }
        isSceneActive = active
        if !active {
            stallEvaluator.resetWaitOnly(
                bufferedAhead: bufferedSecondsAhead,
                bytesTransferred: currentBytesTransferred()
            )
            videoFreezeTracker.noteSeek(graceSeconds: 3.0)
        } else {
            videoFreezeTracker.noteSeek(graceSeconds: 2.0)
        }
    }

    public func setPictureInPicture(_ active: Bool) {
        guard isPictureInPictureActive != active else { return }
        isPictureInPictureActive = active
        videoFreezeTracker.noteSeek(graceSeconds: 3.0)
    }

    public func setUserScrubbing(_ scrubbing: Bool) {
        guard isUserScrubbing != scrubbing else { return }
        isUserScrubbing = scrubbing
        if scrubbing {
            stallEvaluator.resetWaitOnly(
                bufferedAhead: bufferedSecondsAhead,
                bytesTransferred: currentBytesTransferred()
            )
        } else {
            stallEvaluator.noteSeek(
                at: .now,
                readyForPlayback: readyForPlayback,
                bufferedAhead: bufferedSecondsAhead,
                bytesTransferred: currentBytesTransferred()
            )
        }
    }

    private var firstFrameSeen = false
    @ObservationIgnored private var endObserver: (any NSObjectProtocol)?
    @ObservationIgnored private var failedEndObserver: (any NSObjectProtocol)?
    @ObservationIgnored private var timeJumpedObserver: (any NSObjectProtocol)?
    @ObservationIgnored private var errorLogObserver: (any NSObjectProtocol)?

    @ObservationIgnored private var onQuality: ((SourcePlaybackReport) -> Void)?
    @ObservationIgnored private var quality = SourcePlaybackReport(sessionID: UUID())
    @ObservationIgnored private var loadStartedAt = Date()
    @ObservationIgnored private var lastTickAt = Date()
    @ObservationIgnored private var lastTickMediaTime: Double = 0
    @ObservationIgnored private var stallEvaluator = PlaybackStallEvaluator()
    @ObservationIgnored private var isSceneActive = true
    @ObservationIgnored private var isPictureInPictureActive = false
    @ObservationIgnored private var isUserScrubbing = false
    @ObservationIgnored private weak var cachedVideoItemTrack: AVPlayerItemTrack?
    @ObservationIgnored private weak var cachedVideoItemOwner: AVPlayerItem?
    @ObservationIgnored private var pendingSeekTarget: Double?
    @ObservationIgnored private var seekCoalesceTask: Task<Void, Never>?
    @ObservationIgnored private var lastQualityReportAt: Double = -1
    @ObservationIgnored private var qualityFinalized = false
    @ObservationIgnored private var preFirstFrameAdvanceSeconds: Double = 0
    @ObservationIgnored private var isProgressiveMP4 = false
    @ObservationIgnored private var didExpandForwardBuffer = false
    @ObservationIgnored private var preferredPlaybackRate: Float = 1.0
    @ObservationIgnored private var cachedAudibleGroup: AVMediaSelectionGroup?
    @ObservationIgnored private var cachedLegibleGroup: AVMediaSelectionGroup?
    public var videoCodec: String?
    public var videoFPS: Double?
    public var videoHDRFormatBadge: String?
    public var videoColorSpaceLabel: String?
    public var audioCodec: String?
    public var audioTrackCount: Int = 0
    public var audioChannelCount: Int = 0
    public var audioChannelLayoutLabel: String?
    public var isDolbyAtmos: Bool = false
    public var isMultichannelAudio: Bool = false
    public var audioTapBypassedForSpatialProtection: Bool = false
    public var lastMediaErrorLogSummary: String?
    public var proxyAdsRemoved: Int = 0
    public var usingProxy: Bool = false
    public var audioTapActive: Bool = false
    public var abLoop = ABLoopState()
    public let sleepTimer = SleepTimerController()
    public var externalSubtitleTrack: ExternalSubtitleTrack?
    public var externalSubtitleOffsetSeconds: Double = 0
    public var silentStallNeedsBackupSwitch: Bool = false
    public private(set) var droppedVideoFrames: Int = 0
    public private(set) var videoFreezeRecoveryCount: Int = 0
    @ObservationIgnored public let audioProcessor = AudioDSPProcessor()
    @ObservationIgnored private var cachedAudioTracks: [AVAssetTrack] = []
    @ObservationIgnored private var audioEnhancementConfig = AudioEnhancementConfiguration()
    @ObservationIgnored private var silentStallTracker = SilentStallRescueTracker()
    @ObservationIgnored private var videoFreezeTracker = VideoFreezeRescueTracker()
    @ObservationIgnored private var pendingExternalVideoFrameStall = false
    @ObservationIgnored private var isApplyingABLoopSeek = false
    @ObservationIgnored private var isApplyingVideoFreezeRecovery = false
    @ObservationIgnored private var trackPreference: SubjectTrackPreference?
    @ObservationIgnored private var onTrackPreferenceChanged: ((SubjectTrackPreference) -> Void)?
    @ObservationIgnored private var onAbnormalShortEnd: ((Double, Double) -> Void)?
    @ObservationIgnored private var onRequestAdFilterBypassReload: (() -> Void)?
    @ObservationIgnored private var onVideoFreezeRecovered: ((Int) -> Void)?

    public func load(
        url: URL,
        startAt: Double,
        userAgent: String? = nil,
        headers: [String: String] = [:],
        mediaTypeHint: String? = nil,
        durationHint: Double,
        forceProxy: Bool = false,
        hlsAdFilteringMode: HLSAdFilteringMode = .smart,
        parallelRangeMP4: Bool = false,
        hlsPrefetchEnabled: Bool = true,
        preloadedPlaylists: [URL: PreloadedHLSPlaylist] = [:],
        sourceReplacement: SourceReplacement? = nil,
        onInstall: () -> Void = {},
        trackPreference: SubjectTrackPreference? = nil,
        onTrackPreferenceChanged: ((SubjectTrackPreference) -> Void)? = nil,
        onAbnormalShortEnd: ((Double, Double) -> Void)? = nil,
        onRequestAdFilterBypassReload: (() -> Void)? = nil,
        onVideoFreezeRecovered: ((Int) -> Void)? = nil,
        onQuality: ((SourcePlaybackReport) -> Void)? = nil,
        onCheckpoint: @escaping (Double, Double, PlaybackCheckpointReason) -> Void
    ) {
        cancelSourceReplacement()
        let replacementToken = UUID()
        if let sourceReplacement {
            replacementGeneration = replacementToken
            let trimmed = sourceReplacement.sourceName.trimmingCharacters(in: .whitespacesAndNewlines)
            replacingSourceName = trimmed.isEmpty ? "目标线路" : trimmed
        } else {
            stop(reason: .switchSource)
            onInstall()
            phase = .preparing
            isLoadingMedia = true
            #if os(macOS)
            syncDisplaySleepMode()
            #endif
        }
        let previousGeneration = loadGeneration
        let oldItem = player.currentItem
        let work = Task { @MainActor [weak self] in
            guard let self,
                  !Task.isCancelled,
                  self.loadGeneration == previousGeneration,
                  sourceReplacement == nil || self.replacementGeneration == replacementToken else {
                sourceReplacement?.onFailure(nil)
                return
            }
            if sourceReplacement?.start == .confirmRestart {
                self.replacementTask = nil
                self.replacingSourceName = nil
                sourceReplacement?.onCannotResume()
                return
            }
            let proxyDiagnostics = ProxyDiagnostics()
            var playbackURL = url
            var proxy: MediaProxyServer?
            var packServer: LocalPackHTTPServer?
            let resolvedHint = mediaTypeHint?.lowercased()
            let ext = url.pathExtension.lowercased()
            let isLocalHLS = url.isFileURL && (resolvedHint == "m3u8" || ext == "m3u8")
            if isLocalHLS {
                let packDir = url.deletingLastPathComponent()
                let packEntry = url.lastPathComponent
                let allowLAN = Self.shouldAllowLANProxy
                if let startedPack = await Task.detached(priority: .userInitiated, operation: {
                    try? LocalPackHTTPServer.start(
                        directory: packDir,
                        entryRelativePath: packEntry,
                        allowLANConnections: allowLAN
                    )
                }).value {
                    packServer = startedPack
                    playbackURL = startedPack.entryURL
                }
            }
            guard !Task.isCancelled,
                  self.loadGeneration == previousGeneration,
                  sourceReplacement == nil || self.replacementGeneration == replacementToken else {
                packServer?.stop()
                sourceReplacement?.onFailure(nil)
                return
            }
            let isHLS = resolvedHint == "m3u8" || ext == "m3u8"
            let isMP4 = resolvedHint == "mp4" || ext == "mp4"
            let needsProxy = !isLocalHLS && !url.isFileURL && (
                forceProxy
                || MediaProxyPolicy.requiresProxy(headers: headers)
                || (isHLS && (hlsAdFilteringMode != .off || hlsPrefetchEnabled))
                || (isMP4 && parallelRangeMP4)
            )
            if needsProxy {
                let allowLAN = Self.shouldAllowLANProxy
                let preferLoopback = !self.player.isExternalPlaybackActive
                let started: MediaProxyServer? = await Task.detached(priority: .userInitiated) {
                    try? MediaProxyServer.start(
                        assetURL: url,
                        headers: headers,
                        mediaTypeHint: mediaTypeHint,
                        hlsAdFilteringMode: hlsAdFilteringMode,
                        parallelRangeMP4: parallelRangeMP4,
                        hlsPrefetchEnabled: hlsPrefetchEnabled,
                        preloadedPlaylists: preloadedPlaylists,
                        allowLANConnections: allowLAN,
                        onAdsRemoved: { [weak self] delta in
                            Task { @MainActor [weak self] in
                                proxyDiagnostics.adsRemoved += delta
                                if self?.activeProxyDiagnostics === proxyDiagnostics {
                                    self?.proxyAdsRemoved = proxyDiagnostics.adsRemoved
                                }
                            }
                        }
                    )
                }.value
                guard !Task.isCancelled,
                      self.loadGeneration == previousGeneration,
                      sourceReplacement == nil || self.replacementGeneration == replacementToken else {
                    if let started {
                        DispatchQueue.global(qos: .userInitiated).async { started.stop() }
                    }
                    if let packServer {
                        DispatchQueue.global(qos: .userInitiated).async { packServer.stop() }
                    }
                    sourceReplacement?.onFailure(nil)
                    return
                }
                if let started {
                    proxy = started
                    // Use pure 127.0.0.1 loopback for local playback so VPN/proxy TUNs
                    // or Wi-Fi roaming cannot stall local AVPlayer segment fetches.
                    playbackURL = preferLoopback ? started.loopbackURL : started.localURL
                } else {
                    proxy = nil
                }
            }
            let asset = AVURLAsset(url: playbackURL, options: userAgent.map { [AVURLAssetHTTPUserAgentKey: $0] })
            let progressiveMP4 = resolvedHint == "mp4" || ext == "mp4"
            // A player item cannot move between AVPlayers. The visible player
            // gets a fresh item backed by the same asset and proxy.
            let item = AVPlayerItem(asset: asset)
            // Keep default pitch algorithm at 1.0x; switch to `.spectral` only for
            // non-1x rates so tvOS audio renderers stay clean on rate/buffer transitions.
            item.preferredForwardBufferDuration = progressiveMP4 ? 1 : 6
            var startAt = startAt
            var shouldPlay = true
            if let sourceReplacement {
                let standbyItem = AVPlayerItem(asset: asset)
                let staged = await self.stageReplacement(standbyItem, start: sourceReplacement.start)
                guard !Task.isCancelled, self.loadGeneration == previousGeneration,
                      self.player.currentItem === oldItem, self.replacementGeneration == replacementToken else {
                    proxy?.stop()
                    packServer?.stop()
                    sourceReplacement.onFailure(nil)
                    return
                }
                guard case .ready(let position) = staged else {
                    self.replacementTask = nil
                    self.replacingSourceName = nil
                    proxy?.stop()
                    packServer?.stop()
                    if case .cannotResume = staged {
                        sourceReplacement.onCannotResume()
                    } else {
                        sourceReplacement.onFailure("新线路暂时播不了。")
                    }
                    return
                }
                startAt = position
                let activeRate = self.player.rate > 0 ? self.player.rate : self.player.defaultRate
                let preservedRate = activeRate > 0 ? activeRate : self.preferredPlaybackRate
                let installation = InstallingReplacement(oldItem: oldItem, oldPosition: self.playbackPosition)
                self.installingReplacement = installation
                self.ticker?.cancel()
                self.player.pause()
                self.player.replaceCurrentItem(with: item)
                let prepared = await self.prepareReplacementItem(item, at: position)
                guard !Task.isCancelled, self.loadGeneration == previousGeneration,
                      self.player.currentItem === item, self.replacementGeneration == replacementToken else {
                    proxy?.stop()
                    packServer?.stop()
                    sourceReplacement.onFailure(nil)
                    return
                }
                guard prepared else {
                    self.cancelSourceReplacement()
                    proxy?.stop()
                    packServer?.stop()
                    sourceReplacement.onFailure("新线路暂时播不了。")
                    return
                }
                self.installingReplacement = nil
                shouldPlay = self.playWhenReady || self.phase == .failed || self.phase == .ended
                self.stop(reason: .switchSource, installing: installation)
                self.preferredPlaybackRate = preservedRate
                sourceReplacement.onInstall()
            } else {
                self.preferredPlaybackRate = self.player.defaultRate > 0 ? self.player.defaultRate : 1.0
            }
            let generation = UUID()
            self.loadGeneration = generation
            self.onCheckpoint = onCheckpoint
            self.onQuality = onQuality
            self.trackPreference = trackPreference
            self.onTrackPreferenceChanged = onTrackPreferenceChanged
            self.onAbnormalShortEnd = onAbnormalShortEnd
            self.onRequestAdFilterBypassReload = onRequestAdFilterBypassReload
            self.onVideoFreezeRecovered = onVideoFreezeRecovered
            self.videoCodec = nil
            self.videoFPS = nil
            self.videoHDRFormatBadge = nil
            self.videoColorSpaceLabel = nil
            self.audioCodec = nil
            self.audioTrackCount = 0
            self.audioChannelCount = 0
            self.audioChannelLayoutLabel = nil
            self.isDolbyAtmos = false
            self.isMultichannelAudio = false
            self.audioTapBypassedForSpatialProtection = false
            self.lastMediaErrorLogSummary = nil
            self.proxyAdsRemoved = 0
            self.usingProxy = false
            self.audioTapActive = false
            self.cachedAudioTracks = []
            self.cachedVideoItemTrack = nil
            self.cachedVideoItemOwner = nil
            self.abLoop.clear()
            self.silentStallTracker.reset()
            self.videoFreezeTracker.reset()
            self.pendingExternalVideoFrameStall = false
            self.isApplyingVideoFreezeRecovery = false
            self.droppedVideoFrames = 0
            self.videoFreezeRecoveryCount = 0
            self.cachedAccessLogDroppedFrames = 0
            self.errorLogEntryCount = 0
            self.lastEvaluatedErrorLogEntryCount = 0
            self.silentStallNeedsBackupSwitch = false
            self.isApplyingABLoopSeek = false
            self.quality = SourcePlaybackReport(sessionID: generation)
            self.qualityFinalized = false
            self.lastQualityReportAt = -1
            self.preFirstFrameAdvanceSeconds = 0
            self.stallEvaluator = PlaybackStallEvaluator()
            self.pendingSeekTarget = nil
            self.seekCoalesceTask?.cancel()
            self.seekCoalesceTask = nil
            self.loadStartedAt = .now
            self.lastTickAt = .now
            self.durationHint = durationHint
            self.duration = durationHint
            self.currentTime = max(0, startAt)
            self.lastTickMediaTime = max(0, startAt)
            self.lastCheckpoint = max(0, startAt)
            self.activeSeekID = nil
            self.committedSeekTarget = nil
            self.hasEnded = false
            self.lastAdvanceAt = nil
            self.reportedWatched = false
            self.failure = nil
            self.phase = .preparing
            self.isLoadingMedia = true
            self.isPlaying = false
            self.playWhenReady = false
            self.isExternalPlaybackActive = false
            self.player.preventsDisplaySleepDuringVideoPlayback = true
            self.readyForPlayback = false
            self.firstFrameSeen = false
            #if os(macOS)
            self.syncDisplaySleepMode()
            #endif
            self.removeEndObservers()
            self.mediaProxy = proxy
            self.activeProxyDiagnostics = proxyDiagnostics
            self.proxyAdsRemoved = proxyDiagnostics.adsRemoved
            self.usingProxy = proxy != nil
            self.localPackServer = packServer
            self.isProgressiveMP4 = progressiveMP4
            if sourceReplacement == nil { self.player.replaceCurrentItem(with: item) }
            // A small MP4 startup buffer does not require disabling AVPlayer's
            // underrun recovery. With automatic waiting disabled an exhausted
            // progressive buffer can stop at rate 0 without recovering.
            self.player.automaticallyWaitsToMinimizeStalling = true
            self.observeEnd(of: item)
            self.startTicker()
            await self.prepare(item: item, startAt: startAt, generation: generation, autoplay: shouldPlay,
                               positionPrepared: sourceReplacement != nil)
        }
        if sourceReplacement != nil { replacementTask = work }
    }

    @MainActor private final class ProxyDiagnostics {
        var adsRemoved = 0
    }

    @MainActor private final class PrerollResult {
        var succeeded: Bool?
        var cancelled = false
    }

    @ObservationIgnored private var activeProxyDiagnostics: ProxyDiagnostics?

    private struct InstallingReplacement {
        let oldItem: AVPlayerItem?
        let oldPosition: Double
    }

    public func cancelSourceReplacement() {
        replacementGeneration = UUID()
        replacementTask?.cancel()
        replacementTask = nil
        replacingSourceName = nil
        guard let installation = installingReplacement else { return }
        installingReplacement = nil
        player.currentItem?.cancelPendingSeeks()
        player.replaceCurrentItem(with: installation.oldItem)
        if playWhenReady { play() }
        if installation.oldItem != nil { startTicker() }
        #if os(macOS)
        syncDisplaySleepMode()
        #endif
    }

    private func prepareReplacementItem(_ item: AVPlayerItem, at position: Double) async -> Bool {
        // Keep the old item and proxy available until the visible player's new
        // item reaches the requested clock. A second load can still fail after preroll.
        let deadline = ContinuousClock.now + .seconds(PlaybackTiming.resolveBudgetSeconds)
        while item.status == .unknown, !Task.isCancelled, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(100))
        }
        guard item.status == .readyToPlay, !Task.isCancelled else { return false }
        guard position > 0 else { return true }
        let result = PrerollResult()
        let target = CMTime(seconds: position, preferredTimescale: 600)
        player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero) { finished in
            Task { @MainActor in result.succeeded = finished }
        }
        while result.succeeded == nil, !Task.isCancelled, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(100))
        }
        return result.succeeded == true && !Task.isCancelled && item.status == .readyToPlay
            && abs(item.currentTime().seconds - position) < 0.5
    }

    private enum StagedReplacement {
        case ready(Double)
        case cannotResume
        case failed
    }

    static func sourceSwitchResumePosition(_ position: Double, oldDuration: Double, newDuration: Double) -> Double? {
        guard position.isFinite, position >= 0,
              oldDuration.isFinite, oldDuration > 0, newDuration.isFinite, newDuration > 0,
              abs(oldDuration - newDuration) <= min(10, min(oldDuration, newDuration) * 0.025),
              position < newDuration,
              !PlaybackProgressPolicy.isNearEnd(position: position, duration: newDuration) else { return nil }
        return position
    }

    private func stageReplacement(_ item: AVPlayerItem, start: SourceSwitchStart) async -> StagedReplacement {
        // Keep the visible player running until the candidate can seek and preroll.
        let standby = AVPlayer(playerItem: item)
        let result = PrerollResult()
        standby.isMuted = true
        standby.preventsDisplaySleepDuringVideoPlayback = false
        defer {
            result.cancelled = true
            standby.cancelPendingPrerolls()
            item.cancelPendingSeeks()
            standby.replaceCurrentItem(with: nil)
        }
        let deadline = ContinuousClock.now + .seconds(PlaybackTiming.resolveBudgetSeconds)
        while standby.status == .unknown || item.status == .unknown {
            guard !Task.isCancelled, ContinuousClock.now < deadline,
                  standby.status != .failed, item.status != .failed else { return .failed }
            try? await Task.sleep(for: .milliseconds(100))
        }
        guard standby.status == .readyToPlay, item.status == .readyToPlay, !Task.isCancelled else { return .failed }

        // HLS can report ready before duration or seekable ranges are available.
        // Give those properties time to settle before asking to start over.
        var position = 0.0
        if start == .resume {
            while ContinuousClock.now < deadline, !Task.isCancelled, item.status == .readyToPlay {
                let oldDuration = player.currentItem?.duration.seconds ?? .nan
                let newDuration = item.duration.seconds
                if oldDuration.isFinite, oldDuration > 0, newDuration.isFinite, newDuration > 0 {
                    guard let target = Self.sourceSwitchResumePosition(
                        playbackPosition, oldDuration: oldDuration, newDuration: newDuration
                    ) else { return .cannotResume }
                    if target == 0 || Self.canSeek(item, to: target) {
                        position = target
                        break
                    }
                }
                try? await Task.sleep(for: .milliseconds(100))
            }
            guard !Task.isCancelled, item.status == .readyToPlay else { return .failed }
            guard ContinuousClock.now < deadline else { return .cannotResume }
        }

        let preroll: @MainActor () -> Void = {
            guard !result.cancelled, standby.status == .readyToPlay else {
                result.succeeded = false
                return
            }
            standby.preroll(atRate: 1) { finished in
                Task { @MainActor in result.succeeded = finished }
            }
        }
        if position > 0 {
            standby.seek(to: CMTime(seconds: position, preferredTimescale: 600),
                         toleranceBefore: .zero, toleranceAfter: .zero) { finished in
                Task { @MainActor in
                    if finished { preroll() } else { result.succeeded = false }
                }
            }
        } else {
            preroll()
        }
        while result.succeeded == nil, !Task.isCancelled, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(100))
        }
        guard result.succeeded == true, !Task.isCancelled, item.status == .readyToPlay else { return .failed }
        guard start == .resume else { return .ready(0) }
        // The original has continued playing while the candidate warmed up.
        // Read its latest clock before committing, including any user seek.
        guard let latest = Self.sourceSwitchResumePosition(
            playbackPosition, oldDuration: player.currentItem?.duration.seconds ?? .nan, newDuration: item.duration.seconds
        ), latest == 0 || Self.canSeek(item, to: latest) else { return .cannotResume }
        return .ready(latest)
    }

    private static func canSeek(_ item: AVPlayerItem, to seconds: Double) -> Bool {
        let time = CMTime(seconds: seconds, preferredTimescale: 600)
        return item.seekableTimeRanges.contains { CMTimeRangeContainsTime($0.timeRangeValue, time: time) }
    }

    /// Applies playback rate cleanly and only engages `.spectral` pitch correction
    /// when speed differs from 1.0× (avoiding `.timeDomain` audio-unit glitches on tvOS).
    public func applyPlaybackRate(_ rate: Float, applyImmediately: Bool = true) {
        let clamped = max(0.25, min(rate, 4.0))
        preferredPlaybackRate = clamped
        player.defaultRate = clamped
        if let item = player.currentItem {
            syncAudioTimePitchAlgorithm(for: item)
        }
        if applyImmediately, phase == .playing || player.timeControlStatus == .playing {
            player.rate = clamped
        }
    }

    private func syncAudioTimePitchAlgorithm(for item: AVPlayerItem) {
        // Keep Apple's default low-overhead audio path at 1.0× so standard playback
        // avoids unnecessary FFT pitch-shift buffering; engage `.spectral` only when
        // speed differs from 1.0× to prevent `.timeDomain` glitches on rate jumps.
        let desired: AVAudioTimePitchAlgorithm = abs(preferredPlaybackRate - 1.0) >= 0.01
            ? .spectral
            : .timeDomain
        if item.audioTimePitchAlgorithm != desired {
            item.audioTimePitchAlgorithm = desired
        }
    }

    /// Reports a confirmed video-only stall from an external frame clock (such as
    /// `VideoEnhancementSession` detecting advancing audio while `AVPlayerItemVideoOutput`
    /// produces no new frame PTS). Handled on the next tick through the same
    /// rate-limited recovery ladder.
    public func reportExternalVideoFrameStall() {
        guard installingReplacement == nil,
              player.currentItem != nil,
              readyForPlayback,
              phase == .playing,
              !isUserScrubbing else { return }
        pendingExternalVideoFrameStall = true
    }

    /// Rebuilds the VideoToolbox decode pipeline at the current timestamp using a tiny
    /// forward-tolerant seek (simulating a gentle manual scrubber nudge without jumping
    /// back into the same bad frame or wedging on exact discontinuity boundaries).
    @discardableResult
    public func refreshVideoPipeline() async -> Bool {
        guard installingReplacement == nil, player.currentItem != nil, phase != .failed else {
            return false
        }
        let targetRate = preferredPlaybackRate > 0 ? preferredPlaybackRate : (player.defaultRate > 0 ? player.defaultRate : 1.0)
        let shouldResume = playWhenReady || phase == .playing || player.timeControlStatus == .playing
        let position = playbackPosition
        guard readyForPlayback, position.isFinite else {
            if shouldResume {
                player.play()
                if abs(targetRate - 1.0) >= 0.01 { player.rate = targetRate }
            }
            return true
        }
        // Nudge slightly forward (+50ms) when away from EOF so AVFoundation flushes the
        // stalled frame queue and locks onto the next clean IDR keyframe.
        let nudgeTarget: Double
        if duration.isFinite, duration > 2.0, position + 1.0 < duration {
            nudgeTarget = min(duration - 0.5, position + 0.05)
        } else {
            nudgeTarget = max(0, position)
        }
        let ok = await seek(
            to: nudgeTarget,
            exact: false,
            checkpointOnCommit: false,
            toleranceOverride: (before: .zero, after: CMTime(seconds: 0.5, preferredTimescale: 600))
        )
        if shouldResume, phase != .failed, phase != .ended {
            player.play()
            if abs(targetRate - 1.0) >= 0.01 { player.rate = targetRate }
        }
        return ok
    }

    /// Re-asserts audio output state (unmuted, audio tracks enabled) and nudges the
    /// CoreAudio render pipeline at the current media timestamp without leaving the player.
    @discardableResult
    public func refreshAudioPipeline() async -> Bool {
        guard installingReplacement == nil, let item = player.currentItem, phase != .failed else {
            return false
        }
        if player.isMuted { player.isMuted = false }
        if player.volume < 0.01 { player.volume = 1.0 }
        for track in item.tracks where track.assetTrack?.mediaType == .audio && !track.isEnabled {
            track.isEnabled = true
        }
        let targetRate = preferredPlaybackRate > 0 ? preferredPlaybackRate : (player.defaultRate > 0 ? player.defaultRate : 1.0)
        syncAudioTimePitchAlgorithm(for: item)
        let shouldResume = playWhenReady || phase == .playing || player.timeControlStatus == .playing
        let position = playbackPosition
        guard readyForPlayback, position.isFinite else {
            if shouldResume {
                player.play()
                if abs(targetRate - 1.0) >= 0.01 { player.rate = targetRate }
            }
            return true
        }
        let ok = await seek(to: position, exact: true)
        if shouldResume {
            player.play()
            if abs(targetRate - 1.0) >= 0.01 { player.rate = targetRate }
        }
        return ok
    }

    // MARK: - Audio DSP, Frame Step, A-B Loop, Subtitles & Silent Stall Rescue

    public var audioVideoLeadSeconds: Double {
        let ms = audioEnhancementConfig.syncOffsetMs
        return ms < 0 ? Double(-ms) / 1000.0 : 0.0
    }

    public func applyAudioEnhancement(_ config: AudioEnhancementConfiguration) {
        audioEnhancementConfig = config
        audioProcessor.updateConfiguration(config)
        guard let item = player.currentItem else {
            audioTapActive = false
            audioTapBypassedForSpatialProtection = false
            return
        }
        // Apply Apple Spatial Audio policy on all three platforms (macOS 11+, iOS 14+, tvOS 15+).
        item.allowedAudioSpatializationFormats = config.spatialization.avSpatializationFormats

        // Protect native Dolby Atmos / 5.1 / 7.1 multichannel passthrough & Spatial Audio:
        // attaching MTAudioProcessingTap downmixes or strips Atmos object metadata!
        let shouldProtectSpatial = config.protectMultichannelPassthrough && (isDolbyAtmos || isMultichannelAudio)
        if config.requiresAudioTap, !cachedAudioTracks.isEmpty, !shouldProtectSpatial {
            audioTapBypassedForSpatialProtection = false
            if item.audioMix == nil {
                if let mix = AudioMixTapBuilder.makeAudioMix(for: cachedAudioTracks, processor: audioProcessor) {
                    item.audioMix = mix
                    audioTapActive = true
                } else {
                    audioTapActive = false
                }
            } else {
                audioTapActive = true
            }
        } else {
            if item.audioMix != nil { item.audioMix = nil }
            audioTapActive = false
            audioTapBypassedForSpatialProtection = config.requiresAudioTap && shouldProtectSpatial
        }
    }

    /// Steps forward or backward by 1 decoded frame (pauses playback first if playing).
    /// Falls back to an exact-tolerance 1-frame seek on HLS streams where AVFoundation reports `canStep == false`.
    @discardableResult
    public func stepFrame(forward: Bool) -> Bool {
        guard installingReplacement == nil, let item = player.currentItem, phase != .failed else {
            return false
        }
        if phase == .playing || player.timeControlStatus == .playing {
            pause()
        }
        let canStep = forward ? item.canStepForward : item.canStepBackward
        if canStep {
            item.step(byCount: forward ? 1 : -1)
            let updated = player.currentTime().seconds
            if updated.isFinite {
                currentTime = max(0, updated)
                lastTickMediaTime = currentTime
            }
            return true
        }
        let fps = (videoFPS ?? 24.0)
        let frameDelta = 1.0 / max(12.0, min(fps, 120.0))
        let base = player.currentTime().seconds.isFinite ? player.currentTime().seconds : currentTime
        let upper = duration > 0 ? duration : max(base + frameDelta, 0)
        let target = min(max(0, base + (forward ? frameDelta : -frameDelta)), upper)
        currentTime = target
        lastTickMediaTime = target
        item.seek(
            to: CMTime(seconds: target, preferredTimescale: 600),
            toleranceBefore: .zero,
            toleranceAfter: .zero,
            completionHandler: nil
        )
        return true
    }

    @discardableResult
    public func loadExternalSubtitle(data: Data, fileName: String) -> Bool {
        guard let track = ExternalSubtitleParser.parse(data: data, fileName: fileName) else {
            return false
        }
        externalSubtitleTrack = track
        externalSubtitleOffsetSeconds = 0
        return true
    }

    public func clearExternalSubtitle() {
        externalSubtitleTrack = nil
        externalSubtitleOffsetSeconds = 0
    }

    public func activeExternalSubtitleText(at mediaTime: Double? = nil) -> String? {
        guard let track = externalSubtitleTrack else { return nil }
        return track.activeText(at: mediaTime ?? currentTime, offsetSeconds: externalSubtitleOffsetSeconds)
    }

    public func dismissSilentStallBackupBanner() {
        silentStallNeedsBackupSwitch = false
    }

    public func play() {
        guard phase != .failed, player.currentItem != nil else { return }
        playWhenReady = true
        #if os(macOS)
        syncDisplaySleepMode()
        #endif
        guard installingReplacement == nil else { return }
        if let item = player.currentItem {
            syncAudioTimePitchAlgorithm(for: item)
        }
        if hasEnded {
            let generation = loadGeneration
            Task { @MainActor in
                guard generation == loadGeneration, await seek(to: 0), playWhenReady, phase != .failed else { return }
                hasEnded = false
                phase = .playing
                playWhenReady = true
                player.play()
                if preferredPlaybackRate > 0, preferredPlaybackRate != 1.0 {
                    player.rate = preferredPlaybackRate
                }
                #if os(macOS)
                syncDisplaySleepMode()
                #endif
            }
            return
        }
        player.play()
        if preferredPlaybackRate > 0, preferredPlaybackRate != 1.0 {
            player.rate = preferredPlaybackRate
        }
    }

    public func pause() {
        player.pause()
        currentTime = playbackPosition
        lastTickMediaTime = currentTime
        lastAdvanceAt = nil
        playWhenReady = false
        phase = .paused
        isPlaying = false
        #if os(macOS)
        syncDisplaySleepMode()
        #endif
        stallEvaluator.resetWaitOnly(
            bufferedAhead: bufferedSecondsAhead,
            bytesTransferred: currentBytesTransferred()
        )
        checkpointNow(force: true, reason: .pause)
    }

    public func replay() {
        guard phase != .failed else { return }
        let generation = loadGeneration
        playWhenReady = true
        #if os(macOS)
        syncDisplaySleepMode()
        #endif
        Task { @MainActor in
            guard generation == loadGeneration, await seek(to: 0), playWhenReady, phase != .failed else { return }
            hasEnded = false
            phase = .playing
            isPlaying = true
            playWhenReady = true
            player.play()
            if preferredPlaybackRate > 0, preferredPlaybackRate != 1.0 {
                player.rate = preferredPlaybackRate
            }
            #if os(macOS)
            syncDisplaySleepMode()
            #endif
        }
    }

    /// Accumulates rapid relative jumps (e.g. repeated +10s taps) over a short
    /// coalesce window and updates the displayed position immediately.
    @discardableResult
    public func seekBy(_ delta: Double, exact: Bool = false) -> Double {
        guard installingReplacement == nil, player.currentItem != nil, phase != .failed else { return currentTime }
        let effectiveDuration = duration > 0 ? duration : durationHint
        let base = pendingSeekTarget ?? currentTime
        let target = PlaybackTiming.clampedSeek(base + delta, duration: effectiveDuration)
        pendingSeekTarget = target
        currentTime = target
        lastTickMediaTime = target
        lastAdvanceAt = nil
        silentStallTracker.reset()
        videoFreezeTracker.noteSeek()
        silentStallNeedsBackupSwitch = false
        stallEvaluator.noteSeek(
            at: .now,
            readyForPlayback: readyForPlayback,
            bufferedAhead: bufferedSecondsAhead,
            bytesTransferred: currentBytesTransferred()
        )
        seekCoalesceTask?.cancel()
        let generation = loadGeneration
        seekCoalesceTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(120))
            guard let self, !Task.isCancelled, self.loadGeneration == generation else { return }
            let finalTarget = self.pendingSeekTarget ?? target
            self.pendingSeekTarget = nil
            self.seekCoalesceTask = nil
            _ = await self.seek(to: finalTarget, exact: exact)
        }
        return target
    }

    private final class SeekContinuationGate: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<Bool, Never>?
        private var resolved = false

        func install(_ continuation: CheckedContinuation<Bool, Never>) {
            let early: Bool
            lock.lock()
            if resolved {
                early = true
            } else {
                self.continuation = continuation
                early = false
            }
            lock.unlock()
            if early { continuation.resume(returning: false) }
        }

        func resolve(_ value: Bool) {
            let pending: CheckedContinuation<Bool, Never>?
            lock.lock()
            guard !resolved else {
                lock.unlock()
                return
            }
            resolved = true
            pending = continuation
            continuation = nil
            lock.unlock()
            pending?.resume(returning: value)
        }
    }

    /// Configurable seek watchdog timeout (default 4.0s) preventing AVFoundation
    /// from ever hanging `phase = .seeking` indefinitely on discontinuity HLS streams.
    @ObservationIgnored public var seekTimeoutSeconds: TimeInterval = 4.0

    @discardableResult
    public func seek(
        to seconds: Double,
        exact: Bool = true,
        checkpointOnCommit: Bool = true,
        toleranceOverride: (before: CMTime, after: CMTime)? = nil
    ) async -> Bool {
        guard installingReplacement == nil, let item = player.currentItem else { return false }
        pendingSeekTarget = nil
        seekCoalesceTask?.cancel()
        seekCoalesceTask = nil
        let generation = loadGeneration
        let seekID = UUID()
        seekGeneration = seekID
        activeSeekID = seekID
        let effectiveDuration = duration > 0 ? duration : durationHint
        let target = PlaybackTiming.clampedSeek(seconds, duration: effectiveDuration)
        if checkpointOnCommit {
            committedSeekTarget = target
            // Publish the user's intent immediately. AVPlayer can take seconds
            // to finish a long-form seek, and the app may be backgrounded or
            // closed before its completion callback runs.
            currentTime = target
            checkpointNow(force: true, reason: .seek)
        }
        lastAdvanceAt = nil
        silentStallTracker.reset()
        videoFreezeTracker.noteSeek()
        pendingExternalVideoFrameStall = false
        silentStallNeedsBackupSwitch = false
        stallEvaluator.noteSeek(
            at: .now,
            readyForPlayback: readyForPlayback,
            bufferedAhead: bufferedSecondsAhead,
            bytesTransferred: cachedAccessLogBytes
        )
        phase = .seeking
        #if os(macOS)
        syncDisplaySleepMode()
        #endif
        // Cancel any superseded in-flight seek before issuing a new one so
        // rapid OP/ED skips or scrubs never pile up in CoreMedia.
        item.cancelPendingSeeks()
        // Relax BOTH before and after tolerances on non-exact seeks (OP/ED skip,
        // scrub, +/-5s). Keeping `toleranceAfter: .zero` forces exact-frame decode
        // across HLS discontinuity boundaries and can wedge AVPlayer on macOS.
        let toleranceBefore: CMTime = toleranceOverride?.before ?? (exact ? .zero : CMTime(seconds: 1.5, preferredTimescale: 600))
        let toleranceAfter: CMTime = toleranceOverride?.after ?? (exact ? .zero : CMTime(seconds: 1.5, preferredTimescale: 600))
        let gate = SeekContinuationGate()
        let timeoutSeconds = max(0.5, seekTimeoutSeconds)
        let watchdog = Task { [gate] in
            try? await Task.sleep(for: .seconds(timeoutSeconds))
            gate.resolve(false)
        }
        let finished = await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
                gate.install(continuation)
                player.seek(
                    to: CMTime(seconds: target, preferredTimescale: 600),
                    toleranceBefore: toleranceBefore,
                    toleranceAfter: toleranceAfter
                ) { didFinish in
                    gate.resolve(didFinish)
                }
            }
        } onCancel: {
            gate.resolve(false)
        }
        watchdog.cancel()
        // A retry, a newer seek, or dismissal can replace the item/seek while
        // this call is pending. A superseded seek must not write its old target
        // or clear the newer seek's ownership.
        guard loadGeneration == generation, seekGeneration == seekID, player.currentItem === item else {
            if activeSeekID == seekID { activeSeekID = nil }
            return false
        }
        defer { if activeSeekID == seekID { activeSeekID = nil } }
        if finished {
            currentTime = target
            lastTickMediaTime = target
            committedSeekTarget = nil
            stallEvaluator.noteSeek(
                at: .now,
                readyForPlayback: readyForPlayback,
                bufferedAhead: bufferedSecondsAhead,
                bytesTransferred: cachedAccessLogBytes
            )
            checkpointNow(force: true, reason: .seek)
            // Pause/play may change while AVPlayer is completing the seek.
            // Respect the latest intent instead of restoring the old one.
            phase = playWhenReady ? .playing : .paused
            if playWhenReady { player.play() }
            #if os(macOS)
            syncDisplaySleepMode()
            #endif
        } else if item.status == .failed {
            committedSeekTarget = nil
            fail(stage: .playback, message: item.error?.localizedDescription ?? "定位失败，请重试。", retryable: true)
        } else {
            // Cancelled, superseded, or timed-out seeks recover cleanly to the
            // player's live status instead of leaving `phase` stuck in `.seeking`.
            stallEvaluator.noteSeek(
                at: .now,
                readyForPlayback: readyForPlayback,
                bufferedAhead: bufferedSecondsAhead,
                bytesTransferred: cachedAccessLogBytes
            )
            reconcilePhaseFromPlayer()
            if playWhenReady && player.timeControlStatus == .paused {
                player.play()
            }
            // Completion may report false even though the player landed on the
            // target. Keep the committed target when it did; otherwise the
            // journal must not lie about a position the media never reached.
            let actual = player.currentTime().seconds
            if actual.isFinite, abs(actual - target) > 2 {
                currentTime = max(0, actual)
                lastTickMediaTime = currentTime
                committedSeekTarget = nil
                checkpointNow(force: true, reason: .seek)
            } else {
                currentTime = target
                lastTickMediaTime = target
            }
        }
        #if os(macOS)
        syncDisplaySleepMode()
        #endif
        return finished
    }

    private func reconcilePhaseFromPlayer() {
        switch player.timeControlStatus {
        case .playing:
            phase = .playing
            isPlaying = true
        case .waitingToPlayAtSpecifiedRate:
            if playWhenReady {
                phase = .buffering
                isPlaying = true
            } else {
                phase = .paused
                isPlaying = false
            }
        case .paused:
            phase = playWhenReady ? .buffering : .paused
            isPlaying = false
        @unknown default:
            phase = playWhenReady ? .playing : .paused
        }
        #if os(macOS)
        syncDisplaySleepMode()
        #endif
    }

    public func checkpointNow(force: Bool = false, reason: PlaybackCheckpointReason = .periodic) {
        guard readyForPlayback,
              duration.isFinite, duration > 0,
              currentTime.isFinite else { return }
        // A fresh item starts at 0 before the resume seek: never write that
        // transient 0 over a saved position. An explicit rewind to the start
        // is still preserved because it is below the last checkpoint.
        if currentTime <= 0.5, currentTime >= lastCheckpoint - 0.5 { return }
        if !force, currentTime - lastCheckpoint < PlaybackTiming.periodicCheckpointSeconds {
            return
        }
        lastCheckpoint = currentTime
        onCheckpoint?(currentTime, duration, reason)
    }

    public func stop(reason: PlaybackCheckpointReason = .close) {
        stop(reason: reason, installing: nil)
    }

    private func stop(reason: PlaybackCheckpointReason, installing: InstallingReplacement?) {
        cancelSourceReplacement()
        if phase != .ended {
            if let installing {
                currentTime = installing.oldPosition
            } else if activeSeekID == nil, phase != .seeking {
                currentTime = playbackPosition
            }
            // While a seek is in flight, keep the committed target: the player
            // clock is still the pre-seek position and must not roll history back.
        }
        let oldItem = installing == nil ? player.currentItem : installing?.oldItem
        if let currentItem = oldItem, let callback = onTrackPreferenceChanged {
            captureTrackPreferenceSynchronously(from: currentItem, callback: callback)
        }
        cachedAudibleGroup = nil
        cachedLegibleGroup = nil
        emitQuality(final: true)
        onQuality = nil
        onTrackPreferenceChanged = nil
        onAbnormalShortEnd = nil
        onRequestAdFilterBypassReload = nil
        onVideoFreezeRecovered = nil
        checkpointNow(force: true, reason: reason)
        committedSeekTarget = nil
        activeSeekID = nil
        onCheckpoint = nil
        loadGeneration = UUID()
        ticker?.cancel()
        ticker = nil
        removeEndObservers()
        // Detach AVPlayer BEFORE tearing down MediaProxyServer so AVFoundation
        // never blocks `replaceCurrentItem(with: nil)` waiting on a killed socket.
        player.pause()
        player.currentItem?.cancelPendingSeeks()
        if installing == nil { player.replaceCurrentItem(with: nil) }
        let proxyToStop = mediaProxy
        mediaProxy = nil
        activeProxyDiagnostics = nil
        let packToStop = localPackServer
        localPackServer = nil
        if proxyToStop != nil || packToStop != nil {
            DispatchQueue.global(qos: .userInitiated).async {
                proxyToStop?.stop()
                packToStop?.stop()
            }
        }
        phase = .cancelled
        isPlaying = false
        playWhenReady = false
        isLoadingMedia = false
        isExternalPlaybackActive = false
        player.preventsDisplaySleepDuringVideoPlayback = true
        readyForPlayback = false
        firstFrameSeen = false
        preFirstFrameAdvanceSeconds = 0
        #if os(macOS)
        syncDisplaySleepMode()
        #endif
        pendingSeekTarget = nil
        seekCoalesceTask?.cancel()
        seekCoalesceTask = nil
        stallEvaluator = PlaybackStallEvaluator()
        silentStallTracker.reset()
        videoFreezeTracker.reset()
        pendingExternalVideoFrameStall = false
        isApplyingVideoFreezeRecovery = false
        droppedVideoFrames = 0
        videoFreezeRecoveryCount = 0
        cachedAccessLogDroppedFrames = 0
        errorLogEntryCount = 0
        lastEvaluatedErrorLogEntryCount = 0
        silentStallNeedsBackupSwitch = false
        cachedAudioTracks = []
        cachedVideoItemTrack = nil
        cachedVideoItemOwner = nil
        audioTapActive = false
        audioTapBypassedForSpatialProtection = false
        videoHDRFormatBadge = nil
        videoColorSpaceLabel = nil
        audioChannelCount = 0
        audioChannelLayoutLabel = nil
        isDolbyAtmos = false
        isMultichannelAudio = false
        abLoop.clear()
        sleepTimer.restoreVolumeIfNeeded(on: player)
        isProgressiveMP4 = false
        didExpandForwardBuffer = false
        preferredPlaybackRate = 1.0
    }

    private func prepare(item: AVPlayerItem, startAt: Double, generation: UUID, autoplay: Bool,
                         positionPrepared: Bool) async {
        let deadline = Date().addingTimeInterval(PlaybackTiming.resolveBudgetSeconds)
        while item.status == .unknown, Date() < deadline {
            guard loadGeneration == generation else { return }
            try? await Task.sleep(for: .milliseconds(120))
        }
        guard loadGeneration == generation, player.currentItem === item else { return }

        if item.status == .failed {
            fail(
                stage: itemReportsMissingMedia(item) ? .expiredAsset : .preparing,
                message: item.error?.localizedDescription ?? "无法准备这集样片。",
                retryable: true
            )
            return
        }
        guard item.status == .readyToPlay else {
            fail(
                stage: .preparing,
                message: "视频长时间无法准备，请检查网络后重试。",
                retryable: true
            )
            return
        }

        // Resolve against the media that actually loaded, not the Bangumi
        // duration hint. A saved position from a longer cut must not seek to
        // (or past) the end of this resource and immediately show "ended".
        let actualDuration = item.duration.seconds
        if actualDuration.isFinite, actualDuration > 0 {
            duration = actualDuration
        }
        if !positionPrepared {
            let resume = PlaybackTiming.validResumePosition(requested: startAt, duration: duration)
            if resume > 0.5 || item.currentTime().seconds > 0.5 {
                let didSeek = await seek(to: resume, exact: false, checkpointOnCommit: false)
                guard loadGeneration == generation, player.currentItem === item else { return }
                if !didSeek {
                    // A resume seek can be superseded by the user dragging the
                    // scrubber, or time out on a long movie. Returning here used
                    // to leave `readyForPlayback` false forever, so every later
                    // seek/pause/close checkpoint was silently dropped. Wait for
                    // any newer seek to settle, then continue with the actual
                    // player clock.
                    if phase == .failed { return }
                    await waitForActiveSeekToSettle(generation: generation, item: item)
                    guard loadGeneration == generation, player.currentItem === item else { return }
                    if phase == .failed { return }
                    let actual = player.currentTime().seconds
                    if actual.isFinite {
                        currentTime = max(0, actual)
                    }
                }
            }
        }

        readyForPlayback = true
        lastTickMediaTime = currentTime
        lastCheckpoint = currentTime
        // A user seek committed while the item was still preparing could not
        // checkpoint yet. Publish it now that the player is ready.
        if let committedSeekTarget, abs(committedSeekTarget - currentTime) > 0.5 {
            currentTime = committedSeekTarget
            lastTickMediaTime = committedSeekTarget
            checkpointNow(force: true, reason: .seek)
        }
        committedSeekTarget = nil
        stallEvaluator.resetWaitOnly(
            bufferedAhead: bufferedSecondsAhead,
            bytesTransferred: currentBytesTransferred()
        )
        isLoadingMedia = false
        phase = autoplay ? .playing : .paused
        isPlaying = autoplay
        playWhenReady = autoplay
        if autoplay { play() }
        #if os(macOS)
        syncDisplaySleepMode()
        #endif
        Task { @MainActor [weak self, weak item] in
            guard let self, let item, self.player.currentItem === item else { return }
            await self.inspectMediaTracks(for: item)
        }
    }

    /// Wait for a seek that superseded the initial resume seek. The wait is
    /// bounded by the seek watchdog plus a small grace period; after that the
    /// caller resumes from whatever clock AVPlayer actually reports.
    private func waitForActiveSeekToSettle(generation: UUID, item: AVPlayerItem) async {
        let deadline = Date().addingTimeInterval(max(1, seekTimeoutSeconds) + 2)
        while activeSeekID != nil, phase == .seeking, Date() < deadline {
            guard loadGeneration == generation, player.currentItem === item else { return }
            try? await Task.sleep(for: .milliseconds(50))
        }
    }

    private func startTicker() {
        ticker?.cancel()
        ticker = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(250))
                guard !Task.isCancelled else { break }
                self?.tick()
            }
        }
    }

    private func tick() {
        guard let item = player.currentItem else { return }
        let externalPlayback = player.isExternalPlaybackActive
        if isExternalPlaybackActive != externalPlayback {
            isExternalPlaybackActive = externalPlayback
            player.preventsDisplaySleepDuringVideoPlayback = !externalPlayback
            #if os(macOS)
            syncDisplaySleepMode()
            #endif
        }

        let now = Date()
        let interval = min(1, max(0, now.timeIntervalSince(lastTickAt)))
        lastTickAt = now
        let before = lastTickMediaTime, wasPlaying = isPlaying
        let seconds = player.currentTime().seconds
        if pendingSeekTarget == nil, activeSeekID == nil, seconds.isFinite {
            let nextTime = max(0, seconds)
            if currentTime != nextTime {
                currentTime = nextTime
            }
            lastTickMediaTime = nextTime
        }

        let itemDuration = item.duration.seconds
        if itemDuration.isFinite, itemDuration > 0, duration != itemDuration {
            duration = itemDuration
        }

        if item.status == .failed {
            fail(
                stage: itemReportsMissingMedia(item) ? .expiredAsset : .playback,
                message: item.error?.localizedDescription ?? "播放中断。",
                retryable: true
            )
            return
        }

        if phase != .seeking, phase != .ended, phase != .failed, pendingSeekTarget == nil {
            switch player.timeControlStatus {
            case .playing:
                if phase != .playing { phase = .playing }
                if !isPlaying { isPlaying = true }
                if !playWhenReady { playWhenReady = true }
                if isLoadingMedia { isLoadingMedia = false }
            case .waitingToPlayAtSpecifiedRate:
                // Waiting for data is not a play/pause command. A pause that
                // happened while buffering must stay paused; otherwise a later
                // seek would resume playback behind the user's back.
                if phase != .paused {
                    if phase != .buffering { phase = .buffering }
                    if !isPlaying { isPlaying = true }
                    if !playWhenReady { playWhenReady = true }
                } else if isPlaying {
                    isPlaying = false
                }
            case .paused:
                if playWhenReady { playWhenReady = false }
                if phase != .preparing {
                    if phase != .paused { phase = .paused }
                    if isPlaying { isPlaying = false }
                }
            @unknown default:
                break
            }
        }
        #if os(macOS)
        syncDisplaySleepMode()
        #endif

        let bufferedAhead = bufferedSecondsAhead
        if abs(clock.bufferedSecondsAhead - bufferedAhead) >= 0.25 {
            clock.bufferedSecondsAhead = bufferedAhead
        }
        let bytesTransferred = sampledBytesTransferred(at: now, item: item)
        let maxNormalStep = PlaybackStallEvaluator.maxNormalAdvance(rate: player.rate, interval: interval)
        // Media advancement proves playback, a seek jump does not count as watched time.
        let advanced = lastTickMediaTime - before
        let isExternalJump = pendingSeekTarget != nil || phase == .seeking || abs(advanced) >= maxNormalStep
        if isExternalJump {
            lastAdvanceAt = nil
            if abs(advanced) >= maxNormalStep {
                stallEvaluator.noteSeek(
                    at: now,
                    readyForPlayback: readyForPlayback,
                    bufferedAhead: bufferedAhead,
                    bytesTransferred: bytesTransferred
                )
            }
        } else if readyForPlayback, wasPlaying, phase == .playing, advanced > 0 {
            lastAdvanceAt = now
            if !reportedWatched, !isUnexpectedShortMedia,
               PlaybackProgressPolicy.isWatched(
                   position: currentTime,
                   duration: duration,
                   thresholdPercent: watchThresholdPercent
               ) {
                reportedWatched = true
                checkpointNow(force: true, reason: .watched)
            }
        }
        let size = item.presentationSize
        if readyForPlayback, !firstFrameSeen, phase == .playing, !isExternalJump, advanced > 0, now >= stallEvaluator.suppressQualityUntil {
            preFirstFrameAdvanceSeconds += interval
            if preFirstFrameAdvanceSeconds >= 1,
               size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0 {
                firstFrameSeen = true
                DokiPerformance.signposter.emitEvent("Video presentation inferred")
                stallEvaluator.firstFrameWaitSeconds = 0
                quality.playedSeconds += preFirstFrameAdvanceSeconds
                preFirstFrameAdvanceSeconds = 0
            }
        }
        if readyForPlayback, firstFrameSeen, phase == .playing, !isExternalJump, advanced > 0, now >= stallEvaluator.suppressQualityUntil {
            quality.playedSeconds += interval
            if quality.startupSeconds == nil { quality.startupSeconds = now.timeIntervalSince(loadStartedAt) }
            if !didExpandForwardBuffer, quality.playedSeconds >= 3 {
                didExpandForwardBuffer = true
                item.preferredForwardBufferDuration = 30
            }
        }
        if size.width.isFinite, size.height.isFinite {
            quality.width = Int(size.width)
            quality.height = Int(size.height)
        }
        if let bitrate = cachedAccessLogBitrate, bitrate.isFinite, bitrate > 0 {
            quality.observedBitrate = bitrate
        }

        let waitingReasonAllowsStall: Bool = {
            guard let reason = player.reasonForWaitingToPlay else { return true }
            return reason == .toMinimizeStalls
        }()
        let stallResult = stallEvaluator.evaluateTick(.init(
            now: now,
            interval: interval,
            readyForPlayback: readyForPlayback,
            firstFrameSeen: firstFrameSeen,
            hasStartedPlayback: quality.startupSeconds != nil,
            phase: phase,
            isWaitingToPlay: player.timeControlStatus == .waitingToPlayAtSpecifiedRate,
            waitingReasonAllowsStall: waitingReasonAllowsStall,
            isPlaybackLikelyToKeepUp: item.isPlaybackLikelyToKeepUp,
            isSceneActive: isSceneActive,
            isUserScrubbing: isUserScrubbing,
            isExternalPlaybackActive: isExternalPlaybackActive,
            bufferedAhead: bufferedAhead,
            bytesTransferred: bytesTransferred,
            firstFrameBudget: PlaybackTiming.firstFrameBudgetSeconds
        ))
        if stallResult.didEnterStall {
            quality.stalls += 1
            DokiPerformance.signposter.emitEvent("Playback stalled")
        }
        if stallResult.isStalled { quality.stalledSeconds += interval }
        if stallResult.shouldFailStall {
            fail(stage: .playback, message: "线路持续缓冲，正在尝试恢复。", retryable: true)
            return
        }
        if stallResult.shouldFailFirstFrame {
            fail(
                stage: .firstFrame,
                message: "视频暂时没有画面，请检查网络后重试。",
                retryable: true
            )
            return
        }

        if quality.playedSeconds >= 1, lastQualityReportAt < 0 || quality.playedSeconds - lastQualityReportAt >= 30 {
            emitQuality()
            lastQualityReportAt = quality.playedSeconds
        }

        // Sleep timer countdown & smooth volume fade-out.
        sleepTimer.tick(player: player, isPlaying: phase == .playing, phase: phase)

        // A-B segment loop auto-return.
        if abLoop.isActive,
           let pointA = abLoop.pointA,
           let pointB = abLoop.pointB,
           phase == .playing,
           !isApplyingABLoopSeek,
           !isUserScrubbing,
           currentTime >= pointB {
            isApplyingABLoopSeek = true
            Task { @MainActor [weak self] in
                guard let self else { return }
                _ = await self.seek(to: pointA, exact: true)
                self.isApplyingABLoopSeek = false
            }
        }

        // Silent stall detection (clock frozen while player reports playing).
        let stallAction = silentStallTracker.recordProgress(
            mediaTime: currentTime,
            deltaWallSeconds: interval,
            isPlaying: phase == .playing && !isExternalJump,
            isUserScrubbing: isUserScrubbing,
            hasPresentedVideo: firstFrameSeen
        )
        switch stallAction {
        case .none:
            break
        case .attemptLightweightRecovery:
            Task { @MainActor [weak self] in
                _ = await self?.refreshAudioPipeline()
            }
        case .offerBackupSourceSwitch:
            silentStallNeedsBackupSwitch = true
        }

        // Video-only freeze detection (audio/media clock keeps advancing while video render
        // rate drops to 0 fps, video frames drop heavily, or an attached frame clock stalls).
        let hasErrorDelta = errorLogEntryCount > lastEvaluatedErrorLogEntryCount
        lastEvaluatedErrorLogEntryCount = errorLogEntryCount
        let externalVideoStall = pendingExternalVideoFrameStall
        pendingExternalVideoFrameStall = false
        let liveVideoFPS = liveRenderedVideoFrameRate(for: item)
        let freezeAction = videoFreezeTracker.recordProgress(
            mediaTime: currentTime,
            deltaWallSeconds: interval,
            isPlaying: phase == .playing && !isExternalJump && !isApplyingVideoFreezeRecovery
                && isSceneActive && !isExternalPlaybackActive && !isPictureInPictureActive,
            isUserScrubbing: isUserScrubbing,
            hasPresentedVideo: firstFrameSeen,
            droppedVideoFrames: cachedAccessLogDroppedFrames,
            liveVideoFrameRate: liveVideoFPS,
            nominalFPS: videoFPS ?? 24.0,
            hasErrorLogDelta: hasErrorDelta,
            externalVideoFrameStalled: externalVideoStall,
            usedAdFilterRemoval: proxyAdsRemoved > 0
        )
        switch freezeAction {
        case .none:
            break
        case .attemptVideoNudge:
            isApplyingVideoFreezeRecovery = true
            let generation = loadGeneration
            Task { @MainActor [weak self] in
                guard let self else { return }
                defer { self.isApplyingVideoFreezeRecovery = false }
                guard self.loadGeneration == generation else { return }
                let recovered = await self.refreshVideoPipeline()
                guard self.loadGeneration == generation else { return }
                if recovered {
                    self.videoFreezeRecoveryCount += 1
                    self.onVideoFreezeRecovered?(self.videoFreezeRecoveryCount)
                }
            }
        case .reloadWithoutAdFilter:
            if let onRequestAdFilterBypassReload {
                onRequestAdFilterBypassReload()
            } else {
                silentStallNeedsBackupSwitch = true
            }
        case .offerBackupSourceSwitch:
            silentStallNeedsBackupSwitch = true
        }

        // Completion comes only from AVPlayerItemDidPlayToEndTime. A user
        // pause/seek near the tail must not invent an end or a watched event.

        if !isExternalJump, lastTickMediaTime < before - 1 {
            checkpointNow(force: true, reason: .seek)
        } else if wasPlaying, player.timeControlStatus == .paused {
            checkpointNow(force: true, reason: .pause)
        } else if currentTime - lastCheckpoint >= PlaybackTiming.periodicCheckpointSeconds {
            checkpointNow(reason: .periodic)
        }
    }

    private func liveRenderedVideoFrameRate(for item: AVPlayerItem) -> Double? {
        if cachedVideoItemOwner !== item || cachedVideoItemTrack == nil {
            cachedVideoItemOwner = item
            cachedVideoItemTrack = item.tracks.first(where: {
                $0.assetTrack?.mediaType == .video && $0.isEnabled
            })
        }
        guard let track = cachedVideoItemTrack, track.isEnabled else { return nil }
        return Double(track.currentVideoFrameRate)
    }

    private func sampledBytesTransferred(at now: Date, item: AVPlayerItem) -> Int64 {
        // AVPlayerItem.accessLog() snapshots and bridges the growing Obj-C event
        // array; sampling every 1.5s avoids 8 Hz main-thread allocation churn.
        if now.timeIntervalSince(lastAccessLogSampleAt) >= 1.5 {
            lastAccessLogSampleAt = now
            let events = item.accessLog()?.events ?? []
            cachedAccessLogBytes = events.reduce(Int64(0)) { $0 + max(0, $1.numberOfBytesTransferred) }
            if let lastEvent = events.last {
                let indicated = lastEvent.indicatedAverageBitrate > 0
                    ? lastEvent.indicatedAverageBitrate
                    : lastEvent.indicatedBitrate
                if indicated > 0 {
                    cachedAccessLogBitrate = indicated
                } else if lastEvent.segmentsDownloadedDuration > 0 && lastEvent.numberOfBytesTransferred > 0 {
                    cachedAccessLogBitrate = Double(lastEvent.numberOfBytesTransferred) * 8.0 / lastEvent.segmentsDownloadedDuration
                } else if !usingProxy && lastEvent.observedBitrate > 0 && lastEvent.observedBitrate < 120_000_000 {
                    cachedAccessLogBitrate = lastEvent.observedBitrate
                } else {
                    cachedAccessLogBitrate = nil
                }
            }
            let dropped = events.reduce(0) { $0 + max(0, $1.numberOfDroppedVideoFrames) }
            cachedAccessLogDroppedFrames = dropped
            if droppedVideoFrames != dropped {
                droppedVideoFrames = dropped
            }
        }
        return cachedAccessLogBytes
    }

    private func currentBytesTransferred() -> Int64 {
        player.currentItem?.accessLog()?.events.reduce(Int64(0)) { $0 + max(0, $1.numberOfBytesTransferred) } ?? 0
    }

    private var isUnexpectedShortMedia: Bool {
        duration > 0 && duration < 45 && durationHint >= 60
    }

    /// Completes the episode exactly once for an explicit "jump to the end" skip without
    /// seeking to the exact EOF timestamp, which can leave AVPlayer waiting on a seek callback.
    public func finishPlaybackFromSkip() {
        guard installingReplacement == nil, player.currentItem != nil, readyForPlayback,
              !hasEnded, phase != .failed else { return }
        player.pause()
        finish(forcedCompletion: true)
    }

    /// A termination event always wins over an in-flight seek. Invalidate the seek
    /// generation and cancel pending seeks before publishing `.ended` so a late seek
    /// completion can never overwrite the ended state or call `play()` on a finished item.
    func finish(forcedCompletion: Bool = false) {
        guard readyForPlayback, !hasEnded, phase != .failed else { return }
        pendingSeekTarget = nil
        seekCoalesceTask?.cancel()
        seekCoalesceTask = nil
        seekGeneration = UUID()
        activeSeekID = nil
        committedSeekTarget = nil
        player.currentItem?.cancelPendingSeeks()
        let endedDuringPlayback = !forcedCompletion && phase != .seeking && duration - currentTime <= 2
            && (lastAdvanceAt.map { Date().timeIntervalSince($0) < 2 } ?? false)
        if endedDuringPlayback,
           isUnexpectedShortMedia,
           quality.playedSeconds < 40,
           let onAbnormalShortEnd {
            hasEnded = true
            phase = .ended
            isPlaying = false
            playWhenReady = false
            #if os(macOS)
            syncDisplaySleepMode()
            #endif
            onAbnormalShortEnd(currentTime, duration)
            return
        }
        hasEnded = true
        phase = .ended
        isPlaying = false
        playWhenReady = false
        #if os(macOS)
        syncDisplaySleepMode()
        #endif
        currentTime = max(duration, currentTime)
        sleepTimer.tick(player: player, isPlaying: false, phase: .ended)
        stallEvaluator.firstFrameWaitSeconds = 0
        checkpointNow(force: true, reason: .ended)
        emitQuality(final: true)
    }

    private func fail(stage: PlaybackFailureStage, message: String, retryable: Bool) {
        guard phase != .failed else { return }
        pendingSeekTarget = nil
        seekCoalesceTask?.cancel()
        seekCoalesceTask = nil
        quality.failureStage = stage.rawValue
        emitQuality(final: true)
        player.pause()
        failure = PlaybackFailure(stage: stage, message: message, retryable: retryable)
        phase = .failed
        isLoadingMedia = false
        isPlaying = false
        playWhenReady = false
        #if os(macOS)
        syncDisplaySleepMode()
        #endif
        stallEvaluator.firstFrameWaitSeconds = 0
        checkpointNow(force: true, reason: .failure)
    }

    private func itemReportsMissingMedia(_ item: AVPlayerItem) -> Bool {
        item.errorLog()?.events.last.map { $0.errorStatusCode == 403 || $0.errorStatusCode == 404 } ?? false
    }

    private func observeEnd(of item: AVPlayerItem) {
        removeEndObservers()
        let itemID = ObjectIdentifier(item)
        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self,
                      let current = self.player.currentItem,
                      ObjectIdentifier(current) == itemID else { return }
                self.finish()
            }
        }
        failedEndObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemFailedToPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] note in
            let message = (note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? any Error)?
                .localizedDescription ?? "播放到结尾前中断。"
            Task { @MainActor [weak self] in
                guard let self,
                      let current = self.player.currentItem,
                      ObjectIdentifier(current) == itemID else { return }
                self.fail(stage: .playback, message: message, retryable: true)
            }
        }
        timeJumpedObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemTimeJumped,
            object: item,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self,
                      let current = self.player.currentItem,
                      ObjectIdentifier(current) == itemID else { return }
                let actual = self.player.currentTime().seconds
                guard actual.isFinite,
                      self.phase == .seeking || abs(actual - self.lastTickMediaTime) >= 1.2 else { return }
                self.lastAdvanceAt = nil
                self.lastTickMediaTime = max(0, actual)
                self.stallEvaluator.noteSeek(
                    at: .now,
                    readyForPlayback: self.readyForPlayback,
                    bufferedAhead: self.bufferedSecondsAhead,
                    bytesTransferred: self.currentBytesTransferred()
                )
            }
        }
        errorLogObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemNewErrorLogEntry,
            object: item,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self,
                      let current = self.player.currentItem,
                      ObjectIdentifier(current) == itemID,
                      let event = current.errorLog()?.events.last else { return }
                let comment = event.errorComment?.trimmingCharacters(in: .whitespacesAndNewlines)
                let domain = event.errorDomain
                self.errorLogEntryCount += 1
                self.lastMediaErrorLogSummary = [
                    "HTTP/码 \(event.errorStatusCode)",
                    domain.isEmpty ? nil : domain,
                    comment?.isEmpty == false ? comment : nil,
                ].compactMap { $0 }.joined(separator: " · ")
            }
        }
    }

    private func removeEndObservers() {
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        if let failedEndObserver { NotificationCenter.default.removeObserver(failedEndObserver) }
        if let timeJumpedObserver { NotificationCenter.default.removeObserver(timeJumpedObserver) }
        if let errorLogObserver { NotificationCenter.default.removeObserver(errorLogObserver) }
        endObserver = nil
        failedEndObserver = nil
        timeJumpedObserver = nil
        errorLogObserver = nil
    }

    public var videoResolutionText: String? {
        guard quality.width > 0, quality.height > 0 else { return nil }
        return "\(quality.width)×\(quality.height)"
    }

    public var videoBitrateText: String? {
        guard let bps = quality.observedBitrate, bps.isFinite, bps > 0 else { return nil }
        let mbps = bps / 1_000_000
        return mbps >= 1 ? String(format: "%.1f Mbps", mbps) : String(format: "%.0f kbps", bps / 1_000)
    }

    private func emitQuality(final: Bool = false) {
        guard !qualityFinalized else { return }
        quality.isFinal = final
        if final { qualityFinalized = true }
        onQuality?(quality)
    }

    private func inspectMediaTracks(for item: AVPlayerItem) async {
        do {
            var tracks = try await item.asset.load(.tracks)
            if tracks.isEmpty {
                tracks = item.tracks.compactMap(\.assetTrack)
            }
            if let videoTrack = tracks.first(where: { $0.mediaType == .video }) {
                let nominalFPS = try await videoTrack.load(.nominalFrameRate)
                if nominalFPS.isFinite, nominalFPS > 0 {
                    videoFPS = Double(nominalFPS)
                }
                let descriptions = try await videoTrack.load(.formatDescriptions)
                if let desc = descriptions.first {
                    let subType = CMFormatDescriptionGetMediaSubType(desc)
                    videoCodec = Self.codecDisplayName(for: subType)
                    let hdrSpec = Self.inspectVideoDynamicRange(desc)
                    videoHDRFormatBadge = hdrSpec.badge
                    videoColorSpaceLabel = hdrSpec.colorSpace
                }
            }
            if videoFPS == nil, let liveFPS = liveRenderedVideoFrameRate(for: item), liveFPS > 1 {
                videoFPS = liveFPS
            }
            let audioTracks = tracks.filter { $0.mediaType == .audio }
            if !audioTracks.isEmpty {
                audioTrackCount = audioTracks.count
                cachedAudioTracks = audioTracks
            }
            if let audioTrack = audioTracks.first {
                let audioDescs = try await audioTrack.load(.formatDescriptions)
                if let desc = audioDescs.first {
                    let subType = CMFormatDescriptionGetMediaSubType(desc)
                    let audioSpec = Self.inspectAudioSpec(desc, fourCC: subType)
                    audioCodec = audioSpec.codecLabel
                    audioChannelCount = audioSpec.channelCount
                    audioChannelLayoutLabel = audioSpec.layoutLabel
                    isDolbyAtmos = audioSpec.isAtmos
                    isMultichannelAudio = audioSpec.isMultichannel
                }
            }
            let audible = try? await item.asset.loadMediaSelectionGroup(for: .audible)
            let legible = try? await item.asset.loadMediaSelectionGroup(for: .legible)
            guard self.player.currentItem === item else { return }
            self.cachedAudibleGroup = audible
            self.cachedLegibleGroup = legible
            self.applyAudioEnhancement(self.audioEnhancementConfig)
            if let pref = trackPreference, !pref.isEmpty {
                await applyTrackPreference(pref, to: item)
            }
        } catch {
            // Optional diagnostic metadata: ignore track inspection failures cleanly.
        }
    }

    private func applyTrackPreference(_ pref: SubjectTrackPreference, to item: AVPlayerItem) async {
        let asset = item.asset
        let audible: AVMediaSelectionGroup?
        if let cached = cachedAudibleGroup { audible = cached }
        else { audible = try? await asset.loadMediaSelectionGroup(for: .audible) }
        if let audible {
            let opts = audible.options.map { ($0.locale?.language.languageCode?.identifier ?? $0.extendedLanguageTag, $0.displayName) }
            if let idx = SubjectTrackPreference.bestMatchIndex(
                preferredCode: pref.audioLanguageCode,
                preferredName: pref.audioDisplayName,
                options: opts
            ) {
                let target = audible.options[idx]
                // Avoid redundant mid-playback `item.select` calls when the target
                // audio track is already active (prevents CoreAudio pipeline hiccups).
                if item.currentMediaSelection.selectedMediaOption(in: audible) != target {
                    item.select(target, in: audible)
                }
            }
        }
        let legible: AVMediaSelectionGroup?
        if let cached = cachedLegibleGroup { legible = cached }
        else { legible = try? await asset.loadMediaSelectionGroup(for: .legible) }
        if let legible {
            if pref.preferSubtitlesDisabled {
                item.select(nil, in: legible)
            } else {
                let opts = legible.options.map { ($0.locale?.language.languageCode?.identifier ?? $0.extendedLanguageTag, $0.displayName) }
                if let idx = SubjectTrackPreference.bestMatchIndex(
                    preferredCode: pref.subtitleLanguageCode,
                    preferredName: pref.subtitleDisplayName,
                    options: opts
                ) {
                    item.select(legible.options[idx], in: legible)
                }
            }
        }
    }

    private func captureTrackPreferenceSynchronously(from item: AVPlayerItem, callback: @escaping (SubjectTrackPreference) -> Void) {
        let selection = item.currentMediaSelection
        let audibleGroup = cachedAudibleGroup
        let legibleGroup = cachedLegibleGroup
        guard audibleGroup != nil || legibleGroup != nil else { return }
        let audioOption = audibleGroup.flatMap { selection.selectedMediaOption(in: $0) }
        let subOption = legibleGroup.flatMap { selection.selectedMediaOption(in: $0) }
        let pref = SubjectTrackPreference(
            audioLanguageCode: audioOption?.locale?.language.languageCode?.identifier ?? audioOption?.extendedLanguageTag,
            audioDisplayName: audioOption?.displayName,
            subtitleLanguageCode: subOption?.locale?.language.languageCode?.identifier ?? subOption?.extendedLanguageTag,
            subtitleDisplayName: subOption?.displayName,
            preferSubtitlesDisabled: legibleGroup != nil && subOption == nil,
            updatedAt: .now
        )
        if !pref.isEmpty {
            callback(pref)
        }
    }

    private static func inspectVideoDynamicRange(_ desc: CMFormatDescription) -> (badge: String?, colorSpace: String?) {
        let subType = CMFormatDescriptionGetMediaSubType(desc)
        let bytes: [UInt8] = [
            UInt8((subType >> 24) & 0xff),
            UInt8((subType >> 16) & 0xff),
            UInt8((subType >> 8) & 0xff),
            UInt8(subType & 0xff),
        ]
        let fourCC = String(decoding: bytes, as: UTF8.self)
        let exts = (CMFormatDescriptionGetExtensions(desc) as? [String: Any]) ?? [:]
        let atoms = exts[kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms as String] as? [String: Any]
        let hasDVAtom = atoms?["dvcC"] != nil || atoms?["dvvC"] != nil || atoms?["dvwC"] != nil
        let transfer = exts[kCMFormatDescriptionExtension_TransferFunction as String] as? String
        let primaries = exts[kCMFormatDescriptionExtension_ColorPrimaries as String] as? String
        let bits = (exts[kCMFormatDescriptionExtension_BitsPerComponent as String] as? Int) ?? 8

        let colorSpace: String?
        if primaries == (kCMFormatDescriptionColorPrimaries_ITU_R_2020 as String) {
            colorSpace = "BT.2020"
        } else if primaries == (kCMFormatDescriptionColorPrimaries_P3_D65 as String) {
            colorSpace = "Display P3"
        } else if primaries == (kCMFormatDescriptionColorPrimaries_ITU_R_709_2 as String) {
            colorSpace = "BT.709"
        } else {
            colorSpace = nil
        }

        if fourCC == "dvh1" || fourCC == "dvhe" || fourCC == "dvav" || fourCC == "dva1" || hasDVAtom {
            if let dvData = (atoms?["dvcC"] ?? atoms?["dvvC"] ?? atoms?["dvwC"]) as? Data, dvData.count >= 4 {
                let profile = Int((dvData[2] >> 1) & 0x7f)
                let compat = Int((dvData[3] >> 4) & 0x0f)
                if profile == 5 { return ("Dolby Vision P5", colorSpace ?? "BT.2020") }
                if profile == 8 && compat == 4 { return ("Dolby Vision 8.4", colorSpace ?? "BT.2020") }
                if profile == 8 { return ("Dolby Vision 8.\(compat)", colorSpace ?? "BT.2020") }
                if profile > 0 { return ("Dolby Vision P\(profile)", colorSpace ?? "BT.2020") }
            }
            return ("Dolby Vision", colorSpace ?? "BT.2020")
        }
        if transfer == (kCMFormatDescriptionTransferFunction_SMPTE_ST_2084_PQ as String) {
            if atoms?["hdr+"] != nil { return ("HDR10+", colorSpace ?? "BT.2020") }
            return ("HDR10", colorSpace ?? "BT.2020")
        }
        if transfer == (kCMFormatDescriptionTransferFunction_ITU_R_2100_HLG as String) {
            return ("HLG HDR", colorSpace ?? "BT.2020")
        }
        if bits >= 10 {
            return ("SDR 10-bit", colorSpace ?? "BT.709")
        }
        return (nil, colorSpace)
    }

    private static func inspectAudioSpec(
        _ desc: CMFormatDescription,
        fourCC: FourCharCode
    ) -> (codecLabel: String, channelCount: Int, layoutLabel: String?, isAtmos: Bool, isMultichannel: Bool) {
        let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(desc)?.pointee
        let channels = Int(asbd?.mChannelsPerFrame ?? 0)
        // Inspect AudioChannelLayout & codec tags for Dolby Atmos (EC-3 JOC / AC-4 / HOA / >6ch objects)
        var layoutSize: Int = 0
        let layoutPtr = CMAudioFormatDescriptionGetChannelLayout(desc, sizeOut: &layoutSize)
        let layoutTag = layoutPtr?.pointee.mChannelLayoutTag ?? 0
        let isEAC3OrAC4 = (fourCC == kAudioFormatEnhancedAC3 || fourCC == FourCharCode(0x61632d34)) // 'ac-4'
        var isAtmos = false
        if isEAC3OrAC4 {
            // CoreAudio tags E-AC-3 JOC (Atmos) with object/Atmos channel layout tags or magic cookie JOC flag
            var cookieSize: Int = 0
            if let cookiePtr = CMAudioFormatDescriptionGetMagicCookie(desc, sizeOut: &cookieSize), cookieSize >= 6 {
                let bytes = UnsafeRawBufferPointer(start: cookiePtr, count: cookieSize)
                // EC3SpecificBox (`dec3`) carries `flag_ec3_extension_type_a` (JOC / Atmos) in trailing bytes
                if cookieSize >= 8 && (bytes[cookieSize - 2] & 0x01) != 0 {
                    isAtmos = true
                }
            }
            if layoutTag == kAudioChannelLayoutTag_Atmos_5_1_2
                || layoutTag == kAudioChannelLayoutTag_Atmos_5_1_4
                || layoutTag == kAudioChannelLayoutTag_Atmos_7_1_2
                || layoutTag == kAudioChannelLayoutTag_Atmos_7_1_4
                || layoutTag == kAudioChannelLayoutTag_Atmos_9_1_6
                || channels >= 8
            {
                isAtmos = true
            }
        }
        let isMultichannel = channels > 2 || isAtmos
        let layoutLabel: String?
        if isAtmos {
            layoutLabel = "Dolby Atmos"
        } else if channels >= 8 {
            layoutLabel = "7.1 环绕"
        } else if channels >= 6 {
            layoutLabel = "5.1 环绕"
        } else if channels == 2 {
            layoutLabel = "2.0 立体声"
        } else if channels == 1 {
            layoutLabel = "1.0 单声道"
        } else {
            layoutLabel = nil
        }
        let baseCodec = Self.audioCodecDisplayName(for: fourCC)
        let codecLabel = isAtmos ? "Dolby Atmos (E-AC-3)" : baseCodec
        return (codecLabel, channels, layoutLabel, isAtmos, isMultichannel)
    }

    private static func audioCodecDisplayName(for fourCC: FourCharCode) -> String {
        switch fourCC {
        case kAudioFormatMPEG4AAC: return "AAC"
        case kAudioFormatMPEG4AAC_HE: return "HE-AAC"
        case kAudioFormatMPEG4AAC_HE_V2: return "HE-AAC v2"
        case kAudioFormatAC3: return "Dolby Digital (AC-3)"
        case kAudioFormatEnhancedAC3: return "Dolby Digital+ (E-AC-3)"
        case kAudioFormatFLAC: return "FLAC"
        case kAudioFormatOpus: return "Opus"
        case kAudioFormatMPEGLayer3: return "MP3"
        case kAudioFormatLinearPCM: return "PCM"
        default:
            let bytes: [UInt8] = [
                UInt8((fourCC >> 24) & 0xff),
                UInt8((fourCC >> 16) & 0xff),
                UInt8((fourCC >> 8) & 0xff),
                UInt8(fourCC & 0xff),
            ]
            let raw = String(decoding: bytes, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            return raw.isEmpty ? "音频" : raw.uppercased()
        }
    }

    private static func codecDisplayName(for fourCC: FourCharCode) -> String {
        switch fourCC {
        case kCMVideoCodecType_H264: return "H.264 / AVC"
        case kCMVideoCodecType_HEVC: return "HEVC / H.265"
        case kCMVideoCodecType_AV1: return "AV1"
        case kCMVideoCodecType_VP9: return "VP9"
        case kCMVideoCodecType_MPEG4Video: return "MPEG-4"
        case FourCharCode(0x64766831), FourCharCode(0x64766865): return "Dolby Vision HEVC"
        default:
            let bytes: [UInt8] = [
                UInt8((fourCC >> 24) & 0xff),
                UInt8((fourCC >> 16) & 0xff),
                UInt8((fourCC >> 8) & 0xff),
                UInt8(fourCC & 0xff),
            ]
            return String(decoding: bytes, as: UTF8.self)
        }
    }
}

/// Deterministic playback stall & first-frame wait evaluator used by `PlayerViewModel`.
/// Separates real zero-progress hangs from seek recovery, active downloading,
/// scrubbing, backgrounding, external playback, and non-stall AVPlayer wait reasons.
public struct PlaybackStallEvaluator: Sendable {
    public static let postSeekGraceSeconds: TimeInterval = 8
    public static let noProgressFailSeconds: TimeInterval = 20
    public static let trickleStallFailSeconds: TimeInterval = 45
    public static let bufferedAdvanceThreshold: Double = 0.4
    public static let bytesAdvanceThreshold: Int64 = 8_192

    public struct TickInput: Sendable {
        public var now: Date
        public var interval: Double
        public var readyForPlayback: Bool
        public var firstFrameSeen: Bool
        public var hasStartedPlayback: Bool
        public var phase: PlaybackPhase
        public var isWaitingToPlay: Bool
        public var waitingReasonAllowsStall: Bool
        public var isPlaybackLikelyToKeepUp: Bool
        public var isSceneActive: Bool
        public var isUserScrubbing: Bool
        public var isExternalPlaybackActive: Bool
        public var bufferedAhead: Double
        public var bytesTransferred: Int64
        public var firstFrameBudget: Double

        public init(
            now: Date,
            interval: Double,
            readyForPlayback: Bool,
            firstFrameSeen: Bool,
            hasStartedPlayback: Bool,
            phase: PlaybackPhase,
            isWaitingToPlay: Bool,
            waitingReasonAllowsStall: Bool,
            isPlaybackLikelyToKeepUp: Bool,
            isSceneActive: Bool,
            isUserScrubbing: Bool,
            isExternalPlaybackActive: Bool,
            bufferedAhead: Double,
            bytesTransferred: Int64,
            firstFrameBudget: Double
        ) {
            self.now = now
            self.interval = interval
            self.readyForPlayback = readyForPlayback
            self.firstFrameSeen = firstFrameSeen
            self.hasStartedPlayback = hasStartedPlayback
            self.phase = phase
            self.isWaitingToPlay = isWaitingToPlay
            self.waitingReasonAllowsStall = waitingReasonAllowsStall
            self.isPlaybackLikelyToKeepUp = isPlaybackLikelyToKeepUp
            self.isSceneActive = isSceneActive
            self.isUserScrubbing = isUserScrubbing
            self.isExternalPlaybackActive = isExternalPlaybackActive
            self.bufferedAhead = bufferedAhead
            self.bytesTransferred = bytesTransferred
            self.firstFrameBudget = firstFrameBudget
        }
    }

    public struct TickResult: Equatable, Sendable {
        public let isStalled: Bool
        public let didEnterStall: Bool
        public let shouldFailStall: Bool
        public let shouldFailFirstFrame: Bool
    }

    public var continuousStallSeconds: Double = 0
    public var noProgressStallSeconds: Double = 0
    public var firstFrameWaitSeconds: Double = 0
    public var wasStalling = false
    public var suppressQualityUntil: Date = .distantPast
    public var lastObservedBufferedAhead: Double = 0
    public var lastObservedBytesTransferred: Int64 = 0

    public init() {}

    public static func maxNormalAdvance(rate: Float, interval: Double) -> Double {
        max(2.5, Double(max(1.0, rate)) * max(0, interval) + 1.5)
    }

    public mutating func noteSeek(
        at now: Date,
        readyForPlayback: Bool,
        bufferedAhead: Double,
        bytesTransferred: Int64
    ) {
        continuousStallSeconds = 0
        noProgressStallSeconds = 0
        wasStalling = false
        lastObservedBufferedAhead = bufferedAhead
        lastObservedBytesTransferred = bytesTransferred
        if readyForPlayback {
            let until = now.addingTimeInterval(Self.postSeekGraceSeconds)
            if until > suppressQualityUntil {
                suppressQualityUntil = until
            }
        }
    }

    public mutating func resetWaitOnly(bufferedAhead: Double, bytesTransferred: Int64) {
        continuousStallSeconds = 0
        noProgressStallSeconds = 0
        wasStalling = false
        lastObservedBufferedAhead = bufferedAhead
        lastObservedBytesTransferred = bytesTransferred
    }

    public mutating func evaluateTick(_ input: TickInput) -> TickResult {
        guard input.isSceneActive, !input.isUserScrubbing, !input.isExternalPlaybackActive else {
            resetWaitOnly(bufferedAhead: input.bufferedAhead, bytesTransferred: input.bytesTransferred)
            return TickResult(isStalled: false, didEnterStall: false, shouldFailStall: false, shouldFailFirstFrame: false)
        }

        if input.firstFrameSeen {
            firstFrameWaitSeconds = 0
        } else if input.readyForPlayback,
                  input.phase == .playing || input.phase == .buffering,
                  input.now >= suppressQualityUntil {
            firstFrameWaitSeconds += max(0, input.interval)
            if firstFrameWaitSeconds >= input.firstFrameBudget {
                return TickResult(isStalled: false, didEnterStall: false, shouldFailStall: false, shouldFailFirstFrame: true)
            }
        }

        let stalled = input.hasStartedPlayback
            && input.phase == .buffering
            && input.now >= suppressQualityUntil
            && input.isWaitingToPlay
            && input.waitingReasonAllowsStall
            && !input.isPlaybackLikelyToKeepUp

        guard stalled else {
            resetWaitOnly(bufferedAhead: input.bufferedAhead, bytesTransferred: input.bytesTransferred)
            return TickResult(isStalled: false, didEnterStall: false, shouldFailStall: false, shouldFailFirstFrame: false)
        }

        let didEnter = !wasStalling
        if didEnter {
            lastObservedBufferedAhead = input.bufferedAhead
            lastObservedBytesTransferred = input.bytesTransferred
            noProgressStallSeconds = 0
        } else {
            let bufferGrew = input.bufferedAhead >= lastObservedBufferedAhead + Self.bufferedAdvanceThreshold
            let bytesGrew = input.bytesTransferred >= lastObservedBytesTransferred + Self.bytesAdvanceThreshold
            if bufferGrew || bytesGrew {
                lastObservedBufferedAhead = max(lastObservedBufferedAhead, input.bufferedAhead)
                lastObservedBytesTransferred = max(lastObservedBytesTransferred, input.bytesTransferred)
                noProgressStallSeconds = 0
            } else {
                noProgressStallSeconds += max(0, input.interval)
            }
        }
        continuousStallSeconds += max(0, input.interval)
        wasStalling = true
        let shouldFail = noProgressStallSeconds >= Self.noProgressFailSeconds
            || continuousStallSeconds >= Self.trickleStallFailSeconds
        return TickResult(
            isStalled: true,
            didEnterStall: didEnter,
            shouldFailStall: shouldFail,
            shouldFailFirstFrame: false
        )
    }
}
