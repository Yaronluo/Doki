import AVFoundation
import CoreGraphics
import CoreVideo
import Foundation
import Metal
import XCTest
@testable import DokiVideoEnhance

final class DokiVideoEnhanceTests: XCTestCase {
    @MainActor
    func testDeviceLocalStorePersistsMigratesLegacyUltraAndResetsComparison() {
        let suite = "com.doki.videoenhance.test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        // Legacy persisted "ultra" migrates cleanly to `.animeUpscale`.
        defaults.set("ultra", forKey: VideoEnhancementStore.presetKey)
        let migrated = VideoEnhancementStore(defaults: defaults)
        XCTAssertEqual(migrated.preset, .animeUpscale)
        XCTAssertTrue(migrated.autoThermalProtection)
        XCTAssertTrue(migrated.skipWhenUnneeded)

        migrated.autoThermalProtection = false
        migrated.skipWhenUnneeded = false
        migrated.compareSplitEnabled = true
        migrated.isHoldingOriginal = true

        // Turning all enhancements off clears ephemeral comparison state.
        migrated.preset = .off
        XCTAssertFalse(migrated.compareSplitEnabled)
        XCTAssertFalse(migrated.isHoldingOriginal)

        migrated.preset = .retroRestore
        migrated.debandingEnabled = true
        migrated.colorStyle = .animePop

        let reloaded = VideoEnhancementStore(defaults: defaults)
        XCTAssertEqual(reloaded.preset, .retroRestore)
        XCTAssertTrue(reloaded.debandingEnabled)
        XCTAssertEqual(reloaded.colorStyle, .animePop)
        XCTAssertFalse(reloaded.autoThermalProtection)
        XCTAssertFalse(reloaded.skipWhenUnneeded)
        XCTAssertFalse(reloaded.compareSplitEnabled)
    }

    func testPolicySmartRoutingHonestHDRAndPlatformGuardrails() {
        let upscaleConfig = VideoEnhancementConfiguration(preset: .animeUpscale)

        // 1080p on 4K TV runs Anime4K Fast-S 2x upscale (ratio 2.0 > 1.15).
        let tvActive = VideoEnhancementPolicy.evaluate(.init(
            configuration: upscaleConfig,
            platform: .tvOS,
            preferredModelTier: .standardM,
            sourceSize: CGSize(width: 1920, height: 1080),
            drawableSize: CGSize(width: 3840, height: 2160)
        ))
        XCTAssertTrue(tvActive.isRenderingMetal)
        XCTAssertEqual(tvActive.effectivePreset, .animeUpscale)
        XCTAssertEqual(tvActive.effectiveEngine, .anime4kMetal)
        XCTAssertEqual(tvActive.modelTier, .fastS)
        XCTAssertNil(tvActive.bypassReason)

        // 720p on plugged-in Apple TV 4K (Apple7+) promotes to M-tier CNN when nominal.
        let tv720 = VideoEnhancementPolicy.evaluate(.init(
            configuration: upscaleConfig,
            platform: .tvOS,
            preferredModelTier: .standardM,
            sourceSize: CGSize(width: 1280, height: 720),
            drawableSize: CGSize(width: 3840, height: 2160)
        ))
        XCTAssertEqual(tv720.effectivePreset, .animeUpscale)
        XCTAssertEqual(tv720.modelTier, .standardM)

        // 1080p in ~1080p Mac window adapts `.animeUpscale` -> single-pass `.clarity` (<1ms, no wasted 4K).
        let macAdapted = VideoEnhancementPolicy.evaluate(.init(
            configuration: upscaleConfig,
            platform: .macOS,
            sourceSize: CGSize(width: 1920, height: 1080),
            drawableSize: CGSize(width: 1920, height: 1080)
        ))
        XCTAssertTrue(macAdapted.isRenderingMetal)
        XCTAssertEqual(macAdapted.effectivePreset, .clarity)
        XCTAssertEqual(macAdapted.effectiveEngine, .fusedMetal)
        XCTAssertTrue(macAdapted.autoAdaptedToClarity)

        // 4K source skips SR automatically when skipWhenUnneeded is true.
        let skip4K = VideoEnhancementPolicy.evaluate(.init(
            configuration: upscaleConfig,
            platform: .tvOS,
            sourceSize: CGSize(width: 3840, height: 2160),
            drawableSize: CGSize(width: 3840, height: 2160)
        ))
        XCTAssertFalse(skip4K.isRenderingMetal)
        XCTAssertEqual(skip4K.bypassReason, .sourceAlready4K)

        // Tiny window (< 65% of source) skips SR cleanly.
        let downscale = VideoEnhancementPolicy.evaluate(.init(
            configuration: upscaleConfig,
            platform: .macOS,
            sourceSize: CGSize(width: 1920, height: 1080),
            drawableSize: CGSize(width: 960, height: 540)
        ))
        XCTAssertEqual(downscale.bypassReason, .downscaling)

        // Explicit bypass signals take precedence.
        XCTAssertEqual(
            VideoEnhancementPolicy.evaluate(.init(configuration: upscaleConfig, isHDR: true)).bypassReason,
            .hdrContent
        )
        XCTAssertEqual(
            VideoEnhancementPolicy.evaluate(.init(configuration: upscaleConfig, isPictureInPicture: true)).bypassReason,
            .pictureInPicture
        )
        XCTAssertEqual(
            VideoEnhancementPolicy.evaluate(.init(configuration: upscaleConfig, isAirPlay: true)).bypassReason,
            .airPlay
        )
        XCTAssertEqual(
            VideoEnhancementPolicy.evaluate(.init(configuration: upscaleConfig, isFloatingMiniPlayer: true)).bypassReason,
            .floatingMiniPlayer
        )
        XCTAssertEqual(
            VideoEnhancementPolicy.evaluate(.init(configuration: upscaleConfig, hasSoftSubtitles: true)).bypassReason,
            .softSubtitles
        )

        // Low Power Mode pauses enhancement on iOS, but not on plugged-in tvOS.
        let iosLowPower = VideoEnhancementPolicy.evaluate(.init(
            configuration: VideoEnhancementConfiguration(preset: .clarity),
            platform: .iOS,
            isLowPowerMode: true
        ))
        XCTAssertEqual(iosLowPower.bypassReason, .lowPowerMode)

        let tvLowPower = VideoEnhancementPolicy.evaluate(.init(
            configuration: VideoEnhancementConfiguration(preset: .clarity),
            platform: .tvOS,
            isLowPowerMode: true
        ))
        XCTAssertTrue(tvLowPower.isRenderingMetal)

        // Thermal serious on Mac downgrades CNN upscale -> single-pass Clarity; critical pauses completely.
        let macSerious = VideoEnhancementPolicy.evaluate(.init(
            configuration: upscaleConfig,
            platform: .macOS,
            sourceSize: CGSize(width: 1280, height: 720),
            drawableSize: CGSize(width: 2560, height: 1440),
            thermalState: .serious
        ))
        XCTAssertTrue(macSerious.isRenderingMetal)
        XCTAssertEqual(macSerious.effectivePreset, .clarity)
        XCTAssertEqual(macSerious.downgradedFrom, .animeUpscale)
        XCTAssertNotNil(macSerious.downgradeNotice)

        let macCritical = VideoEnhancementPolicy.evaluate(.init(
            configuration: upscaleConfig,
            platform: .macOS,
            thermalState: .critical
        ))
        XCTAssertFalse(macCritical.isRenderingMetal)
        XCTAssertEqual(macCritical.bypassReason, .thermalCritical)

        // Honest EDR gating: Mac/iOS HDR uses CAMetalLayer EDR (`usesEDRMetalLayer`), never sample-buffer layer.
        let iosHDR = VideoEnhancementPolicy.evaluate(.init(
            configuration: VideoEnhancementConfiguration(preset: .clarity, sdrToHDR: true, hdrStrength: .high),
            platform: .iOS,
            sourceSize: CGSize(width: 1920, height: 1080),
            drawableSize: CGSize(width: 2145, height: 1206),
            isHDRDisplaySupported: true
        ))
        XCTAssertTrue(iosHDR.effectiveSDRToHDR)
        XCTAssertTrue(iosHDR.usesEDRMetalLayer)
        XCTAssertFalse(iosHDR.usesSampleBufferDisplay)

        // SDR display (e.g. Air M2 built-in 500-nit LCD with EDR < 1.5) honestly bypasses HDR-only request.
        let macSDRScreen = VideoEnhancementPolicy.evaluate(.init(
            configuration: VideoEnhancementConfiguration(preset: .off, sdrToHDR: true),
            platform: .macOS,
            isHDRDisplaySupported: false
        ))
        XCTAssertFalse(macSDRScreen.isActive)
        XCTAssertEqual(macSDRScreen.bypassReason, .hdrDisplayUnavailable)
    }

    func testTVOSPluggedInThermalPolicyAndHLGAdaptation() {
        let upscaleConfig = VideoEnhancementConfiguration(preset: .animeUpscale)
        let clarityConfig = VideoEnhancementConfiguration(preset: .clarity)

        // Apple TV serious thermal on 720p: switches M -> S silently while preserving Upscale.
        let tvSerious = VideoEnhancementPolicy.evaluate(.init(
            configuration: upscaleConfig,
            platform: .tvOS,
            preferredModelTier: .standardM,
            sourceSize: CGSize(width: 1280, height: 720),
            drawableSize: CGSize(width: 3840, height: 2160),
            thermalState: .serious,
            lastGPUMilliseconds: 4.2
        ))
        XCTAssertTrue(tvSerious.isRenderingMetal)
        XCTAssertEqual(tvSerious.effectivePreset, .animeUpscale)
        XCTAssertEqual(tvSerious.modelTier, .fastS)
        XCTAssertNil(tvSerious.downgradedFrom)
        XCTAssertEqual(tvSerious.statusSummary, "ArtCNN 超分生效中 · 4ms")

        // Apple TV critical thermal: Upscale steps down to Clarity instead of dying to Off.
        let tvCritical = VideoEnhancementPolicy.evaluate(.init(
            configuration: upscaleConfig,
            platform: .tvOS,
            preferredModelTier: .standardM,
            sourceSize: CGSize(width: 1280, height: 720),
            drawableSize: CGSize(width: 3840, height: 2160),
            thermalState: .critical
        ))
        XCTAssertTrue(tvCritical.isRenderingMetal)
        XCTAssertEqual(tvCritical.effectivePreset, .clarity)
        XCTAssertEqual(tvCritical.downgradedFrom, .animeUpscale)
        XCTAssertEqual(tvCritical.downgradeCause, .thermal)

        // Apple TV critical thermal: Clarity stays active.
        let tvCriticalClarity = VideoEnhancementPolicy.evaluate(.init(
            configuration: clarityConfig,
            platform: .tvOS,
            thermalState: .critical,
            lastGPUMilliseconds: 0.7
        ))
        XCTAssertTrue(tvCriticalClarity.isRenderingMetal)
        XCTAssertEqual(tvCriticalClarity.effectivePreset, .clarity)
        XCTAssertEqual(tvCriticalClarity.statusSummary, "轻锐清晰生效中 · 0.7ms")

        // tvOS 1080p + HLG HDR adapts Upscale -> Clarity (single-pass P010 HLG, never 4K P010).
        let tvHLG1080 = VideoEnhancementPolicy.evaluate(.init(
            configuration: VideoEnhancementConfiguration(preset: .animeUpscale, sdrToHDR: true, hdrStrength: .medium),
            platform: .tvOS,
            sourceSize: CGSize(width: 1920, height: 1080),
            drawableSize: CGSize(width: 3840, height: 2160),
            isHDRDisplaySupported: true
        ))
        XCTAssertEqual(tvHLG1080.effectivePreset, .clarity)
        XCTAssertTrue(tvHLG1080.autoAdaptedToClarity)
        XCTAssertTrue(tvHLG1080.effectiveSDRToHDR)
        XCTAssertTrue(tvHLG1080.usesSampleBufferDisplay)
    }

    func testFrameBudgetWatchdogDowngradesOnlyOnSustainedOverruns() {
        var watchdog = VideoEnhancementFrameWatchdog(budgetMilliseconds: 20, overrunTriggerFrames: 4, maxDowngradeSteps: 4)
        XCTAssertFalse(watchdog.recordFrame(durationMilliseconds: 25)) // 1
        XCTAssertFalse(watchdog.recordFrame(durationMilliseconds: 26)) // 2
        XCTAssertFalse(watchdog.recordFrame(durationMilliseconds: 5))  // decays to 1
        XCTAssertFalse(watchdog.recordFrame(durationMilliseconds: 25)) // 2
        XCTAssertFalse(watchdog.recordFrame(durationMilliseconds: 25)) // 3
        XCTAssertTrue(watchdog.recordFrame(durationMilliseconds: 25))  // 4 -> step 1 (Upscale -> Clarity on Fast-S)
        XCTAssertEqual(watchdog.downgradeSteps, 1)

        let step1 = VideoEnhancementPolicy.evaluate(.init(
            configuration: VideoEnhancementConfiguration(preset: .animeUpscale),
            platform: .macOS,
            sourceSize: CGSize(width: 1280, height: 720),
            drawableSize: CGSize(width: 2560, height: 1440),
            budgetDowngradeSteps: watchdog.downgradeSteps
        ))
        XCTAssertTrue(step1.isRenderingMetal)
        XCTAssertEqual(step1.effectivePreset, .clarity)
        XCTAssertEqual(step1.downgradeCause, .frameBudget)
        XCTAssertTrue(step1.downgradeNotice?.contains("GPU 负载偏高") == true)

        // Another 4 overruns -> step 2 (exhausted -> frameBudgetExceeded)
        for _ in 0..<3 { XCTAssertFalse(watchdog.recordFrame(durationMilliseconds: 30)) }
        XCTAssertTrue(watchdog.recordFrame(durationMilliseconds: 30))
        XCTAssertEqual(watchdog.downgradeSteps, 2)

        let exhausted = VideoEnhancementPolicy.evaluate(.init(
            configuration: VideoEnhancementConfiguration(preset: .animeUpscale),
            platform: .macOS,
            sourceSize: CGSize(width: 1280, height: 720),
            drawableSize: CGSize(width: 2560, height: 1440),
            budgetDowngradeSteps: watchdog.downgradeSteps
        ))
        XCTAssertEqual(exhausted.bypassReason, .frameBudgetExceeded)
    }

    func testUVTransformMatchesAspectFitFillAndStretch() {
        let fit = MetalVideoEnhancer.uvTransform(
            sourceSize: CGSize(width: 1920, height: 1080),
            drawableSize: CGSize(width: 2560, height: 1600),
            gravity: .resizeAspect
        )
        XCTAssertEqual(fit.x, 1.0, accuracy: 0.001)
        XCTAssertGreaterThan(fit.y, 1.0)
        XCTAssertLessThan(fit.w, 0.0)

        let fill = MetalVideoEnhancer.uvTransform(
            sourceSize: CGSize(width: 1920, height: 1080),
            drawableSize: CGSize(width: 2560, height: 1600),
            gravity: .resizeAspectFill
        )
        XCTAssertLessThan(fill.x, 1.0)
        XCTAssertEqual(fill.y, 1.0, accuracy: 0.001)

        let stretch = MetalVideoEnhancer.uvTransform(
            sourceSize: CGSize(width: 1920, height: 1080),
            drawableSize: CGSize(width: 2560, height: 1600),
            gravity: .resize
        )
        XCTAssertEqual(stretch, SIMD4<Float>(1, 1, 0, 0))
    }

    func testHDRPixelBufferDetectionAllows10BitSDRAnime() throws {
        // 8-bit SDR BT.709 -> false
        let sdr8 = try makeSyntheticAnimeBGRAPixelBuffer(width: 64, height: 64)
        CVBufferSetAttachment(sdr8, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_709_2, .shouldPropagate)
        XCTAssertFalse(MetalVideoEnhancer.isHDR(pixelBuffer: sdr8))

        // 10-bit SDR anime (HEVC Main10 BT.709 P010) -> MUST be false so enhancement runs!
        let sdr10 = try makeSyntheticP010SDRPixelBuffer(width: 64, height: 64)
        XCTAssertFalse(MetalVideoEnhancer.isHDR(pixelBuffer: sdr10), "10-bit BT.709 SDR anime must not be misclassified as HDR")

        // True PQ HDR -> true
        let pq = try makeSyntheticP010SDRPixelBuffer(width: 64, height: 64)
        CVBufferSetAttachment(pq, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_SMPTE_ST_2084_PQ, .shouldPropagate)
        XCTAssertTrue(MetalVideoEnhancer.isHDR(pixelBuffer: pq))

        // True HLG HDR -> true
        let hlg = try makeSyntheticP010SDRPixelBuffer(width: 64, height: 64)
        CVBufferSetAttachment(hlg, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_2100_HLG, .shouldPropagate)
        XCTAssertTrue(MetalVideoEnhancer.isHDR(pixelBuffer: hlg))
    }

    func testSinglePassZeroVRAMClarity10BitSDRAndNativeEDROutput() throws {
        guard MTLCreateSystemDefaultDevice() != nil else {
            throw XCTSkip("No Metal GPU available on host")
        }
        let enhancer = try XCTUnwrap(MetalVideoEnhancer(), "Fused Metal shaders must compile cleanly")

        // 1) Single-pass Clarity allocates ZERO intermediate CNN working textures!
        let bgra = try makeSyntheticAnimeBGRAPixelBuffer(width: 160, height: 90)
        let original = try XCTUnwrap(enhancer.processToCGImage(pixelBuffer: bgra, preset: .clarity, showOriginal: true))
        let clarity = try XCTUnwrap(enhancer.processToCGImage(pixelBuffer: bgra, preset: .clarity))
        let split = try XCTUnwrap(enhancer.processToCGImage(pixelBuffer: bgra, preset: .clarity, splitPosition: 0.5))
        XCTAssertEqual(enhancer.allocatedWorkingTextureCount, 0, "Single-pass Clarity must allocate zero intermediate textures")
        XCTAssertEqual(clarity.width, 160)
        XCTAssertEqual(clarity.height, 90)
        XCTAssertGreaterThan(meanAbsolutePixelDifference(original, clarity), 0.8, "CAS Clarity + ink must visibly enhance soft anime lines")
        XCTAssertLessThan(meanAbsolutePixelDifference(split, clarity, xRange: 10..<70), 0.5)
        XCTAssertLessThan(meanAbsolutePixelDifference(split, original, xRange: 90..<150), 0.5)

        // 2) Zero-copy 8-bit NV12 and 10-bit P010 SDR both decode & enhance cleanly with zero working textures.
        let nv12 = try makeSyntheticNV12PixelBuffer(width: 160, height: 90)
        let nv12Out = try XCTUnwrap(enhancer.processToCGImage(pixelBuffer: nv12, preset: .clarity, debandingEnabled: true, colorStyle: .animePop))
        XCTAssertGreaterThan(averageLuma(nv12Out), 0.25)

        let p010 = try makeSyntheticP010SDRPixelBuffer(width: 160, height: 90)
        let p010Out = try XCTUnwrap(enhancer.processToCGImage(pixelBuffer: p010, preset: .clarity, debandingEnabled: true))
        XCTAssertGreaterThan(averageLuma(p010Out), 0.25, "10-bit P010 SDR anime must decode cleanly without crushing or inversion")
        XCTAssertEqual(enhancer.allocatedWorkingTextureCount, 0)

        // 3) Native Local-Luminance-Aware + Chroma-Preserving EDR HDR (.rgba16Float Extended Linear Display P3):
        //    - Local bright highlight in a dark scene MUST strongly expand (> 1.65 at high strength, headroom 3.0)
        //    - Full-screen white frame MUST be gently attenuated (< local highlight) so white skies never blind
        //    - Split-screen original right side stays <= 1.0 and midtones stay anchored at SDR 1.0!
        let localGlow = try makeLocalHighlightAndMidtoneBGRAPixelBuffer(width: 192, height: 108)
        let edrLocal = try XCTUnwrap(enhancer.processToEDRFloatPixels(
            pixelBuffer: localGlow,
            preset: .clarity,
            hdrStrength: .high,
            edrHeadroom: 3.0,
            splitPosition: 0.5,
            showOriginal: false
        ))
        XCTAssertEqual(enhancer.allocatedArtCNNTextureCount, 0, "Native EDR HDR must require zero CNN working textures")
        XCTAssertLessThanOrEqual(enhancer.maxWorkingTextureDimension, 16, "Local luminance map must be tiny (<=1/16 scale)")

        func sampleRed(_ res: (width: Int, height: Int, rgbaFloat16: [Float16], gpuMs: Double), _ x: Int, _ y: Int) -> Float {
            let idx = (y * res.width + x) * 4
            return Float(res.rgbaFloat16[idx])
        }
        // Small bright highlight patch on dark background at (48, 28) vs identical patch on right (original) at (144, 28)
        let localHighlight = sampleRed(edrLocal, 48, 28)
        let origHighlight = sampleRed(edrLocal, 144, 28)
        XCTAssertGreaterThan(localHighlight, 1.65, "Local highlight in dark scene (\(localHighlight)) must strongly enter HDR headroom (>1.65)")
        XCTAssertLessThanOrEqual(origHighlight, 1.02, "Original right side (\(origHighlight)) must remain SDR (<=1.0)")

        // Full-screen white frame must be attenuated compared to a local highlight in a dark scene!
        let fullWhite = try makeBrightAndMidtoneBGRAPixelBuffer(width: 192, height: 108)
        let edrFullWhite = try XCTUnwrap(enhancer.processToEDRFloatPixels(
            pixelBuffer: fullWhite,
            preset: .clarity,
            hdrStrength: .high,
            edrHeadroom: 3.0,
            splitPosition: 0.5,
            showOriginal: false
        ))
        let wideWhitePeak = sampleRed(edrFullWhite, 48, 16)
        XCTAssertGreaterThan(wideWhitePeak, 1.05, "Full-white highlight (\(wideWhitePeak)) still gets gentle EDR lift")
        XCTAssertLessThan(wideWhitePeak, localHighlight - 0.25, "Full-white (\(wideWhitePeak)) must be attenuated vs local glow (\(localHighlight))")

        // Bottom half midtone (~128/255, linear ~0.22 < knee 0.38) stays anchored to SDR without darkening.
        let leftMidtone = sampleRed(edrFullWhite, 48, 90)
        let rightMidtone = sampleRed(edrFullWhite, 144, 90)
        XCTAssertEqual(leftMidtone, rightMidtone, accuracy: 0.04, "Midtones/skin tones below knee must stay unchanged")

        // 4) MIT ArtCNN C4F16 (.animeUpscale) & C4F16_DS (.retroRestore):
        //    - Produce crisp, distinct 2x outputs with ZERO 4K working textures (max dim == src dim)
        //    - Release all CNN textures immediately when returning to Clarity!
        let noisy = try makeNoisyBlurryAnimeBGRAPixelBuffer(width: 240, height: 135)
        let orig2x = try XCTUnwrap(enhancer.processToCGImage(pixelBuffer: noisy, preset: .animeUpscale, showOriginal: true))
        let up2x = try XCTUnwrap(enhancer.processToCGImage(pixelBuffer: noisy, preset: .animeUpscale))
        let retro2x = try XCTUnwrap(enhancer.processToCGImage(pixelBuffer: noisy, preset: .retroRestore))
        XCTAssertEqual(up2x.width, 480)
        XCTAssertEqual(retro2x.width, 480)
        XCTAssertGreaterThan(meanAbsolutePixelDifference(orig2x, up2x), 0.5)
        XCTAssertGreaterThan(meanAbsolutePixelDifference(orig2x, retro2x), 1.0)
        XCTAssertGreaterThan(meanAbsolutePixelDifference(up2x, retro2x), 0.5)
        XCTAssertEqual(enhancer.allocatedArtCNNTextureCount, 4, "ArtCNN uses exactly 4 1x working textures (conv0, ping, pong, conv6)")
        XCTAssertLessThanOrEqual(enhancer.maxWorkingTextureDimension, 240, "ArtCNN must allocate ZERO 2x/4K working textures")

        // Switching back to single-pass Clarity immediately frees ArtCNN working textures.
        _ = enhancer.processToCGImage(pixelBuffer: noisy, preset: .clarity)
        XCTAssertEqual(enhancer.allocatedWorkingTextureCount, 0, "All working textures must be freed when returning to pure Clarity")
    }

    func testLumaGuided420ChromaAAReducesColorBleedAcrossAnimeEdges() throws {
        guard MTLCreateSystemDefaultDevice() != nil else {
            throw XCTSkip("No Metal GPU available on host")
        }
        let enhancer = try XCTUnwrap(MetalVideoEnhancer())
        // 4:2:0 NV12 with bright red left half (x < 80) and dark neutral ink right half (x >= 80).
        // Raw bilinear chroma smears red across the boundary into dark pixels; Luma-Guided Chroma AA suppresses bleed.
        let edgeNV12 = try makeRedToDarkInkNV12PixelBuffer(width: 160, height: 80)
        let orig = try XCTUnwrap(enhancer.processToCGImage(pixelBuffer: edgeNV12, preset: .clarity, showOriginal: true))
        let chromaAA = try XCTUnwrap(enhancer.processToCGImage(pixelBuffer: edgeNV12, preset: .off, colorStyle: .nightEyeCare))
        let enhanced = try XCTUnwrap(enhancer.processToCGImage(pixelBuffer: edgeNV12, preset: .clarity))
        XCTAssertEqual(chromaAA.width, 160)

        let origBytes = rgbaBytes(of: orig)
        let enhBytes = rgbaBytes(of: enhanced)
        // Measure red-minus-blue chroma bleed on the dark pixel immediately right of the edge (x = 80, y = 40)
        let idx = (40 * 160 + 80) * 4
        let origBleed = Int(origBytes[idx]) - Int(origBytes[idx + 2])
        let enhBleed = Int(enhBytes[idx]) - Int(enhBytes[idx + 2])
        XCTAssertLessThan(enhBleed, origBleed, "Luma-Guided 4:2:0 Chroma AA must reduce red bleed (\(enhBleed)) vs raw bilinear (\(origBleed))")
    }

    func test1080pFusedGPUFrameTimeIsUltraFast() throws {
        guard MTLCreateSystemDefaultDevice() != nil else {
            throw XCTSkip("No Metal GPU available on host")
        }
        let enhancer = try XCTUnwrap(MetalVideoEnhancer())
        let nv12 = try makeSyntheticNV12PixelBuffer(width: 1920, height: 1080)

        // Warm up GPU
        _ = enhancer.processToEDRFloatPixels(pixelBuffer: nv12, preset: .clarity, debandingEnabled: true, colorStyle: .animePop, hdrStrength: .high, edrHeadroom: 3.0)

        let edrResult = try XCTUnwrap(enhancer.processToEDRFloatPixels(
            pixelBuffer: nv12,
            preset: .clarity,
            debandingEnabled: true,
            colorStyle: .animePop,
            hdrStrength: .high,
            edrHeadroom: 3.0
        ))
        print(String(format: "[1080p Fused Single-Pass Clarity+ChromaAA+DualDeband+AnimePop+LocalEDR] GPU: %.2f ms (artCNN: %d, maxTexDim: %d)", edrResult.gpuMs, enhancer.allocatedArtCNNTextureCount, enhancer.maxWorkingTextureDimension))
        XCTAssertEqual(enhancer.allocatedArtCNNTextureCount, 0)
        XCTAssertLessThanOrEqual(enhancer.maxWorkingTextureDimension, 120)
        XCTAssertLessThan(edrResult.gpuMs, 15.0, "1080p single-pass fused render should be well under 15ms on Apple Silicon")

        // Also benchmark single-pass tvOS HLG P010 pack
        let hlgResult = try XCTUnwrap(enhancer.processToHLGPixelBuffer(
            pixelBuffer: nv12,
            preset: .clarity,
            debandingEnabled: true,
            colorStyle: .animePop,
            hdrStrength: .high
        ))
        print(String(format: "[1080p Fused Single-Pass tvOS HLG P010] GPU: %.2f ms (artCNN: %d)", hlgResult.gpuMs, enhancer.allocatedArtCNNTextureCount))
        XCTAssertEqual(enhancer.allocatedArtCNNTextureCount, 0)

        // Benchmark tiled ArtCNN C4F16 on 720p NV12 (real-time budget check + zero 4K textures!)
        let nv12_720 = try makeSyntheticNV12PixelBuffer(width: 1280, height: 720)
        _ = enhancer.processToEDRFloatPixels(pixelBuffer: nv12_720, preset: .animeUpscale, hdrStrength: .medium, edrHeadroom: 2.5)
        let art720 = try XCTUnwrap(enhancer.processToEDRFloatPixels(
            pixelBuffer: nv12_720,
            preset: .animeUpscale,
            hdrStrength: .medium,
            edrHeadroom: 2.5
        ))
        print(String(format: "[720p Tiled ArtCNN C4F16 + ChromaAA + LocalEDR -> 1440p] GPU: %.2f ms (artCNN: %d, maxTexDim: %d)", art720.gpuMs, enhancer.allocatedArtCNNTextureCount, enhancer.maxWorkingTextureDimension))
        XCTAssertEqual(enhancer.allocatedArtCNNTextureCount, 4)
        XCTAssertLessThanOrEqual(enhancer.maxWorkingTextureDimension, 1280, "ArtCNN 720p must allocate ZERO 1440p/4K working textures")
        XCTAssertLessThan(art720.gpuMs, 35.0, "720p tiled ArtCNN C4F16 must stay well within 24fps real-time budget")
    }

    func testAsyncProcessToCGImageProducesValidOutputOffMainThread() async throws {
        guard let enhancer = MetalVideoEnhancer() else {
            throw XCTSkip("No Metal GPU available on host")
        }
        let pb = try makeSyntheticAnimeBGRAPixelBuffer(width: 160, height: 90)
        let image: CGImage? = await withCheckedContinuation { continuation in
            enhancer.processToCGImage(
                pixelBuffer: pb,
                preset: .clarity,
                modelTier: .fastS
            ) { rendered in
                continuation.resume(returning: rendered)
            }
        }
        let cg = try XCTUnwrap(image)
        XCTAssertEqual(cg.width, 160)
        XCTAssertEqual(cg.height, 90)
    }

    func testVideoFrameFreshnessWatchdogProbesThenFallsBackToNativeAndRecoversOnNewFrame() {
        var watchdog = VideoFrameFreshnessWatchdog(
            probeThresholdSeconds: 1.2,
            fallbackThresholdSeconds: 2.0
        )
        watchdog.recordFrameDelivered(mediaTime: 10.0)
        XCTAssertFalse(watchdog.isFallbackBypassed)

        // Below probe threshold: healthy
        let r1 = watchdog.evaluateMissingFrame(mediaTime: 10.8, isPlaying: true)
        XCTAssertEqual(r1.action, .healthy)
        XCTAssertFalse(r1.shouldNotifyStall)

        // Past 1.2s without a new frame: probe once
        let r2 = watchdog.evaluateMissingFrame(mediaTime: 11.3, isPlaying: true)
        XCTAssertEqual(r2.action, .probeCurrentItemTime)
        XCTAssertFalse(r2.shouldNotifyStall)

        // Still below 2.0s: does not re-probe every display-link tick
        let r3 = watchdog.evaluateMissingFrame(mediaTime: 11.6, isPlaying: true)
        XCTAssertEqual(r3.action, .healthy)

        // Past 2.0s: immediately fall back to native AVPlayerLayer and notify once
        let r4 = watchdog.evaluateMissingFrame(mediaTime: 12.1, isPlaying: true)
        XCTAssertEqual(r4.action, .fallbackToNativeLayer)
        XCTAssertTrue(r4.shouldNotifyStall)
        XCTAssertTrue(watchdog.isFallbackBypassed)

        // Repeated ticks while stalled stay bypassed without duplicate stall notifications
        let r5 = watchdog.evaluateMissingFrame(mediaTime: 13.0, isPlaying: true)
        XCTAssertEqual(r5.action, .fallbackToNativeLayer)
        XCTAssertFalse(r5.shouldNotifyStall)

        // Once a fresh decoded frame arrives, fallback clears cleanly
        watchdog.recordFrameDelivered(mediaTime: 13.2)
        XCTAssertFalse(watchdog.isFallbackBypassed)
    }

    @MainActor
    func testTemporaryVideoOutputAcquireAndReleaseLeavesPlainPlayerItemClean() {
        let item = AVPlayerItem(url: URL(string: "https://example.com/demo.m3u8")!)
        XCTAssertTrue(item.outputs.isEmpty)

        let acquired = VideoEnhancementOutputRegistry.acquireVideoOutput(on: item)
        XCTAssertTrue(acquired.created)
        XCTAssertEqual(item.outputs.count, 1)

        // Second borrow reuses the existing output without adding duplicates.
        let borrowed = VideoEnhancementOutputRegistry.acquireVideoOutput(on: item)
        XCTAssertFalse(borrowed.created)
        XCTAssertTrue(borrowed.output === acquired.output)
        XCTAssertEqual(item.outputs.count, 1)

        // Releasing temporary output when enhancement is off removes it cleanly.
        VideoEnhancementOutputRegistry.releaseTemporaryVideoOutput(
            acquired.output,
            from: item,
            created: acquired.created,
            keepAttached: false
        )
        XCTAssertTrue(item.outputs.isEmpty)
    }

    // MARK: - Synthetic Test Helpers

    private func makeLocalHighlightAndMidtoneBGRAPixelBuffer(width: Int, height: Int) throws -> CVPixelBuffer {
        var pb: CVPixelBuffer?
        let attrs: [String: Any] = [kCVPixelBufferMetalCompatibilityKey as String: true]
        let status = CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA, attrs as CFDictionary, &pb)
        guard status == kCVReturnSuccess, let buffer = pb else { throw NSError(domain: "Test", code: Int(status)) }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        let base = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)
        let bpr = CVPixelBufferGetBytesPerRow(buffer)
        for y in 0..<height {
            for x in 0..<width {
                let inLeftGlow = (x >= 44 && x <= 52 && y >= 24 && y <= 32)
                let inRightGlow = (x >= 140 && x <= 148 && y >= 24 && y <= 32)
                let v: UInt8 = (inLeftGlow || inRightGlow) ? 248 : 22
                let off = y * bpr + x * 4
                base[off + 0] = v
                base[off + 1] = v
                base[off + 2] = v
                base[off + 3] = 255
            }
        }
        return buffer
    }

    private func makeRedToDarkInkNV12PixelBuffer(width: Int, height: Int) throws -> CVPixelBuffer {
        var pb: CVPixelBuffer?
        let attrs: [String: Any] = [kCVPixelBufferMetalCompatibilityKey as String: true]
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault, width, height,
            kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, attrs as CFDictionary, &pb
        )
        guard status == kCVReturnSuccess, let buffer = pb else { throw NSError(domain: "Test", code: Int(status)) }
        CVBufferSetAttachment(buffer, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_709_2, .shouldPropagate)
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }

        let yBase = CVPixelBufferGetBaseAddressOfPlane(buffer, 0)!.assumingMemoryBound(to: UInt8.self)
        let yBpr = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
        for y in 0..<height {
            for x in 0..<width {
                // Sharp vertical boundary at x = 80: bright left (Y=190), dark ink right (Y=20)
                yBase[y * yBpr + x] = (x < 80) ? 190 : 20
            }
        }
        let uvBase = CVPixelBufferGetBaseAddressOfPlane(buffer, 1)!.assumingMemoryBound(to: UInt8.self)
        let uvBpr = CVPixelBufferGetBytesPerRowOfPlane(buffer, 1)
        let uvH = CVPixelBufferGetHeightOfPlane(buffer, 1)
        let uvW = CVPixelBufferGetWidthOfPlane(buffer, 1)
        for y in 0..<uvH {
            for x in 0..<uvW {
                // Vivid red on left (Cb=88, Cr=235), neutral dark on right (Cb=128, Cr=128)
                uvBase[y * uvBpr + x * 2 + 0] = (x < 40) ? 88 : 128
                uvBase[y * uvBpr + x * 2 + 1] = (x < 40) ? 235 : 128
            }
        }
        return buffer
    }

    private func makeBrightAndMidtoneBGRAPixelBuffer(width: Int, height: Int) throws -> CVPixelBuffer {
        var pb: CVPixelBuffer?
        let attrs: [String: Any] = [kCVPixelBufferMetalCompatibilityKey as String: true]
        let status = CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA, attrs as CFDictionary, &pb)
        guard status == kCVReturnSuccess, let buffer = pb else { throw NSError(domain: "Test", code: Int(status)) }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        let base = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)
        let bpr = CVPixelBufferGetBytesPerRow(buffer)
        for y in 0..<height {
            let v: UInt8 = y < height / 2 ? 245 : 128
            for x in 0..<width {
                let off = y * bpr + x * 4
                base[off + 0] = v
                base[off + 1] = v
                base[off + 2] = v
                base[off + 3] = 255
            }
        }
        return buffer
    }

    private func makeNoisyBlurryAnimeBGRAPixelBuffer(width: Int, height: Int) throws -> CVPixelBuffer {
        let buffer = try makeSyntheticAnimeBGRAPixelBuffer(width: width, height: height)
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        let base = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)
        let bpr = CVPixelBufferGetBytesPerRow(buffer)
        for y in 0..<height {
            for x in 0..<width {
                let offset = y * bpr + x * 4
                let hash = ((x &* 73856093) ^ (y &* 19349663)) & 0x1F
                let noise = Int(hash) - 16
                for c in 0..<3 {
                    base[offset + c] = UInt8(max(0, min(255, Int(base[offset + c]) + noise)))
                }
            }
        }
        return buffer
    }

    private func makeSyntheticAnimeBGRAPixelBuffer(width: Int, height: Int) throws -> CVPixelBuffer {
        var pb: CVPixelBuffer?
        let attrs: [String: Any] = [
            kCVPixelBufferMetalCompatibilityKey as String: true,
            kCVPixelBufferCGImageCompatibilityKey as String: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey as String: true
        ]
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault, width, height,
            kCVPixelFormatType_32BGRA, attrs as CFDictionary, &pb
        )
        guard status == kCVReturnSuccess, let buffer = pb else {
            throw NSError(domain: "Test", code: Int(status))
        }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        let base = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)
        let bpr = CVPixelBufferGetBytesPerRow(buffer)

        for y in 0..<height {
            for x in 0..<width {
                let offset = y * bpr + x * 4
                let distToLine = min(abs(Float(x) - Float(width) * 0.35), abs(Float(x - y) - 18.0))
                let inkBlend = max(0, min(1, (distToLine - 1.0) / 3.0))
                let r = UInt8((35 + 195 * inkBlend).rounded())
                let g = UInt8((32 + 178 * inkBlend).rounded())
                let b = UInt8((48 + 195 * inkBlend).rounded())
                base[offset + 0] = b
                base[offset + 1] = g
                base[offset + 2] = r
                base[offset + 3] = 255
            }
        }
        return buffer
    }

    private func makeSyntheticNV12PixelBuffer(width: Int, height: Int) throws -> CVPixelBuffer {
        var pb: CVPixelBuffer?
        let attrs: [String: Any] = [kCVPixelBufferMetalCompatibilityKey as String: true]
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault, width, height,
            kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, attrs as CFDictionary, &pb
        )
        guard status == kCVReturnSuccess, let buffer = pb else {
            throw NSError(domain: "Test", code: Int(status))
        }
        CVBufferSetAttachment(buffer, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_709_2, .shouldPropagate)
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }

        let yBase = CVPixelBufferGetBaseAddressOfPlane(buffer, 0)!.assumingMemoryBound(to: UInt8.self)
        let yBpr = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
        for y in 0..<height {
            for x in 0..<width {
                let dist = abs(x - width / 2)
                yBase[y * yBpr + x] = dist < 3 ? 32 : 200
            }
        }
        let uvBase = CVPixelBufferGetBaseAddressOfPlane(buffer, 1)!.assumingMemoryBound(to: UInt8.self)
        let uvBpr = CVPixelBufferGetBytesPerRowOfPlane(buffer, 1)
        let uvH = CVPixelBufferGetHeightOfPlane(buffer, 1)
        let uvW = CVPixelBufferGetWidthOfPlane(buffer, 1)
        for y in 0..<uvH {
            for x in 0..<uvW {
                uvBase[y * uvBpr + x * 2 + 0] = 128
                uvBase[y * uvBpr + x * 2 + 1] = 148
            }
        }
        return buffer
    }

    private func makeSyntheticP010SDRPixelBuffer(width: Int, height: Int) throws -> CVPixelBuffer {
        var pb: CVPixelBuffer?
        let attrs: [String: Any] = [kCVPixelBufferMetalCompatibilityKey as String: true]
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault, width, height,
            kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange, attrs as CFDictionary, &pb
        )
        guard status == kCVReturnSuccess, let buffer = pb else {
            throw NSError(domain: "Test", code: Int(status))
        }
        CVBufferSetAttachment(buffer, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_709_2, .shouldPropagate)
        CVBufferSetAttachment(buffer, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_709_2, .shouldPropagate)
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }

        let yBase = CVPixelBufferGetBaseAddressOfPlane(buffer, 0)!
        let yBpr = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
        for y in 0..<height {
            let row = yBase.advanced(by: y * yBpr).assumingMemoryBound(to: UInt16.self)
            for x in 0..<width {
                let code10: UInt16 = abs(x - width / 2) < 3 ? 120 : 780
                row[x] = code10 << 6
            }
        }
        let uvBase = CVPixelBufferGetBaseAddressOfPlane(buffer, 1)!
        let uvBpr = CVPixelBufferGetBytesPerRowOfPlane(buffer, 1)
        let uvH = CVPixelBufferGetHeightOfPlane(buffer, 1)
        let uvW = CVPixelBufferGetWidthOfPlane(buffer, 1)
        for y in 0..<uvH {
            let row = uvBase.advanced(by: y * uvBpr).assumingMemoryBound(to: UInt16.self)
            for x in 0..<uvW {
                row[x * 2 + 0] = 512 << 6
                row[x * 2 + 1] = 560 << 6
            }
        }
        return buffer
    }

    private func rgbaBytes(of image: CGImage) -> [UInt8] {
        let w = image.width
        let h = image.height
        var buf = [UInt8](repeating: 0, count: w * h * 4)
        let cs = CGColorSpaceCreateDeviceRGB()
        let ctx = CGContext(
            data: &buf,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: w * 4,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return buf
    }

    private func meanAbsolutePixelDifference(_ a: CGImage, _ b: CGImage, xRange: Range<Int>? = nil) -> Double {
        let ba = rgbaBytes(of: a)
        let bb = rgbaBytes(of: b)
        let w = a.width
        let h = a.height
        let xs = xRange ?? (0..<w)
        var sum = 0.0
        var count = 0
        for y in 0..<h {
            for x in xs {
                let i = (y * w + x) * 4
                sum += abs(Double(ba[i]) - Double(bb[i]))
                sum += abs(Double(ba[i + 1]) - Double(bb[i + 1]))
                sum += abs(Double(ba[i + 2]) - Double(bb[i + 2]))
                count += 3
            }
        }
        return count > 0 ? sum / Double(count) : 0
    }

    private func averageLuma(_ image: CGImage) -> Double {
        let bytes = rgbaBytes(of: image)
        var sum = 0.0
        let pixels = image.width * image.height
        for i in stride(from: 0, to: bytes.count, by: 4) {
            sum += (0.2126 * Double(bytes[i]) + 0.7152 * Double(bytes[i + 1]) + 0.0722 * Double(bytes[i + 2])) / 255.0
        }
        return sum / Double(max(pixels, 1))
    }
}
