import AVFoundation
import CoreGraphics
import CoreMedia
import CoreVideo
import Foundation
import Metal
import QuartzCore

/// Shared helper ensuring at most ONE `AVPlayerItemVideoOutput` is attached per `AVPlayerItem`
/// across both enhancement rendering and screenshot capture.
public enum VideoEnhancementOutputRegistry {
    /// Metal-compatible zero-copy attributes preserving native 8-bit NV12 and 10-bit P010 decoder output.
    public static var preferredPixelBufferAttributes: [String: any Sendable] {
        [
            kCVPixelBufferMetalCompatibilityKey as String: true
        ]
    }

    @MainActor
    @discardableResult
    public static func ensureVideoOutput(on item: AVPlayerItem) -> AVPlayerItemVideoOutput {
        if let existing = item.outputs.compactMap({ $0 as? AVPlayerItemVideoOutput }).first {
            return existing
        }
        let output = AVPlayerItemVideoOutput(pixelBufferAttributes: preferredPixelBufferAttributes)
        output.suppressesPlayerRendering = false
        item.add(output)
        return output
    }

    /// Borrows an existing `AVPlayerItemVideoOutput` if already attached (e.g. by active
    /// video enhancement) or attaches a temporary one for one-shot frame capture.
    @MainActor
    public static func acquireVideoOutput(on item: AVPlayerItem) -> (output: AVPlayerItemVideoOutput, created: Bool) {
        if let existing = item.outputs.compactMap({ $0 as? AVPlayerItemVideoOutput }).first {
            return (existing, false)
        }
        let output = AVPlayerItemVideoOutput(pixelBufferAttributes: preferredPixelBufferAttributes)
        output.suppressesPlayerRendering = false
        item.add(output)
        return (output, true)
    }

    /// Removes a temporary `AVPlayerItemVideoOutput` after one-shot capture so idle native
    /// `AVPlayerLayer` playback stays on Apple's zero-copy hardware overlay path.
    @MainActor
    public static func releaseTemporaryVideoOutput(
        _ output: AVPlayerItemVideoOutput,
        from item: AVPlayerItem,
        created: Bool,
        keepAttached: Bool = false
    ) {
        guard created, !keepAttached else { return }
        output.suppressesPlayerRendering = false
        if item.outputs.contains(where: { $0 === output }) {
            item.remove(output)
        }
    }
}

/// Pure, testable watchdog that detects `AVPlayerItemVideoOutput` frame starvation
/// while the audio/media clock keeps advancing, triggering a direct `currentTime`
/// probe before releasing `suppressesPlayerRendering` back to native `AVPlayerLayer`.
public enum VideoFrameFreshnessAction: Equatable, Sendable {
    case healthy
    case probeCurrentItemTime
    case fallbackToNativeLayer
}

public struct VideoFrameFreshnessWatchdog: Sendable {
    public let probeThresholdSeconds: Double
    public let fallbackThresholdSeconds: Double

    private var anchorMediaTime: Double?
    private var didRequestProbe = false
    public private(set) var isFallbackBypassed = false
    private var didReportStall = false

    public init(
        probeThresholdSeconds: Double = 1.2,
        fallbackThresholdSeconds: Double = 2.0
    ) {
        self.probeThresholdSeconds = max(0.3, probeThresholdSeconds)
        self.fallbackThresholdSeconds = max(self.probeThresholdSeconds + 0.3, fallbackThresholdSeconds)
    }

    public mutating func reset() {
        anchorMediaTime = nil
        didRequestProbe = false
        isFallbackBypassed = false
        didReportStall = false
    }

    public mutating func recordFrameDelivered(mediaTime: Double) {
        anchorMediaTime = mediaTime.isFinite ? mediaTime : nil
        didRequestProbe = false
        isFallbackBypassed = false
        didReportStall = false
    }

    /// Evaluates whether the media clock has advanced past the thresholds without
    /// a new decoded frame arriving.
    public mutating func evaluateMissingFrame(
        mediaTime: Double,
        isPlaying: Bool
    ) -> (action: VideoFrameFreshnessAction, shouldNotifyStall: Bool) {
        guard isPlaying, mediaTime.isFinite else {
            anchorMediaTime = mediaTime.isFinite ? mediaTime : nil
            didRequestProbe = false
            return (.healthy, false)
        }
        guard let anchor = anchorMediaTime else {
            anchorMediaTime = mediaTime
            return (.healthy, false)
        }
        let elapsed = mediaTime - anchor
        if elapsed < 0 {
            // Backward seek or timeline discontinuity reset.
            anchorMediaTime = mediaTime
            didRequestProbe = false
            return (.healthy, false)
        }
        if elapsed >= fallbackThresholdSeconds {
            isFallbackBypassed = true
            let notify = !didReportStall
            didReportStall = true
            return (.fallbackToNativeLayer, notify)
        }
        if elapsed >= probeThresholdSeconds, !didRequestProbe {
            didRequestProbe = true
            return (.probeCurrentItemTime, false)
        }
        return (.healthy, false)
    }
}

/// Manages an on-demand low-power sidecar video enhancement session on top of an existing `AVPlayer`:
/// - Unified `CAMetalLayer` path on iOS & macOS for Clarity (CAS), Anime4K CNN, Deband, Color Style,
///   and **native EDR Display-P3 HDR** (zero extra passes, zero busy-wait timers).
/// - Single-pass `AVSampleBufferDisplayLayer` HLG path on tvOS with native `controlTimebase` PTS scheduling.
/// - Zero GPU work and zero redundant `AVPlayerLayer` compositing when active or bypassed.
@MainActor
public final class VideoEnhancementSession {
    public let store: VideoEnhancementStore
    public let platform: VideoEnhancementPlatform

    /// Owned sample-buffer display layer used strictly on tvOS when HDMI 10-bit HLG HDR is active.
    public let displayLayer: AVSampleBufferDisplayLayer = {
        let layer = AVSampleBufferDisplayLayer()
        // AVSampleBufferDisplayLayer defaults preventsDisplaySleepDuringVideoPlayback to
        // NO on macOS (YES on tvOS/iOS); keep it explicit for the tvOS HLG sidecar path.
        layer.preventsDisplaySleepDuringVideoPlayback = true
        return layer
    }()

    private let enhancer: MetalVideoEnhancer?
    private weak var player: AVPlayer?
    private weak var metalLayer: CAMetalLayer?
    private weak var attachedItem: AVPlayerItem?
    private weak var videoOutput: AVPlayerItemVideoOutput?

    private var lastPixelBuffer: CVPixelBuffer?
    private var lastRenderedItemTime: CMTime = .invalid
    private var lastHLGEnqueuedTime: CMTime = .invalid
    private var needsRedraw: Bool = false
    private var hasPresentedActiveFrame: Bool = false
    private var detectedHDR: Bool = false
    private var detectedProtectedContent: Bool = false
    private var cachedLegibleGroup: AVMediaSelectionGroup?
    private var itemMetadataTask: Task<Void, Never>?
    private var lastNoticeKey: String?
    private var watchdog: VideoEnhancementFrameWatchdog
    private var frameFreshnessWatchdog = VideoFrameFreshnessWatchdog()
    private var smoothedGPUMs: Double?
    private var publishedGPUMs: Double?
    private var lastGPUMsPublishTime: TimeInterval = 0
    private var lastPeriodicCheckTime: TimeInterval = 0
    private var decisionPublishGeneration: UInt64 = 0
    private var isActiveSession: Bool = false
    private var metalLayerConfiguredForEDR: Bool = false
    nonisolated(unsafe) private var timeJumpObserver: (any NSObjectProtocol)?

    // tvOS HLG display criteria state
    private var lastDisplayCriteriaKey: String?
    private var activeFormatDescription: CMFormatDescription?
    private var nominalSourceFPS: Double = 24.0

    // Platform signals updated by host views.
    public var videoGravity: AVLayerVideoGravity = .resizeAspect {
        didSet {
            if videoGravity != oldValue {
                displayLayer.videoGravity = videoGravity
                requestRedraw()
            }
        }
    }
    public var isPictureInPicture: Bool = false {
        didSet { if isPictureInPicture != oldValue { evaluateDecision() } }
    }
    public var isAirPlay: Bool = false {
        didSet { if isAirPlay != oldValue { evaluateDecision() } }
    }
    public var isFloatingMiniPlayer: Bool = false {
        didSet { if isFloatingMiniPlayer != oldValue { evaluateDecision() } }
    }
    public var isViewVisible: Bool = true {
        didSet { if isViewVisible != oldValue { evaluateDecision() } }
    }
    public var isHDRDisplaySupported: Bool = true {
        didSet {
            if isHDRDisplaySupported != oldValue {
                store.isHDRDisplayAvailable = isHDRDisplaySupported
                evaluateDecision()
            }
        }
    }
    /// Live current EDR headroom on iOS/macOS displays (1.0 on SDR screens; ~2.0–8.0 on OLED/XDR).
    public var currentEDRHeadroom: Float = 1.0 {
        didSet {
            if abs(currentEDRHeadroom - oldValue) > 0.05 && currentDecision.usesEDRMetalLayer {
                needsRedraw = true
            }
        }
    }
    /// Extra video lookahead (seconds, 0...0.5) used when the user selects negative audio sync offset.
    public var videoOutputLeadSeconds: Double = 0.0

    /// Optional callback invoked once per downgrade transition so the player HUD can display a light toast.
    public var onThermalOrBypassNotice: ((String) -> Void)?

    /// Optional callback invoked on tvOS when HDMI HLG display criteria changes.
    public var onDisplayCriteriaChanged: (() -> Void)?

    /// Optional callback invoked when `AVPlayerItemVideoOutput` stops delivering new frames
    /// while playback audio/media clock continues advancing (automatically releases native layer).
    public var onVideoFrameStalled: (() -> Void)?

    public private(set) var currentDecision: VideoEnhancementRuntimeDecision = .disabled

    /// True when the enhancement overlay temporarily yielded back to native `AVPlayerLayer`
    /// because `AVPlayerItemVideoOutput` stopped producing new frames while audio kept playing.
    public var isFallbackBypassedForFrameStall: Bool {
        frameFreshnessWatchdog.isFallbackBypassed
    }

    /// True when the current asset's video track is true HDR (PQ or HLG).
    /// Used by tvOS dynamic-range matching even when enhancement itself is off.
    public var isSourceHDR: Bool { detectedHDR }

    /// Source-aligned `CADisplayLink` frame rate range: saves ~50% main-thread wakeups on 24fps anime
    /// while bumping smoothly to 60Hz when dragging A/B split-compare or playing 60fps content.
    public var recommendedFrameRateRange: CAFrameRateRange {
        if store.compareSplitEnabled {
            return CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        }
        if nominalSourceFPS > 31.0 {
            return CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        }
        let preferred: Float = (platform == .iOS && nominalSourceFPS <= 25.5) ? 24 : 30
        return CAFrameRateRange(minimum: 24, maximum: 30, preferred: preferred)
    }

    /// Desired display criteria for tvOS `AVDisplayManager` when SDR->HLG HDR is active.
    public var activeDisplayCriteriaRequest: (rate: Double, format: CMFormatDescription)? {
        guard currentDecision.usesSampleBufferDisplay, let format = activeFormatDescription else {
            return nil
        }
        return (Self.nearestDisplayRate(sourceFPS: nominalSourceFPS), format)
    }

    nonisolated(unsafe) private var thermalObserver: (any NSObjectProtocol)?
    nonisolated(unsafe) private var lowPowerObserver: (any NSObjectProtocol)?

    public init(
        store: VideoEnhancementStore = .shared,
        platform: VideoEnhancementPlatform = .current
    ) {
        self.store = store
        self.platform = platform
        self.enhancer = MetalVideoEnhancer()
        self.watchdog = VideoEnhancementFrameWatchdog.forPlatform(platform)

        displayLayer.videoGravity = .resizeAspect
        displayLayer.isHidden = true
        displayLayer.backgroundColor = nil

        let nc = NotificationCenter.default
        thermalObserver = nc.addObserver(
            forName: ProcessInfo.thermalStateDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.evaluateDecision() }
        }
        lowPowerObserver = nc.addObserver(
            forName: Notification.Name.NSProcessInfoPowerStateDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.evaluateDecision() }
        }
    }

    deinit {
        if let thermalObserver { NotificationCenter.default.removeObserver(thermalObserver) }
        if let lowPowerObserver { NotificationCenter.default.removeObserver(lowPowerObserver) }
        if let timeJumpObserver { NotificationCenter.default.removeObserver(timeJumpObserver) }
    }

    public func attach(player: AVPlayer, metalLayer: CAMetalLayer) {
        self.isActiveSession = true
        self.player = player
        self.metalLayer = metalLayer
        if let enhancer {
            metalLayer.device = enhancer.device
        }
        configureMetalLayerColorSurface(metalLayer, edr: false)
        metalLayer.framebufferOnly = true
        metalLayer.isOpaque = true
        metalLayer.allowsNextDrawableTimeout = true
        metalLayer.backgroundColor = CGColor(red: 0, green: 0, blue: 0, alpha: 1)
        displayLayer.videoGravity = videoGravity
        store.isHDRDisplayAvailable = isHDRDisplaySupported
        syncCurrentItem()
        evaluateDecision()
    }

    public func detach() {
        isActiveSession = false
        itemMetadataTask?.cancel()
        itemMetadataTask = nil
        if let timeJumpObserver {
            NotificationCenter.default.removeObserver(timeJumpObserver)
            self.timeJumpObserver = nil
        }
        // Always restore native AVPlayerLayer rendering BEFORE hiding overlay layers.
        videoOutput?.suppressesPlayerRendering = false
        displayLayer.sampleBufferRenderer.flush(removingDisplayedImage: true, completionHandler: nil)
        displayLayer.controlTimebase = nil
        displayLayer.isHidden = true
        metalLayer?.isHidden = true
        hasPresentedActiveFrame = false
        player = nil
        metalLayer = nil
        attachedItem = nil
        videoOutput = nil
        lastPixelBuffer = nil
        lastRenderedItemTime = .invalid
        lastHLGEnqueuedTime = .invalid
        detectedHDR = false
        activeFormatDescription = nil
        nominalSourceFPS = 24.0
        lastDisplayCriteriaKey = nil
        watchdog.reset()
        frameFreshnessWatchdog.reset()
        smoothedGPUMs = nil
        publishedGPUMs = nil
        lastGPUMsPublishTime = 0
        enhancer?.releasePools()
        currentDecision = .disabled
        publishRuntimeDecisionAsync(.disabled)
    }

    public func requestRedraw() {
        needsRedraw = true
        evaluateDecision()
    }

    /// Immediately releases `suppressesPlayerRendering` and hides GPU overlay layers when the
    /// app enters background / becomes inactive so iOS never blocks Metal submission or leaves
    /// a frozen frame covering the native player layer on resume.
    public func suspendForBackground() {
        frameFreshnessWatchdog.reset()
        videoOutput?.suppressesPlayerRendering = false
        hasPresentedActiveFrame = false
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        metalLayer?.isHidden = true
        displayLayer.isHidden = true
        CATransaction.commit()
    }

    public func resumeFromBackground() {
        frameFreshnessWatchdog.reset()
        needsRedraw = true
        evaluateDecision()
    }

    public func resetWatchdogForNewPreset() {
        watchdog.reset()
        frameFreshnessWatchdog.reset()
        smoothedGPUMs = nil
        publishedGPUMs = nil
        lastGPUMsPublishTime = 0
        lastNoticeKey = nil
        needsRedraw = true
        evaluateDecision()
    }

    /// Synchronizes `AVPlayerItemVideoOutput` with `player.currentItem` and evaluates runtime policy.
    @discardableResult
    public func evaluateDecision() -> VideoEnhancementRuntimeDecision {
        syncCurrentItem()

        let item = player?.currentItem
        let sourceSize: CGSize
        if let pb = lastPixelBuffer {
            sourceSize = CGSize(width: CVPixelBufferGetWidth(pb), height: CVPixelBufferGetHeight(pb))
        } else if let size = item?.presentationSize, size.width > 0, size.height > 0 {
            sourceSize = size
        } else {
            sourceSize = .zero
        }

        let drawableSize = metalLayer?.drawableSize ?? .zero
        let isAirPlayActive = isAirPlay || (player?.isExternalPlaybackActive ?? false)
        let hasSoftSubs = Self.hasActiveLegibleSubtitle(on: item, cachedGroup: cachedLegibleGroup)
        let isProtected = detectedProtectedContent

        let decision = VideoEnhancementPolicy.evaluate(.init(
            configuration: store.configuration,
            platform: platform,
            preferredModelTier: enhancer?.preferredModelTier ?? .fastS,
            sourceSize: sourceSize,
            drawableSize: drawableSize,
            isHDR: detectedHDR,
            isPictureInPicture: isPictureInPicture,
            isAirPlay: isAirPlayActive,
            isFloatingMiniPlayer: isFloatingMiniPlayer,
            hasSoftSubtitles: hasSoftSubs,
            isLowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled,
            thermalState: ProcessInfo.processInfo.thermalState,
            budgetDowngradeSteps: watchdog.downgradeSteps,
            lastGPUMilliseconds: publishedGPUMs,
            isProtectedContent: isProtected,
            isMetalAvailable: enhancer != nil,
            isHDRDisplaySupported: isHDRDisplaySupported
        ))

        if let metalLayer, decision.usesEDRMetalLayer != metalLayerConfiguredForEDR {
            configureMetalLayerColorSurface(metalLayer, edr: decision.usesEDRMetalLayer)
            needsRedraw = true
        }

        let stalledFallback = frameFreshnessWatchdog.isFallbackBypassed
        let useSampleLayer = isViewVisible && !stalledFallback && decision.usesSampleBufferDisplay && hasPresentedActiveFrame
        let useMetalLayer = isViewVisible && !stalledFallback && decision.isRenderingMetal && !decision.usesSampleBufferDisplay && hasPresentedActiveFrame && lastPixelBuffer != nil
        let isCovering = useSampleLayer || useMetalLayer

        // Restore native AVPlayerLayer rendering immediately if we stop covering the video.
        if !isCovering, videoOutput?.suppressesPlayerRendering == true {
            videoOutput?.suppressesPlayerRendering = false
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if let metalLayer, metalLayer.isHidden == useMetalLayer {
            metalLayer.isHidden = !useMetalLayer
        }
        if displayLayer.isHidden == useSampleLayer {
            displayLayer.isHidden = !useSampleLayer
        }
        CATransaction.commit()

        if !decision.usesSampleBufferDisplay && activeFormatDescription != nil {
            displayLayer.sampleBufferRenderer.flush(removingDisplayedImage: true, completionHandler: nil)
            activeFormatDescription = nil
            lastHLGEnqueuedTime = .invalid
        }

        if currentDecision != decision {
            let renderStateChanged =
                currentDecision.effectivePreset != decision.effectivePreset
                || currentDecision.modelTier != decision.modelTier
                || currentDecision.effectiveDebanding != decision.effectiveDebanding
                || currentDecision.effectiveColorStyle != decision.effectiveColorStyle
                || currentDecision.effectiveSDRToHDR != decision.effectiveSDRToHDR
                || currentDecision.effectiveHDRStrength != decision.effectiveHDRStrength
                || currentDecision.bypassReason != decision.bypassReason
            currentDecision = decision
            publishRuntimeDecisionAsync(decision)
            if renderStateChanged && decision.isRenderingMetal {
                needsRedraw = true
            }
            if !decision.isRenderingMetal {
                hasPresentedActiveFrame = false
            }
            announceDisplayCriteriaIfNeeded()

            if let notice = decision.downgradeNotice {
                let key = "\(decision.effectivePreset.rawValue)|\(String(describing: decision.bypassReason))"
                if lastNoticeKey != key {
                    lastNoticeKey = key
                    let callback = onThermalOrBypassNotice
                    DispatchQueue.main.async { callback?(notice) }
                }
            }
        }
        return decision
    }

    /// Lightweight display-link tick:
    /// - O(1) fast path when paused with no pending redraw (zero CPU/GPU waste).
    /// - Drives both `CAMetalLayer` (SDR & native EDR HDR on iOS/macOS) and tvOS HLG PTS submission.
    public func tickDisplayLink() {
        guard isViewVisible, store.hasAnyRequestedEnhancement else {
            if videoOutput?.suppressesPlayerRendering == true {
                videoOutput?.suppressesPlayerRendering = false
            }
            if metalLayer?.isHidden == false { metalLayer?.isHidden = true }
            if displayLayer.isHidden == false { displayLayer.isHidden = true }
            return
        }

        let currentItem = player?.currentItem
        let now = CACurrentMediaTime()
        if currentItem !== attachedItem || videoOutput == nil {
            _ = evaluateDecision()
        } else if now - lastPeriodicCheckTime >= 0.5 {
            lastPeriodicCheckTime = now
            _ = evaluateDecision()
        }

        guard currentDecision.isRenderingMetal, let output = videoOutput, let enhancer else {
            return
        }

        // Fast idle exit when video is paused and user hasn't changed enhancement parameters.
        let isPlaying = (player?.rate ?? 0) > 0.001
        if !isPlaying && !needsRedraw && lastPixelBuffer != nil {
            return
        }

        // tvOS HLG path uses a short lookahead (40ms) so native PTS scheduling never falls behind.
        let lookahead = currentDecision.usesSampleBufferDisplay ? 0.04 : 0.0
        let itemTime = output.itemTime(forHostTime: now + lookahead + max(0, videoOutputLeadSeconds))
        var grabbedNewFrame = false
        let currentItemSeconds = player?.currentItem?.currentTime().seconds ?? .nan

        func acceptDecodedBuffer(_ buffer: CVPixelBuffer, displayTime: CMTime, fallbackTime: CMTime) {
            let hdr = MetalVideoEnhancer.isHDR(pixelBuffer: buffer)
            let sizeChanged = lastPixelBuffer.map {
                CVPixelBufferGetWidth($0) != CVPixelBufferGetWidth(buffer)
                    || CVPixelBufferGetHeight($0) != CVPixelBufferGetHeight(buffer)
            } ?? true
            if hdr != detectedHDR { detectedHDR = hdr }
            lastPixelBuffer = buffer
            let resolvedTime = displayTime.isValid ? displayTime : fallbackTime
            lastRenderedItemTime = resolvedTime
            let freshnessSeconds = currentItemSeconds.isFinite ? currentItemSeconds : resolvedTime.seconds
            frameFreshnessWatchdog.recordFrameDelivered(mediaTime: freshnessSeconds)
            grabbedNewFrame = true
            if hdr || sizeChanged {
                _ = evaluateDecision()
            }
        }

        if itemTime.isValid && !itemTime.isIndefinite && output.hasNewPixelBuffer(forItemTime: itemTime) {
            var displayTime = CMTime.invalid
            if let buffer = output.copyPixelBuffer(forItemTime: itemTime, itemTimeForDisplay: &displayTime) {
                acceptDecodedBuffer(buffer, displayTime: displayTime, fallbackTime: itemTime)
            }
        } else if lastPixelBuffer == nil,
                  let currentTime = player?.currentItem?.currentTime(),
                  currentTime.isValid, !currentTime.isIndefinite,
                  let buffer = output.copyPixelBuffer(forItemTime: currentTime, itemTimeForDisplay: nil) {
            acceptDecodedBuffer(buffer, displayTime: currentTime, fallbackTime: currentTime)
        } else if isPlaying, lastPixelBuffer != nil {
            let freshness = frameFreshnessWatchdog.evaluateMissingFrame(
                mediaTime: currentItemSeconds,
                isPlaying: isPlaying
            )
            switch freshness.action {
            case .healthy:
                break
            case .probeCurrentItemTime:
                if let currentTime = player?.currentItem?.currentTime(),
                   currentTime.isValid, !currentTime.isIndefinite {
                    var displayTime = CMTime.invalid
                    if let buffer = output.copyPixelBuffer(forItemTime: currentTime, itemTimeForDisplay: &displayTime) {
                        let resolved = displayTime.isValid ? displayTime : currentTime
                        if !lastRenderedItemTime.isValid || abs(resolved.seconds - lastRenderedItemTime.seconds) >= 0.015 {
                            acceptDecodedBuffer(buffer, displayTime: displayTime, fallbackTime: currentTime)
                        } else {
                            output.requestNotificationOfMediaDataChange(withAdvanceInterval: 0.03)
                        }
                    } else {
                        output.requestNotificationOfMediaDataChange(withAdvanceInterval: 0.03)
                    }
                }
            case .fallbackToNativeLayer:
                // Immediately release native AVPlayerLayer rendering so audio-playing video-freeze
                // never traps the user on a stale Metal/SampleBuffer frame.
                if videoOutput?.suppressesPlayerRendering == true {
                    videoOutput?.suppressesPlayerRendering = false
                }
                hasPresentedActiveFrame = false
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                metalLayer?.isHidden = true
                displayLayer.isHidden = true
                CATransaction.commit()
                if freshness.shouldNotifyStall {
                    let callback = onVideoFrameStalled
                    DispatchQueue.main.async { callback?() }
                }
                return
            }
        }

        guard !frameFreshnessWatchdog.isFallbackBypassed,
              currentDecision.isRenderingMetal,
              let pixelBuffer = lastPixelBuffer else {
            return
        }
        guard grabbedNewFrame || needsRedraw else {
            return
        }
        needsRedraw = false

        let split: Float? = store.compareSplitEnabled ? Float(min(max(store.splitPosition, 0.02), 0.98)) : nil
        let showOriginal = store.isHoldingOriginal

        if currentDecision.usesSampleBufferDisplay {
            // tvOS HLG HDR: single-pass fused P010 pack + native AVSampleBufferDisplayLayer PTS scheduling.
            if let timebase = attachedItem?.timebase, displayLayer.controlTimebase !== timebase {
                displayLayer.controlTimebase = timebase
            }
            let renderer = displayLayer.sampleBufferRenderer
            if renderer.requiresFlushToResumeDecoding || renderer.status == .failed {
                renderer.flush()
            }
            let pts = lastRenderedItemTime
            if grabbedNewFrame && pts.isValid && lastHLGEnqueuedTime.isValid && pts == lastHLGEnqueuedTime {
                return
            }
            let displayImmediately = !isPlaying || !grabbedNewFrame
            let drawableSize = metalLayer?.drawableSize ?? CGSize(width: 1920, height: 1080)
            let decision = currentDecision
            let enqueued = enhancer.enqueueHLGPack(
                pixelBuffer: pixelBuffer,
                drawableSize: drawableSize,
                gravity: videoGravity,
                preset: decision.effectivePreset,
                modelTier: decision.modelTier,
                debandingEnabled: decision.effectiveDebanding,
                colorStyle: decision.effectiveColorStyle,
                hdrStrength: decision.effectiveHDRStrength,
                splitPosition: split,
                showOriginal: showOriginal
            ) { [weak self] hlgBuffer, gpuMs in
                nonisolated(unsafe) let packedBuffer = hlgBuffer
                Task { @MainActor [weak self] in
                    guard let self,
                          self.isActiveSession,
                          self.isViewVisible,
                          self.currentDecision.usesSampleBufferDisplay,
                          let packedBuffer
                    else { return }
                    self.enqueueHLGSampleBuffer(
                        packedBuffer,
                        pts: pts,
                        displayImmediately: displayImmediately
                    )
                    if let gpuMs {
                        self.recordGPUMilliseconds(gpuMs)
                    }
                }
            }
            if !enqueued {
                needsRedraw = true
            }
            return
        }

        // Unified CAMetalLayer path (iOS & macOS SDR + native EDR HDR, tvOS SDR).
        guard let metalLayer else { return }
        let decision = currentDecision
        let enqueued = enhancer.enqueueRender(
            pixelBuffer: pixelBuffer,
            to: metalLayer,
            gravity: videoGravity,
            preset: decision.effectivePreset,
            modelTier: decision.modelTier,
            debandingEnabled: decision.effectiveDebanding,
            colorStyle: decision.effectiveColorStyle,
            sdrToHDR: decision.effectiveSDRToHDR,
            hdrStrength: decision.effectiveHDRStrength,
            edrHeadroom: currentEDRHeadroom,
            splitPosition: split,
            showOriginal: showOriginal,
            onPresented: { [weak self] presented in
                guard presented else { return }
                Task { @MainActor [weak self] in
                    guard let self,
                          self.isActiveSession,
                          self.isViewVisible,
                          !self.frameFreshnessWatchdog.isFallbackBypassed,
                          self.currentDecision.isRenderingMetal,
                          !self.currentDecision.usesSampleBufferDisplay,
                          let layer = self.metalLayer
                    else { return }
                    self.hasPresentedActiveFrame = true
                    if layer.isHidden {
                        CATransaction.begin()
                        CATransaction.setDisableActions(true)
                        layer.isHidden = false
                        CATransaction.commit()
                    }
                    if self.videoOutput?.suppressesPlayerRendering == false {
                        self.videoOutput?.suppressesPlayerRendering = true
                    }
                }
            },
            onGPUMetrics: { [weak self] gpuMs in
                Task { @MainActor [weak self] in
                    self?.recordGPUMilliseconds(gpuMs)
                }
            }
        )
        if !enqueued {
            needsRedraw = true
        }
    }

    /// Captures the currently displayed enhanced frame as a `CGImage` asynchronously off `@MainActor`.
    public func captureEnhancedCGImageAsync() async -> CGImage? {
        guard currentDecision.isRenderingMetal, let enhancer else { return nil }
        let pb = lastPixelBuffer ?? displayLayer.sampleBufferRenderer.displayedPixelBuffer()
        guard let pixelBuffer = pb else { return nil }
        let split: Float? = store.compareSplitEnabled ? Float(min(max(store.splitPosition, 0.02), 0.98)) : nil
        let preset = currentDecision.effectivePreset
        let tier = currentDecision.modelTier
        let deband = currentDecision.effectiveDebanding
        let style = currentDecision.effectiveColorStyle
        let hdr = currentDecision.effectiveSDRToHDR
        let hdrStrength = currentDecision.effectiveHDRStrength
        let showOriginal = store.isHoldingOriginal
        return await withCheckedContinuation { continuation in
            enhancer.processToCGImage(
                pixelBuffer: pixelBuffer,
                preset: preset,
                modelTier: tier,
                debandingEnabled: deband,
                colorStyle: style,
                sdrToHDR: hdr,
                hdrStrength: hdrStrength,
                splitPosition: split,
                showOriginal: showOriginal
            ) { image in
                continuation.resume(returning: image)
            }
        }
    }

    /// Synchronous screenshot capture helper.
    public func captureEnhancedCGImage() -> CGImage? {
        guard currentDecision.isRenderingMetal, let enhancer else { return nil }
        let pb = lastPixelBuffer ?? displayLayer.sampleBufferRenderer.displayedPixelBuffer()
        guard let pixelBuffer = pb else { return nil }
        let split: Float? = store.compareSplitEnabled ? Float(min(max(store.splitPosition, 0.02), 0.98)) : nil
        return enhancer.processToCGImage(
            pixelBuffer: pixelBuffer,
            preset: currentDecision.effectivePreset,
            modelTier: currentDecision.modelTier,
            debandingEnabled: currentDecision.effectiveDebanding,
            colorStyle: currentDecision.effectiveColorStyle,
            sdrToHDR: currentDecision.effectiveSDRToHDR,
            hdrStrength: currentDecision.effectiveHDRStrength,
            splitPosition: split,
            showOriginal: store.isHoldingOriginal
        )
    }

    // MARK: - Private Helpers

    private func configureMetalLayerColorSurface(_ layer: CAMetalLayer, edr: Bool) {
        metalLayerConfiguredForEDR = edr
        #if os(macOS) || os(iOS)
        if edr {
            layer.pixelFormat = .rgba16Float
            layer.wantsExtendedDynamicRangeContent = true
            layer.colorspace = CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3)
        } else {
            layer.wantsExtendedDynamicRangeContent = false
            layer.pixelFormat = .bgr10a2Unorm
            layer.colorspace = CGColorSpace(name: CGColorSpace.displayP3)
        }
        #else
        layer.pixelFormat = .bgra8Unorm
        layer.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        #endif
    }

    private func enqueueHLGSampleBuffer(
        _ buffer: CVPixelBuffer,
        pts: CMTime,
        displayImmediately: Bool
    ) {
        let renderer = displayLayer.sampleBufferRenderer
        do {
            let format = try CMVideoFormatDescription(imageBuffer: buffer)
            let nowPTS = CMTimebaseGetTime(renderer.timebase)
            let effectivePTS = (displayImmediately && nowPTS.isValid) ? nowPTS : (pts.isValid ? pts : nowPTS)
            let timing = CMSampleTimingInfo(
                duration: .invalid,
                presentationTimeStamp: effectivePTS,
                decodeTimeStamp: .invalid
            )
            let sample = try CMSampleBuffer(imageBuffer: buffer, formatDescription: format, sampleTiming: timing)
            if displayImmediately,
               let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true) as? [NSMutableDictionary] {
                attachments.first?[kCMSampleAttachmentKey_DisplayImmediately] = true
            }
            renderer.enqueue(sample)
            lastHLGEnqueuedTime = effectivePTS
            hasPresentedActiveFrame = true
            if displayLayer.isHidden {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                displayLayer.isHidden = false
                CATransaction.commit()
            }
            if videoOutput?.suppressesPlayerRendering == false {
                videoOutput?.suppressesPlayerRendering = true
            }
            if activeFormatDescription == nil {
                activeFormatDescription = format
                announceDisplayCriteriaIfNeeded()
            }
        } catch {
            // Safely ignore malformed frame.
        }
    }

    private func publishRuntimeDecisionAsync(_ decision: VideoEnhancementRuntimeDecision) {
        guard store.runtimeDecision != decision else { return }
        decisionPublishGeneration &+= 1
        let gen = decisionPublishGeneration
        let targetStore = store
        DispatchQueue.main.async { [weak self] in
            guard let self, self.decisionPublishGeneration == gen else { return }
            if targetStore.runtimeDecision != decision {
                targetStore.runtimeDecision = decision
            }
        }
    }

    private func recordGPUMilliseconds(_ gpuMs: Double) {
        guard isActiveSession else { return }
        if let prev = smoothedGPUMs {
            smoothedGPUMs = prev * 0.8 + gpuMs * 0.2
        } else {
            smoothedGPUMs = gpuMs
        }
        let now = CACurrentMediaTime()
        let quantized = (smoothedGPUMs ?? gpuMs) < 1.0
            ? ((smoothedGPUMs ?? gpuMs) * 10.0).rounded() / 10.0
            : (smoothedGPUMs ?? gpuMs).rounded()
        let shouldPublishTelemetry =
            publishedGPUMs == nil
            || (now - lastGPUMsPublishTime >= 3.0 && abs(quantized - (publishedGPUMs ?? -999)) >= 0.5)
        if shouldPublishTelemetry {
            publishedGPUMs = quantized
            lastGPUMsPublishTime = now
        }
        let downgraded = watchdog.recordFrame(durationMilliseconds: gpuMs)
        if downgraded || shouldPublishTelemetry {
            _ = evaluateDecision()
        }
    }

    private func announceDisplayCriteriaIfNeeded() {
        let req = activeDisplayCriteriaRequest
        let key = req.map { String(format: "%.3f|%@", $0.rate, String(describing: $0.format)) }
        if key != lastDisplayCriteriaKey {
            lastDisplayCriteriaKey = key
            onDisplayCriteriaChanged?()
        }
    }

    private func syncCurrentItem() {
        let currentItem = player?.currentItem
        if currentItem !== attachedItem {
            videoOutput?.suppressesPlayerRendering = false
            attachedItem = currentItem
            lastPixelBuffer = nil
            lastRenderedItemTime = .invalid
            lastHLGEnqueuedTime = .invalid
            hasPresentedActiveFrame = false
            frameFreshnessWatchdog.reset()
            detectedHDR = false
            detectedProtectedContent = false
            cachedLegibleGroup = nil
            activeFormatDescription = nil
            nominalSourceFPS = 24.0
            itemMetadataTask?.cancel()
            itemMetadataTask = nil
            if let timeJumpObserver {
                NotificationCenter.default.removeObserver(timeJumpObserver)
                self.timeJumpObserver = nil
            }
            needsRedraw = true
            videoOutput = nil
            displayLayer.sampleBufferRenderer.flush(removingDisplayedImage: true, completionHandler: nil)
            displayLayer.controlTimebase = nil

            if let currentItem {
                let asset = currentItem.asset
                timeJumpObserver = NotificationCenter.default.addObserver(
                    forName: AVPlayerItem.timeJumpedNotification,
                    object: currentItem,
                    queue: .main
                ) { [weak self] _ in
                    Task { @MainActor [weak self] in
                        guard let self else { return }
                        self.lastHLGEnqueuedTime = .invalid
                        self.frameFreshnessWatchdog.reset()
                        self.needsRedraw = true
                        if self.currentDecision.usesSampleBufferDisplay {
                            self.displayLayer.sampleBufferRenderer.flush()
                        }
                    }
                }
                itemMetadataTask = Task { [weak self, weak currentItem] in
                    let isProtected = (try? await asset.load(.hasProtectedContent)) ?? false
                    let legibleGroup = try? await asset.loadMediaSelectionGroup(for: .legible)
                    let isAssetHDR = await Self.assetContainsHDR(asset)
                    let nominalFPS = await Self.assetNominalFPS(asset)
                    guard !Task.isCancelled else { return }
                    await MainActor.run {
                        guard let self, let currentItem, self.attachedItem === currentItem else { return }
                        self.detectedProtectedContent = isProtected
                        self.cachedLegibleGroup = legibleGroup
                        if isAssetHDR { self.detectedHDR = true }
                        if let nominalFPS, nominalFPS > 10 { self.nominalSourceFPS = nominalFPS }
                        _ = self.evaluateDecision()
                    }
                }
            }
        }

        guard let currentItem else {
            videoOutput = nil
            return
        }
        if store.hasAnyRequestedEnhancement {
            if videoOutput == nil || !currentItem.outputs.contains(where: { $0 === videoOutput }) {
                videoOutput = VideoEnhancementOutputRegistry.ensureVideoOutput(on: currentItem)
            }
            if let timebase = currentItem.timebase, displayLayer.controlTimebase !== timebase {
                displayLayer.controlTimebase = timebase
            }
        } else if videoOutput == nil {
            videoOutput = currentItem.outputs.compactMap { $0 as? AVPlayerItemVideoOutput }.first
        }
    }

    private static func nearestDisplayRate(sourceFPS: Double) -> Double {
        let rates: [Double] = [24000.0 / 1001.0, 24.0, 25.0, 30000.0 / 1001.0, 30.0, 50.0, 60000.0 / 1001.0, 60.0]
        return rates.min { abs($0 - sourceFPS) < abs($1 - sourceFPS) } ?? 60.0
    }

    private static func assetNominalFPS(_ asset: AVAsset) async -> Double? {
        guard let track = try? await asset.loadTracks(withMediaType: .video).first,
              let rate = try? await track.load(.nominalFrameRate),
              rate > 0
        else { return nil }
        return Double(rate)
    }

    private static func assetContainsHDR(_ asset: AVAsset) async -> Bool {
        if let tracks = try? await asset.loadTracks(withMediaCharacteristic: .containsHDRVideo),
           !tracks.isEmpty {
            return true
        }
        if let videoTracks = try? await asset.loadTracks(withMediaType: .video) {
            for track in videoTracks {
                if let formats = try? await track.load(.formatDescriptions) {
                    for format in formats {
                        let transfer = CMFormatDescriptionGetExtension(
                            format,
                            extensionKey: kCMFormatDescriptionExtension_TransferFunction
                        ) as? String
                        if transfer == kCMFormatDescriptionTransferFunction_SMPTE_ST_2084_PQ as String
                            || transfer == kCMFormatDescriptionTransferFunction_ITU_R_2100_HLG as String {
                            return true
                        }
                    }
                }
            }
        }
        return false
    }

    private static func hasActiveLegibleSubtitle(
        on item: AVPlayerItem?,
        cachedGroup: AVMediaSelectionGroup?
    ) -> Bool {
        guard let item, let group = cachedGroup else { return false }
        guard let selected = item.currentMediaSelection.selectedMediaOption(in: group) else {
            return false
        }
        return !selected.hasMediaCharacteristic(.containsOnlyForcedSubtitles)
    }
}
