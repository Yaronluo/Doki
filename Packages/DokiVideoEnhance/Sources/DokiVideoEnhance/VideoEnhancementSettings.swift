import CoreGraphics
import Foundation
import Observation

/// Target Apple device class used for platform-specific defaults and thermal guardrails.
public enum VideoEnhancementPlatform: String, Codable, Hashable, Sendable {
    case macOS
    case tvOS
    case iOS

    public static var current: VideoEnhancementPlatform {
        #if os(tvOS)
        return .tvOS
        #elseif os(iOS)
        return .iOS
        #else
        return .macOS
        #endif
    }

    public var isBatteryPowered: Bool {
        switch self {
        case .tvOS: false
        case .macOS, .iOS: true
        }
    }
}

/// Human-friendly clarity & super-resolution presets tuned for low GPU cost and cinema-grade anime quality.
public enum VideoEnhancementPreset: String, CaseIterable, Codable, Hashable, Sendable, Identifiable {
    case off
    case auto
    case clarity
    case animeUpscale
    case retroRestore
    case cinemaUpscale

    public var id: String { rawValue }

    /// Migrates persisted preset identifiers from earlier versions (e.g. `ultra` -> `animeUpscale`).
    public static func fromStoredValue(_ raw: String) -> VideoEnhancementPreset? {
        if let direct = VideoEnhancementPreset(rawValue: raw) {
            return direct
        }
        if raw == "ultra" {
            return .animeUpscale
        }
        return nil
    }

    public var title: String {
        switch self {
        case .off: "关闭"
        case .auto: "智能自动（推荐）"
        case .clarity: "轻锐清晰"
        case .animeUpscale: "动漫超分"
        case .retroRestore: "老番修复"
        case .cinemaUpscale: "影院 / 3D 超分"
        }
    }

    public var compactTitle: String {
        switch self {
        case .off: "原画"
        case .auto: "自动"
        case .clarity: "清晰"
        case .animeUpscale: "超分"
        case .retroRestore: "修复"
        case .cinemaUpscale: "影院"
        }
    }

    /// Short toolbar badge shown when enhancement is active; `nil` when off.
    public var activeBadge: String? {
        switch self {
        case .off: nil
        case .auto: "智能"
        case .clarity: "清晰"
        case .animeUpscale: "超分"
        case .retroRestore: "修复"
        case .cinemaUpscale: "影院"
        }
    }

    public var subtitle: String {
        switch self {
        case .off:
            "原画直出，零额外 GPU 开销"
        case .auto:
            "按分辨率、缩放倍率与硬件算力自动选型：4K 直出、低清走 ArtCNN/修复、1080p 视口轻锐去振铃"
        case .clarity:
            "无分支特化单 Pass 协方差色度重建 + 去振铃 + 线性光 CAS 轻锐 · 极低功耗"
        case .animeUpscale:
            "Winograd 加速 ArtCNN 2× 动漫超分（高算力自动晋升 C4F32 48k 模型）+ 协方差色度重建"
        case .retroRestore:
            "硬件时域降噪（macOS/iOS 26+）+ ArtCNN_DS 2× 去噪锐化 + 强去振铃，专治低码率老番"
        case .cinemaUpscale:
            "Apple 原生低延迟 ML 超分 / MetalFX 空间超分，适合 3D CG 番与写实剧场版"
        }
    }

    public func menuSubtitle(for platform: VideoEnhancementPlatform = .current) -> String {
        switch (self, platform) {
        case (.off, _):
            return "原生视频直出"
        case (.auto, _):
            return "按清晰度与算力自动选最优引擎"
        case (.clarity, _):
            return "协方差色度 + 去振铃 + 轻锐 · 极省电"
        case (.animeUpscale, .tvOS):
            return "Winograd ArtCNN C4F32/F16 2× 超分 · 4K 推荐"
        case (.animeUpscale, _):
            return "Winograd ArtCNN 2× 超分 · 1080p 视口自动轻锐"
        case (.retroRestore, .tvOS):
            return "ArtCNN_DS 去噪锐化 + 去振铃 · 老番修复"
        case (.retroRestore, _):
            return "硬件时域降噪 + ArtCNN_DS · 老番糊片修复"
        case (.cinemaUpscale, _):
            return "Apple ML / MetalFX · 3D 与剧场版自然超分"
        }
    }

    /// Next lighter preset used when thermal or frame-budget protection downgrades quality.
    public var downgraded: VideoEnhancementPreset {
        switch self {
        case .retroRestore, .animeUpscale, .cinemaUpscale, .auto: .clarity
        case .clarity: .off
        case .off: .off
        }
    }
}

/// Internal render engine selected automatically by `VideoEnhancementPolicy`.
public enum VideoEnhancementEngine: String, CaseIterable, Codable, Hashable, Sendable, Identifiable {
    case fusedMetal
    case anime4kMetal       // ArtCNN C4F16 Winograd
    case artCNN32           // ArtCNN C4F32 Winograd (48k params)
    case appleLowLatencyML  // Apple VideoToolbox VTLowLatencySuperResolutionScaler
    case metalFXSpatial     // Apple MetalFX MTLFXSpatialScaler

    public var id: String { rawValue }

    public var compactTitle: String {
        switch self {
        case .fusedMetal: "Metal 轻锐"
        case .anime4kMetal: "ArtCNN F16"
        case .artCNN32: "ArtCNN F32"
        case .appleLowLatencyML: "Apple ML"
        case .metalFXSpatial: "MetalFX"
        }
    }
}

/// Three-level gradient-aware anime debanding strength with temporal blue-noise dithering.
public enum DebandStrength: String, CaseIterable, Codable, Hashable, Sendable, Identifiable {
    case off
    case low
    case medium
    case high

    public var id: String { rawValue }

    public var shaderLevel: Int32 {
        switch self {
        case .off: 0
        case .low: 1
        case .medium: 2
        case .high: 3
        }
    }

    public var title: String {
        switch self {
        case .off: "关闭"
        case .low: "轻度（保护极细颗粒）"
        case .medium: "标准（推荐）"
        case .high: "强力（暗场/低码率重度断层）"
        }
    }

    public var compactTitle: String {
        switch self {
        case .off: "关"
        case .low: "轻"
        case .medium: "中"
        case .high: "强"
        }
    }

    public var subtitle: String {
        switch self {
        case .off: "保持片源原始量化阶梯"
        case .low: "1 轮大半径平滑 + 时域蓝噪声抖动，保留胶片颗粒"
        case .medium: "2 轮广域+细节平滑 + 蓝噪声抖动，通用动漫推荐"
        case .high: "3 轮强化平滑，消除低码率天空与暗部严重色带"
        }
    }
}

/// 4:2:0 Chroma reconstruction quality mode.
public enum ChromaUpscaleMode: String, CaseIterable, Codable, Hashable, Sendable, Identifiable {
    case standard
    case highCovariance

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .standard: "标准双边"
        case .highCovariance: "协方差精修（推荐）"
        }
    }

    public var compactTitle: String {
        switch self {
        case .standard: "标准"
        case .highCovariance: "精修"
        }
    }
}

/// Highlight expansion strength for native EDR HDR (iOS/macOS) and BT.2408 HLG / Dolby Vision 8.4 HDR (tvOS).
public enum HDRStrength: String, CaseIterable, Codable, Hashable, Sendable, Identifiable {
    case low
    case medium
    case high

    public static let referenceWhite: Float = 0.203

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .low: "低（柔和）"
        case .medium: "中（标准）"
        case .high: "高（通透）"
        }
    }

    public var compactTitle: String {
        switch self {
        case .low: "低"
        case .medium: "中"
        case .high: "高"
        }
    }

    /// SDR linear luminance (0...1) where highlight lift starts; midtones & skin tones stay unchanged below knee.
    public var knee: Float {
        switch self {
        case .low: 0.62
        case .medium: 0.50
        case .high: 0.38
        }
    }

    /// Share of remaining headroom above reference white reached by SDR peak white (tvOS HLG/DV8.4 curve).
    public var lift: Float {
        switch self {
        case .low: 0.20
        case .medium: 0.35
        case .high: 0.60
        }
    }

    /// Maximum linear highlight boost multiplier on native EDR displays (clamped at runtime to live EDR headroom).
    public var edrBoost: Float {
        switch self {
        case .low: 1.35
        case .medium: 1.75
        case .high: 2.30
        }
    }

    public var curve: SIMD4<Float> { SIMD4<Float>(knee, lift, Self.referenceWhite, edrBoost) }

    /// Display light as a fraction of HLG HDR peak for a normalized SDR luminance (0...1).
    public func target(_ luminance: Float) -> Float {
        let light = min(max(luminance, 0), 1)
        let past = max(0, (light - knee) / (1 - knee))
        return Self.referenceWhite * light + (1 - Self.referenceWhite) * lift * past * past
    }

    /// Approximate peak brightness on a 1,000-nit HLG TV (~360 / 480 / 680 nits).
    public var peakNits: Int { Int((target(1) * 1000).rounded()) }

    public func menuSubtitle(for platform: VideoEnhancementPlatform = .current) -> String {
        switch platform {
        case .tvOS:
            return "峰值约 \(peakNits) nits · BT.2020 HLG / DV 8.4"
        case .iOS, .macOS:
            return String(format: "高光最高 %.2g× · 原生 EDR", edrBoost)
        }
    }
}

/// Lightweight Metal post-grading preset fused into the final render pass at near-zero extra cost.
public enum VideoColorStyle: String, CaseIterable, Codable, Hashable, Sendable, Identifiable {
    case natural
    case animePop
    case celFilm
    case nightEyeCare

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .natural: "原色直出"
        case .animePop: "影院通透"
        case .celFilm: "赛璐璐胶片"
        case .nightEyeCare: "深夜护眼"
        }
    }

    public var compactTitle: String {
        switch self {
        case .natural: "原色"
        case .animePop: "通透"
        case .celFilm: "胶片"
        case .nightEyeCare: "护眼"
        }
    }

    public var subtitle: String {
        switch self {
        case .natural: "忠实片源原始色彩"
        case .animePop: "线性光局部微对比度 + 赛璐璐通透增强，SDR 与 HDR 屏均有立体层次"
        case .celFilm: "影院高光柔和滚降 + 极细胶片颗粒，自然抚平压缩断层并还原手绘质感"
        case .nightEyeCare: "柔化刺眼纯白闪光并微调暖色温，暗光观影更舒适"
        }
    }

    public var shaderCode: Int32 {
        switch self {
        case .natural: 0
        case .animePop: 1
        case .nightEyeCare: 2
        case .celFilm: 3
        }
    }
}

/// Lightweight zero-extra-pass manual color & sharpness fine-tuning offsets.
public struct VideoColorFineTune: Codable, Equatable, Hashable, Sendable {
    public var brightness: Double // -0.20 ... +0.20 (default 0)
    public var contrast: Double   // 0.80 ... 1.25 (default 1.0)
    public var saturation: Double // 0.70 ... 1.35 (default 1.0)
    public var warmth: Double     // -0.20 ... +0.20 (default 0)
    public var sharpness: Double  // 0.50 ... 1.40 (default 1.0)

    public static let neutral = VideoColorFineTune()

    public init(
        brightness: Double = 0.0,
        contrast: Double = 1.0,
        saturation: Double = 1.0,
        warmth: Double = 0.0,
        sharpness: Double = 1.0
    ) {
        self.brightness = min(max(brightness, -0.20), 0.20)
        self.contrast = min(max(contrast, 0.80), 1.25)
        self.saturation = min(max(saturation, 0.70), 1.35)
        self.warmth = min(max(warmth, -0.20), 0.20)
        self.sharpness = min(max(sharpness, 0.50), 1.40)
    }

    public var isNeutral: Bool {
        abs(brightness) < 0.005
            && abs(contrast - 1.0) < 0.005
            && abs(saturation - 1.0) < 0.005
            && abs(warmth) < 0.005
            && abs(sharpness - 1.0) < 0.01
    }
}

/// Live telemetry snapshot exposed to three-platform Nerd Stats (专业影音仪表盘).
public struct VideoEnhancementTelemetry: Equatable, Sendable {
    public var sourceFormat: VideoDynamicRangeFormat = .sdr8Bit
    public var sourceSize: CGSize = .zero
    public var drawableSize: CGSize = .zero
    public var activeEngineName: String = "原生直出"
    public var outputPipelineName: String = "AVPlayer 原生"
    public var gpuMilliseconds: Double?
    public var edrHeadroom: Float = 1.0
    public var detectedPeakNits: Float = 203.0
    public var isTemporalDenoiseActive: Bool = false
    public var isDolbyVisionMetadataActive: Bool = false
    public var isPrecompiledLibrary: Bool = false
    public var activeCropY: Float = 0.0
    public var activeCropX: Float = 0.0

    public init() {}
}

/// Device-local video enhancement configuration. Intentionally excluded from SyncServer
/// because optimal quality differs drastically between Apple TV 4K, Air M2, and iPhone.
public struct VideoEnhancementConfiguration: Codable, Hashable, Sendable {
    public var preset: VideoEnhancementPreset
    public var autoThermalProtection: Bool
    public var skipWhenUnneeded: Bool
    public var debandStrength: DebandStrength
    public var colorStyle: VideoColorStyle
    public var sdrToHDR: Bool
    public var hdrStrength: HDRStrength
    public var hdrDynamicMetadataEnabled: Bool
    public var hdrToneMappingForSDRDisplay: Bool
    public var antiRingingEnabled: Bool
    public var chromaMode: ChromaUpscaleMode
    public var autoCropLetterbox: Bool
    public var fineTune: VideoColorFineTune

    /// Backwards-compatible accessor bridged cleanly to `debandStrength`.
    public var debandingEnabled: Bool {
        get { debandStrength != .off }
        set { debandStrength = newValue ? (debandStrength == .off ? .medium : debandStrength) : .off }
    }

    public init(
        preset: VideoEnhancementPreset = .off,
        autoThermalProtection: Bool = true,
        skipWhenUnneeded: Bool = true,
        debandingEnabled: Bool = false,
        debandStrength: DebandStrength? = nil,
        colorStyle: VideoColorStyle = .natural,
        sdrToHDR: Bool = false,
        hdrStrength: HDRStrength = .medium,
        hdrDynamicMetadataEnabled: Bool = true,
        hdrToneMappingForSDRDisplay: Bool = true,
        antiRingingEnabled: Bool = true,
        chromaMode: ChromaUpscaleMode = .highCovariance,
        autoCropLetterbox: Bool = false,
        fineTune: VideoColorFineTune = .neutral
    ) {
        self.preset = preset
        self.autoThermalProtection = autoThermalProtection
        self.skipWhenUnneeded = skipWhenUnneeded
        self.debandStrength = debandStrength ?? (debandingEnabled ? .medium : .off)
        self.colorStyle = colorStyle
        self.sdrToHDR = sdrToHDR
        self.hdrStrength = hdrStrength
        self.hdrDynamicMetadataEnabled = hdrDynamicMetadataEnabled
        self.hdrToneMappingForSDRDisplay = hdrToneMappingForSDRDisplay
        self.antiRingingEnabled = antiRingingEnabled
        self.chromaMode = chromaMode
        self.autoCropLetterbox = autoCropLetterbox
        self.fineTune = fineTune
    }

    public var hasAnyRequestedEnhancement: Bool {
        preset != .off
            || debandStrength != .off
            || colorStyle != .natural
            || sdrToHDR
            || autoCropLetterbox
            || !fineTune.isNeutral
    }
}

/// Observable device-local store shared between player HUDs and Settings screens.
@MainActor
@Observable
public final class VideoEnhancementStore {
    public static let shared = VideoEnhancementStore()

    public static let presetKey = "doki.local.videoEnhance.v1.preset"
    public static let thermalProtectionKey = "doki.local.videoEnhance.v1.autoThermalProtection"
    public static let skipUnneededKey = "doki.local.videoEnhance.v1.skipWhenUnneeded"
    public static let debandingKey = "doki.local.videoEnhance.v1.debandingEnabled"
    public static let debandStrengthKey = "doki.local.videoEnhance.v3.debandStrength"
    public static let colorStyleKey = "doki.local.videoEnhance.v1.colorStyle"
    public static let sdrToHDRKey = "doki.local.videoEnhance.v1.sdrToHDR"
    public static let hdrStrengthKey = "doki.local.videoEnhance.v1.hdrStrength"
    public static let hdrDynamicMetadataKey = "doki.local.videoEnhance.v3.hdrDynamicMetadata"
    public static let hdrToneMappingKey = "doki.local.videoEnhance.v3.hdrToneMappingSDR"
    public static let antiRingingKey = "doki.local.videoEnhance.v3.antiRinging"
    public static let chromaModeKey = "doki.local.videoEnhance.v3.chromaMode"
    public static let autoCropKey = "doki.local.videoEnhance.v3.autoCropLetterbox"
    public static let fineTuneKey = "doki.local.videoEnhance.v3.fineTune"
    public static let subjectProfilesKey = "doki.local.videoEnhance.v3.subjectProfiles"

    private let defaults: UserDefaults

    public var preset: VideoEnhancementPreset {
        didSet {
            guard preset != oldValue else { return }
            defaults.set(preset.rawValue, forKey: Self.presetKey)
            clearComparisonIfAllOff()
        }
    }

    public var autoThermalProtection: Bool {
        didSet {
            guard autoThermalProtection != oldValue else { return }
            defaults.set(autoThermalProtection, forKey: Self.thermalProtectionKey)
        }
    }

    public var skipWhenUnneeded: Bool {
        didSet {
            guard skipWhenUnneeded != oldValue else { return }
            defaults.set(skipWhenUnneeded, forKey: Self.skipUnneededKey)
        }
    }

    public var debandStrength: DebandStrength {
        didSet {
            guard debandStrength != oldValue else { return }
            defaults.set(debandStrength.rawValue, forKey: Self.debandStrengthKey)
            defaults.set(debandStrength != .off, forKey: Self.debandingKey)
            clearComparisonIfAllOff()
        }
    }

    public var debandingEnabled: Bool {
        get { debandStrength != .off }
        set {
            let next: DebandStrength = newValue ? (debandStrength == .off ? .medium : debandStrength) : .off
            if next != debandStrength { debandStrength = next }
        }
    }

    public var colorStyle: VideoColorStyle {
        didSet {
            guard colorStyle != oldValue else { return }
            defaults.set(colorStyle.rawValue, forKey: Self.colorStyleKey)
            clearComparisonIfAllOff()
        }
    }

    public var sdrToHDR: Bool {
        didSet {
            guard sdrToHDR != oldValue else { return }
            defaults.set(sdrToHDR, forKey: Self.sdrToHDRKey)
            clearComparisonIfAllOff()
        }
    }

    public var hdrStrength: HDRStrength {
        didSet {
            guard hdrStrength != oldValue else { return }
            defaults.set(hdrStrength.rawValue, forKey: Self.hdrStrengthKey)
        }
    }

    public var hdrDynamicMetadataEnabled: Bool {
        didSet {
            guard hdrDynamicMetadataEnabled != oldValue else { return }
            defaults.set(hdrDynamicMetadataEnabled, forKey: Self.hdrDynamicMetadataKey)
        }
    }

    public var hdrToneMappingForSDRDisplay: Bool {
        didSet {
            guard hdrToneMappingForSDRDisplay != oldValue else { return }
            defaults.set(hdrToneMappingForSDRDisplay, forKey: Self.hdrToneMappingKey)
        }
    }

    public var antiRingingEnabled: Bool {
        didSet {
            guard antiRingingEnabled != oldValue else { return }
            defaults.set(antiRingingEnabled, forKey: Self.antiRingingKey)
        }
    }

    public var chromaMode: ChromaUpscaleMode {
        didSet {
            guard chromaMode != oldValue else { return }
            defaults.set(chromaMode.rawValue, forKey: Self.chromaModeKey)
        }
    }

    public var autoCropLetterbox: Bool {
        didSet {
            guard autoCropLetterbox != oldValue else { return }
            defaults.set(autoCropLetterbox, forKey: Self.autoCropKey)
            clearComparisonIfAllOff()
        }
    }

    public var fineTune: VideoColorFineTune {
        didSet {
            guard fineTune != oldValue else { return }
            if let data = try? JSONEncoder().encode(fineTune) {
                defaults.set(data, forKey: Self.fineTuneKey)
            }
            clearComparisonIfAllOff()
        }
    }

    /// Ephemeral player session controls (never persisted across app launches).
    public var compareSplitEnabled: Bool = false
    public var splitPosition: Double = 0.5
    public var isHoldingOriginal: Bool = false
    public var isHDRDisplayAvailable: Bool = true
    public var runtimeDecision: VideoEnhancementRuntimeDecision = .disabled
    public var telemetry: VideoEnhancementTelemetry = .init()
    public private(set) var activeSubjectProfileID: String?

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let raw = defaults.string(forKey: Self.presetKey),
           let loaded = VideoEnhancementPreset.fromStoredValue(raw) {
            self.preset = loaded
        } else {
            self.preset = .off
        }
        self.autoThermalProtection = defaults.object(forKey: Self.thermalProtectionKey) != nil
            ? defaults.bool(forKey: Self.thermalProtectionKey)
            : true
        self.skipWhenUnneeded = defaults.object(forKey: Self.skipUnneededKey) != nil
            ? defaults.bool(forKey: Self.skipUnneededKey)
            : true
        if let raw = defaults.string(forKey: Self.debandStrengthKey),
           let loaded = DebandStrength(rawValue: raw) {
            self.debandStrength = loaded
        } else {
            self.debandStrength = defaults.bool(forKey: Self.debandingKey) ? .medium : .off
        }
        if let raw = defaults.string(forKey: Self.colorStyleKey),
           let loaded = VideoColorStyle(rawValue: raw) {
            self.colorStyle = loaded
        } else {
            self.colorStyle = .natural
        }
        self.sdrToHDR = defaults.bool(forKey: Self.sdrToHDRKey)
        if let raw = defaults.string(forKey: Self.hdrStrengthKey),
           let loaded = HDRStrength(rawValue: raw) {
            self.hdrStrength = loaded
        } else {
            self.hdrStrength = .medium
        }
        self.hdrDynamicMetadataEnabled = defaults.object(forKey: Self.hdrDynamicMetadataKey) != nil
            ? defaults.bool(forKey: Self.hdrDynamicMetadataKey)
            : true
        self.hdrToneMappingForSDRDisplay = defaults.object(forKey: Self.hdrToneMappingKey) != nil
            ? defaults.bool(forKey: Self.hdrToneMappingKey)
            : true
        self.antiRingingEnabled = defaults.object(forKey: Self.antiRingingKey) != nil
            ? defaults.bool(forKey: Self.antiRingingKey)
            : true
        if let raw = defaults.string(forKey: Self.chromaModeKey),
           let loaded = ChromaUpscaleMode(rawValue: raw) {
            self.chromaMode = loaded
        } else {
            self.chromaMode = .highCovariance
        }
        self.autoCropLetterbox = defaults.bool(forKey: Self.autoCropKey)
        if let data = defaults.data(forKey: Self.fineTuneKey),
           let decoded = try? JSONDecoder().decode(VideoColorFineTune.self, from: data) {
            self.fineTune = decoded
        } else {
            self.fineTune = .neutral
        }
    }

    public var configuration: VideoEnhancementConfiguration {
        VideoEnhancementConfiguration(
            preset: preset,
            autoThermalProtection: autoThermalProtection,
            skipWhenUnneeded: skipWhenUnneeded,
            debandStrength: debandStrength,
            colorStyle: colorStyle,
            sdrToHDR: sdrToHDR,
            hdrStrength: hdrStrength,
            hdrDynamicMetadataEnabled: hdrDynamicMetadataEnabled,
            hdrToneMappingForSDRDisplay: hdrToneMappingForSDRDisplay,
            antiRingingEnabled: antiRingingEnabled,
            chromaMode: chromaMode,
            autoCropLetterbox: autoCropLetterbox,
            fineTune: fineTune
        )
    }

    public var hasAnyRequestedEnhancement: Bool {
        configuration.hasAnyRequestedEnhancement
    }

    /// Toolbar / HUD badge reflecting active enhancement features.
    public var activeToolbarBadge: String {
        if runtimeDecision.isActive {
            var parts: [String] = []
            if runtimeDecision.effectivePreset != .off,
               let badge = runtimeDecision.effectivePreset.activeBadge {
                parts.append(badge)
            }
            if runtimeDecision.effectiveSDRToHDR {
                parts.append(runtimeDecision.usesDolbyVisionDynamicMetadata ? "DV8.4" : "HDR")
            } else if runtimeDecision.nativeHDRHandling == .dynamicToneMapToSDR {
                parts.append("HDR映射")
            }
            if parts.isEmpty, runtimeDecision.effectiveDebandStrength != .off { parts.append("去色带") }
            if parts.isEmpty, runtimeDecision.effectiveColorStyle != .natural {
                parts.append(runtimeDecision.effectiveColorStyle.compactTitle)
            }
            if parts.isEmpty, runtimeDecision.effectiveAutoCropLetterbox { parts.append("去黑边") }
            if !parts.isEmpty { return parts.joined(separator: "·") }
        }
        return preset.activeBadge ?? "画质"
    }

    // MARK: - Per-Subject Remembered Device Profiles

    public func hasSavedProfile(for subjectID: String) -> Bool {
        guard !subjectID.isEmpty else { return false }
        return loadSubjectProfiles()[subjectID] != nil
    }

    public func saveCurrentProfile(for subjectID: String) {
        guard !subjectID.isEmpty else { return }
        var map = loadSubjectProfiles()
        map[subjectID] = configuration
        if map.count > 120 {
            let excess = map.count - 120
            for key in map.keys.sorted().prefix(excess) where key != subjectID {
                map.removeValue(forKey: key)
            }
        }
        persistSubjectProfiles(map)
        activeSubjectProfileID = subjectID
    }

    public func clearSavedProfile(for subjectID: String) {
        guard !subjectID.isEmpty else { return }
        var map = loadSubjectProfiles()
        map.removeValue(forKey: subjectID)
        persistSubjectProfiles(map)
        if activeSubjectProfileID == subjectID {
            activeSubjectProfileID = nil
        }
    }

    /// Applies a saved per-subject profile if one exists without overwriting global defaults unnecessarily.
    @discardableResult
    public func applySavedProfileIfPresent(for subjectID: String) -> Bool {
        guard !subjectID.isEmpty, let saved = loadSubjectProfiles()[subjectID] else {
            activeSubjectProfileID = nil
            return false
        }
        preset = saved.preset
        debandStrength = saved.debandStrength
        colorStyle = saved.colorStyle
        sdrToHDR = saved.sdrToHDR
        hdrStrength = saved.hdrStrength
        hdrDynamicMetadataEnabled = saved.hdrDynamicMetadataEnabled
        antiRingingEnabled = saved.antiRingingEnabled
        chromaMode = saved.chromaMode
        autoCropLetterbox = saved.autoCropLetterbox
        fineTune = saved.fineTune
        activeSubjectProfileID = subjectID
        return true
    }

    private func loadSubjectProfiles() -> [String: VideoEnhancementConfiguration] {
        guard let data = defaults.data(forKey: Self.subjectProfilesKey),
              let map = try? JSONDecoder().decode([String: VideoEnhancementConfiguration].self, from: data)
        else { return [:] }
        return map
    }

    private func persistSubjectProfiles(_ map: [String: VideoEnhancementConfiguration]) {
        if let data = try? JSONEncoder().encode(map) {
            defaults.set(data, forKey: Self.subjectProfilesKey)
        }
    }

    public func resetFineTune() {
        fineTune = .neutral
    }

    public func resetEphemeralComparison() {
        compareSplitEnabled = false
        splitPosition = 0.5
        isHoldingOriginal = false
    }

    public func toggleHoldOriginal() {
        guard hasAnyRequestedEnhancement else { return }
        isHoldingOriginal.toggle()
    }

    private func clearComparisonIfAllOff() {
        if !hasAnyRequestedEnhancement {
            compareSplitEnabled = false
            isHoldingOriginal = false
        }
    }
}
