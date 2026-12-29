import AVFoundation
import QuartzCore
import SwiftUI
import DokiVideoEnhance

@MainActor
private final class DisplayLinkProxy: NSObject {
    weak var owner: AnyObject?
    let onTick: @MainActor () -> Void

    init(owner: AnyObject, onTick: @escaping @MainActor () -> Void) {
        self.owner = owner
        self.onTick = onTick
    }

    @objc func step(_ link: CADisplayLink) {
        guard owner != nil else {
            link.invalidate()
            return
        }
        onTick()
    }
}

#if os(macOS)
import AppKit

/// Sidecar `CAMetalLayer` overlay hosted directly above `AVPlayerView` (and below danmaku).
/// Remains hidden with display link paused whenever enhancement is off or bypassed.
struct MacMetalVideoOverlay: NSViewRepresentable {
    let player: AVPlayer
    let session: VideoEnhancementSession
    let videoGravity: AVLayerVideoGravity
    let isFloatingMiniPlayer: Bool
    let isVisible: Bool
    let preset: VideoEnhancementPreset
    var debandStrength: DebandStrength = .off
    var colorStyle: VideoColorStyle = .natural
    var sdrToHDR: Bool = false
    var hdrStrength: HDRStrength = .medium
    var hdrDynamicMetadataEnabled: Bool = true
    var hdrToneMappingForSDRDisplay: Bool = true
    var antiRingingEnabled: Bool = true
    var chromaMode: ChromaUpscaleMode = .highCovariance
    var autoCropLetterbox: Bool = false
    var fineTune: VideoColorFineTune = .neutral
    var videoOutputLeadSeconds: Double = 0
    let compareSplitEnabled: Bool
    let splitPosition: Double
    let isHoldingOriginal: Bool
    let onNotice: (String) -> Void
    var onVideoFrameStalled: (() -> Void)? = nil
    var onSoftSubtitleChanged: ((String?) -> Void)? = nil

    func makeNSView(context: Context) -> MetalHostNSView {
        let view = MetalHostNSView(session: session)
        view.attach(player: player)
        return view
    }

    func updateNSView(_ nsView: MetalHostNSView, context: Context) {
        session.onThermalOrBypassNotice = onNotice
        session.onVideoFrameStalled = onVideoFrameStalled
        session.onSoftSubtitleChanged = onSoftSubtitleChanged
        session.videoGravity = videoGravity
        session.isFloatingMiniPlayer = isFloatingMiniPlayer
        session.isViewVisible = isVisible
        session.videoOutputLeadSeconds = videoOutputLeadSeconds
        nsView.attach(player: player)
        nsView.syncEnhancementState(
            preset: preset,
            debandStrength: debandStrength,
            colorStyle: colorStyle,
            sdrToHDR: sdrToHDR,
            hdrStrength: hdrStrength,
            hdrDynamicMetadataEnabled: hdrDynamicMetadataEnabled,
            hdrToneMappingForSDRDisplay: hdrToneMappingForSDRDisplay,
            antiRingingEnabled: antiRingingEnabled,
            chromaMode: chromaMode,
            autoCropLetterbox: autoCropLetterbox,
            fineTune: fineTune,
            compareSplitEnabled: compareSplitEnabled,
            splitPosition: splitPosition,
            isHoldingOriginal: isHoldingOriginal,
            isVisible: isVisible
        )
    }

    static func dismantleNSView(_ nsView: MetalHostNSView, coordinator: ()) {
        nsView.tearDown()
    }

    @MainActor
    final class MetalHostNSView: NSView {
        let session: VideoEnhancementSession
        private let containerLayer = CALayer()
        private let metalLayer = CAMetalLayer()
        nonisolated(unsafe) private var displayLink: CADisplayLink?
        private var displayLinkProxy: DisplayLinkProxy?
        private weak var attachedPlayer: AVPlayer?
        private var lastPreset: VideoEnhancementPreset = .off
        private var lastDebandStrength: DebandStrength = .off
        private var lastColorStyle: VideoColorStyle = .natural
        private var lastSDRToHDR = false
        private var lastHDRStrength: HDRStrength = .medium
        private var lastHDRDynamicMeta = true
        private var lastHDRToneMapSDR = true
        private var lastAntiRinging = true
        private var lastChromaMode: ChromaUpscaleMode = .highCovariance
        private var lastAutoCrop = false
        private var lastFineTune: VideoColorFineTune = .neutral
        private var lastSplitEnabled = false
        private var lastSplitPosition = 0.5
        private var lastHoldingOriginal = false
        private var lastAutoThermalProtection = true
        nonisolated(unsafe) private var occlusionObserver: (any NSObjectProtocol)?
        nonisolated(unsafe) private var windowObservers: [any NSObjectProtocol] = []

        init(session: VideoEnhancementSession) {
            self.session = session
            super.init(frame: .zero)
            layer = containerLayer
            wantsLayer = true
            layerContentsRedrawPolicy = .never
            containerLayer.backgroundColor = nil
            containerLayer.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
            metalLayer.isHidden = true
            metalLayer.allowsNextDrawableTimeout = true
            metalLayer.contentsScale = NSScreen.main?.backingScaleFactor ?? 2.0
            containerLayer.addSublayer(metalLayer)
            // Keep `displayLayer` as a sibling of `metalLayer`, never a sublayer —
            // `VideoEnhancementSession` hides `metalLayer` whenever `displayLayer` takes over
            // for HLG HDR or smart frame interpolation.
            if session.displayLayer.superlayer !== containerLayer {
                containerLayer.addSublayer(session.displayLayer)
            }
            metalLayer.frame = bounds
            session.displayLayer.frame = bounds
            occlusionObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.didChangeOcclusionStateNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self, let window = self.window else { return }
                    if window.occlusionState.contains(.visible) {
                        if self.session.store.hasAnyRequestedEnhancement && self.session.isViewVisible {
                            self.startDisplayLinkIfNeeded()
                        }
                    } else {
                        self.stopDisplayLink()
                    }
                }
            }
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError() }

        override func hitTest(_ point: NSPoint) -> NSView? {
            // Never intercept pointer clicks or drags meant for the player stage.
            nil
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            for observer in windowObservers {
                NotificationCenter.default.removeObserver(observer)
            }
            windowObservers.removeAll()
            guard let window else {
                stopDisplayLink()
                return
            }
            let center = NotificationCenter.default
            for name in [
                NSWindow.didResizeNotification,
                NSWindow.didEnterFullScreenNotification,
                NSWindow.didExitFullScreenNotification,
                NSWindow.didChangeBackingPropertiesNotification
            ] {
                windowObservers.append(center.addObserver(
                    forName: name,
                    object: window,
                    queue: .main
                ) { [weak self] _ in
                    Task { @MainActor [weak self] in
                        self?.handleWindowGeometryChange()
                    }
                })
            }
            updateDrawableMetrics()
            if session.store.hasAnyRequestedEnhancement {
                startDisplayLinkIfNeeded()
            }
        }

        private func handleWindowGeometryChange() {
            // SwiftUI/AppKit can finish a full-screen transition without
            // invoking this NSView's `layout` again. Re-apply the sidecar
            // layer frames and the sample layer's gravity from the settled
            // window geometry so the video does not stay stretched.
            needsLayout = true
            layoutSubtreeIfNeeded()
            updateDrawableMetrics()
            session.displayLayer.videoGravity = session.videoGravity
            session.displayLayer.setNeedsLayout()
            if session.store.hasAnyRequestedEnhancement {
                session.requestRedraw()
            }
        }

        override func layout() {
            super.layout()
            updateDrawableMetrics()
            if session.store.hasAnyRequestedEnhancement {
                // Never call `tickDisplayLink()` / `nextDrawable()` synchronously inside
                // `NSView.layout()`; mark dirty and let the next display link tick render
                // asynchronously on `MetalVideoEnhancer.renderQueue`.
                session.requestRedraw()
            }
        }

        override func viewDidChangeBackingProperties() {
            super.viewDidChangeBackingProperties()
            updateDrawableMetrics()
            if session.store.hasAnyRequestedEnhancement {
                session.requestRedraw()
            }
        }

        func attach(player: AVPlayer) {
            if attachedPlayer !== player {
                attachedPlayer = player
                session.attach(player: player, metalLayer: metalLayer)
            }
        }

        func syncEnhancementState(
            preset: VideoEnhancementPreset,
            debandStrength: DebandStrength,
            colorStyle: VideoColorStyle,
            sdrToHDR: Bool,
            hdrStrength: HDRStrength,
            hdrDynamicMetadataEnabled: Bool,
            hdrToneMappingForSDRDisplay: Bool,
            antiRingingEnabled: Bool,
            chromaMode: ChromaUpscaleMode,
            autoCropLetterbox: Bool,
            fineTune: VideoColorFineTune,
            compareSplitEnabled: Bool,
            splitPosition: Double,
            isHoldingOriginal: Bool,
            isVisible: Bool
        ) {
            let presetChanged = (preset != lastPreset)
            let thermalGuardChanged = (session.store.autoThermalProtection != lastAutoThermalProtection)
            let anyModeChanged = presetChanged
                || debandStrength != lastDebandStrength
                || colorStyle != lastColorStyle
                || sdrToHDR != lastSDRToHDR
                || hdrStrength != lastHDRStrength
                || hdrDynamicMetadataEnabled != lastHDRDynamicMeta
                || hdrToneMappingForSDRDisplay != lastHDRToneMapSDR
                || antiRingingEnabled != lastAntiRinging
                || chromaMode != lastChromaMode
                || autoCropLetterbox != lastAutoCrop
            let paramsChanged = anyModeChanged
                || thermalGuardChanged
                || fineTune != lastFineTune
                || compareSplitEnabled != lastSplitEnabled
                || abs(splitPosition - lastSplitPosition) > 0.0005
                || isHoldingOriginal != lastHoldingOriginal

            lastPreset = preset
            lastDebandStrength = debandStrength
            lastColorStyle = colorStyle
            lastSDRToHDR = sdrToHDR
            lastHDRStrength = hdrStrength
            lastHDRDynamicMeta = hdrDynamicMetadataEnabled
            lastHDRToneMapSDR = hdrToneMappingForSDRDisplay
            lastAntiRinging = antiRingingEnabled
            lastChromaMode = chromaMode
            lastAutoCrop = autoCropLetterbox
            lastFineTune = fineTune
            lastSplitEnabled = compareSplitEnabled
            lastSplitPosition = splitPosition
            lastHoldingOriginal = isHoldingOriginal
            lastAutoThermalProtection = session.store.autoThermalProtection

            updateDrawableMetrics()

            let decision = session.evaluateDecision()
            let anyRequested = session.store.hasAnyRequestedEnhancement || decision.nativeHDRHandling == .dynamicToneMapToSDR
            if !anyRequested || !isVisible {
                stopDisplayLink()
                return
            }

            if anyModeChanged || thermalGuardChanged {
                session.resetWatchdogForNewPreset()
            } else if paramsChanged {
                session.requestRedraw()
            }

            startDisplayLinkIfNeeded()
            if paramsChanged {
                session.requestRedraw()
            }
        }

        func tearDown() {
            stopDisplayLink()
            session.detach()
            attachedPlayer = nil
        }

        private func updateDrawableMetrics() {
            let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0
            metalLayer.contentsScale = scale
            let target = CGSize(
                width: max(0, (bounds.width * scale).rounded()),
                height: max(0, (bounds.height * scale).rounded())
            )
            if metalLayer.drawableSize != target {
                metalLayer.drawableSize = target
            }
            if metalLayer.frame != bounds || session.displayLayer.frame != bounds {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                metalLayer.frame = bounds
                session.displayLayer.frame = bounds
                CATransaction.commit()
            }
            if session.displayLayer.videoGravity != session.videoGravity {
                session.displayLayer.videoGravity = session.videoGravity
            }
            let potentialEDR = Double(window?.screen?.maximumPotentialExtendedDynamicRangeColorComponentValue ?? 1.0)
            let currentEDR = Float(window?.screen?.maximumExtendedDynamicRangeColorComponentValue ?? 1.0)
            session.currentEDRHeadroom = currentEDR
            session.isHDRDisplaySupported = potentialEDR >= VideoEnhancementPolicy.minimumEDRHeadroomForHDR
        }

        private func startDisplayLinkIfNeeded() {
            guard let window, window.occlusionState.contains(.visible) else { return }
            let targetRange = session.recommendedFrameRateRange
            if let displayLink {
                displayLink.preferredFrameRateRange = targetRange
                displayLink.isPaused = false
                return
            }
            let proxy = DisplayLinkProxy(owner: self) { [weak self] in
                self?.session.tickDisplayLink()
            }
            let link = self.displayLink(target: proxy, selector: #selector(DisplayLinkProxy.step(_:)))
            link.preferredFrameRateRange = targetRange
            link.add(to: .main, forMode: .common)
            displayLinkProxy = proxy
            displayLink = link
        }

        private func stopDisplayLink() {
            displayLink?.invalidate()
            displayLink = nil
            displayLinkProxy = nil
        }

        deinit {
            if let occlusionObserver {
                NotificationCenter.default.removeObserver(occlusionObserver)
            }
            for observer in windowObservers {
                NotificationCenter.default.removeObserver(observer)
            }
            displayLink?.invalidate()
        }
    }
}

#elseif os(iOS)
import UIKit

/// Sidecar `CAMetalLayer` overlay hosted above `IOSPlayerLayerView` and below danmaku.
/// Automatically hides and pauses its `CADisplayLink` during PiP, AirPlay, Low Power Mode, or when off.
struct IOSMetalVideoOverlay: UIViewRepresentable {
    let player: AVPlayer
    let session: VideoEnhancementSession
    let videoGravity: AVLayerVideoGravity
    let isPictureInPicture: Bool
    let isVisible: Bool
    let preset: VideoEnhancementPreset
    var debandStrength: DebandStrength = .off
    var colorStyle: VideoColorStyle = .natural
    var sdrToHDR: Bool = false
    var hdrStrength: HDRStrength = .medium
    var hdrDynamicMetadataEnabled: Bool = true
    var hdrToneMappingForSDRDisplay: Bool = true
    var antiRingingEnabled: Bool = true
    var chromaMode: ChromaUpscaleMode = .highCovariance
    var autoCropLetterbox: Bool = false
    var fineTune: VideoColorFineTune = .neutral
    var videoOutputLeadSeconds: Double = 0
    let compareSplitEnabled: Bool
    let splitPosition: Double
    let isHoldingOriginal: Bool
    let onNotice: (String) -> Void
    var onVideoFrameStalled: (() -> Void)? = nil
    var onSoftSubtitleChanged: ((String?) -> Void)? = nil

    func makeUIView(context: Context) -> MetalHostUIView {
        let view = MetalHostUIView(session: session)
        view.attach(player: player)
        return view
    }

    func updateUIView(_ uiView: MetalHostUIView, context: Context) {
        session.onThermalOrBypassNotice = onNotice
        session.onVideoFrameStalled = onVideoFrameStalled
        session.onSoftSubtitleChanged = onSoftSubtitleChanged
        session.videoGravity = videoGravity
        session.isPictureInPicture = isPictureInPicture
        session.isViewVisible = isVisible
        session.videoOutputLeadSeconds = videoOutputLeadSeconds
        uiView.attach(player: player)
        uiView.syncEnhancementState(
            preset: preset,
            debandStrength: debandStrength,
            colorStyle: colorStyle,
            sdrToHDR: sdrToHDR,
            hdrStrength: hdrStrength,
            hdrDynamicMetadataEnabled: hdrDynamicMetadataEnabled,
            hdrToneMappingForSDRDisplay: hdrToneMappingForSDRDisplay,
            antiRingingEnabled: antiRingingEnabled,
            chromaMode: chromaMode,
            autoCropLetterbox: autoCropLetterbox,
            fineTune: fineTune,
            compareSplitEnabled: compareSplitEnabled,
            splitPosition: splitPosition,
            isHoldingOriginal: isHoldingOriginal,
            isVisible: isVisible && !isPictureInPicture
        )
    }

    static func dismantleUIView(_ uiView: MetalHostUIView, coordinator: ()) {
        uiView.tearDown()
    }

    @MainActor
    final class MetalHostUIView: UIView {
        private let metalLayer = CAMetalLayer()

        let session: VideoEnhancementSession
        nonisolated(unsafe) private var displayLink: CADisplayLink?
        private var displayLinkProxy: DisplayLinkProxy?
        private weak var attachedPlayer: AVPlayer?
        private var lastPreset: VideoEnhancementPreset = .off
        private var lastDebandStrength: DebandStrength = .off
        private var lastColorStyle: VideoColorStyle = .natural
        private var lastSDRToHDR = false
        private var lastHDRStrength: HDRStrength = .medium
        private var lastHDRDynamicMeta = true
        private var lastHDRToneMapSDR = true
        private var lastAntiRinging = true
        private var lastChromaMode: ChromaUpscaleMode = .highCovariance
        private var lastAutoCrop = false
        private var lastFineTune: VideoColorFineTune = .neutral
        private var lastSplitEnabled = false
        private var lastSplitPosition = 0.5
        private var lastHoldingOriginal = false
        private var lastAutoThermalProtection = true
        private var isAppActive = true
        nonisolated(unsafe) private var appLifecycleObservers: [any NSObjectProtocol] = []

        init(session: VideoEnhancementSession) {
            self.session = session
            super.init(frame: .zero)
            isUserInteractionEnabled = false
            backgroundColor = .clear
            metalLayer.isHidden = true
            layer.addSublayer(metalLayer)
            if session.displayLayer.superlayer !== layer {
                layer.addSublayer(session.displayLayer)
            }
            metalLayer.frame = bounds
            session.displayLayer.frame = bounds
            let nc = NotificationCenter.default
            appLifecycleObservers = [
                nc.addObserver(
                    forName: UIApplication.willResignActiveNotification,
                    object: nil,
                    queue: .main
                ) { [weak self] _ in
                    Task { @MainActor [weak self] in
                        guard let self else { return }
                        self.isAppActive = false
                        self.stopDisplayLink()
                        self.session.suspendForBackground()
                    }
                },
                nc.addObserver(
                    forName: UIApplication.didEnterBackgroundNotification,
                    object: nil,
                    queue: .main
                ) { [weak self] _ in
                    Task { @MainActor [weak self] in
                        guard let self else { return }
                        self.isAppActive = false
                        self.stopDisplayLink()
                        self.session.suspendForBackground()
                    }
                },
                nc.addObserver(
                    forName: UIApplication.didBecomeActiveNotification,
                    object: nil,
                    queue: .main
                ) { [weak self] _ in
                    Task { @MainActor [weak self] in
                        guard let self else { return }
                        self.isAppActive = true
                        self.session.resumeFromBackground()
                        if self.window != nil && self.session.store.hasAnyRequestedEnhancement && self.session.isViewVisible {
                            self.startDisplayLinkIfNeeded()
                        }
                    }
                }
            ]
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError() }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window == nil {
                stopDisplayLink()
            } else {
                updateDrawableMetrics()
                if session.store.hasAnyRequestedEnhancement {
                    startDisplayLinkIfNeeded()
                }
            }
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            updateDrawableMetrics()
            if session.store.hasAnyRequestedEnhancement {
                session.requestRedraw()
            }
        }

        func attach(player: AVPlayer) {
            if attachedPlayer !== player {
                attachedPlayer = player
                session.attach(player: player, metalLayer: metalLayer)
            }
        }

        func syncEnhancementState(
            preset: VideoEnhancementPreset,
            debandStrength: DebandStrength,
            colorStyle: VideoColorStyle,
            sdrToHDR: Bool,
            hdrStrength: HDRStrength,
            hdrDynamicMetadataEnabled: Bool,
            hdrToneMappingForSDRDisplay: Bool,
            antiRingingEnabled: Bool,
            chromaMode: ChromaUpscaleMode,
            autoCropLetterbox: Bool,
            fineTune: VideoColorFineTune,
            compareSplitEnabled: Bool,
            splitPosition: Double,
            isHoldingOriginal: Bool,
            isVisible: Bool
        ) {
            let presetChanged = (preset != lastPreset)
            let thermalGuardChanged = (session.store.autoThermalProtection != lastAutoThermalProtection)
            let anyModeChanged = presetChanged
                || debandStrength != lastDebandStrength
                || colorStyle != lastColorStyle
                || sdrToHDR != lastSDRToHDR
                || hdrStrength != lastHDRStrength
                || hdrDynamicMetadataEnabled != lastHDRDynamicMeta
                || hdrToneMappingForSDRDisplay != lastHDRToneMapSDR
                || antiRingingEnabled != lastAntiRinging
                || chromaMode != lastChromaMode
                || autoCropLetterbox != lastAutoCrop
            let paramsChanged = anyModeChanged
                || thermalGuardChanged
                || fineTune != lastFineTune
                || compareSplitEnabled != lastSplitEnabled
                || abs(splitPosition - lastSplitPosition) > 0.0005
                || isHoldingOriginal != lastHoldingOriginal

            lastPreset = preset
            lastDebandStrength = debandStrength
            lastColorStyle = colorStyle
            lastSDRToHDR = sdrToHDR
            lastHDRStrength = hdrStrength
            lastHDRDynamicMeta = hdrDynamicMetadataEnabled
            lastHDRToneMapSDR = hdrToneMappingForSDRDisplay
            lastAntiRinging = antiRingingEnabled
            lastChromaMode = chromaMode
            lastAutoCrop = autoCropLetterbox
            lastFineTune = fineTune
            lastSplitEnabled = compareSplitEnabled
            lastSplitPosition = splitPosition
            lastHoldingOriginal = isHoldingOriginal
            lastAutoThermalProtection = session.store.autoThermalProtection

            updateDrawableMetrics()

            let decision = session.evaluateDecision()
            let anyRequested = session.store.hasAnyRequestedEnhancement || decision.nativeHDRHandling == .dynamicToneMapToSDR
            if !anyRequested || !isVisible {
                stopDisplayLink()
                return
            }

            if anyModeChanged || thermalGuardChanged {
                session.resetWatchdogForNewPreset()
            } else if paramsChanged {
                session.requestRedraw()
            }

            startDisplayLinkIfNeeded()
            if paramsChanged {
                session.requestRedraw()
            }
        }

        func tearDown() {
            stopDisplayLink()
            session.detach()
            attachedPlayer = nil
        }

        private func updateDrawableMetrics() {
            let scale = window?.screen.scale ?? traitCollection.displayScale
            let effectiveScale = scale > 0 ? scale : 3.0
            metalLayer.contentsScale = effectiveScale
            let target = CGSize(
                width: max(0, (bounds.width * effectiveScale).rounded()),
                height: max(0, (bounds.height * effectiveScale).rounded())
            )
            if metalLayer.drawableSize != target {
                metalLayer.drawableSize = target
            }
            if metalLayer.frame != bounds || session.displayLayer.frame != bounds {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                metalLayer.frame = bounds
                session.displayLayer.frame = bounds
                CATransaction.commit()
            }
            let potentialEDR = Double(window?.windowScene?.screen.potentialEDRHeadroom ?? 1.0)
            let currentEDR = Float(window?.windowScene?.screen.currentEDRHeadroom ?? 1.0)
            session.currentEDRHeadroom = currentEDR
            session.isHDRDisplaySupported = potentialEDR >= VideoEnhancementPolicy.minimumEDRHeadroomForHDR
        }

        private func startDisplayLinkIfNeeded() {
            guard window != nil, isAppActive else { return }
            let targetRange = session.recommendedFrameRateRange
            if let displayLink {
                displayLink.preferredFrameRateRange = targetRange
                displayLink.isPaused = false
                return
            }
            let proxy = DisplayLinkProxy(owner: self) { [weak self] in
                self?.session.tickDisplayLink()
            }
            let link = CADisplayLink(target: proxy, selector: #selector(DisplayLinkProxy.step(_:)))
            link.preferredFrameRateRange = targetRange
            link.add(to: .main, forMode: .common)
            displayLinkProxy = proxy
            displayLink = link
        }

        private func stopDisplayLink() {
            displayLink?.invalidate()
            displayLink = nil
            displayLinkProxy = nil
        }

        deinit {
            for observer in appLifecycleObservers {
                NotificationCenter.default.removeObserver(observer)
            }
            displayLink?.invalidate()
        }
    }
}
#endif
