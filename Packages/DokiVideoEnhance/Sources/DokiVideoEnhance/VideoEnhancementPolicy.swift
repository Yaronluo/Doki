import CoreGraphics
import Foundation

/// Anime4K v4 CNN model capacity tier (used internally by `.animeUpscale` / `.retroRestore`).
/// - `.fastS`: 3-layer `S` CNNs (~3.2× faster, cool & quiet on iPhone 17 / fanless Air M2 / 1080p tvOS).
/// - `.standardM`: 7-layer `M` CNNs used automatically on plugged-in Apple TV 4K (Apple7+) for ≤720p sources.
public enum VideoEnhancementModelTier: String, Codable, Hashable, Sendable {
    case standardM
    case fastS

    public var badge: String {
        switch self {
        case .standardM: "M"
        case .fastS: "S"
        }
    }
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
    public let effectiveDebanding: Bool
    public let effectiveColorStyle: VideoColorStyle
    public let effectiveSDRToHDR: Bool
    public let effectiveHDRStrength: HDRStrength
    public let bypassReason: VideoEnhancementBypassReason?
    public let downgradedFrom: VideoEnhancementPreset?
    public let downgradeCause: VideoEnhancementDowngradeCause?
    public let thermalState: ProcessInfo.ThermalState
    public let lastGPUMilliseconds: Double?
    /// True when `.animeUpscale` / `.retroRestore` automatically adapted to single-pass `.clarity`
    /// (for example when a 1080p stream already matches the window size or on tvOS 1080p HLG).
    public let autoAdaptedToClarity: Bool

    public init(
        platform: VideoEnhancementPlatform = .current,
        effectivePreset: VideoEnhancementPreset,
        effectiveEngine: VideoEnhancementEngine,
        modelTier: VideoEnhancementModelTier = .fastS,
        effectiveDebanding: Bool = false,
        effectiveColorStyle: VideoColorStyle = .natural,
        effectiveSDRToHDR: Bool = false,
        effectiveHDRStrength: HDRStrength = .medium,
        bypassReason: VideoEnhancementBypassReason?,
        downgradedFrom: VideoEnhancementPreset?,
        downgradeCause: VideoEnhancementDowngradeCause? = nil,
        thermalState: ProcessInfo.ThermalState = .nominal,
        lastGPUMilliseconds: Double? = nil,
        autoAdaptedToClarity: Bool = false
    ) {
        self.platform = platform
        self.effectivePreset = effectivePreset
        self.effectiveEngine = effectiveEngine
        self.modelTier = modelTier
        self.effectiveDebanding = effectiveDebanding
        self.effectiveColorStyle = effectiveColorStyle
        self.effectiveSDRToHDR = effectiveSDRToHDR
        self.effectiveHDRStrength = effectiveHDRStrength
        self.bypassReason = bypassReason
        self.downgradedFrom = downgradedFrom
        self.downgradeCause = downgradeCause
        self.thermalState = thermalState
        self.lastGPUMilliseconds = lastGPUMilliseconds
        self.autoAdaptedToClarity = autoAdaptedToClarity
    }

    public static let disabled = VideoEnhancementRuntimeDecision(
        effectivePreset: .off,
        effectiveEngine: .fusedMetal,
        modelTier: .fastS,
        bypassReason: .disabled,
        downgradedFrom: nil
    )

    /// True whenever the Metal sidecar (`CAMetalLayer` or tvOS HLG `AVSampleBufferDisplayLayer`) owns display.
    public var isActive: Bool {
        bypassReason == nil && (
            effectivePreset != .off
            || effectiveDebanding
            || effectiveColorStyle != .natural
            || effectiveSDRToHDR
        )
    }

    /// True whenever GPU Metal rendering is active (preserved for callers).
    public var isRenderingMetal: Bool {
        isActive
    }

    /// Only tvOS requires `AVSampleBufferDisplayLayer` to emit HDMI BT.2020 HLG signals because
    /// tvOS `CAMetalLayer` has no `wantsExtendedDynamicRangeContent` API.
    /// On iOS and macOS, HDR renders directly inside `CAMetalLayer` via native EDR (`.rgba16Float`)
    /// with zero extra passes and full compatibility with clarity/SR/split-screen compare.
    public var usesSampleBufferDisplay: Bool {
        isActive && effectiveSDRToHDR && platform == .tvOS
    }

    /// True on iOS/macOS when `CAMetalLayer` renders into Extended Dynamic Range headroom.
    public var usesEDRMetalLayer: Bool {
        isActive && effectiveSDRToHDR && platform != .tvOS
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
        case .off:
            break
        case .clarity:
            parts.append(autoAdaptedToClarity ? "轻锐清晰（按画布自动适配）" : "轻锐清晰")
        case .animeUpscale:
            parts.append("ArtCNN 超分")
        case .retroRestore:
            parts.append("ArtCNN 修复")
        }
        if effectiveDebanding {
            parts.append("去色带")
        }
        if effectiveColorStyle != .natural {
            parts.append(effectiveColorStyle.compactTitle)
        }
        if effectiveSDRToHDR {
            let hdrKind = (platform == .tvOS) ? "HLG HDR" : "EDR HDR"
            parts.append("\(hdrKind)(\(effectiveHDRStrength.compactTitle))")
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
/// automatic internal engine selection, and thermal/frame-budget guardrails.
public enum VideoEnhancementPolicy {
    /// Minimum potential EDR headroom required to consider a macOS/iOS screen HDR-capable.
    /// Filters out 500-nit SDR LCDs (such as the MacBook Air M2 built-in panel with ~1.0–1.2 EDR)
    /// where fake HDR offers no visible highlight expansion while wasting GPU power.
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
        public var isLowPowerMode: Bool
        public var thermalState: ProcessInfo.ThermalState
        public var budgetDowngradeSteps: Int
        public var lastGPUMilliseconds: Double?
        public var isProtectedContent: Bool
        public var isMetalAvailable: Bool
        public var isHDRDisplaySupported: Bool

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
            isLowPowerMode: Bool = false,
            thermalState: ProcessInfo.ThermalState = .nominal,
            budgetDowngradeSteps: Int = 0,
            lastGPUMilliseconds: Double? = nil,
            isProtectedContent: Bool = false,
            isMetalAvailable: Bool = true,
            isHDRDisplaySupported: Bool = true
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
            self.isLowPowerMode = isLowPowerMode
            self.thermalState = thermalState
            self.budgetDowngradeSteps = budgetDowngradeSteps
            self.lastGPUMilliseconds = lastGPUMilliseconds
            self.isProtectedContent = isProtectedContent
            self.isMetalAvailable = isMetalAvailable
            self.isHDRDisplaySupported = isHDRDisplaySupported
        }
    }

    public static func evaluate(_ context: Context) -> VideoEnhancementRuntimeDecision {
        let cfg = context.configuration
        guard cfg.hasAnyRequestedEnhancement else {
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
        if context.hasSoftSubtitles {
            return bypassed(.softSubtitles, platform: context.platform, thermalState: context.thermalState)
        }
        if context.isHDR {
            return bypassed(.hdrContent, platform: context.platform, thermalState: context.thermalState)
        }

        var effectiveDeband = cfg.debandingEnabled
        var effectiveColor = cfg.colorStyle
        var effectiveHDR = cfg.sdrToHDR && context.isHDRDisplaySupported

        // Zero-waste resolution routing for clarity & super-resolution presets.
        var requestedSR = cfg.preset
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
                } else if requestedSR == .animeUpscale && widthRatio <= 1.15 && heightRatio <= 1.15 {
                    // Don't waste 4× pixels running 2× CNN upscale when the viewport is already ~1× source;
                    // automatically run single-pass CAS clarity (<1ms) for visibly crisp lines at minimal power.
                    requestedSR = .clarity
                    autoAdaptedToClarity = true
                }
            }
        }

        // On tvOS with 10-bit HLG P010 output, keep ≥1080p sources on single-pass CAS clarity so
        // tvOS never packs 4K P010 frames while still providing visible sharpness alongside HDR.
        if context.platform == .tvOS,
           effectiveHDR,
           requestedSR == .animeUpscale || requestedSR == .retroRestore,
           min(context.sourceSize.width, context.sourceSize.height) >= 1000 {
            requestedSR = .clarity
            autoAdaptedToClarity = true
        }

        // If nothing remains active after display/size gating, surface the most accurate bypass reason.
        if requestedSR == .off,
           !effectiveDeband,
           effectiveColor == .natural,
           !effectiveHDR {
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
        // Default to 3-layer Fast-S everywhere for 3.2× lower power; only plugged-in Apple TV 4K
        // with Apple7+ GPU and ≤720p source promotes to 7-layer M when thermal is nominal.
        var modelTier: VideoEnhancementModelTier = (
            context.platform == .tvOS
            && context.preferredModelTier == .standardM
            && isLowResSource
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
                case .critical:
                    modelTier = .fastS
                    if effective == .animeUpscale || effective == .retroRestore {
                        downgradedFrom = effective
                        downgradeCause = .thermal
                        effective = .clarity
                    }
                default:
                    break
                }
            } else {
                // Handheld iPhone 17 & fanless MacBook Air M2 respect strict thermal guardrails.
                switch context.thermalState {
                case .critical:
                    return bypassed(.thermalCritical, platform: context.platform, thermalState: context.thermalState)
                case .serious:
                    modelTier = .fastS
                    if effective == .animeUpscale || effective == .retroRestore {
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
                if remaining > 0 && effectiveDeband {
                    effectiveDeband = false
                    remaining -= 1
                }
                if remaining > 0 && (effectiveHDR || effectiveColor != .natural) {
                    effectiveHDR = false
                    effectiveColor = .natural
                    remaining -= 1
                }
                let nothingLeft = effective == .off
                    && !effectiveDeband
                    && effectiveColor == .natural
                    && !effectiveHDR
                if nothingLeft {
                    return bypassed(.frameBudgetExceeded, platform: context.platform, thermalState: context.thermalState)
                }
            }
        }

        // Internal automatic engine routing: single-pass fused Metal for clarity/color/deband/HDR,
        // and Anime4K Metal CNN for 2× upscale / retro restore.
        let effectiveEngine: VideoEnhancementEngine = switch effective {
        case .off, .clarity:
            .fusedMetal
        case .animeUpscale, .retroRestore:
            .anime4kMetal
        }

        return VideoEnhancementRuntimeDecision(
            platform: context.platform,
            effectivePreset: effective,
            effectiveEngine: effectiveEngine,
            modelTier: modelTier,
            effectiveDebanding: effectiveDeband,
            effectiveColorStyle: effectiveColor,
            effectiveSDRToHDR: effectiveHDR,
            effectiveHDRStrength: cfg.hdrStrength,
            bypassReason: nil,
            downgradedFrom: downgradedFrom,
            downgradeCause: downgradeCause,
            thermalState: context.thermalState,
            lastGPUMilliseconds: context.lastGPUMilliseconds,
            autoAdaptedToClarity: autoAdaptedToClarity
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
/// so playback stays fluid and cool on Apple TV 4K, MacBook Air M2, and iPhone 17.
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

    /// Platform-appropriate frame budget calibrated to 24fps anime pacing with thermal margin.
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

    /// Records a single completed GPU frame render time in milliseconds.
    /// Returns `true` when `downgradeSteps` incremented.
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
