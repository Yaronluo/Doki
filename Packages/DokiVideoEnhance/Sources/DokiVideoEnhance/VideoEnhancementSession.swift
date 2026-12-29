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

/// Bridges `AVPlayerItemLegibleOutput` text cues onto the main actor so internal soft subtitles
/// render cleanly above the Metal layer without bypassing video enhancement.
private final class LegibleSubtitleDelegateProxy: NSObject, AVPlayerItemLegibleOutputPushDelegate, @unchecked Sendable {
    let onSubtitleText: @Sendable (String?) -> Void

    init(onSubtitleText: @escaping @Sendable (String?) -> Void) {
        self.onSubtitleText = onSubtitleText
    }

    func legibleOutput(
        _ output: AVPlayerItemLegibleOutput,
        didOutputAttributedStrings strings: [NSAttributedString],
        nativeSampleBuffers nativeSamples: [Any],
        forItemTime itemTime: CMTime
    ) {
        let joined = strings
            .map { $0.string.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
        onSubtitleText(joined.isEmpty ? nil : joined)
    }

    func outputSequenceWasFlushed(_ output: AVPlayerItemOutput) {
        onSubtitleText(nil)
    }
}

/// Manages an on-demand low-power sidecar video enhancement session on top of an existing `AVPlayer`:
/// - Unified `CAMetalLayer` path on iOS, macOS, and tvOS SDR (10-bit Display P3 `.bgr10a2Unorm` & 16F native EDR `.rgba16Float`).
/// - Async single-pass `AVSampleBufferDisplayLayer` 10-bit BT.2020 HLG + Dolby Vision 8.4 dynamic metadata path on tvOS.
/// - `AVPlayerItemLegibleOutput` decoupling so embedded soft subtitles render above Metal without disabling enhancement.
/// - Zero GPU work and zero redundant `AVPlayerLayer` compositing when active or bypassed.
@MainActor
public final class VideoEnhancementSession {
    public let store: VideoEnhancementStore
    public let platform: VideoEnhancementPlatform

    /// Owned sample-buffer display layer used on tvOS when HDMI 10-bit HLG / Dolby Vision 8.4 HDR is active.
    public let displayLayer: AVSampleBufferDisplayLayer = {
        let layer = AVSampleBufferDisplayLayer()
        layer.preventsDisplaySleepDuringVideoPlayback = true
        return layer
    }()

    private let enhancer: MetalVideoEnhancer?
    private weak var player: AVPlayer?
    private weak var metalLayer: CAMetalLayer?
    private weak var attachedItem: AVPlayerItem?
    private weak var videoOutput: AVPlayerItemVideoOutput?
    private var legibleOutput: AVPlayerItemLegibleOutput?
    private var legibleDelegate: LegibleSubtitleDelegateProxy?

    private var lastPixelBuffer: CVPixelBuffer?
    private var lastRenderedItemTime: CMTime = .invalid
    private var lastHLGEnqueuedTime: CMTime = .invalid
    private var needsRedraw: Bool = false
    private var hasPresentedActiveFrame: Bool = false
    private var detectedDynamicRange: VideoDynamicRangeFormat = .sdr8Bit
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
    private var lastFrameStats: MetalVideoEnhancer.RenderFrameStats?
    private var lastDVMetadataAttached: Bool = false
    nonisolated(unsafe) private var timeJumpObserver: (any NSObjectProtocol)?

    // tvOS HLG/DV8.4 display criteria state
    private var lastDisplayCriteriaKey: String?
    private var activeFormatDescription: CMFormatDescription?
    private var nominalSourceFPS: Double = 24.0

    /// Active embedded soft-subtitle cue captured via `AVPlayerItemLegibleOutput` while Metal owns video rendering.
    public private(set) var activeSoftSubtitleText: String? {
        didSet {
            if activeSoftSubtitleText != oldValue {
                onSoftSubtitleChanged?(activeSoftSubtitleText)
            }
        }
    }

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
    public var currentEDRHeadroom: Float = 1.0 {
        didSet {
            if abs(currentEDRHeadroom - oldValue) > 0.05 && currentDecision.usesEDRMetalLayer {
                needsRedraw = true
            }
        }
    }
    public var videoOutputLeadSeconds: Double = 0.0

    /// Callbacks for host player views.
    public var onThermalOrBypassNotice: ((String) -> Void)?
    public var onDisplayCriteriaChanged: (() -> Void)?
    public var onVideoFrameStalled: (() -> Void)?
    public var onSoftSubtitleChanged: ((String?) -> Void)?

    public private(set) var currentDecision: VideoEnhancementRuntimeDecision = .disabled

    public var isFallbackBypassedForFrameStall: Bool {
        frameFreshnessWatchdog.isFallbackBypassed
    }

    public var isSourceHDR: Bool { detectedDynamicRange.isHDR }
    public var sourceDynamicRangeFormat: VideoDynamicRangeFormat { detectedDynamicRange }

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
        removeLegibleOutputIfAttached()
        activeSoftSubtitleText = nil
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
        detectedDynamicRange = .sdr8Bit
        activeFormatDescription = nil
        nominalSourceFPS = 24.0
        lastDisplayCriteriaKey = nil
        watchdog.reset()
        frameFreshnessWatchdog.reset()
        smoothedGPUMs = nil
        publishedGPUMs = nil
        lastGPUMsPublishTime = 0
        lastFrameStats = nil
        lastDVMetadataAttached = false
        enhancer?.releasePools()
        currentDecision = .disabled
        publishRuntimeDecisionAsync(.disabled)
        publishTelemetry()
    }

    public func requestRedraw() {
        needsRedraw = true
        evaluateDecision()
    }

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
        enhancer?.markTemporalDiscontinuity()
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
        enhancer?.markTemporalDiscontinuity()
        needsRedraw = true
        evaluateDecision()
    }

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
        let softDecoupled = (onSoftSubtitleChanged != nil)

        let decision = VideoEnhancementPolicy.evaluate(.init(
            configuration: store.configuration,
            platform: platform,
            preferredModelTier: enhancer?.preferredModelTier ?? .fastS,
            sourceSize: sourceSize,
            drawableSize: drawableSize,
            isHDR: detectedDynamicRange.isHDR,
            isPictureInPicture: isPictureInPicture,
            isAirPlay: isAirPlayActive,
            isFloatingMiniPlayer: isFloatingMiniPlayer,
            hasSoftSubtitles: hasSoftSubs,
            softSubtitlesDecoupled: softDecoupled,
            isLowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled,
            thermalState: ProcessInfo.processInfo.thermalState,
            budgetDowngradeSteps: watchdog.downgradeSteps,
            lastGPUMilliseconds: publishedGPUMs,
            isProtectedContent: isProtected,
            isMetalAvailable: enhancer != nil,
            isHDRDisplaySupported: isHDRDisplaySupported,
            isAppleLowLatencySRAvailable: AppleLowLatencySREngine.isSupportedOnCurrentDevice,
            isMetalFXSpatialAvailable: enhancer?.isMetalFXSupported ?? false,
            isTemporalNoiseFilterAvailable: TemporalNoiseFilterEngine.isSupportedOnCurrentDevice,
            isDolbyVisionMetadataAvailable: DolbyVisionMetadataEngine.isAvailable,
            allowNativeHDREnhancement: true
        ))

        // Sync AVPlayerItemLegibleOutput only when soft subtitles are active alongside Metal enhancement.
        if decision.isRenderingMetal && hasSoftSubs && softDecoupled, let item {
            ensureLegibleOutput(on: item)
        } else {
            removeLegibleOutputIfAttached()
            if activeSoftSubtitleText != nil { activeSoftSubtitleText = nil }
        }

        if let metalLayer, decision.usesEDRMetalLayer != metalLayerConfiguredForEDR {
            configureMetalLayerColorSurface(metalLayer, edr: decision.usesEDRMetalLayer)
            needsRedraw = true
        }

        let stalledFallback = frameFreshnessWatchdog.isFallbackBypassed
        let useSampleLayer = isViewVisible && !stalledFallback && decision.usesSampleBufferDisplay && hasPresentedActiveFrame
        let useMetalLayer = isViewVisible && !stalledFallback && decision.isRenderingMetal && !decision.usesSampleBufferDisplay && hasPresentedActiveFrame && lastPixelBuffer != nil
        let isCovering = useSampleLayer || useMetalLayer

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
                || currentDecision.effectiveEngine != decision.effectiveEngine
                || currentDecision.modelTier != decision.modelTier
                || currentDecision.effectiveDebandStrength != decision.effectiveDebandStrength
                || currentDecision.effectiveColorStyle != decision.effectiveColorStyle
                || currentDecision.effectiveSDRToHDR != decision.effectiveSDRToHDR
                || currentDecision.effectiveHDRStrength != decision.effectiveHDRStrength
                || currentDecision.effectiveAntiRinging != decision.effectiveAntiRinging
                || currentDecision.effectiveChromaMode != decision.effectiveChromaMode
                || currentDecision.effectiveAutoCropLetterbox != decision.effectiveAutoCropLetterbox
                || currentDecision.effectiveFineTune != decision.effectiveFineTune
                || currentDecision.nativeHDRHandling != decision.nativeHDRHandling
                || currentDecision.bypassReason != decision.bypassReason
            currentDecision = decision
            publishRuntimeDecisionAsync(decision)
            publishTelemetry()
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

    public func tickDisplayLink() {
        let wantsAny = store.hasAnyRequestedEnhancement
            || (detectedDynamicRange.isHDR && !isHDRDisplaySupported && store.hdrToneMappingForSDRDisplay)
        guard isViewVisible, wantsAny else {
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

        let isPlaying = (player?.rate ?? 0) > 0.001
        if !isPlaying && !needsRedraw && lastPixelBuffer != nil {
            return
        }

        let lookahead = currentDecision.usesSampleBufferDisplay ? 0.04 : 0.0
        let itemTime = output.itemTime(forHostTime: now + lookahead + max(0, videoOutputLeadSeconds))
        var grabbedNewFrame = false
        let currentItemSeconds = player?.currentItem?.currentTime().seconds ?? .nan

        func acceptDecodedBuffer(_ buffer: CVPixelBuffer, displayTime: CMTime, fallbackTime: CMTime) {
            let pbFormat = HDRFormatInspector.inspect(pixelBuffer: buffer)
            let sizeChanged = lastPixelBuffer.map {
                CVPixelBufferGetWidth($0) != CVPixelBufferGetWidth(buffer)
                    || CVPixelBufferGetHeight($0) != CVPixelBufferGetHeight(buffer)
            } ?? true
            // Preserve richer format-description Dolby Vision profile if already detected on the asset track.
            let hdrChanged: Bool
            if case .dolbyVision = detectedDynamicRange {
                hdrChanged = false
            } else if pbFormat != detectedDynamicRange {
                detectedDynamicRange = pbFormat
                hdrChanged = true
            } else {
                hdrChanged = false
            }
            lastPixelBuffer = buffer
            let resolvedTime = displayTime.isValid ? displayTime : fallbackTime
            lastRenderedItemTime = resolvedTime
            let freshnessSeconds = currentItemSeconds.isFinite ? currentItemSeconds : resolvedTime.seconds
            frameFreshnessWatchdog.recordFrameDelivered(mediaTime: freshnessSeconds)
            grabbedNewFrame = true
            if hdrChanged || sizeChanged {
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
                engine: decision.effectiveEngine,
                modelTier: decision.modelTier,
                debandStrength: decision.effectiveDebandStrength,
                colorStyle: decision.effectiveColorStyle,
                hdrStrength: decision.effectiveHDRStrength,
                antiRingingEnabled: decision.effectiveAntiRinging,
                chromaMode: decision.effectiveChromaMode,
                fineTune: decision.effectiveFineTune,
                attachDolbyVisionMetadata: decision.effectiveDolbyVisionMetadata,
                nominalFPS: Float(nominalSourceFPS),
                splitPosition: split,
                showOriginal: showOriginal
            ) { [weak self] hlgBuffer, gpuMs, dvAttached in
                nonisolated(unsafe) let packedBuffer = hlgBuffer
                Task { @MainActor [weak self] in
                    guard let self,
                          self.isActiveSession,
                          self.isViewVisible,
                          self.currentDecision.usesSampleBufferDisplay,
                          let packedBuffer
                    else { return }
                    self.lastDVMetadataAttached = dvAttached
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

        // Unified CAMetalLayer path (iOS/macOS SDR 10-bit P3 + native EDR HDR + native HDR dynamic TM; tvOS 10-bit P3 SDR).
        guard let metalLayer else { return }
        let decision = currentDecision
        let enqueued = enhancer.enqueueRender(
            pixelBuffer: pixelBuffer,
            to: metalLayer,
            gravity: videoGravity,
            preset: decision.effectivePreset,
            engine: decision.effectiveEngine,
            modelTier: decision.modelTier,
            debandStrength: decision.effectiveDebandStrength,
            colorStyle: decision.effectiveColorStyle,
            sdrToHDR: decision.effectiveSDRToHDR,
            hdrStrength: decision.effectiveHDRStrength,
            edrHeadroom: currentEDRHeadroom,
            antiRingingEnabled: decision.effectiveAntiRinging,
            chromaMode: decision.effectiveChromaMode,
            autoCropLetterbox: decision.effectiveAutoCropLetterbox,
            fineTune: decision.effectiveFineTune,
            temporalDenoiseEnabled: decision.effectiveTemporalDenoise,
            nativeHDRHandling: decision.nativeHDRHandling,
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
            onFrameStats: { [weak self] stats in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.lastFrameStats = stats
                    self.recordGPUMilliseconds(stats.gpuMilliseconds)
                }
            }
        )
        if !enqueued {
            needsRedraw = true
        }
    }

    public func captureEnhancedCGImageAsync() async -> CGImage? {
        guard currentDecision.isRenderingMetal, let enhancer else { return nil }
        let pb = lastPixelBuffer ?? displayLayer.sampleBufferRenderer.displayedPixelBuffer()
        guard let pixelBuffer = pb else { return nil }
        let split: Float? = store.compareSplitEnabled ? Float(min(max(store.splitPosition, 0.02), 0.98)) : nil
        let decision = currentDecision
        let showOriginal = store.isHoldingOriginal
        return await withCheckedContinuation { continuation in
            enhancer.processToCGImage(
                pixelBuffer: pixelBuffer,
                preset: decision.effectivePreset,
                modelTier: decision.modelTier,
                debandStrength: decision.effectiveDebandStrength,
                colorStyle: decision.effectiveColorStyle,
                sdrToHDR: decision.effectiveSDRToHDR,
                hdrStrength: decision.effectiveHDRStrength,
                antiRingingEnabled: decision.effectiveAntiRinging,
                chromaMode: decision.effectiveChromaMode,
                fineTune: decision.effectiveFineTune,
                nativeHDRHandling: decision.nativeHDRHandling,
                splitPosition: split,
                showOriginal: showOriginal
            ) { image in
                continuation.resume(returning: image)
            }
        }
    }

    public func captureEnhancedCGImage() -> CGImage? {
        guard currentDecision.isRenderingMetal, let enhancer else { return nil }
        let pb = lastPixelBuffer ?? displayLayer.sampleBufferRenderer.displayedPixelBuffer()
        guard let pixelBuffer = pb else { return nil }
        let split: Float? = store.compareSplitEnabled ? Float(min(max(store.splitPosition, 0.02), 0.98)) : nil
        let decision = currentDecision
        return enhancer.processToCGImage(
            pixelBuffer: pixelBuffer,
            preset: decision.effectivePreset,
            modelTier: decision.modelTier,
            debandStrength: decision.effectiveDebandStrength,
            colorStyle: decision.effectiveColorStyle,
            sdrToHDR: decision.effectiveSDRToHDR,
            hdrStrength: decision.effectiveHDRStrength,
            antiRingingEnabled: decision.effectiveAntiRinging,
            chromaMode: decision.effectiveChromaMode,
            fineTune: decision.effectiveFineTune,
            nativeHDRHandling: decision.nativeHDRHandling,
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
        // tvOS v3 upgrade: 10-bit Display P3 SDR swapchain preserves 10-bit anime & debanding gradients!
        layer.pixelFormat = .bgr10a2Unorm
        layer.colorspace = CGColorSpace(name: CGColorSpace.displayP3)
        #endif
    }

    private func ensureLegibleOutput(on item: AVPlayerItem) {
        if let existing = legibleOutput, item.outputs.contains(where: { $0 === existing }) {
            return
        }
        removeLegibleOutputIfAttached()
        let output = AVPlayerItemLegibleOutput(mediaSubtypesForNativeRepresentation: [])
        output.suppressesPlayerRendering = true
        let proxy = LegibleSubtitleDelegateProxy { [weak self] text in
            Task { @MainActor [weak self] in
                self?.activeSoftSubtitleText = text
            }
        }
        output.setDelegate(proxy, queue: .main)
        item.add(output)
        legibleOutput = output
        legibleDelegate = proxy
    }

    private func removeLegibleOutputIfAttached() {
        if let output = legibleOutput, let item = attachedItem {
            output.suppressesPlayerRendering = false
            if item.outputs.contains(where: { $0 === output }) {
                item.remove(output)
            }
        }
        legibleOutput = nil
        legibleDelegate = nil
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

    private func publishTelemetry() {
        var t = VideoEnhancementTelemetry()
        t.sourceFormat = detectedDynamicRange
        if let pb = lastPixelBuffer {
            t.sourceSize = CGSize(width: CVPixelBufferGetWidth(pb), height: CVPixelBufferGetHeight(pb))
        } else if let sz = player?.currentItem?.presentationSize, sz.width > 0 {
            t.sourceSize = sz
        }
        t.drawableSize = metalLayer?.drawableSize ?? .zero
        t.gpuMilliseconds = publishedGPUMs
        t.edrHeadroom = currentEDRHeadroom
        t.isPrecompiledLibrary = enhancer?.isPrecompiledLibrary ?? false

        if currentDecision.isActive {
            t.activeEngineName = lastFrameStats?.activeEngineLabel ?? currentDecision.effectiveEngine.compactTitle
            if currentDecision.usesSampleBufferDisplay {
                t.outputPipelineName = lastDVMetadataAttached ? "10-bit BT.2020 HLG + DV 8.4" : "10-bit BT.2020 HLG"
            } else if currentDecision.usesEDRMetalLayer {
                t.outputPipelineName = "16F Extended Display P3 (EDR)"
            } else if currentDecision.nativeHDRHandling == .dynamicToneMapToSDR {
                t.outputPipelineName = "BT.2390 动态映射 · 10-bit P3"
            } else {
                t.outputPipelineName = "10-bit Display P3"
            }
            t.detectedPeakNits = lastFrameStats?.detectedPeakNits ?? 203.0
            t.isTemporalDenoiseActive = lastFrameStats?.temporalDenoiseUsed ?? false
            t.isDolbyVisionMetadataActive = lastDVMetadataAttached
            t.activeCropY = lastFrameStats?.cropY ?? 0
            t.activeCropX = lastFrameStats?.cropX ?? 0
        } else {
            t.activeEngineName = "原生直出"
            t.outputPipelineName = "AVPlayer 硬件直通"
        }

        if store.telemetry != t {
            let target = store
            DispatchQueue.main.async {
                target.telemetry = t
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
            || (now - lastGPUMsPublishTime >= 2.0 && abs(quantized - (publishedGPUMs ?? -999)) >= 0.4)
        if shouldPublishTelemetry {
            publishedGPUMs = quantized
            lastGPUMsPublishTime = now
            publishTelemetry()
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
            removeLegibleOutputIfAttached()
            activeSoftSubtitleText = nil
            videoOutput?.suppressesPlayerRendering = false
            attachedItem = currentItem
            lastPixelBuffer = nil
            lastRenderedItemTime = .invalid
            lastHLGEnqueuedTime = .invalid
            hasPresentedActiveFrame = false
            frameFreshnessWatchdog.reset()
            enhancer?.markTemporalDiscontinuity()
            detectedDynamicRange = .sdr8Bit
            detectedProtectedContent = false
            cachedLegibleGroup = nil
            activeFormatDescription = nil
            nominalSourceFPS = 24.0
            lastDVMetadataAttached = false
            lastFrameStats = nil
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
                        self.enhancer?.markTemporalDiscontinuity()
                        self.needsRedraw = true
                        if self.currentDecision.usesSampleBufferDisplay {
                            self.displayLayer.sampleBufferRenderer.flush()
                        }
                    }
                }
                itemMetadataTask = Task { [weak self, weak currentItem] in
                    let isProtected = (try? await asset.load(.hasProtectedContent)) ?? false
                    let legibleGroup = try? await asset.loadMediaSelectionGroup(for: .legible)
                    let dynamicRange = await Self.assetDynamicRange(asset)
                    let nominalFPS = await Self.assetNominalFPS(asset)
                    guard !Task.isCancelled else { return }
                    await MainActor.run {
                        guard let self, let currentItem, self.attachedItem === currentItem else { return }
                        self.detectedProtectedContent = isProtected
                        self.cachedLegibleGroup = legibleGroup
                        self.detectedDynamicRange = dynamicRange
                        if let nominalFPS, nominalFPS > 10 { self.nominalSourceFPS = nominalFPS }
                        _ = self.evaluateDecision()
                        self.publishTelemetry()
                    }
                }
            }
        }

        guard let currentItem else {
            videoOutput = nil
            return
        }
        let needsVideoOutput = store.hasAnyRequestedEnhancement
            || (detectedDynamicRange.isHDR && !isHDRDisplaySupported && store.hdrToneMappingForSDRDisplay)
        if needsVideoOutput {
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

    private static func assetDynamicRange(_ asset: AVAsset) async -> VideoDynamicRangeFormat {
        if let videoTracks = try? await asset.loadTracks(withMediaType: .video) {
            for track in videoTracks {
                if let formats = try? await track.load(.formatDescriptions) {
                    for format in formats {
                        let inspected = HDRFormatInspector.inspect(formatDescription: format)
                        if inspected != .sdr8Bit {
                            return inspected
                        }
                    }
                }
            }
        }
        if let tracks = try? await asset.loadTracks(withMediaCharacteristic: .containsHDRVideo),
           !tracks.isEmpty {
            return .hdr10
        }
        return .sdr8Bit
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
