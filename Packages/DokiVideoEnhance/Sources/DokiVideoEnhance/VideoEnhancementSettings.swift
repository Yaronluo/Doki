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

/// Human-friendly clarity & super-resolution presets tuned for low GPU cost and visible anime quality.
public enum VideoEnhancementPreset: String, CaseIterable, Codable, Hashable, Sendable, Identifiable {
    case off
    case clarity
    case animeUpscale
    case retroRestore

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
        case .clarity: "轻锐清晰（推荐）"
        case .animeUpscale: "动漫超分"
        case .retroRestore: "老番修复"
        }
    }

    public var compactTitle: String {
        switch self {
        case .off: "原画"
        case .clarity: "清晰"
        case .animeUpscale: "超分"
        case .retroRestore: "修复"
        }
    }

    /// Short toolbar badge shown when enhancement is active; `nil` when off.
    public var activeBadge: String? {
        switch self {
        case .off: nil
        case .clarity: "清晰"
        case .animeUpscale: "超分"
        case .retroRestore: "修复"
        }
    }

    public var subtitle: String {
        switch self {
        case .off:
            "原画直出，零额外 GPU 开销"
        case .clarity:
            "单 Pass 亮度引导色度抗锯齿 + 自适应对比度锐化（CAS）+ 墨线精修 · 极低功耗，1080p 番剧推荐"
        case .animeUpscale:
            "ArtCNN C4F16 纯亮度 2× 动漫超分 + 色度抗锯齿 · 零 4K 显存占用，低清源与大屏放大"
        case .retroRestore:
            "ArtCNN C4F16_DS 联合去噪锐化 2× 修复 · 清除流媒体压制噪点与蚊噪并还原清晰线条"
        }
    }

    public func menuSubtitle(for platform: VideoEnhancementPlatform = .current) -> String {
        switch (self, platform) {
        case (.off, _):
            return "原生视频直出"
        case (.clarity, _):
            return "色度抗锯齿 + 单 Pass 轻锐化 · 极省电"
        case (.animeUpscale, .tvOS):
            return "ArtCNN 2× 动漫超分 · 4K 大屏推荐"
        case (.animeUpscale, _):
            return "ArtCNN 2× 超分 · 1080p 视口自动轻锐"
        case (.retroRestore, _):
            return "ArtCNN_DS 去噪锐化 · 流媒体与老番修复"
        }
    }

    /// Next lighter preset used when thermal or frame-budget protection downgrades quality.
    public var downgraded: VideoEnhancementPreset {
        switch self {
        case .retroRestore: .clarity
        case .animeUpscale: .clarity
        case .clarity: .off
        case .off: .off
        }
    }
}

/// Internal render engine selected automatically by `VideoEnhancementPolicy` (not exposed in user UI).
public enum VideoEnhancementEngine: String, CaseIterable, Codable, Hashable, Sendable, Identifiable {
    case fusedMetal
    case anime4kMetal
    case appleLowLatencyML

    public var id: String { rawValue }

    public var compactTitle: String {
        switch self {
        case .fusedMetal: "Metal 轻锐"
        case .anime4kMetal: "ArtCNN"
        case .appleLowLatencyML: "Apple ML"
        }
    }
}

/// Highlight expansion strength for native EDR HDR (iOS/macOS) and BT.2408 HLG HDR (tvOS).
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

    /// Share of remaining headroom above reference white reached by SDR peak white (tvOS HLG curve).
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
            return "峰值约 \(peakNits) nits · BT.2020 HLG"
        case .iOS, .macOS:
            return String(format: "高光最高 %.2g× · 原生 EDR", edrBoost)
        }
    }
}

/// Lightweight Metal post-grading preset fused into the final render pass at near-zero extra cost.
public enum VideoColorStyle: String, CaseIterable, Codable, Hashable, Sendable, Identifiable {
    case natural
    case animePop
    case nightEyeCare

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .natural: "原色直出"
        case .animePop: "影院通透"
        case .nightEyeCare: "深夜护眼"
        }
    }

    public var compactTitle: String {
        switch self {
        case .natural: "原色"
        case .animePop: "通透"
        case .nightEyeCare: "护眼"
        }
    }

    public var subtitle: String {
        switch self {
        case .natural: "忠实片源原始色彩"
        case .animePop: "局部微对比度 + 赛璐璐色彩通透增强，SDR 与 HDR 屏均有立体层次"
        case .nightEyeCare: "柔化刺眼纯白闪光并微调暖色温，暗光观影更舒适"
        }
    }
}

/// Device-local video enhancement configuration. Intentionally excluded from SyncServer
/// because optimal quality differs drastically between Apple TV 4K, Air M2, and iPhone 17.
public struct VideoEnhancementConfiguration: Codable, Hashable, Sendable {
    public var preset: VideoEnhancementPreset
    public var autoThermalProtection: Bool
    public var skipWhenUnneeded: Bool
    public var debandingEnabled: Bool
    public var colorStyle: VideoColorStyle
    public var sdrToHDR: Bool
    public var hdrStrength: HDRStrength

    public init(
        preset: VideoEnhancementPreset = .off,
        autoThermalProtection: Bool = true,
        skipWhenUnneeded: Bool = true,
        debandingEnabled: Bool = false,
        colorStyle: VideoColorStyle = .natural,
        sdrToHDR: Bool = false,
        hdrStrength: HDRStrength = .medium
    ) {
        self.preset = preset
        self.autoThermalProtection = autoThermalProtection
        self.skipWhenUnneeded = skipWhenUnneeded
        self.debandingEnabled = debandingEnabled
        self.colorStyle = colorStyle
        self.sdrToHDR = sdrToHDR
        self.hdrStrength = hdrStrength
    }

    public var hasAnyRequestedEnhancement: Bool {
        preset != .off
            || debandingEnabled
            || colorStyle != .natural
            || sdrToHDR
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
    public static let colorStyleKey = "doki.local.videoEnhance.v1.colorStyle"
    public static let sdrToHDRKey = "doki.local.videoEnhance.v1.sdrToHDR"
    public static let hdrStrengthKey = "doki.local.videoEnhance.v1.hdrStrength"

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

    public var debandingEnabled: Bool {
        didSet {
            guard debandingEnabled != oldValue else { return }
            defaults.set(debandingEnabled, forKey: Self.debandingKey)
            clearComparisonIfAllOff()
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

    /// Ephemeral player session controls (never persisted across app launches).
    public var compareSplitEnabled: Bool = false
    public var splitPosition: Double = 0.5
    public var isHoldingOriginal: Bool = false
    public var isHDRDisplayAvailable: Bool = true
    public var runtimeDecision: VideoEnhancementRuntimeDecision = .disabled

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let raw = defaults.string(forKey: Self.presetKey),
           let loaded = VideoEnhancementPreset.fromStoredValue(raw) {
            self.preset = loaded
        } else {
            self.preset = .off
        }
        if defaults.object(forKey: Self.thermalProtectionKey) != nil {
            self.autoThermalProtection = defaults.bool(forKey: Self.thermalProtectionKey)
        } else {
            self.autoThermalProtection = true
        }
        if defaults.object(forKey: Self.skipUnneededKey) != nil {
            self.skipWhenUnneeded = defaults.bool(forKey: Self.skipUnneededKey)
        } else {
            self.skipWhenUnneeded = true
        }
        self.debandingEnabled = defaults.bool(forKey: Self.debandingKey)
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
    }

    public var configuration: VideoEnhancementConfiguration {
        VideoEnhancementConfiguration(
            preset: preset,
            autoThermalProtection: autoThermalProtection,
            skipWhenUnneeded: skipWhenUnneeded,
            debandingEnabled: debandingEnabled,
            colorStyle: colorStyle,
            sdrToHDR: sdrToHDR,
            hdrStrength: hdrStrength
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
            if runtimeDecision.effectiveSDRToHDR { parts.append("HDR") }
            if parts.isEmpty, runtimeDecision.effectiveDebanding { parts.append("去色带") }
            if parts.isEmpty, runtimeDecision.effectiveColorStyle != .natural {
                parts.append(runtimeDecision.effectiveColorStyle.compactTitle)
            }
            if !parts.isEmpty { return parts.joined(separator: "·") }
        }
        return preset.activeBadge ?? "画质"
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
