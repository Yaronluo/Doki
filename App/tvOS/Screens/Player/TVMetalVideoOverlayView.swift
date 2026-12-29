#if os(tvOS)
import AVFoundation
import QuartzCore
import UIKit
import DokiVideoEnhance

/// Sidecar `CAMetalLayer` view inserted at index 0 of `AVPlayerViewController.contentOverlayView`
/// (strictly underneath `DanmakuOverlayView`). Pauses its `CADisplayLink` and hides completely
/// whenever enhancement is off or bypassed (4K/HDR/AirPlay/soft-subtitles).
@MainActor
final class TVMetalVideoOverlayView: UIView {
    private let metalLayer = CAMetalLayer()

    private let session: VideoEnhancementSession
    nonisolated(unsafe) private var displayLink: CADisplayLink?
    private var displayLinkProxy: TVDisplayLinkProxy?
    private weak var attachedPlayer: AVPlayer?
    private var lastPreset: VideoEnhancementPreset = .off
    private var lastDebandStrength: DebandStrength = .off
    private var lastColorStyle: VideoColorStyle = .natural
    private var lastSDRToHDR = false
    private var lastHDRStrength: HDRStrength = .medium
    private var lastHDRDynamicMeta = true
    private var lastAntiRinging = true
    private var lastChromaMode: ChromaUpscaleMode = .highCovariance
    private var lastAutoCrop = false
    private var lastHoldingOriginal = false
    private var lastAutoThermalProtection = true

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

    func configure(
        player: AVPlayer,
        videoGravity: AVLayerVideoGravity,
        isVisible: Bool,
        preset: VideoEnhancementPreset,
        debandStrength: DebandStrength = .off,
        colorStyle: VideoColorStyle = .natural,
        sdrToHDR: Bool = false,
        hdrStrength: HDRStrength = .medium,
        hdrDynamicMetadataEnabled: Bool = true,
        antiRingingEnabled: Bool = true,
        chromaMode: ChromaUpscaleMode = .highCovariance,
        autoCropLetterbox: Bool = false,
        videoOutputLeadSeconds: Double = 0,
        isHoldingOriginal: Bool,
        onNotice: @escaping (String) -> Void,
        onSoftSubtitleChanged: ((String?) -> Void)? = nil
    ) {
        session.onThermalOrBypassNotice = onNotice
        session.onSoftSubtitleChanged = onSoftSubtitleChanged
        session.videoGravity = videoGravity
        session.isViewVisible = isVisible
        session.videoOutputLeadSeconds = videoOutputLeadSeconds
        if attachedPlayer !== player {
            attachedPlayer = player
            session.attach(player: player, metalLayer: metalLayer)
        }

        let presetChanged = (preset != lastPreset)
        let thermalGuardChanged = (session.store.autoThermalProtection != lastAutoThermalProtection)
        let modeChanged = presetChanged
            || debandStrength != lastDebandStrength
            || colorStyle != lastColorStyle
            || sdrToHDR != lastSDRToHDR
            || hdrStrength != lastHDRStrength
            || hdrDynamicMetadataEnabled != lastHDRDynamicMeta
            || antiRingingEnabled != lastAntiRinging
            || chromaMode != lastChromaMode
            || autoCropLetterbox != lastAutoCrop
        let paramsChanged = modeChanged || thermalGuardChanged || isHoldingOriginal != lastHoldingOriginal
        lastPreset = preset
        lastDebandStrength = debandStrength
        lastColorStyle = colorStyle
        lastSDRToHDR = sdrToHDR
        lastHDRStrength = hdrStrength
        lastHDRDynamicMeta = hdrDynamicMetadataEnabled
        lastAntiRinging = antiRingingEnabled
        lastChromaMode = chromaMode
        lastAutoCrop = autoCropLetterbox
        lastHoldingOriginal = isHoldingOriginal
        lastAutoThermalProtection = session.store.autoThermalProtection

        updateDrawableMetrics()

        let decision = session.evaluateDecision()
        let anyRequested = session.store.hasAnyRequestedEnhancement || decision.nativeHDRHandling == .dynamicToneMapToSDR
        if !anyRequested || !isVisible {
            stopDisplayLink()
            return
        }

        if modeChanged || thermalGuardChanged {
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
        let effectiveScale = scale > 0 ? scale : 2.0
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
        if window != nil {
            session.isHDRDisplaySupported = AVPlayer.eligibleForHDRPlayback
        }
    }

    private func startDisplayLinkIfNeeded() {
        guard window != nil else { return }
        let targetRange = session.recommendedFrameRateRange
        if let displayLink {
            displayLink.preferredFrameRateRange = targetRange
            displayLink.isPaused = false
            return
        }
        let proxy = TVDisplayLinkProxy(owner: self) { [weak self] in
            self?.session.tickDisplayLink()
        }
        let link = CADisplayLink(target: proxy, selector: #selector(TVDisplayLinkProxy.step(_:)))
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
        displayLink?.invalidate()
    }
}

@MainActor
private final class TVDisplayLinkProxy: NSObject {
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
#endif
