@preconcurrency import AVFoundation
import CoreMedia
import Foundation
import MediaToolbox
import Observation
import os

/// Audio post-processing profile powered by `MTAudioProcessingTap` + lock-free Float32 DSP.
public enum AudioEnhancementMode: String, CaseIterable, Codable, Hashable, Sendable, Identifiable {
    case standard
    case vocalClarity
    case cinemaSpatial
    case animeLive
    case nightMode

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .standard: "标准原声"
        case .vocalClarity: "人声清晰"
        case .cinemaSpatial: "影院空间声场"
        case .animeLive: "音乐 / Live 现场"
        case .nightMode: "深夜防炸耳"
        }
    }

    public var compactTitle: String {
        switch self {
        case .standard: "原声"
        case .vocalClarity: "人声"
        case .cinemaSpatial: "影院"
        case .animeLive: "音乐"
        case .nightMode: "深夜"
        }
    }

    public var subtitle: String {
        switch self {
        case .standard: "保留原始音频动态与声道平衡"
        case .vocalClarity: "增强 1.5–4 kHz 对白清晰度并收敛低频混响"
        case .cinemaSpatial: "针对 2.0 番剧源做中侧声场拓展 + 耳机自然交叉馈送 + 柔和低频下潜"
        case .animeLive: "提升乐器高频空气感与温暖低频，适合 OP/ED 与音乐番"
        case .nightMode: "双段动态压缩 + 软限幅，抬升轻声对白并抑制打斗/OP 爆音"
        }
    }
}

/// Controls Apple Spatial Audio (`AVPlayerItem.allowedAudioSpatializationFormats`) across macOS, iOS, and tvOS.
public enum AudioSpatializationPreference: String, CaseIterable, Codable, Hashable, Sendable, Identifiable {
    case automatic
    case multichannelOnly
    case off

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .automatic: "自动空间音频（推荐）"
        case .multichannelOnly: "仅杜比全景声 / 多声道"
        case .off: "关闭空间音频（纯立体声）"
        }
    }

    public var compactTitle: String {
        switch self {
        case .automatic: "自动"
        case .multichannelOnly: "仅多声道"
        case .off: "关闭"
        }
    }

    public var subtitle: String {
        switch self {
        case .automatic: "多声道/杜比全景声与立体声均允许系统空间化（AirPods / HomePod / 扬声器）"
        case .multichannelOnly: "仅对 5.1 / 7.1 / Dolby Atmos 启用空间音频，2.0 保持纯立体声"
        case .off: "禁用系统空间化，所有音轨原样直出"
        }
    }

    public var avSpatializationFormats: AVAudioSpatializationFormats {
        switch self {
        case .automatic: .monoStereoAndMultichannel
        case .multichannelOnly: .multichannel
        case .off: []
        }
    }
}

/// Complete device-local audio enhancement parameters.
public struct AudioEnhancementConfiguration: Codable, Hashable, Sendable {
    public var mode: AudioEnhancementMode
    public var gain: Double // 1.0...2.0
    public var syncOffsetMs: Int // -500...+500 (negative = delay video, positive = delay audio)
    public var spatialization: AudioSpatializationPreference
    public var autoLoudnessNormalization: Bool
    public var protectMultichannelPassthrough: Bool

    public init(
        mode: AudioEnhancementMode = .standard,
        gain: Double = 1.0,
        syncOffsetMs: Int = 0,
        spatialization: AudioSpatializationPreference = .automatic,
        autoLoudnessNormalization: Bool = false,
        protectMultichannelPassthrough: Bool = true
    ) {
        self.mode = mode
        self.gain = min(max(gain, 1.0), 2.0)
        self.syncOffsetMs = min(max(syncOffsetMs, -500), 500)
        self.spatialization = spatialization
        self.autoLoudnessNormalization = autoLoudnessNormalization
        self.protectMultichannelPassthrough = protectMultichannelPassthrough
    }

    public var requiresAudioTap: Bool {
        mode != .standard || gain > 1.01 || syncOffsetMs > 0 || autoLoudnessNormalization
    }

    public var isDefault: Bool {
        mode == .standard
            && abs(gain - 1.0) < 0.01
            && syncOffsetMs == 0
            && !autoLoudnessNormalization
    }
}

/// Observable device-local store for audio enhancement, Dolby Atmos protection & spatial audio preferences.
@MainActor
@Observable
public final class AudioEnhancementStore {
    public static let shared = AudioEnhancementStore()

    public static let modeKey = "doki.local.audioEnhance.v1.mode"
    public static let gainKey = "doki.local.audioEnhance.v1.gain"
    public static let spatializationKey = "doki.local.audioEnhance.v3.spatialization"
    public static let loudnessKey = "doki.local.audioEnhance.v3.autoLoudness"
    public static let protectMultichannelKey = "doki.local.audioEnhance.v3.protectMultichannel"

    private let defaults: UserDefaults

    public var mode: AudioEnhancementMode {
        didSet {
            guard mode != oldValue else { return }
            defaults.set(mode.rawValue, forKey: Self.modeKey)
        }
    }

    public var gain: Double {
        didSet {
            let clamped = min(max(gain, 1.0), 2.0)
            if clamped != gain { gain = clamped; return }
            guard gain != oldValue else { return }
            defaults.set(gain, forKey: Self.gainKey)
        }
    }

    public var spatialization: AudioSpatializationPreference {
        didSet {
            guard spatialization != oldValue else { return }
            defaults.set(spatialization.rawValue, forKey: Self.spatializationKey)
        }
    }

    public var autoLoudnessNormalization: Bool {
        didSet {
            guard autoLoudnessNormalization != oldValue else { return }
            defaults.set(autoLoudnessNormalization, forKey: Self.loudnessKey)
        }
    }

    public var protectMultichannelPassthrough: Bool {
        didSet {
            guard protectMultichannelPassthrough != oldValue else { return }
            defaults.set(protectMultichannelPassthrough, forKey: Self.protectMultichannelKey)
        }
    }

    /// Per-session audio/video sync fine-tuning in milliseconds (-500...+500).
    public var syncOffsetMs: Int = 0 {
        didSet {
            let clamped = min(max(syncOffsetMs, -500), 500)
            if clamped != syncOffsetMs { syncOffsetMs = clamped }
        }
    }

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let raw = defaults.string(forKey: Self.modeKey),
           let loaded = AudioEnhancementMode(rawValue: raw) {
            self.mode = loaded
        } else {
            self.mode = .standard
        }
        let storedGain = defaults.object(forKey: Self.gainKey) as? Double ?? 1.0
        self.gain = min(max(storedGain, 1.0), 2.0)
        if let raw = defaults.string(forKey: Self.spatializationKey),
           let loaded = AudioSpatializationPreference(rawValue: raw) {
            self.spatialization = loaded
        } else {
            self.spatialization = .automatic
        }
        self.autoLoudnessNormalization = defaults.bool(forKey: Self.loudnessKey)
        self.protectMultichannelPassthrough = defaults.object(forKey: Self.protectMultichannelKey) != nil
            ? defaults.bool(forKey: Self.protectMultichannelKey)
            : true
    }

    public var configuration: AudioEnhancementConfiguration {
        AudioEnhancementConfiguration(
            mode: mode,
            gain: gain,
            syncOffsetMs: syncOffsetMs,
            spatialization: spatialization,
            autoLoudnessNormalization: autoLoudnessNormalization,
            protectMultichannelPassthrough: protectMultichannelPassthrough
        )
    }

    public func resetSessionSyncOffset() {
        syncOffsetMs = 0
    }
}

/// Real-time lock-free-friendly Float32 PCM audio processor:
/// - Zero mutex blocking on the CoreAudio render thread (non-blocking `withLockIfAvailable` config snapshot read).
/// - Multi-band EQ (`vocalClarity`, `animeLive`), stereo Mid-Side spatializer + headphone crossfeed (`cinemaSpatial`),
///   dual-band dynamic range compression (`nightMode`), EBU R128-style gated loudness leveling (`autoLoudnessNormalization`),
///   soft-knee peak limiter, and zero-allocation positive delay ring buffer.
public final class AudioDSPProcessor: @unchecked Sendable {
    private struct BiquadState {
        var b0: Float = 1, b1: Float = 0, b2: Float = 0, a1: Float = 0, a2: Float = 0
        var z1: Float = 0, z2: Float = 0

        mutating func reset() { z1 = 0; z2 = 0 }

        @inline(__always)
        mutating func process(_ x: Float) -> Float {
            let y = b0 * x + z1
            z1 = b1 * x - a1 * y + z2
            z2 = b2 * x - a2 * y
            return y
        }
    }

    private struct ConfigSnapshot: Sendable {
        var mode: AudioEnhancementMode
        var gain: Float
        var syncOffsetMs: Int
        var autoLoudness: Bool
    }

    // Control-plane lock ONLY touched briefly on configuration updates; audio render thread uses
    // non-blocking `withLockIfAvailable` to pick up the newest snapshot without ever priority-inverting!
    private let configLock = OSAllocatedUnfairLock<ConfigSnapshot>(
        initialState: ConfigSnapshot(mode: .standard, gain: 1.0, syncOffsetMs: 0, autoLoudness: false)
    )
    private var activeSnapshot = ConfigSnapshot(mode: .standard, gain: 1.0, syncOffsetMs: 0, autoLoudness: false)

    // Audio-thread-owned DSP state (never touched by UI thread during playback)
    private var sampleRate: Double = 48_000
    private var channelCount: Int = 2
    private var lowCutFilters: [BiquadState] = []
    private var presenceFilters: [BiquadState] = []
    private var lowShelfFilters: [BiquadState] = []
    private var airShelfFilters: [BiquadState] = []
    private var subBandSplitFilters: [BiquadState] = []
    private var crossfeedLPFLeft = BiquadState()
    private var crossfeedLPFRight = BiquadState()

    private var lowBandEnvelope: Float = 0
    private var highBandEnvelope: Float = 0
    private var loudnessMeanSquare: Float = 0.015 // ~ -18 dBFS anchor
    private var smoothedLoudnessGain: Float = 1.0

    private var delayLines: [[Float]] = []
    private var delayWriteIndex: Int = 0

    public init(configuration: AudioEnhancementConfiguration = .init()) {
        updateConfiguration(configuration)
        reconfigureDSP(sampleRate: 48_000, channels: 2)
    }

    public func updateConfiguration(_ next: AudioEnhancementConfiguration) {
        let snap = ConfigSnapshot(
            mode: next.mode,
            gain: Float(next.gain),
            syncOffsetMs: next.syncOffsetMs,
            autoLoudness: next.autoLoudnessNormalization
        )
        configLock.withLock { $0 = snap }
        activeSnapshot = snap
    }

    public func prepare(sampleRate: Double, channels: Int) {
        reconfigureDSP(sampleRate: max(8_000, sampleRate), channels: max(1, min(8, channels)))
    }

    public func resetState() {
        for i in lowCutFilters.indices { lowCutFilters[i].reset() }
        for i in presenceFilters.indices { presenceFilters[i].reset() }
        for i in lowShelfFilters.indices { lowShelfFilters[i].reset() }
        for i in airShelfFilters.indices { airShelfFilters[i].reset() }
        for i in subBandSplitFilters.indices { subBandSplitFilters[i].reset() }
        crossfeedLPFLeft.reset()
        crossfeedLPFRight.reset()
        lowBandEnvelope = 0
        highBandEnvelope = 0
        loudnessMeanSquare = 0.015
        smoothedLoudnessGain = 1.0
        for ch in delayLines.indices {
            for s in delayLines[ch].indices { delayLines[ch][s] = 0 }
        }
        delayWriteIndex = 0
    }

    /// Processes all non-interleaved Float32 channels together (enables stereo Mid-Side spatial & crossfeed
    /// in addition to per-channel EQ, EBU R128 loudness leveling, dual-band DRC, and positive delay).
    public func processChannels(_ buffers: [UnsafeMutablePointer<Float>], frameCount: Int) {
        guard frameCount > 0, !buffers.isEmpty else { return }
        if let latest = configLock.withLockIfAvailable({ $0 }) {
            activeSnapshot = latest
        }
        let cfg = activeSnapshot

        // 1) Stereo Mid-Side Cinema Spatialization + Gentle Headphone Crossfeed (2.0 streams only)
        if cfg.mode == .cinemaSpatial && buffers.count == 2 {
            let left = buffers[0]
            let right = buffers[1]
            let width: Float = 1.32
            let crossAmount: Float = 0.14
            for i in 0..<frameCount {
                let l = left[i]
                let r = right[i]
                let mid = 0.5 * (l + r)
                let side = 0.5 * (l - r) * width
                var outL = mid + side
                var outR = mid - side
                // Subtle low-pass binaural crossfeed prevents harsh hard-panned headphone fatigue
                let xfL = crossfeedLPFLeft.process(outR) * crossAmount
                let xfR = crossfeedLPFRight.process(outL) * crossAmount
                outL = outL * (1.0 - crossAmount * 0.5) + xfL
                outR = outR * (1.0 - crossAmount * 0.5) + xfR
                left[i] = outL
                right[i] = outR
            }
        }

        // 2) Per-channel delay, EQ, EBU R128 loudness leveling, dual-band DRC & soft-knee peak limiter
        for (idx, ptr) in buffers.enumerated() {
            processChannelInternal(idx, samples: ptr, frameCount: frameCount, cfg: cfg, totalChannels: buffers.count)
        }
    }

    /// Processes a single channel buffer in-place (`Float32`). Preserves compatibility with single-channel unit tests.
    public func processChannel(_ channelIndex: Int, samples: UnsafeMutablePointer<Float>, frameCount: Int) {
        guard frameCount > 0 else { return }
        if let latest = configLock.withLockIfAvailable({ $0 }) {
            activeSnapshot = latest
        }
        processChannelInternal(
            channelIndex,
            samples: samples,
            frameCount: frameCount,
            cfg: activeSnapshot,
            totalChannels: max(channelCount, channelIndex + 1)
        )
    }

    private func processChannelInternal(
        _ channelIndex: Int,
        samples: UnsafeMutablePointer<Float>,
        frameCount: Int,
        cfg: ConfigSnapshot,
        totalChannels: Int
    ) {
        let ch = min(max(0, channelIndex), max(0, channelCount - 1))
        let positiveMs = max(0, cfg.syncOffsetMs)
        let lineCap = delayLines.first?.count ?? 0
        let dSamples = min(max(0, lineCap - 1), Int((Double(positiveMs) / 1000.0 * sampleRate).rounded()))

        // Positive audio delay ring buffer (zero allocations)
        if dSamples > 0 && lineCap > dSamples && ch < delayLines.count {
            var writeIdx = delayWriteIndex
            for i in 0..<frameCount {
                let input = samples[i]
                let readIdx = (writeIdx + lineCap - dSamples) % lineCap
                let delayed = delayLines[ch][readIdx]
                delayLines[ch][writeIdx] = input
                writeIdx = (writeIdx + 1) % lineCap
                samples[i] = delayed
            }
            if ch == totalChannels - 1 || ch == channelCount - 1 {
                delayWriteIndex = writeIdx
            }
        }

        let gain = cfg.gain
        let mode = cfg.mode
        let loudnessOn = cfg.autoLoudness
        guard mode != .standard || gain > 1.005 || loudnessOn else { return }
        guard ch < lowCutFilters.count, ch < presenceFilters.count else { return }

        // EBU R128-style gated short-term RMS loudness tracker (-18 dBFS target, ±8 dB gentle range)
        if loudnessOn && ch == 0 {
            var blockEnergy: Float = 0
            for i in 0..<frameCount {
                let s = samples[i]
                blockEnergy += s * s
            }
            let blockMS = blockEnergy / Float(frameCount)
            // Gate out silence below -50 dBFS (1e-5) so quiet pauses never pump background hiss!
            if blockMS > 1e-5 {
                let alpha = min(0.25, Float(frameCount) / Float(sampleRate * 1.8))
                loudnessMeanSquare = loudnessMeanSquare * (1.0 - alpha) + blockMS * alpha
                let currentRMS = sqrtf(max(loudnessMeanSquare, 1e-6))
                let targetRMS: Float = 0.14 // ~ -17 dBFS cinema dialogue reference
                let desired = min(max(targetRMS / currentRMS, 0.45), 2.40)
                smoothedLoudnessGain = smoothedLoudnessGain * 0.85 + desired * 0.15
            }
        }
        let loudnessMultiplier: Float = loudnessOn ? smoothedLoudnessGain : 1.0

        let attackLow: Float = expf(-1.0 / Float(sampleRate * 0.010))
        let releaseLow: Float = expf(-1.0 / Float(sampleRate * 0.220))
        let attackHigh: Float = expf(-1.0 / Float(sampleRate * 0.005))
        let releaseHigh: Float = expf(-1.0 / Float(sampleRate * 0.140))

        for i in 0..<frameCount {
            var s = samples[i]

            switch mode {
            case .standard:
                break
            case .vocalClarity:
                s = lowCutFilters[ch].process(s)
                s = presenceFilters[ch].process(s)
            case .cinemaSpatial:
                s = lowShelfFilters[ch].process(s)
            case .animeLive:
                s = lowShelfFilters[ch].process(s)
                s = airShelfFilters[ch].process(s)
            case .nightMode:
                // Dual-band compression: tame sub-220Hz explosions independently from mid/high dialogue
                // so loud bass bursts never pump/duck character voices!
                let lowPart = subBandSplitFilters[ch].process(s)
                let highPart = s - lowPart

                let absLow = abs(lowPart)
                lowBandEnvelope = absLow > lowBandEnvelope
                    ? (attackLow * lowBandEnvelope + (1.0 - attackLow) * absLow)
                    : (releaseLow * lowBandEnvelope + (1.0 - releaseLow) * absLow)
                let lowThresh: Float = 0.10
                let lowGain: Float = lowBandEnvelope > lowThresh
                    ? (lowThresh * powf(lowBandEnvelope / lowThresh, 0.20) / max(lowBandEnvelope, 1e-4))
                    : 1.0

                let absHigh = abs(highPart)
                highBandEnvelope = absHigh > highBandEnvelope
                    ? (attackHigh * highBandEnvelope + (1.0 - attackHigh) * absHigh)
                    : (releaseHigh * highBandEnvelope + (1.0 - releaseHigh) * absHigh)
                let highThresh: Float = 0.14
                let highGain: Float = highBandEnvelope > highThresh
                    ? (highThresh * powf(highBandEnvelope / highThresh, 0.28) / max(highBandEnvelope, 1e-4)) * 1.45
                    : 1.45

                s = lowPart * lowGain + highPart * highGain
            }

            s *= gain * loudnessMultiplier
            if abs(s) > 0.85 {
                s = tanhf(s)
            }
            samples[i] = min(max(s, -0.99), 0.99)
        }
    }

    private func reconfigureDSP(sampleRate: Double, channels: Int) {
        self.sampleRate = sampleRate
        self.channelCount = channels
        lowCutFilters = (0..<channels).map { _ in Self.highPass(freq: 110, sampleRate: sampleRate) }
        presenceFilters = (0..<channels).map { _ in Self.peakingEQ(freq: 2400, q: 0.9, gainDB: 4.0, sampleRate: sampleRate) }
        lowShelfFilters = (0..<channels).map { _ in Self.lowShelf(freq: 105, gainDB: 3.0, sampleRate: sampleRate) }
        airShelfFilters = (0..<channels).map { _ in Self.highShelf(freq: 6500, gainDB: 2.8, sampleRate: sampleRate) }
        subBandSplitFilters = (0..<channels).map { _ in Self.lowPass(freq: 220, sampleRate: sampleRate) }
        crossfeedLPFLeft = Self.lowPass(freq: 700, sampleRate: sampleRate)
        crossfeedLPFRight = Self.lowPass(freq: 700, sampleRate: sampleRate)
        let lineSize = max(48_000, Int((sampleRate * 0.6).rounded()) + 16)
        delayLines = (0..<channels).map { _ in [Float](repeating: 0, count: lineSize) }
        delayWriteIndex = 0
        lowBandEnvelope = 0
        highBandEnvelope = 0
        loudnessMeanSquare = 0.015
        smoothedLoudnessGain = 1.0
    }

    private static func highPass(freq: Double, sampleRate: Double) -> BiquadState {
        let w0 = 2.0 * Double.pi * freq / sampleRate
        let cosW = cos(w0)
        let alpha = sin(w0) / (2.0 * 0.7071)
        let a0 = 1.0 + alpha
        return BiquadState(
            b0: Float(((1.0 + cosW) / 2.0) / a0),
            b1: Float((-(1.0 + cosW)) / a0),
            b2: Float(((1.0 + cosW) / 2.0) / a0),
            a1: Float((-2.0 * cosW) / a0),
            a2: Float((1.0 - alpha) / a0)
        )
    }

    private static func lowPass(freq: Double, sampleRate: Double) -> BiquadState {
        let w0 = 2.0 * Double.pi * freq / sampleRate
        let cosW = cos(w0)
        let alpha = sin(w0) / (2.0 * 0.7071)
        let a0 = 1.0 + alpha
        return BiquadState(
            b0: Float(((1.0 - cosW) / 2.0) / a0),
            b1: Float((1.0 - cosW) / a0),
            b2: Float(((1.0 - cosW) / 2.0) / a0),
            a1: Float((-2.0 * cosW) / a0),
            a2: Float((1.0 - alpha) / a0)
        )
    }

    private static func peakingEQ(freq: Double, q: Double, gainDB: Double, sampleRate: Double) -> BiquadState {
        let a = pow(10.0, gainDB / 40.0)
        let w0 = 2.0 * Double.pi * freq / sampleRate
        let cosW = cos(w0)
        let alpha = sin(w0) / (2.0 * q)
        let a0 = 1.0 + alpha / a
        return BiquadState(
            b0: Float((1.0 + alpha * a) / a0),
            b1: Float((-2.0 * cosW) / a0),
            b2: Float((1.0 - alpha * a) / a0),
            a1: Float((-2.0 * cosW) / a0),
            a2: Float((1.0 - alpha / a) / a0)
        )
    }

    private static func lowShelf(freq: Double, gainDB: Double, sampleRate: Double) -> BiquadState {
        let a = pow(10.0, gainDB / 40.0)
        let w0 = 2.0 * Double.pi * freq / sampleRate
        let cosW = cos(w0)
        let alpha = sin(w0) / 2.0 * sqrt(2.0)
        let twoSqrtAAlpha = 2.0 * sqrt(a) * alpha
        let a0 = (a + 1.0) + (a - 1.0) * cosW + twoSqrtAAlpha
        return BiquadState(
            b0: Float((a * ((a + 1.0) - (a - 1.0) * cosW + twoSqrtAAlpha)) / a0),
            b1: Float((2.0 * a * ((a - 1.0) - (a + 1.0) * cosW)) / a0),
            b2: Float((a * ((a + 1.0) - (a - 1.0) * cosW - twoSqrtAAlpha)) / a0),
            a1: Float((-2.0 * ((a - 1.0) + (a + 1.0) * cosW)) / a0),
            a2: Float(((a + 1.0) + (a - 1.0) * cosW - twoSqrtAAlpha) / a0)
        )
    }

    private static func highShelf(freq: Double, gainDB: Double, sampleRate: Double) -> BiquadState {
        let a = pow(10.0, gainDB / 40.0)
        let w0 = 2.0 * Double.pi * freq / sampleRate
        let cosW = cos(w0)
        let alpha = sin(w0) / 2.0 * sqrt(2.0)
        let twoSqrtAAlpha = 2.0 * sqrt(a) * alpha
        let a0 = (a + 1.0) - (a - 1.0) * cosW + twoSqrtAAlpha
        return BiquadState(
            b0: Float((a * ((a + 1.0) + (a - 1.0) * cosW + twoSqrtAAlpha)) / a0),
            b1: Float((-2.0 * a * ((a - 1.0) + (a + 1.0) * cosW)) / a0),
            b2: Float((a * ((a + 1.0) + (a - 1.0) * cosW - twoSqrtAAlpha)) / a0),
            a1: Float((2.0 * ((a - 1.0) - (a + 1.0) * cosW)) / a0),
            a2: Float(((a + 1.0) - (a - 1.0) * cosW - twoSqrtAAlpha) / a0)
        )
    }
}

/// Builds an `AVMutableAudioMix` attaching `MTAudioProcessingTap` with `AudioDSPProcessor`
/// for progressive MP4 / local media / compatible HLS tracks.
public enum AudioMixTapBuilder {
    private final class TapContext: @unchecked Sendable {
        let processor: AudioDSPProcessor
        var isFloat32 = false
        var isNonInterleaved = true
        init(processor: AudioDSPProcessor) {
            self.processor = processor
        }
    }

    public static func makeAudioMix(
        for tracks: [AVAssetTrack],
        processor: AudioDSPProcessor
    ) -> AVMutableAudioMix? {
        guard !tracks.isEmpty else { return nil }
        var params: [AVMutableAudioMixInputParameters] = []
        for track in tracks {
            let inputParams = AVMutableAudioMixInputParameters(track: track)
            let context = TapContext(processor: processor)
            let clientInfo = Unmanaged.passRetained(context).toOpaque()

            var callbacks = MTAudioProcessingTapCallbacks(
                version: kMTAudioProcessingTapCallbacksVersion_0,
                clientInfo: clientInfo,
                init: { tap, clientInfo, tapStorageOut in
                    tapStorageOut.pointee = clientInfo
                },
                finalize: { tap in
                    let raw = MTAudioProcessingTapGetStorage(tap)
                    Unmanaged<TapContext>.fromOpaque(raw).release()
                },
                prepare: { tap, _, processingFormat in
                    let ctx = Unmanaged<TapContext>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue()
                    let asbd = processingFormat.pointee
                    ctx.isFloat32 = (asbd.mFormatFlags & kAudioFormatFlagIsFloat) != 0
                        && asbd.mBitsPerChannel == 32
                    ctx.isNonInterleaved = (asbd.mFormatFlags & kAudioFormatFlagIsNonInterleaved) != 0
                    ctx.processor.prepare(sampleRate: asbd.mSampleRate, channels: Int(asbd.mChannelsPerFrame))
                },
                unprepare: { tap in
                    let ctx = Unmanaged<TapContext>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue()
                    ctx.processor.resetState()
                },
                process: { tap, numberFrames, _, bufferListInOut, numberFramesOut, flagsOut in
                    let status = MTAudioProcessingTapGetSourceAudio(
                        tap,
                        numberFrames,
                        bufferListInOut,
                        flagsOut,
                        nil,
                        numberFramesOut
                    )
                    guard status == noErr else { return }
                    let ctx = Unmanaged<TapContext>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue()
                    guard ctx.isFloat32 else { return }
                    let count = Int(numberFramesOut.pointee)
                    let buffers = UnsafeMutableAudioBufferListPointer(bufferListInOut)
                    if ctx.isNonInterleaved {
                        var ptrs: [UnsafeMutablePointer<Float>] = []
                        ptrs.reserveCapacity(buffers.count)
                        for buf in buffers {
                            if let data = buf.mData {
                                ptrs.append(data.assumingMemoryBound(to: Float.self))
                            }
                        }
                        ctx.processor.processChannels(ptrs, frameCount: count)
                    } else {
                        for (idx, buf) in buffers.enumerated() {
                            guard let data = buf.mData else { continue }
                            let ptr = data.assumingMemoryBound(to: Float.self)
                            ctx.processor.processChannel(idx, samples: ptr, frameCount: count)
                        }
                    }
                }
            )

            var tap: MTAudioProcessingTap?
            let err = MTAudioProcessingTapCreate(
                kCFAllocatorDefault,
                &callbacks,
                kMTAudioProcessingTapCreationFlag_PostEffects,
                &tap
            )
            if err == noErr, let tap {
                inputParams.audioTapProcessor = tap
                params.append(inputParams)
            } else {
                Unmanaged<TapContext>.fromOpaque(clientInfo).release()
            }
        }
        guard !params.isEmpty else { return nil }
        let mix = AVMutableAudioMix()
        mix.inputParameters = params
        return mix
    }
}
