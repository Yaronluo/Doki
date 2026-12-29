import CoreGraphics
import Foundation

/// ArtCNN model capacity tier:
/// - `.fastS`: `ArtCNN_C4F16` (16 channels, 12k params, Winograd F(2x2, 3x3)) — cool & quiet on handheld/fanless devices.
/// - `.standardM`: `ArtCNN_C4F32` (32 channels, 48k params, Winograd F(2x2, 3x3)) — unlocked on plugged-in Apple TV 4K
///   and Apple7+ high-headroom silicon for visibly richer anime line art & background textures.
public enum VideoEnhancementModelTier: String, Codable, Hashable, Sendable {
    case standardM
    case fastS

    public var badge: String {
        switch self {
        case .standardM: "F32"
        case .fastS: "F16"
        }
    }
}

/// How native HDR (PQ / HLG / Dolby Vision) content is handled by the Metal pipeline.
public enum NativeHDRHandlingMode: Equatable, Hashable, Sendable {
    case none
    case dynamicToneMapToSDR   // Native HDR viewed on SDR display -> dynamic BT.2390 / Hermite Spline TM
    case enhanceInHDR          // Native 1080p/720p HDR viewed on HDR display -> preserve gamut + luma clarity/SR
}

/// Distinguishes why a preset or CNN tier was downgraded so notices never misreport load as heat.
public enum VideoEnhancementDowngradeCause: Equatable, Hashable, Sendable {
    case thermal
    case frameBudget
}

/// Explicit reason why real-time enhancement is currently bypassed in favor of native AVPlayer output.
public enum VideoEnhancementBypassReason: Equatable, Hashable, Sendable {
    case disabled
    case sourceAlready4K
    case downscaling
    case hdrContent
    case pictureInPicture
    case airPlay
    case floatingMiniPlayer
    case softSubtitles
    case lowPowerMode
    case thermalCritical
    case frameBudgetExceeded
    case protectedContent
    case metalUnavailable
    case hdrDisplayUnavailable

    public var shortLabel: String {
        switch self {
        case .disabled: "已关闭"
        case .sourceAlready4K: "原片已为 4K，自动直出"
        case .downscaling: "窗口远小于原片，自动直出"
        case .hdrContent: "原生 HDR 片源，自动直出"
        case .pictureInPicture: "画中画模式，自动直出"
        case .airPlay: "隔空播放中，自动直出"
        case .floatingMiniPlayer: "悬浮小窗中，自动省电直出"
        case .softSubtitles: "内封软字幕开启，保留原生渲染"
        case .lowPowerMode: "低电量模式，已暂停画质增强"
        case .thermalCritical: "设备温度过高，已暂停画质增强"
        case .frameBudgetExceeded: "渲染负载过高，已回退原画"
        case .protectedContent: "受保护内容，原生直出"
        case .metalUnavailable: "Metal 不可用，原生直出"
        case .hdrDisplayUnavailable: "当前屏幕无 HDR 余量，仅外接/HDR 屏可用"
        }
    }
}

/// Evaluated runtime decision determining whether and how the enhancement sidecar runs.
public struct VideoEnhancementRuntimeDecision: Equatable, Hashable, Sendable {
    public let platform: VideoEnhancementPlatform
    public let effectivePreset: VideoEnhancementPreset
    public let effectiveEngine: VideoEnhancementEngine
    public let modelTier: VideoEnhancementModelTier
    public let effectiveDebandStrength: DebandStrength
    public let effectiveColorStyle: VideoColorStyle
    public let effectiveSDRToHDR: Bool
    public let effectiveHDRStrength: HDRStrength
    public let effectiveDolbyVisionMetadata: Bool
    public let effectiveAntiRinging: Bool
    public let effectiveChromaMode: ChromaUpscaleMode
    public let effectiveAutoCropLetterbox: Bool
    public let effectiveFineTune: VideoColorFineTune
    public let effectiveTemporalDenoise: Bool
    public let nativeHDRHandling: NativeHDRHandlingMode
    public let bypassReason: VideoEnhancementBypassReason?
    public let downgradedFrom: VideoEnhancementPreset?
    public let downgradeCause: VideoEnhancementDowngradeCause?
    public let thermalState: ProcessInfo.ThermalState
    public let lastGPUMilliseconds: Double?
    public let autoAdaptedToClarity: Bool
    public let resolvedFromAutoPreset: Bool

    public var effectiveDebanding: Bool { effectiveDebandStrength != .off }

    public init(
        platform: VideoEnhancementPlatform = .current,
        effectivePreset: VideoEnhancementPreset,
        effectiveEngine: VideoEnhancementEngine,
        modelTier: VideoEnhancementModelTier = .fastS,
        effectiveDebanding: Bool = false,
        effectiveDebandStrength: DebandStrength? = nil,
        effectiveColorStyle: VideoColorStyle = .natural,
        effectiveSDRToHDR: Bool = false,
        effectiveHDRStrength: HDRStrength = .medium,
        effectiveDolbyVisionMetadata: Bool = false,
        effectiveAntiRinging: Bool = false,
        effectiveChromaMode: ChromaUpscaleMode = .highCovariance,
        effectiveAutoCropLetterbox: Bool = false,
        effectiveFineTune: VideoColorFineTune = .neutral,
        effectiveTemporalDenoise: Bool = false,
        nativeHDRHandling: NativeHDRHandlingMode = .none,
        bypassReason: VideoEnhancementBypassReason?,
        downgradedFrom: VideoEnhancementPreset?,
        downgradeCause: VideoEnhancementDowngradeCause? = nil,
        thermalState: ProcessInfo.ThermalState = .nominal,
        lastGPUMilliseconds: Double? = nil,
        autoAdaptedToClarity: Bool = false,
        resolvedFromAutoPreset: Bool = false
    ) {
        self.platform = platform
        self.effectivePreset = effectivePreset
        self.effectiveEngine = effectiveEngine
        self.modelTier = modelTier
        self.effectiveDebandStrength = effectiveDebandStrength ?? (effectiveDebanding ? .medium : .off)
        self.effectiveColorStyle = effectiveColorStyle
        self.effectiveSDRToHDR = effectiveSDRToHDR
        self.effectiveHDRStrength = effectiveHDRStrength
        self.effectiveDolbyVisionMetadata = effectiveDolbyVisionMetadata
        self.effectiveAntiRinging = effectiveAntiRinging
        self.effectiveChromaMode = effectiveChromaMode
        self.effectiveAutoCropLetterbox = effectiveAutoCropLetterbox
        self.effectiveFineTune = effectiveFineTune
        self.effectiveTemporalDenoise = effectiveTemporalDenoise
        self.nativeHDRHandling = nativeHDRHandling
        self.bypassReason = bypassReason
        self.downgradedFrom = downgradedFrom
        self.downgradeCause = downgradeCause
        self.thermalState = thermalState
        self.lastGPUMilliseconds = lastGPUMilliseconds
        self.autoAdaptedToClarity = autoAdaptedToClarity
        self.resolvedFromAutoPreset = resolvedFromAutoPreset
    }

    public static let disabled = VideoEnhancementRuntimeDecision(
        effectivePreset: .off,
        effectiveEngine: .fusedMetal,
        modelTier: .fastS,
        bypassReason: .disabled,
        downgradedFrom: nil
    )

    /// True whenever the Metal sidecar (`CAMetalLayer` or tvOS HLG/DV8.4 `AVSampleBufferDisplayLayer`) owns display.
    public var isActive: Bool {
        bypassReason == nil && (
            effectivePreset != .off
            || effectiveDebandStrength != .off
            || effectiveColorStyle != .natural
            || effectiveSDRToHDR
            || effectiveAutoCropLetterbox
            || !effectiveFineTune.isNeutral
            || nativeHDRHandling != .none
        )
    }

    public var isRenderingMetal: Bool { isActive }

    /// Only tvOS requires `AVSampleBufferDisplayLayer` to emit HDMI BT.2020 HLG / Dolby Vision 8.4 signals
    /// because tvOS `CAMetalLayer` has no `wantsExtendedDynamicRangeContent` API.
    public var usesSampleBufferDisplay: Bool {
        isActive && effectiveSDRToHDR && platform == .tvOS
    }

    /// True on iOS/macOS when `CAMetalLayer` renders into Extended Dynamic Range headroom.
    public var usesEDRMetalLayer: Bool {
        isActive && platform != .tvOS && (effectiveSDRToHDR || nativeHDRHandling == .enhanceInHDR)
    }

    /// True when Dolby Vision 8.4 dynamic per-frame metadata attachment is requested on the 10-bit HLG P010 output.
    public var usesDolbyVisionDynamicMetadata: Bool {
        usesSampleBufferDisplay && effectiveDolbyVisionMetadata
    }

    public var statusSummary: String {
        if let bypassReason {
            return bypassReason.shortLabel
        }
        let gpuTag: String = if let ms = lastGPUMilliseconds, ms > 0.05, ms.isFinite {
            ms < 1.0 ? String(format: " · %.1fms", ms) : String(format: " · %.0fms", ms)
        } else {
            ""
        }

        var parts: [String] = []
        switch effectivePreset {
        case .off, .auto:
            break
        case .clarity:
            if resolvedFromAutoPreset {
                parts.append("智能→轻锐清晰")
            } else {
                parts.append(autoAdaptedToClarity ? "轻锐清晰（按画布自动适配）" : "轻锐清晰")
            }
        case .animeUpscale:
            let modelTag = (effectiveEngine == .artCNN32) ? "ArtCNN F32" : "ArtCNN"
            parts.append(resolvedFromAutoPreset ? "智能→\(modelTag) 超分" : "\(modelTag) 超分")
        case .retroRestore:
            let modelTag = (effectiveEngine == .artCNN32) ? "ArtCNN F32" : "ArtCNN"
            let tnf = effectiveTemporalDenoise ? "+时域降噪" : ""
            parts.append(resolvedFromAutoPreset ? "智能→\(modelTag) 修复\(tnf)" : "\(modelTag) 修复\(tnf)")
        case .cinemaUpscale:
            parts.append("\(effectiveEngine.compactTitle) 影院超分")
        }
        if effectiveDebandStrength != .off {
            parts.append("去色带(\(effectiveDebandStrength.compactTitle))")
        }
        if effectiveColorStyle != .natural {
            parts.append(effectiveColorStyle.compactTitle)
        }
        if nativeHDRHandling == .dynamicToneMapToSDR {
            parts.append("动态 HDR→SDR")
        } else if effectiveSDRToHDR {
            let hdrKind: String = if platform == .tvOS {
                effectiveDolbyVisionMetadata ? "DV 8.4 / HLG" : "HLG HDR"
            } else {
                "EDR HDR"
            }
            parts.append("\(hdrKind)(\(effectiveHDRStrength.compactTitle))")
        }
        if effectiveAutoCropLetterbox {
            parts.append("去黑边")
        }
        let headline = parts.isEmpty ? "原画直出" : parts.joined(separator: " + ")
        if let downgradedFrom {
            let reason = downgradeCause == .frameBudget ? "负载降档" : "温控降档"
            return "\(headline)（由\(downgradedFrom.compactTitle)\(reason)\(gpuTag)）"
        }
        return "\(headline)生效中\(gpuTag)"
    }

    public var downgradeNotice: String? {
        if bypassReason == .thermalCritical {
            return "设备温度过高，已暂停画质增强并恢复原画"
        }
        if bypassReason == .lowPowerMode {
            return "低电量模式已开启，暂停画质增强以节省续航"
        }
        if bypassReason == .frameBudgetExceeded {
            return "画面渲染耗时偏高，已自动恢复原画保障流畅"
        }
        if let downgradedFrom, effectivePreset != downgradedFrom, effectivePreset != .off {
            if downgradeCause == .frameBudget {
                return "GPU 负载偏高，已从「\(downgradedFrom.compactTitle)」自动切换为「\(effectivePreset.compactTitle)」"
            }
            return "设备温度偏高，已从「\(downgradedFrom.compactTitle)」自动切换为「\(effectivePreset.compactTitle)」"
        }
        return nil
    }
}

/// Pure, testable decision engine for honest HDR gating, zero-waste resolution routing,
/// smart `.auto` engine selection (ArtCNN F16/F32, Apple ML SR, MetalFX, VTTemporalNoiseFilter),
/// Dolby Vision 8.4 metadata routing, and thermal/frame-budget guardrails.
public enum VideoEnhancementPolicy {
    public static let minimumEDRHeadroomForHDR: Double = 1.5

    public struct Context: Sendable {
        public var configuration: VideoEnhancementConfiguration
        public var platform: VideoEnhancementPlatform
        public var preferredModelTier: VideoEnhancementModelTier
        public var sourceSize: CGSize
        public var drawableSize: CGSize
        public var isHDR: Bool
        public var isPictureInPicture: Bool
        public var isAirPlay: Bool
        public var isFloatingMiniPlayer: Bool
        public var hasSoftSubtitles: Bool
        /// True when `AVPlayerItemLegibleOutput` renders soft subtitles above the Metal layer,
        /// lifting the legacy soft-subtitle bypass cleanly.
        public var softSubtitlesDecoupled: Bool
        public var isLowPowerMode: Bool
        public var thermalState: ProcessInfo.ThermalState
        public var budgetDowngradeSteps: Int
        public var lastGPUMilliseconds: Double?
        public var isProtectedContent: Bool
        public var isMetalAvailable: Bool
        public var isHDRDisplaySupported: Bool
        public var isAppleLowLatencySRAvailable: Bool
        public var isMetalFXSpatialAvailable: Bool
        public var isTemporalNoiseFilterAvailable: Bool
        public var isDolbyVisionMetadataAvailable: Bool
        public var allowNativeHDREnhancement: Bool

        public init(
            configuration: VideoEnhancementConfiguration,
            platform: VideoEnhancementPlatform = .current,
            preferredModelTier: VideoEnhancementModelTier = .fastS,
            sourceSize: CGSize = .zero,
            drawableSize: CGSize = .zero,
            isHDR: Bool = false,
            isPictureInPicture: Bool = false,
            isAirPlay: Bool = false,
            isFloatingMiniPlayer: Bool = false,
            hasSoftSubtitles: Bool = false,
            softSubtitlesDecoupled: Bool = false,
            isLowPowerMode: Bool = false,
            thermalState: ProcessInfo.ThermalState = .nominal,
            budgetDowngradeSteps: Int = 0,
            lastGPUMilliseconds: Double? = nil,
            isProtectedContent: Bool = false,
            isMetalAvailable: Bool = true,
            isHDRDisplaySupported: Bool = true,
            isAppleLowLatencySRAvailable: Bool = false,
            isMetalFXSpatialAvailable: Bool = true,
            isTemporalNoiseFilterAvailable: Bool = false,
            isDolbyVisionMetadataAvailable: Bool = true,
            allowNativeHDREnhancement: Bool = false
        ) {
            self.configuration = configuration
            self.platform = platform
            self.preferredModelTier = preferredModelTier
            self.sourceSize = sourceSize
            self.drawableSize = drawableSize
            self.isHDR = isHDR
            self.isPictureInPicture = isPictureInPicture
            self.isAirPlay = isAirPlay
            self.isFloatingMiniPlayer = isFloatingMiniPlayer
            self.hasSoftSubtitles = hasSoftSubtitles
            self.softSubtitlesDecoupled = softSubtitlesDecoupled
            self.isLowPowerMode = isLowPowerMode
            self.thermalState = thermalState
            self.budgetDowngradeSteps = budgetDowngradeSteps
            self.lastGPUMilliseconds = lastGPUMilliseconds
            self.isProtectedContent = isProtectedContent
            self.isMetalAvailable = isMetalAvailable
            self.isHDRDisplaySupported = isHDRDisplaySupported
            self.isAppleLowLatencySRAvailable = isAppleLowLatencySRAvailable
            self.isMetalFXSpatialAvailable = isMetalFXSpatialAvailable
            self.isTemporalNoiseFilterAvailable = isTemporalNoiseFilterAvailable
            self.isDolbyVisionMetadataAvailable = isDolbyVisionMetadataAvailable
            self.allowNativeHDREnhancement = allowNativeHDREnhancement
        }
    }

    public static func evaluate(_ context: Context) -> VideoEnhancementRuntimeDecision {
        let cfg = context.configuration
        let wantsNativeHDRDynamicToneMap = context.isHDR
            && !context.isHDRDisplaySupported
            && cfg.hdrToneMappingForSDRDisplay
            && context.allowNativeHDREnhancement
        let wantsNativeHDREnhance = context.isHDR
            && context.isHDRDisplaySupported
            && context.allowNativeHDREnhancement
            && (cfg.preset != .off || cfg.debandStrength != .off)

        guard cfg.hasAnyRequestedEnhancement || wantsNativeHDRDynamicToneMap else {
            return .disabled
        }
        guard context.isMetalAvailable else {
            return bypassed(.metalUnavailable, platform: context.platform, thermalState: context.thermalState)
        }
        if context.isProtectedContent {
            return bypassed(.protectedContent, platform: context.platform, thermalState: context.thermalState)
        }
        if context.isPictureInPicture {
            return bypassed(.pictureInPicture, platform: context.platform, thermalState: context.thermalState)
        }
        if context.isAirPlay {
            return bypassed(.airPlay, platform: context.platform, thermalState: context.thermalState)
        }
        if context.isFloatingMiniPlayer {
            return bypassed(.floatingMiniPlayer, platform: context.platform, thermalState: context.thermalState)
        }
        if context.hasSoftSubtitles && !context.softSubtitlesDecoupled {
            return bypassed(.softSubtitles, platform: context.platform, thermalState: context.thermalState)
        }

        // Native HDR handling:
        // - On SDR displays (e.g. MacBook Air built-in LCD) when opted in: dynamic BT.2390 tone mapping.
        // - On HDR displays when opted in: preserve HDR gamut + allow luma enhancement on <4K sources.
        // - Otherwise preserve strict native pass-through (zero regression for legacy callers).
        var nativeHDRHandling: NativeHDRHandlingMode = .none
        if context.isHDR {
            if wantsNativeHDRDynamicToneMap {
                nativeHDRHandling = .dynamicToneMapToSDR
            } else if wantsNativeHDREnhance && context.platform != .tvOS {
                nativeHDRHandling = .enhanceInHDR
            } else {
                return bypassed(.hdrContent, platform: context.platform, thermalState: context.thermalState)
            }
        }

        var effectiveDeband = cfg.debandStrength
        var effectiveColor = (nativeHDRHandling == .none) ? cfg.colorStyle : .natural
        var effectiveHDR = (nativeHDRHandling == .none) && cfg.sdrToHDR && context.isHDRDisplaySupported
        var effectiveFineTune = (nativeHDRHandling == .none) ? cfg.fineTune : .neutral
        var effectiveAutoCrop = cfg.autoCropLetterbox
        var effectiveChroma = cfg.chromaMode
        var effectiveAntiRinging = cfg.antiRingingEnabled

        // Resolve `.auto` smart profile based on source resolution, scale ratio, and device class.
        var requestedSR = cfg.preset
        var resolvedFromAuto = false
        if requestedSR == .auto {
            resolvedFromAuto = true
            let srcMin = min(context.sourceSize.width, context.sourceSize.height)
            let srcMax = max(context.sourceSize.width, context.sourceSize.height)
            let hasSizes = context.sourceSize.width > 0 && context.sourceSize.height > 0
            let scaleRatio: CGFloat = (hasSizes && context.drawableSize.width > 0 && context.drawableSize.height > 0)
                ? max(context.drawableSize.width / context.sourceSize.width, context.drawableSize.height / context.sourceSize.height)
                : 1.0

            if hasSizes && (srcMax >= 3840 || srcMin >= 2160) {
                requestedSR = .off
            } else if hasSizes && srcMin <= 580 {
                // SD / 480p / 540p heavily compressed anime -> full restoration
                requestedSR = .retroRestore
            } else if hasSizes && srcMin <= 760 {
                // 720p -> ArtCNN 2x upscale
                requestedSR = .animeUpscale
            } else if scaleRatio > 1.25 {
                // 1080p upscaling to 1440p/4K display -> ArtCNN 2x upscale
                requestedSR = .animeUpscale
            } else {
                // 1080p at ~1x viewport -> ultra-fast single-pass clarity + anti-ringing + covariance chroma
                requestedSR = .clarity
            }
        }

        // Zero-waste resolution routing for clarity & super-resolution presets.
        var srBypassReason: VideoEnhancementBypassReason?
        var autoAdaptedToClarity = false
        if requestedSR != .off,
           cfg.skipWhenUnneeded,
           context.sourceSize.width > 0, context.sourceSize.height > 0 {
            let srcMax = max(context.sourceSize.width, context.sourceSize.height)
            let srcMin = min(context.sourceSize.width, context.sourceSize.height)
            if srcMax >= 3840 || srcMin >= 2160 {
                requestedSR = .off
                srBypassReason = .sourceAlready4K
            } else if context.drawableSize.width > 0, context.drawableSize.height > 0 {
                let widthRatio = context.drawableSize.width / context.sourceSize.width
                let heightRatio = context.drawableSize.height / context.sourceSize.height
                if widthRatio < 0.65 && heightRatio < 0.65 {
                    requestedSR = .off
                    srBypassReason = .downscaling
                } else if (requestedSR == .animeUpscale || requestedSR == .cinemaUpscale)
                    && widthRatio <= 1.15 && heightRatio <= 1.15 {
                    requestedSR = .clarity
                    autoAdaptedToClarity = true
                }
            }
        } else if resolvedFromAuto && requestedSR == .off && context.sourceSize.width >= 3840 {
            srBypassReason = .sourceAlready4K
        }

        // On tvOS with 10-bit HLG/DV8.4 P010 output, keep >=1080p sources on single-pass clarity so
        // tvOS never packs 4K P010 frames while still providing visible sharpness alongside HDR.
        if context.platform == .tvOS,
           effectiveHDR,
           requestedSR == .animeUpscale || requestedSR == .retroRestore || requestedSR == .cinemaUpscale,
           min(context.sourceSize.width, context.sourceSize.height) >= 1000 {
            requestedSR = .clarity
            autoAdaptedToClarity = true
        }

        // Native HDR on HDR screens stays on light clarity/deband to avoid altering HDR highlights with SDR-trained CNNs.
        if nativeHDRHandling == .enhanceInHDR,
           requestedSR == .animeUpscale || requestedSR == .retroRestore {
            requestedSR = .clarity
            autoAdaptedToClarity = true
        }

        if requestedSR == .off,
           effectiveDeband == .off,
           effectiveColor == .natural,
           !effectiveHDR,
           !effectiveAutoCrop,
           effectiveFineTune.isNeutral,
           nativeHDRHandling == .none {
            if let srBypassReason {
                return bypassed(srBypassReason, platform: context.platform, thermalState: context.thermalState)
            }
            if cfg.sdrToHDR && !context.isHDRDisplaySupported {
                return bypassed(.hdrDisplayUnavailable, platform: context.platform, thermalState: context.thermalState)
            }
            return .disabled
        }

        var effective = requestedSR
        let isLowResSource = context.sourceSize.width > 0
            && context.sourceSize.height > 0
            && min(context.sourceSize.width, context.sourceSize.height) <= 760

        // Promote to high-capacity 32-channel ArtCNN_C4F32 (48k params, Winograd accelerated)
        // on plugged-in Apple TV 4K (Apple7+) for <=720p, or on macOS Apple7+ for <=720p when nominal.
        var modelTier: VideoEnhancementModelTier = (
            context.preferredModelTier == .standardM
            && isLowResSource
            && (context.platform == .tvOS || (context.platform == .macOS && context.thermalState == .nominal))
        ) ? .standardM : .fastS

        var downgradedFrom: VideoEnhancementPreset?
        var downgradeCause: VideoEnhancementDowngradeCause?

        if context.configuration.autoThermalProtection {
            if context.platform == .iOS && context.isLowPowerMode {
                return bypassed(.lowPowerMode, platform: context.platform, thermalState: context.thermalState)
            }

            if context.platform == .tvOS {
                switch context.thermalState {
                case .serious:
                    modelTier = .fastS
                    effectiveChroma = .standard
                case .critical:
                    modelTier = .fastS
                    effectiveChroma = .standard
                    if effective == .animeUpscale || effective == .retroRestore || effective == .cinemaUpscale {
                        downgradedFrom = effective
                        downgradeCause = .thermal
                        effective = .clarity
                    }
                default:
                    break
                }
            } else {
                switch context.thermalState {
                case .critical:
                    return bypassed(.thermalCritical, platform: context.platform, thermalState: context.thermalState)
                case .serious:
                    modelTier = .fastS
                    effectiveChroma = .standard
                    if effective == .animeUpscale || effective == .retroRestore || effective == .cinemaUpscale {
                        downgradedFrom = effective
                        downgradeCause = .thermal
                        effective = .clarity
                    }
                default:
                    break
                }
            }

            if context.budgetDowngradeSteps > 0 {
                var remaining = context.budgetDowngradeSteps
                if modelTier == .standardM && (effective == .animeUpscale || effective == .retroRestore) && remaining > 0 {
                    modelTier = .fastS
                    remaining -= 1
                }
                while remaining > 0 && effective != .off {
                    if downgradedFrom == nil {
                        downgradedFrom = effective
                        downgradeCause = .frameBudget
                    }
                    effective = effective.downgraded
                    remaining -= 1
                }
                if remaining > 0 && effectiveDeband != .off {
                    effectiveDeband = .off
                    remaining -= 1
                }
                if remaining > 0 && (effectiveHDR || effectiveColor != .natural || !effectiveFineTune.isNeutral || effectiveAutoCrop) {
                    effectiveHDR = false
                    effectiveColor = .natural
                    effectiveFineTune = .neutral
                    effectiveAutoCrop = false
                    remaining -= 1
                }
                let nothingLeft = effective == .off
                    && effectiveDeband == .off
                    && effectiveColor == .natural
                    && !effectiveHDR
                    && !effectiveAutoCrop
                    && effectiveFineTune.isNeutral
                    && nativeHDRHandling == .none
                if nothingLeft {
                    return bypassed(.frameBudgetExceeded, platform: context.platform, thermalState: context.thermalState)
                }
            }
        }

        // Automatic internal engine routing:
        let effectiveEngine: VideoEnhancementEngine
        switch effective {
        case .off, .auto, .clarity:
            effectiveEngine = .fusedMetal
        case .animeUpscale, .retroRestore:
            effectiveEngine = (modelTier == .standardM) ? .artCNN32 : .anime4kMetal
        case .cinemaUpscale:
            if context.isAppleLowLatencySRAvailable {
                effectiveEngine = .appleLowLatencyML
            } else if context.isMetalFXSpatialAvailable {
                effectiveEngine = .metalFXSpatial
            } else {
                effectiveEngine = .fusedMetal
            }
        }

        let effectiveTemporalDenoise = (effective == .retroRestore)
            && context.isTemporalNoiseFilterAvailable
            && context.thermalState == .nominal
        let effectiveDVMetadata = effectiveHDR
            && cfg.hdrDynamicMetadataEnabled
            && context.isDolbyVisionMetadataAvailable
            && context.platform == .tvOS

        if effective == .off {
            effectiveAntiRinging = false
        }

        return VideoEnhancementRuntimeDecision(
            platform: context.platform,
            effectivePreset: effective,
            effectiveEngine: effectiveEngine,
            modelTier: modelTier,
            effectiveDebandStrength: effectiveDeband,
            effectiveColorStyle: effectiveColor,
            effectiveSDRToHDR: effectiveHDR,
            effectiveHDRStrength: cfg.hdrStrength,
            effectiveDolbyVisionMetadata: effectiveDVMetadata,
            effectiveAntiRinging: effectiveAntiRinging,
            effectiveChromaMode: effectiveChroma,
            effectiveAutoCropLetterbox: effectiveAutoCrop,
            effectiveFineTune: effectiveFineTune,
            effectiveTemporalDenoise: effectiveTemporalDenoise,
            nativeHDRHandling: nativeHDRHandling,
            bypassReason: nil,
            downgradedFrom: downgradedFrom,
            downgradeCause: downgradeCause,
            thermalState: context.thermalState,
            lastGPUMilliseconds: context.lastGPUMilliseconds,
            autoAdaptedToClarity: autoAdaptedToClarity,
            resolvedFromAutoPreset: resolvedFromAuto
        )
    }

    private static func bypassed(
        _ reason: VideoEnhancementBypassReason,
        platform: VideoEnhancementPlatform,
        thermalState: ProcessInfo.ThermalState
    ) -> VideoEnhancementRuntimeDecision {
        VideoEnhancementRuntimeDecision(
            platform: platform,
            effectivePreset: .off,
            effectiveEngine: .fusedMetal,
            modelTier: .fastS,
            bypassReason: reason,
            downgradedFrom: nil,
            downgradeCause: nil,
            thermalState: thermalState,
            lastGPUMilliseconds: nil
        )
    }
}

/// Tracks sustained GPU frame time overruns and recommends automatic tier/preset downgrades
/// so playback stays fluid and cool on Apple TV 4K, fanless Mac, and iPhone.
public struct VideoEnhancementFrameWatchdog: Sendable {
    public let budgetMilliseconds: Double
    public let overrunTriggerFrames: Int
    public let maxDowngradeSteps: Int

    private var consecutiveOverruns: Int = 0
    public private(set) var downgradeSteps: Int = 0

    public init(
        budgetMilliseconds: Double = 24.0,
        overrunTriggerFrames: Int = 36,
        maxDowngradeSteps: Int = 4
    ) {
        self.budgetMilliseconds = budgetMilliseconds
        self.overrunTriggerFrames = max(3, overrunTriggerFrames)
        self.maxDowngradeSteps = max(1, maxDowngradeSteps)
    }

    public static func forPlatform(_ platform: VideoEnhancementPlatform) -> VideoEnhancementFrameWatchdog {
        switch platform {
        case .tvOS:
            return VideoEnhancementFrameWatchdog(budgetMilliseconds: 36.0, overrunTriggerFrames: 48, maxDowngradeSteps: 4)
        case .macOS:
            return VideoEnhancementFrameWatchdog(budgetMilliseconds: 24.0, overrunTriggerFrames: 36, maxDowngradeSteps: 4)
        case .iOS:
            return VideoEnhancementFrameWatchdog(budgetMilliseconds: 20.0, overrunTriggerFrames: 30, maxDowngradeSteps: 4)
        }
    }

    @discardableResult
    public mutating func recordFrame(durationMilliseconds: Double) -> Bool {
        guard durationMilliseconds.isFinite, durationMilliseconds >= 0 else { return false }
        if durationMilliseconds > budgetMilliseconds {
            consecutiveOverruns += 1
            if consecutiveOverruns >= overrunTriggerFrames {
                consecutiveOverruns = 0
                if downgradeSteps < maxDowngradeSteps {
                    downgradeSteps += 1
                    return true
                }
            }
        } else {
            consecutiveOverruns = max(0, consecutiveOverruns - 1)
        }
        return false
    }

    public mutating func reset() {
        consecutiveOverruns = 0
        downgradeSteps = 0
    }
}
