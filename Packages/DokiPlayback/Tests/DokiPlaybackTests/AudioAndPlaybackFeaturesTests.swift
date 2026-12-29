import Foundation
import Testing
@testable import DokiPlayback

@Suite("Audio DSP, Sleep Timer, External Subtitles, Silent Stall & Preferences")
struct AudioAndPlaybackFeaturesTests {
    @Test("AudioEnhancementConfiguration computes requiresAudioTap and clamps range")
    func audioConfigurationClamping() {
        let def = AudioEnhancementConfiguration()
        #expect(def.isDefault)
        #expect(!def.requiresAudioTap)

        let boosted = AudioEnhancementConfiguration(mode: .standard, gain: 2.5, syncOffsetMs: 900)
        #expect(boosted.gain == 2.0)
        #expect(boosted.syncOffsetMs == 500)
        #expect(boosted.requiresAudioTap)

        let negSync = AudioEnhancementConfiguration(mode: .standard, gain: 1.0, syncOffsetMs: -250)
        #expect(!negSync.requiresAudioTap)
        #expect(negSync.syncOffsetMs == -250)
    }

    @Test("AudioDSPProcessor vocalClarity boosts 2.4kHz speech, nightMode limits peaks, positive delay shifts impulse")
    func audioDSPBehavior() {
        // 1. Positive sync delay ring buffer test (+10ms @ 48kHz = 480 samples)
        let delayProc = AudioDSPProcessor(configuration: AudioEnhancementConfiguration(mode: .standard, gain: 1.0, syncOffsetMs: 10))
        delayProc.prepare(sampleRate: 48_000, channels: 1)
        var impulse = [Float](repeating: 0, count: 1024)
        impulse[0] = 0.8
        impulse.withUnsafeMutableBufferPointer { buf in
            delayProc.processChannel(0, samples: buf.baseAddress!, frameCount: buf.count)
        }
        #expect(abs(impulse[0]) < 0.001)
        #expect(abs(impulse[480] - 0.8) < 0.001)

        // 2. Vocal clarity EQ boosts 2.4kHz relative to 1.0
        let vocalProc = AudioDSPProcessor(configuration: AudioEnhancementConfiguration(mode: .vocalClarity, gain: 1.0))
        vocalProc.prepare(sampleRate: 48_000, channels: 1)
        var sine = (0..<2048).map { i -> Float in
            0.25 * sinf(2.0 * .pi * 2400.0 * Float(i) / 48_000.0)
        }
        let inRMS = sqrt(sine.suffix(1024).reduce(Float(0)) { $0 + $1 * $1 } / 1024.0)
        sine.withUnsafeMutableBufferPointer { buf in
            vocalProc.processChannel(0, samples: buf.baseAddress!, frameCount: buf.count)
        }
        let outRMS = sqrt(sine.suffix(1024).reduce(Float(0)) { $0 + $1 * $1 } / 1024.0)
        #expect(outRMS > inRMS)

        // 3. Night mode DRC + soft limiter keeps peaks safely under 0.99 while lifting quiet signal
        let nightProc = AudioDSPProcessor(configuration: AudioEnhancementConfiguration(mode: .nightMode, gain: 1.8))
        nightProc.prepare(sampleRate: 48_000, channels: 1)
        var burst = [Float](repeating: 0.95, count: 1024)
        burst.withUnsafeMutableBufferPointer { buf in
            nightProc.processChannel(0, samples: buf.baseAddress!, frameCount: buf.count)
        }
        #expect((burst.max() ?? 10) <= 0.99)
    }

    @Test("AudioDSPProcessor v3: cinemaSpatial widens stereo, animeLive boosts 8kHz air, EBU R128 loudness lifts quiet signal while gating silence")
    func audioDSPV3SpatialAnimeLiveAndLoudness() {
        // 1. Cinema Spatial widens stereo separation (side energy increases) on 2.0 streams
        let spatialProc = AudioDSPProcessor(configuration: AudioEnhancementConfiguration(mode: .cinemaSpatial))
        spatialProc.prepare(sampleRate: 48_000, channels: 2)
        var left = (0..<1024).map { i in 0.3 * sinf(2.0 * .pi * 1200.0 * Float(i) / 48_000.0) }
        var right = (0..<1024).map { i in 0.1 * sinf(2.0 * .pi * 1200.0 * Float(i) / 48_000.0) }
        let inSide = zip(left.suffix(512), right.suffix(512)).map { abs($0 - $1) }.reduce(0, +)
        left.withUnsafeMutableBufferPointer { lBuf in
            right.withUnsafeMutableBufferPointer { rBuf in
                spatialProc.processChannels([lBuf.baseAddress!, rBuf.baseAddress!], frameCount: 1024)
            }
        }
        let outSide = zip(left.suffix(512), right.suffix(512)).map { abs($0 - $1) }.reduce(0, +)
        #expect(outSide > inSide * 1.05)

        // 2. Anime / Live mode boosts 8kHz air shelf
        let liveProc = AudioDSPProcessor(configuration: AudioEnhancementConfiguration(mode: .animeLive))
        liveProc.prepare(sampleRate: 48_000, channels: 1)
        var air = (0..<2048).map { i in 0.2 * sinf(2.0 * .pi * 8000.0 * Float(i) / 48_000.0) }
        let inAirRMS = sqrt(air.suffix(1024).reduce(Float(0)) { $0 + $1 * $1 } / 1024.0)
        air.withUnsafeMutableBufferPointer { buf in
            liveProc.processChannel(0, samples: buf.baseAddress!, frameCount: buf.count)
        }
        let outAirRMS = sqrt(air.suffix(1024).reduce(Float(0)) { $0 + $1 * $1 } / 1024.0)
        #expect(outAirRMS > inAirRMS * 1.15)

        // 3. EBU R128 loudness leveling lifts quiet dialogue smoothly over ~2s without pumping near-silence
        let loudCfg = AudioEnhancementConfiguration(mode: .standard, gain: 1.0, autoLoudnessNormalization: true)
        #expect(loudCfg.requiresAudioTap)
        let loudProc = AudioDSPProcessor(configuration: loudCfg)
        loudProc.prepare(sampleRate: 48_000, channels: 1)
        var quiet = [Float]()
        var inQuietRMS: Float = 0
        var outQuietRMS: Float = 0
        for _ in 0..<96 {
            quiet = (0..<1024).map { i in 0.03 * sinf(2.0 * .pi * 1000.0 * Float(i) / 48_000.0) }
            inQuietRMS = sqrt(quiet.reduce(Float(0)) { $0 + $1 * $1 } / 1024.0)
            quiet.withUnsafeMutableBufferPointer { buf in
                loudProc.processChannel(0, samples: buf.baseAddress!, frameCount: buf.count)
            }
            outQuietRMS = sqrt(quiet.reduce(Float(0)) { $0 + $1 * $1 } / 1024.0)
        }
        #expect(outQuietRMS > inQuietRMS * 1.45)

        // Silence gate: near-silence (-74 dBFS) does not pump gain upwards
        let silenceProc = AudioDSPProcessor(configuration: loudCfg)
        silenceProc.prepare(sampleRate: 48_000, channels: 1)
        var hiss = [Float](repeating: 0.0002, count: 1024)
        for _ in 0..<40 {
            hiss = [Float](repeating: 0.0002, count: 1024)
            hiss.withUnsafeMutableBufferPointer { buf in
                silenceProc.processChannel(0, samples: buf.baseAddress!, frameCount: buf.count)
            }
        }
        #expect(abs(hiss[512] - 0.0002) < 0.00005)

        // 4. Spatialization preference maps cleanly to AVAudioSpatializationFormats
        #expect(AudioSpatializationPreference.automatic.avSpatializationFormats == .monoStereoAndMultichannel)
        #expect(AudioSpatializationPreference.multichannelOnly.avSpatializationFormats == .multichannel)
        #expect(AudioSpatializationPreference.off.avSpatializationFormats.isEmpty)
        #expect(AudioEnhancementConfiguration().protectMultichannelPassthrough == true)
    }

    @Test("ExternalSubtitleParser parses ASS/SSA dialogue, strips override tags, converts \\N, and skips vector drawings")
    func externalSubtitleASSParsing() throws {
        let ass = """
        [Script Info]
        Title: Demo Anime

        [Events]
        Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
        Dialogue: 0,0:00:02.50,0:00:05.75,Default,,0,0,0,,{\\an2\\fad(150,150)}第一句台词\\N第二行台词,带逗号
        Dialogue: 0,0:00:06.00,0:00:08.00,Sign,,0,0,0,,{\\p1}m 0 0 l 100 0 100 100{\\p0}
        Dialogue: 0,0:00:09.10,0:00:11.00,Default,,0,0,0,,正常\\h空格台词
        """
        let track = try #require(ExternalSubtitleParser.parse(string: ass, fileName: "ep01.ass"))
        #expect(track.cues.count == 2)
        #expect(track.activeText(at: 3.0) == "第一句台词\n第二行台词,带逗号")
        #expect(track.activeText(at: 7.0) == nil) // vector drawing skipped
        #expect(track.activeText(at: 10.0) == "正常 空格台词")
    }

    @Test("SleepTimerFadeCalculator computes smooth quadratic fade in last 25 seconds")
    func sleepTimerFade() {
        #expect(SleepTimerFadeCalculator.volumeMultiplier(remainingSeconds: 40) == 1.0)
        #expect(SleepTimerFadeCalculator.volumeMultiplier(remainingSeconds: 25) == 1.0)
        let mid = SleepTimerFadeCalculator.volumeMultiplier(remainingSeconds: 12.5)
        #expect(mid > 0.24 && mid < 0.26)
        #expect(SleepTimerFadeCalculator.volumeMultiplier(remainingSeconds: 0) == 0.0)
        #expect(SleepTimerFadeCalculator.formatRemaining(125) == "2:05")
    }

    @Test("ExternalSubtitleParser handles SRT and WebVTT with tags, BOM, and time offset search")
    func externalSubtitleParsing() throws {
        let srt = "\u{FEFF}1\r\n00:00:01,500 --> 00:00:04,000\r\n<i>第一行字幕</i>\r\n{\\an8}第二行\r\n\r\n2\r\n00:01:02,000 --> 00:01:05,250\r\n第62秒台词\r\n"
        let track = try #require(ExternalSubtitleParser.parse(string: srt, fileName: "ep01.srt"))
        #expect(track.cues.count == 2)
        #expect(track.activeText(at: 2.0) == "第一行字幕\n第二行")
        #expect(track.activeText(at: 5.0) == nil)
        #expect(track.activeText(at: 64.0, offsetSeconds: 1.5) == "第62秒台词")

        let vtt = "WEBVTT\n\n00:10.500 --> 00:14.000 align:start\nWebVTT 台词\n"
        let vttTrack = try #require(ExternalSubtitleParser.parse(string: vtt, fileName: "ep01.vtt"))
        #expect(vttTrack.cues.count == 1)
        #expect(vttTrack.activeText(at: 11.0) == "WebVTT 台词")
    }

    @Test("SilentStallRescueTracker recovers once then offers backup source switch")
    func silentStallTracker() {
        var tracker = SilentStallRescueTracker(stallThresholdSeconds: 6.0)
        // Normal playback progressing
        #expect(tracker.recordProgress(mediaTime: 10.0, deltaWallSeconds: 1.0, isPlaying: true, isUserScrubbing: false, hasPresentedVideo: true) == .none)
        #expect(tracker.recordProgress(mediaTime: 11.0, deltaWallSeconds: 1.0, isPlaying: true, isUserScrubbing: false, hasPresentedVideo: true) == .none)

        // Frozen for 6.5s across two ticks -> attemptLightweightRecovery
        #expect(tracker.recordProgress(mediaTime: 11.01, deltaWallSeconds: 3.5, isPlaying: true, isUserScrubbing: false, hasPresentedVideo: true) == .none)
        #expect(tracker.recordProgress(mediaTime: 11.02, deltaWallSeconds: 3.0, isPlaying: true, isUserScrubbing: false, hasPresentedVideo: true) == .attemptLightweightRecovery)

        // Still frozen another 6.5s -> offerBackupSourceSwitch
        #expect(tracker.recordProgress(mediaTime: 11.02, deltaWallSeconds: 6.5, isPlaying: true, isUserScrubbing: false, hasPresentedVideo: true) == .offerBackupSourceSwitch)
        // Does not repeat spam
        #expect(tracker.recordProgress(mediaTime: 11.02, deltaWallSeconds: 10.0, isPlaying: true, isUserScrubbing: false, hasPresentedVideo: true) == .none)
    }

    @Test("PlaybackPreferences preserves legacy JSON defaults and round-trips new preferences")
    func playbackPreferencesBackwardCompatibility() throws {
        let legacyJSON = #"{"autoPlayNextEpisode":true,"skipIntroSeconds":90}"#.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(PlaybackPreferences.self, from: legacyJSON)
        #expect(decoded.doubleTapSeekSeconds == 10)
        #expect(decoded.matchDynamicRangeHDROnly == false)
        #expect(decoded.showDanmakuEnergyCurve == true)

        var updated = decoded
        updated.doubleTapSeekSeconds = 15
        updated.matchDynamicRangeHDROnly = true
        updated.showDanmakuEnergyCurve = false
        let reencoded = try JSONEncoder().encode(updated)
        let roundTrip = try JSONDecoder().decode(PlaybackPreferences.self, from: reencoded)
        #expect(roundTrip.doubleTapSeekSeconds == 15)
        #expect(roundTrip.matchDynamicRangeHDROnly == true)
        #expect(roundTrip.showDanmakuEnergyCurve == false)
    }

    @Test("VideoFreezeRescueTracker detects audio-playing video-freeze, enforces cooldown, and escalates through ad-filter fallback")
    func videoFreezeRescueTrackerEscalation() {
        var tracker = VideoFreezeRescueTracker(
            freezeThresholdSeconds: 2.5,
            recoveryCooldownSeconds: 20.0,
            maxNudgeAttempts: 2
        )

        // Healthy playback (even static anime scenes with zero drops) never triggers recovery.
        for step in 1...6 {
            let action = tracker.recordProgress(
                mediaTime: Double(step),
                deltaWallSeconds: 1.0,
                isPlaying: true,
                isUserScrubbing: false,
                hasPresentedVideo: true,
                droppedVideoFrames: 0,
                nominalFPS: 24.0
            )
            #expect(action == .none)
        }

        // Sustained video frame drop burst while media clock advances -> triggers first nudge.
        #expect(tracker.recordProgress(
            mediaTime: 7.5, deltaWallSeconds: 1.5, isPlaying: true, isUserScrubbing: false,
            hasPresentedVideo: true, droppedVideoFrames: 24, nominalFPS: 24.0, usedAdFilterRemoval: true
        ) == .none)
        #expect(tracker.recordProgress(
            mediaTime: 9.0, deltaWallSeconds: 1.5, isPlaying: true, isUserScrubbing: false,
            hasPresentedVideo: true, droppedVideoFrames: 48, nominalFPS: 24.0, usedAdFilterRemoval: true
        ) == .attemptVideoNudge)

        // During cooldown, even an external stall signal does not spam seeks.
        #expect(tracker.recordProgress(
            mediaTime: 10.5, deltaWallSeconds: 1.5, isPlaying: true, isUserScrubbing: false,
            hasPresentedVideo: true, droppedVideoFrames: 80, nominalFPS: 24.0,
            externalVideoFrameStalled: true, usedAdFilterRemoval: true
        ) == .none)

        // Advance past 20s cooldown -> second nudge via external frame clock stall.
        #expect(tracker.recordProgress(
            mediaTime: 31.0, deltaWallSeconds: 20.5, isPlaying: true, isUserScrubbing: false,
            hasPresentedVideo: true, droppedVideoFrames: 80, nominalFPS: 24.0,
            externalVideoFrameStalled: true, usedAdFilterRemoval: true
        ) == .attemptVideoNudge)

        // After exhausting nudge attempts with ad-filter active -> reloadWithoutAdFilter.
        #expect(tracker.recordProgress(
            mediaTime: 52.0, deltaWallSeconds: 21.0, isPlaying: true, isUserScrubbing: false,
            hasPresentedVideo: true, droppedVideoFrames: 80, nominalFPS: 24.0,
            externalVideoFrameStalled: true, usedAdFilterRemoval: true
        ) == .reloadWithoutAdFilter)

        // Subsequent stall offers backup source switch once, then stays silent.
        #expect(tracker.recordProgress(
            mediaTime: 73.0, deltaWallSeconds: 21.0, isPlaying: true, isUserScrubbing: false,
            hasPresentedVideo: true, droppedVideoFrames: 80, nominalFPS: 24.0,
            externalVideoFrameStalled: true, usedAdFilterRemoval: true
        ) == .offerBackupSourceSwitch)
        #expect(tracker.recordProgress(
            mediaTime: 95.0, deltaWallSeconds: 22.0, isPlaying: true, isUserScrubbing: false,
            hasPresentedVideo: true, droppedVideoFrames: 80, nominalFPS: 24.0,
            externalVideoFrameStalled: true, usedAdFilterRemoval: true
        ) == .none)
    }

    @Test("VideoFreezeRescueTracker ignores clock stalls and applies post-seek grace")
    func videoFreezeRescueTrackerSeekGrace() {
        var tracker = VideoFreezeRescueTracker(freezeThresholdSeconds: 2.0, recoveryCooldownSeconds: 10.0)
        tracker.noteSeek(graceSeconds: 4.0)
        // Within seek grace window, external stall is suppressed.
        #expect(tracker.recordProgress(
            mediaTime: 10.0, deltaWallSeconds: 1.0, isPlaying: true, isUserScrubbing: false,
            hasPresentedVideo: true, droppedVideoFrames: 0, externalVideoFrameStalled: true
        ) == .none)
        #expect(tracker.recordProgress(
            mediaTime: 11.0, deltaWallSeconds: 1.0, isPlaying: true, isUserScrubbing: false,
            hasPresentedVideo: true, droppedVideoFrames: 0, externalVideoFrameStalled: true
        ) == .none)
        // Clock stopped (mediaTime unchanged) -> ignored by video-only freeze tracker.
        #expect(tracker.recordProgress(
            mediaTime: 11.0, deltaWallSeconds: 5.0, isPlaying: true, isUserScrubbing: false,
            hasPresentedVideo: true, droppedVideoFrames: 60, externalVideoFrameStalled: true
        ) == .none)
    }

    @Test("VideoFreezeRescueTracker detects zero liveVideoFrameRate even when droppedVideoFrames stays zero")
    func videoFreezeRescueTrackerLiveZeroFPSDetection() {
        var tracker = VideoFreezeRescueTracker(freezeThresholdSeconds: 2.5, recoveryCooldownSeconds: 20.0)

        // Stream that never reports live FPS (stays 0 from the start) must NOT false-trigger.
        for step in 1...6 {
            let action = tracker.recordProgress(
                mediaTime: Double(step), deltaWallSeconds: 1.0, isPlaying: true, isUserScrubbing: false,
                hasPresentedVideo: true, droppedVideoFrames: 0, liveVideoFrameRate: 0.0
            )
            #expect(action == .none)
        }

        // Once healthy rendering FPS is observed (e.g. 24fps), subsequent drop to 0 fps while
        // audio/media clock keeps advancing catches silent VideoToolbox freezes automatically.
        #expect(tracker.recordProgress(
            mediaTime: 7.0, deltaWallSeconds: 1.0, isPlaying: true, isUserScrubbing: false,
            hasPresentedVideo: true, droppedVideoFrames: 0, liveVideoFrameRate: 23.98
        ) == .none)
        #expect(tracker.recordProgress(
            mediaTime: 8.0, deltaWallSeconds: 1.0, isPlaying: true, isUserScrubbing: false,
            hasPresentedVideo: true, droppedVideoFrames: 0, liveVideoFrameRate: 0.0
        ) == .none)
        #expect(tracker.recordProgress(
            mediaTime: 9.0, deltaWallSeconds: 1.0, isPlaying: true, isUserScrubbing: false,
            hasPresentedVideo: true, droppedVideoFrames: 0, liveVideoFrameRate: 0.0
        ) == .none)
        #expect(tracker.recordProgress(
            mediaTime: 9.6, deltaWallSeconds: 0.6, isPlaying: true, isUserScrubbing: false,
            hasPresentedVideo: true, droppedVideoFrames: 0, liveVideoFrameRate: 0.0
        ) == .attemptVideoNudge)
    }
}
