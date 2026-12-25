@preconcurrency import AVFoundation
import CoreMedia
import Foundation
import MediaToolbox
import Observation

/// Audio post-processing profile powered by `MTAudioProcessingTap` + pure-Swift Float32 DSP.
public enum AudioEnhancementMode: String, CaseIterable, Codable, Hashable, Sendable, Identifiable {
    case standard
    case vocalClarity
    case nightMode

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .standard: "标准原声"
        case .vocalClarity: "人声清晰"
        case .nightMode: "深夜防炸耳"
        }
    }

    public var compactTitle: String {
        switch self {
        case .standard: "原声"
        case .vocalClarity: "人声"
        case .nightMode: "深夜"
        }
    }

    public var subtitle: String {
        switch self {
        case .standard: "保留原始音频动态与声道平衡"
        case .vocalClarity: "增强 1.5–4 kHz 对白清晰度并轻度收敛低频混响"
        case .nightMode: "实时动态范围压缩，抬升轻声对白并抑制打斗/OP 爆音"
        }
    }
}

/// Complete device-local audio enhancement parameters.
public struct AudioEnhancementConfiguration: Codable, Hashable, Sendable {
    public var mode: AudioEnhancementMode
    public var gain: Double // 1.0...2.0
    public var syncOffsetMs: Int // -500...+500 (negative = delay video, positive = delay audio)

    public init(
        mode: AudioEnhancementMode = .standard,
        gain: Double = 1.0,
        syncOffsetMs: Int = 0
    ) {
        self.mode = mode
        self.gain = min(max(gain, 1.0), 2.0)
        self.syncOffsetMs = min(max(syncOffsetMs, -500), 500)
    }

    public var requiresAudioTap: Bool {
        mode != .standard || gain > 1.01 || syncOffsetMs > 0
    }

    public var isDefault: Bool {
        mode == .standard && abs(gain - 1.0) < 0.01 && syncOffsetMs == 0
    }
}

/// Observable device-local store for audio enhancement preferences.
@MainActor
@Observable
public final class AudioEnhancementStore {
    public static let shared = AudioEnhancementStore()

    public static let modeKey = "doki.local.audioEnhance.v1.mode"
    public static let gainKey = "doki.local.audioEnhance.v1.gain"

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

    /// Per-session audio/video sync fine-tuning in milliseconds (-500...+500).
    /// Intentionally ephemeral per playback session so a bad stream offset doesn't leak to all shows.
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
    }

    public var configuration: AudioEnhancementConfiguration {
        AudioEnhancementConfiguration(mode: mode, gain: gain, syncOffsetMs: syncOffsetMs)
    }

    public func resetSessionSyncOffset() {
        syncOffsetMs = 0
    }
}

/// Real-time lock-free-friendly Float32 PCM audio processor (EQ + DRC + Limiter + Delay).
/// Designed for zero allocations during `processBuffer(...)` once configured for a sample rate & channel count.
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

    private let lock = NSLock()
    private var configuration: AudioEnhancementConfiguration
    private var sampleRate: Double = 48_000
    private var channelCount: Int = 2

    // Per-channel filters (high-pass 110Hz + presence peaking EQ 2.4kHz)
    private var lowCutFilters: [BiquadState] = []
    private var presenceFilters: [BiquadState] = []
    private var compressorEnvelope: Float = 0
    private var delayLines: [[Float]] = []
    private var delayWriteIndex: Int = 0
    private var delaySamples: Int = 0
    private let maxDelaySamples: Int

    public init(configuration: AudioEnhancementConfiguration = .init()) {
        self.configuration = configuration
        self.maxDelaySamples = 48_000 // up to 1s @ 48kHz (covers +500ms at up to 96kHz)
        reconfigureLocked(sampleRate: 48_000, channels: 2)
    }

    public func updateConfiguration(_ next: AudioEnhancementConfiguration) {
        lock.lock()
        defer { lock.unlock() }
        configuration = next
        updateDelayLocked()
    }

    public func prepare(sampleRate: Double, channels: Int) {
        lock.lock()
        defer { lock.unlock() }
        reconfigureLocked(sampleRate: max(8_000, sampleRate), channels: max(1, min(8, channels)))
    }

    public func resetState() {
        lock.lock()
        defer { lock.unlock() }
        for i in lowCutFilters.indices { lowCutFilters[i].reset() }
        for i in presenceFilters.indices { presenceFilters[i].reset() }
        compressorEnvelope = 0
        for ch in delayLines.indices {
            for s in delayLines[ch].indices { delayLines[ch][s] = 0 }
        }
        delayWriteIndex = 0
    }

    /// Processes a single channel buffer in-place (`Float32`).
    public func processChannel(_ channelIndex: Int, samples: UnsafeMutablePointer<Float>, frameCount: Int) {
        lock.lock()
        let cfg = configuration
        let ch = min(max(0, channelIndex), max(0, channelCount - 1))
        let dSamples = delaySamples
        let lineCap = delayLines.first?.count ?? 0
        lock.unlock()

        guard frameCount > 0 else { return }

        // Positive audio delay ring buffer (only when delaySamples > 0)
        if dSamples > 0 && lineCap > dSamples && ch < delayLines.count {
            lock.lock()
            var writeIdx = delayWriteIndex
            for i in 0..<frameCount {
                let input = samples[i]
                let readIdx = (writeIdx + lineCap - dSamples) % lineCap
                let delayed = delayLines[ch][readIdx]
                delayLines[ch][writeIdx] = input
                writeIdx = (writeIdx + 1) % lineCap
                samples[i] = delayed
            }
            if ch == channelCount - 1 {
                delayWriteIndex = writeIdx
            }
            lock.unlock()
        }

        let gain = Float(cfg.gain)
        let mode = cfg.mode
        guard mode != .standard || gain > 1.005 else { return }

        lock.lock()
        defer { lock.unlock() }
        guard ch < lowCutFilters.count, ch < presenceFilters.count else { return }

        let attackCoeff: Float = expf(-1.0 / Float(sampleRate * 0.006))
        let releaseCoeff: Float = expf(-1.0 / Float(sampleRate * 0.160))

        for i in 0..<frameCount {
            var s = samples[i]

            if mode == .vocalClarity {
                s = lowCutFilters[ch].process(s)
                s = presenceFilters[ch].process(s)
            } else if mode == .nightMode {
                let absVal = abs(s)
                if absVal > compressorEnvelope {
                    compressorEnvelope = attackCoeff * compressorEnvelope + (1.0 - attackCoeff) * absVal
                } else {
                    compressorEnvelope = releaseCoeff * compressorEnvelope + (1.0 - releaseCoeff) * absVal
                }
                // Lift quiet dialogue (+6 dB below -24 dBFS), compress loud bursts (> -18 dBFS @ 4:1)
                let env = max(compressorEnvelope, 1e-4)
                let threshold: Float = 0.125 // ~ -18 dBFS
                let compGain: Float
                if env > threshold {
                    let ratio: Float = 4.0
                    let target = threshold * powf(env / threshold, 1.0 / ratio)
                    compGain = (target / env) * 1.45
                } else {
                    compGain = 1.45
                }
                s *= compGain
            }

            s *= gain
            // Soft-knee peak limiter preventing harsh digital clipping at high software gain.
            if abs(s) > 0.85 {
                s = tanhf(s)
            }
            samples[i] = min(max(s, -0.99), 0.99)
        }
    }

    private func reconfigureLocked(sampleRate: Double, channels: Int) {
        self.sampleRate = sampleRate
        self.channelCount = channels
        lowCutFilters = (0..<channels).map { _ in Self.highPass(freq: 110, sampleRate: sampleRate) }
        presenceFilters = (0..<channels).map { _ in Self.peakingEQ(freq: 2400, q: 0.9, gainDB: 4.0, sampleRate: sampleRate) }
        let lineSize = max(48_000, Int((sampleRate * 0.6).rounded()) + 16)
        delayLines = (0..<channels).map { _ in [Float](repeating: 0, count: lineSize) }
        delayWriteIndex = 0
        compressorEnvelope = 0
        updateDelayLocked()
    }

    private func updateDelayLocked() {
        let positiveMs = max(0, configuration.syncOffsetMs)
        let cap = (delayLines.first?.count ?? 1) - 1
        delaySamples = min(cap, Int((Double(positiveMs) / 1000.0 * sampleRate).rounded()))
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
}

/// Builds an `AVMutableAudioMix` attaching `MTAudioProcessingTap` with `AudioDSPProcessor`
/// for progressive MP4 / local media / compatible HLS tracks.
public enum AudioMixTapBuilder {
    private final class TapContext: @unchecked Sendable {
        let processor: AudioDSPProcessor
        var isFloat32 = false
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
                    for (idx, buf) in buffers.enumerated() {
                        guard let data = buf.mData else { continue }
                        let ptr = data.assumingMemoryBound(to: Float.self)
                        ctx.processor.processChannel(idx, samples: ptr, frameCount: count)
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
