import CoreMedia
import CoreVideo
import Foundation
import Metal
import Testing
@testable import DokiVideoEnhance

@Suite("DokiVideoEnhance v3: Winograd F32, MetalFX, DV 8.4, Dynamic HDR->SDR TM & Smart Auto")
struct VideoEnhancementV3Tests {
    @Test("Smart Auto preset routes SD/720p/1080p/4K and unlocks F32/AppleML/MetalFX/TNF/DV8.4")
    func smartAutoPolicyAndCapabilities() {
        let autoCfg = VideoEnhancementConfiguration(preset: .auto)

        // 480p SD -> retroRestore + temporal denoise on macOS
        let sd = VideoEnhancementPolicy.evaluate(.init(
            configuration: autoCfg,
            platform: .macOS,
            preferredModelTier: .standardM,
            sourceSize: CGSize(width: 854, height: 480),
            drawableSize: CGSize(width: 2560, height: 1440),
            isTemporalNoiseFilterAvailable: true
        ))
        #expect(sd.effectivePreset == .retroRestore)
        #expect(sd.effectiveEngine == .artCNN32)
        #expect(sd.effectiveTemporalDenoise == true)
        #expect(sd.resolvedFromAutoPreset == true)

        // 720p on plugged-in Apple TV 4K -> ArtCNN F32
        let tv720 = VideoEnhancementPolicy.evaluate(.init(
            configuration: autoCfg,
            platform: .tvOS,
            preferredModelTier: .standardM,
            sourceSize: CGSize(width: 1280, height: 720),
            drawableSize: CGSize(width: 3840, height: 2160)
        ))
        #expect(tv720.effectivePreset == .animeUpscale)
        #expect(tv720.effectiveEngine == .artCNN32)

        // 1080p at ~1x viewport -> ultra-fast Clarity
        let mac1080 = VideoEnhancementPolicy.evaluate(.init(
            configuration: autoCfg,
            platform: .macOS,
            sourceSize: CGSize(width: 1920, height: 1080),
            drawableSize: CGSize(width: 1920, height: 1080)
        ))
        #expect(mac1080.effectivePreset == .clarity)
        #expect(mac1080.effectiveEngine == .fusedMetal)

        // Cinema 3D upscale routes to Apple ML when available, otherwise MetalFX
        let cinemaML = VideoEnhancementPolicy.evaluate(.init(
            configuration: VideoEnhancementConfiguration(preset: .cinemaUpscale),
            platform: .macOS,
            sourceSize: CGSize(width: 1280, height: 720),
            drawableSize: CGSize(width: 2560, height: 1440),
            isAppleLowLatencySRAvailable: true,
            isMetalFXSpatialAvailable: true
        ))
        #expect(cinemaML.effectiveEngine == .appleLowLatencyML)

        let cinemaMFX = VideoEnhancementPolicy.evaluate(.init(
            configuration: VideoEnhancementConfiguration(preset: .cinemaUpscale),
            platform: .macOS,
            sourceSize: CGSize(width: 1280, height: 720),
            drawableSize: CGSize(width: 2560, height: 1440),
            isAppleLowLatencySRAvailable: false,
            isMetalFXSpatialAvailable: true
        ))
        #expect(cinemaMFX.effectiveEngine == .metalFXSpatial)

        // Soft subtitles decoupled via AVPlayerItemLegibleOutput no longer kill video enhancement
        let decoupledSubs = VideoEnhancementPolicy.evaluate(.init(
            configuration: VideoEnhancementConfiguration(preset: .clarity),
            hasSoftSubtitles: true,
            softSubtitlesDecoupled: true
        ))
        #expect(decoupledSubs.isActive == true)
        #expect(decoupledSubs.bypassReason == nil)

        // Native HDR on SDR screen triggers dynamic BT.2390 HDR->SDR tone mapping when opted in
        let hdrOnSDR = VideoEnhancementPolicy.evaluate(.init(
            configuration: VideoEnhancementConfiguration(preset: .off, hdrToneMappingForSDRDisplay: true),
            platform: .macOS,
            sourceSize: CGSize(width: 1920, height: 1080),
            drawableSize: CGSize(width: 1920, height: 1080),
            isHDR: true,
            isHDRDisplaySupported: false,
            allowNativeHDREnhancement: true
        ))
        #expect(hdrOnSDR.isActive == true)
        #expect(hdrOnSDR.nativeHDRHandling == .dynamicToneMapToSDR)

        // tvOS HDR with dynamic metadata activates DV 8.4 flag
        let tvDV = VideoEnhancementPolicy.evaluate(.init(
            configuration: VideoEnhancementConfiguration(preset: .clarity, sdrToHDR: true, hdrDynamicMetadataEnabled: true),
            platform: .tvOS,
            isHDRDisplaySupported: true,
            isDolbyVisionMetadataAvailable: true
        ))
        #expect(tvDV.usesDolbyVisionDynamicMetadata == true)
    }

    @MainActor
    @Test("Per-subject video enhancement profile round-trips and restores cleanly")
    func perSubjectProfilePersistence() {
        let suite = "com.doki.videoenhance.v3.profiles.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = VideoEnhancementStore(defaults: defaults)
        store.preset = .retroRestore
        store.debandStrength = .high
        store.colorStyle = .celFilm
        store.autoCropLetterbox = true
        store.fineTune = VideoColorFineTune(brightness: 0.05, contrast: 1.08, saturation: 1.12, warmth: 0.04, sharpness: 1.2)
        store.saveCurrentProfile(for: "bgm-12345")

        #expect(store.hasSavedProfile(for: "bgm-12345"))
        store.preset = .off
        store.debandStrength = .off
        store.colorStyle = .natural
        store.autoCropLetterbox = false
        store.resetFineTune()

        #expect(store.applySavedProfileIfPresent(for: "bgm-12345"))
        #expect(store.preset == .retroRestore)
        #expect(store.debandStrength == .high)
        #expect(store.colorStyle == .celFilm)
        #expect(store.autoCropLetterbox == true)
        #expect(abs(store.fineTune.contrast - 1.08) < 0.001)

        store.clearSavedProfile(for: "bgm-12345")
        #expect(!store.hasSavedProfile(for: "bgm-12345"))
    }

    @Test("Real Metal GPU runs Winograd ArtCNN C4F32, MetalFX Spatial, Dolby Vision 8.4 metadata, and Native PQ->SDR dynamic tone mapping")
    func realGPUV3EnginesAndDolbyVision84() throws {
        guard let enhancer = MetalVideoEnhancer() else { return }

        // 1) ArtCNN C4F32 (48k params, 32 channels, 3D-dispatched Winograd F(2x2, 3x3)) on real GPU
        let src360 = try makeTestNV12(width: 640, height: 360)
        _ = enhancer.processToEDRFloatPixels(
            pixelBuffer: src360,
            preset: .animeUpscale,
            modelTier: .standardM,
            debandStrength: .medium,
            colorStyle: .celFilm,
            hdrStrength: .medium,
            edrHeadroom: 2.5,
            chromaMode: .highCovariance
        )
        let f32Up = try #require(enhancer.processToEDRFloatPixels(
            pixelBuffer: src360,
            preset: .animeUpscale,
            modelTier: .standardM,
            debandStrength: .medium,
            colorStyle: .celFilm,
            hdrStrength: .medium,
            edrHeadroom: 2.5,
            chromaMode: .highCovariance
        ))
        #expect(f32Up.width == 1280 && f32Up.height == 720)
        #expect(enhancer.allocatedArtCNNTextureCount == 4)
        #expect(enhancer.maxWorkingTextureDimension <= 640)
        print(String(format: "[360p->720p Winograd ArtCNN C4F32 + Covariance Chroma + CelFilm + LocalEDR] GPU: %.2f ms", f32Up.gpuMs))

        // 2) MetalFX Spatial Scaler (.cinemaUpscale) on real GPU
        if enhancer.isMetalFXSupported {
            _ = enhancer.processToEDRFloatPixels(
                pixelBuffer: src360,
                preset: .cinemaUpscale,
                debandStrength: .low,
                hdrStrength: .medium,
                edrHeadroom: 2.0
            )
            let mfx = try #require(enhancer.processToEDRFloatPixels(
                pixelBuffer: src360,
                preset: .cinemaUpscale,
                debandStrength: .low,
                hdrStrength: .medium,
                edrHeadroom: 2.0
            ))
            #expect(mfx.width == 1280 && mfx.height == 720)
            #expect(enhancer.allocatedArtCNNTextureCount == 0)
            print(String(format: "[360p->720p MetalFX Spatial + LocalEDR] GPU: %.2f ms", mfx.gpuMs))
        }

        // 3) Dolby Vision 8.4 per-frame metadata attachment on 10-bit HLG P010 output
        let hlg = try #require(enhancer.processToHLGPixelBuffer(
            pixelBuffer: src360,
            preset: .clarity,
            debandStrength: .high,
            colorStyle: .animePop,
            hdrStrength: .high,
            attachDolbyVisionMetadata: true,
            nominalFPS: 24.0
        ))
        #expect(CVPixelBufferGetPixelFormatType(hlg.buffer) == kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange)
        #expect(HDRFormatInspector.inspect(pixelBuffer: hlg.buffer) == .hlg)

        // 4) Native HDR10 (PQ ST.2084) -> SDR dynamic BT.2390 tone mapping on SDR display
        let pqBuf = try makeSyntheticPQ10BitBuffer(width: 192, height: 108)
        #expect(HDRFormatInspector.inspect(pixelBuffer: pqBuf) == .hdr10)
        let mappedSDR = try #require(enhancer.processToCGImage(
            pixelBuffer: pqBuf,
            preset: .off,
            nativeHDRHandling: .dynamicToneMapToSDR
        ))
        #expect(mappedSDR.width == 192 && mappedSDR.height == 108)
        // Verify specialized pipeline cache is populated cleanly
        #expect(enhancer.specializedPipelineCacheCount >= 2)
    }

    private func makeTestNV12(width: Int, height: Int) throws -> CVPixelBuffer {
        var pb: CVPixelBuffer?
        let attrs: [String: Any] = [
            kCVPixelBufferMetalCompatibilityKey as String: true,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:]
        ]
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault, width, height,
            kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            attrs as CFDictionary, &pb
        )
        #expect(status == kCVReturnSuccess)
        let buf = try #require(pb)
        CVPixelBufferLockBaseAddress(buf, [])
        defer { CVPixelBufferUnlockBaseAddress(buf, []) }
        let yBase = try #require(CVPixelBufferGetBaseAddressOfPlane(buf, 0)).assumingMemoryBound(to: UInt8.self)
        let yBPR = CVPixelBufferGetBytesPerRowOfPlane(buf, 0)
        for y in 0..<height {
            for x in 0..<width {
                let isLine = (abs(x - y * 2) <= 2) || (x % 40 == 0)
                yBase[y * yBPR + x] = isLine ? 22 : UInt8(60 + (x * 160 / max(1, width)))
            }
        }
        let uvBase = try #require(CVPixelBufferGetBaseAddressOfPlane(buf, 1)).assumingMemoryBound(to: UInt8.self)
        let uvBPR = CVPixelBufferGetBytesPerRowOfPlane(buf, 1)
        for y in 0..<(height / 2) {
            for x in 0..<(width / 2) {
                uvBase[y * uvBPR + x * 2] = 148
                uvBase[y * uvBPR + x * 2 + 1] = 112
            }
        }
        return buf
    }

    private func makeSyntheticPQ10BitBuffer(width: Int, height: Int) throws -> CVPixelBuffer {
        var pb: CVPixelBuffer?
        let attrs: [String: Any] = [
            kCVPixelBufferMetalCompatibilityKey as String: true,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:]
        ]
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault, width, height,
            kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange,
            attrs as CFDictionary, &pb
        )
        #expect(status == kCVReturnSuccess)
        let buf = try #require(pb)
        CVBufferSetAttachment(buf, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_2020, .shouldPropagate)
        CVBufferSetAttachment(buf, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_SMPTE_ST_2084_PQ, .shouldPropagate)
        CVBufferSetAttachment(buf, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_2020, .shouldPropagate)
        CVPixelBufferLockBaseAddress(buf, [])
        defer { CVPixelBufferUnlockBaseAddress(buf, []) }
        let yBase = try #require(CVPixelBufferGetBaseAddressOfPlane(buf, 0))
        let yBPR = CVPixelBufferGetBytesPerRowOfPlane(buf, 0)
        for y in 0..<height {
            let row = yBase.advanced(by: y * yBPR).assumingMemoryBound(to: UInt16.self)
            for x in 0..<width {
                let code10: UInt16 = (x < width / 2) ? 760 : 480
                row[x] = code10 << 6
            }
        }
        let uvBase = try #require(CVPixelBufferGetBaseAddressOfPlane(buf, 1))
        let uvBPR = CVPixelBufferGetBytesPerRowOfPlane(buf, 1)
        for y in 0..<(height / 2) {
            let row = uvBase.advanced(by: y * uvBPR).assumingMemoryBound(to: UInt16.self)
            for x in 0..<(width / 2) {
                row[x * 2] = 512 << 6
                row[x * 2 + 1] = 512 << 6
            }
        }
        return buf
    }
}
