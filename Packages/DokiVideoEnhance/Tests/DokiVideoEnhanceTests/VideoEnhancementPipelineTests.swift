@preconcurrency import AVFoundation
import CoreGraphics
import CoreMedia
import CoreVideo
import Foundation
import Testing
@testable import DokiVideoEnhance

@Suite("Video Enhancement Pipeline (EDR/HLG HDR, Clarity CAS, Deband, ColorStyle)")
struct VideoEnhancementPipelineTests {
    private static var demoMediaURL: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("App/SharedResources/DemoMedia/doki-demo-24min.mp4")
    }

    @MainActor
    @Test("HDRStrength curves match BT.2408 HLG & EDR targets and active toolbar badges")
    func hdrStrengthAndConfiguration() {
        #expect(HDRStrength.low.peakNits == 362)
        #expect(HDRStrength.medium.peakNits == 482)
        #expect(HDRStrength.high.peakNits == 681)
        #expect(HDRStrength.high.edrBoost > HDRStrength.medium.edrBoost)
        #expect(HDRStrength.medium.edrBoost > HDRStrength.low.edrBoost)

        let cfg = VideoEnhancementConfiguration(
            preset: .clarity,
            debandingEnabled: true,
            colorStyle: .animePop,
            sdrToHDR: true,
            hdrStrength: .medium
        )
        #expect(cfg.hasAnyRequestedEnhancement)

        let suite = "com.doki.videoenhance.store.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = VideoEnhancementStore(defaults: defaults)
        store.preset = .clarity
        store.sdrToHDR = true
        store.runtimeDecision = VideoEnhancementPolicy.evaluate(
            .init(
                configuration: store.configuration,
                platform: .iOS,
                sourceSize: CGSize(width: 1920, height: 1080),
                drawableSize: CGSize(width: 2145, height: 1206),
                isHDRDisplaySupported: true
            )
        )
        #expect(store.activeToolbarBadge == "清晰·HDR")
        #expect(store.runtimeDecision.usesEDRMetalLayer == true)
        #expect(store.runtimeDecision.usesSampleBufferDisplay == false)
    }

    @Test("Policy preserves Deband/Color/HDR on 4K sources while bypassing only SR")
    func policyMatrixFor4KAndDisplayCapabilities() {
        let config = VideoEnhancementConfiguration(
            preset: .animeUpscale,
            debandingEnabled: true,
            colorStyle: .animePop,
            sdrToHDR: true,
            hdrStrength: .medium
        )
        let tv4K = VideoEnhancementPolicy.evaluate(
            .init(
                configuration: config,
                platform: .tvOS,
                sourceSize: CGSize(width: 3840, height: 2160),
                drawableSize: CGSize(width: 3840, height: 2160),
                isHDRDisplaySupported: true
            )
        )
        #expect(tv4K.effectivePreset == .off)
        #expect(tv4K.bypassReason == nil)
        #expect(tv4K.isActive == true)
        #expect(tv4K.effectiveDebanding == true)
        #expect(tv4K.effectiveColorStyle == .animePop)
        #expect(tv4K.effectiveSDRToHDR == true)
        #expect(tv4K.usesSampleBufferDisplay == true)

        let macSDRFallback = VideoEnhancementPolicy.evaluate(
            .init(
                configuration: VideoEnhancementConfiguration(
                    preset: .off,
                    debandingEnabled: true,
                    sdrToHDR: true
                ),
                platform: .macOS,
                sourceSize: CGSize(width: 1920, height: 1080),
                drawableSize: CGSize(width: 1920, height: 1080),
                isHDRDisplaySupported: false
            )
        )
        #expect(macSDRFallback.effectiveSDRToHDR == false)
        #expect(macSDRFallback.effectiveDebanding == true)
        #expect(macSDRFallback.usesSampleBufferDisplay == false)
        #expect(macSDRFallback.usesEDRMetalLayer == false)
    }

    @Test("Real Metal GPU produces valid 10-bit HLG P010 pixel buffers, screen-aligned split, and color styles")
    func realMetalGPUHLGAndColorStyles() throws {
        guard let enhancer = MetalVideoEnhancer() else {
            return
        }
        let src = try makeBGRABuffer(width: 256, height: 144) { x, y in
            if abs(x - 128) <= 1 {
                return (12, 12, 12, 255)
            }
            let step = UInt8((x / 16) * 14 + 20)
            return (step, UInt8(min(255, Int(step) + (y / 8))), step, 255)
        }

        // Single-pass Clarity + Deband + AnimePop + HLG P010 (zero intermediate textures)
        let hlgDirect = try #require(enhancer.processToHLGPixelBuffer(
            pixelBuffer: src,
            preset: .clarity,
            debandingEnabled: true,
            colorStyle: .animePop,
            hdrStrength: .high
        ))
        #expect(CVPixelBufferGetPixelFormatType(hlgDirect.buffer) == kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange)
        #expect(CVPixelBufferGetWidth(hlgDirect.buffer) == 256)
        #expect(enhancer.allocatedArtCNNTextureCount == 0)

        let transfer = CVBufferCopyAttachment(hlgDirect.buffer, kCVImageBufferTransferFunctionKey, nil) as? String
        let primaries = CVBufferCopyAttachment(hlgDirect.buffer, kCVImageBufferColorPrimariesKey, nil) as? String
        #expect(transfer == (kCVImageBufferTransferFunction_ITU_R_2100_HLG as String))
        #expect(primaries == (kCVImageBufferColorPrimaries_ITU_R_2020 as String))

        // AnimeUpscale S-CNN + HLG P010 produces 2x output
        let hlgCNN = try #require(enhancer.processToHLGPixelBuffer(
            pixelBuffer: src,
            preset: .animeUpscale,
            modelTier: .fastS,
            debandingEnabled: true,
            colorStyle: .animePop,
            hdrStrength: .high
        ))
        #expect(CVPixelBufferGetWidth(hlgCNN.buffer) == 512)
        #expect(CVPixelBufferGetHeight(hlgCNN.buffer) == 288)

        let popImg = try #require(enhancer.processToCGImage(
            pixelBuffer: src,
            preset: .clarity,
            debandingEnabled: true,
            colorStyle: .animePop
        ))
        let nightImg = try #require(enhancer.processToCGImage(
            pixelBuffer: src,
            preset: .off,
            debandingEnabled: false,
            colorStyle: .nightEyeCare
        ))
        #expect(popImg.width == 256 && nightImg.width == 256)

        // Split-screen HLG HDR comparison with local bright glow on dark scene must strongly lift highlights
        // on the enhanced left side while keeping the original right side at unboosted SDR reference white.
        let localGlow = try makeBGRABuffer(width: 192, height: 96) { x, y in
            let inLeft = (x >= 40 && x <= 56 && y >= 40 && y <= 56)
            let inRight = (x >= 136 && x <= 152 && y >= 40 && y <= 56)
            return (inLeft || inRight) ? (245, 245, 245, 255) : (20, 20, 20, 255)
        }
        let splitHDR = try #require(enhancer.processToHLGPixelBuffer(
            pixelBuffer: localGlow,
            preset: .off,
            hdrStrength: .high,
            splitPosition: 0.5,
            showOriginal: false
        ))
        CVPixelBufferLockBaseAddress(splitHDR.buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(splitHDR.buffer, .readOnly) }
        let base = try #require(CVPixelBufferGetBaseAddressOfPlane(splitHDR.buffer, 0))
        let bpr = CVPixelBufferGetBytesPerRowOfPlane(splitHDR.buffer, 0)
        let row = base.advanced(by: 48 * bpr)
        let leftLuma10 = row.load(fromByteOffset: 48 * 2, as: UInt16.self) >> 6
        let rightLuma10 = row.load(fromByteOffset: 144 * 2, as: UInt16.self) >> 6
        #expect(leftLuma10 > rightLuma10 + 100, "Enhanced local-aware HDR side (\(leftLuma10)) must be strongly brighter than original SDR side (\(rightLuma10))")
    }

    @Test("Real media frames from doki-demo-24min.mp4 run through single-pass Clarity + EDR + HLG")
    func realDemoMediaFramesPipeline() async throws {
        let mediaURL = Self.demoMediaURL
        guard FileManager.default.fileExists(atPath: mediaURL.path) else {
            return
        }
        let asset = AVURLAsset(url: mediaURL)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        let videoTrack = try #require(tracks.first)
        let reader = try AVAssetReader(asset: asset)
        let outputSettings: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
        ]
        let trackOutput = AVAssetReaderTrackOutput(track: videoTrack, outputSettings: outputSettings)
        trackOutput.alwaysCopiesSampleData = false
        reader.add(trackOutput)
        #expect(reader.startReading())

        var frames: [CVPixelBuffer] = []
        while frames.count < 2, let sample = trackOutput.copyNextSampleBuffer() {
            if let pb = CMSampleBufferGetImageBuffer(sample) {
                frames.append(pb)
            }
        }
        reader.cancelReading()
        #expect(!frames.isEmpty)

        if let enhancer = MetalVideoEnhancer() {
            let edrOut = enhancer.processToEDRFloatPixels(
                pixelBuffer: frames[0],
                preset: .clarity,
                debandingEnabled: true,
                colorStyle: .animePop,
                hdrStrength: .high,
                edrHeadroom: 3.0
            )
            #expect(edrOut != nil)
            #expect(enhancer.allocatedArtCNNTextureCount == 0)

            let hdrOut = enhancer.processToHLGPixelBuffer(
                pixelBuffer: frames[0],
                preset: .clarity,
                debandingEnabled: true,
                colorStyle: .natural,
                hdrStrength: .medium
            )
            #expect(hdrOut != nil)
            if let hdrOut {
                #expect(CVPixelBufferGetPixelFormatType(hdrOut.buffer) == kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange)
            }
        }
    }

    private func makeBGRABuffer(
        width: Int,
        height: Int,
        pixel: (Int, Int) -> (UInt8, UInt8, UInt8, UInt8)
    ) throws -> CVPixelBuffer {
        var pb: CVPixelBuffer?
        let attrs: [String: Any] = [
            kCVPixelBufferCGImageCompatibilityKey as String: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey as String: true,
            kCVPixelBufferMetalCompatibilityKey as String: true,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:],
        ]
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault,
            width,
            height,
            kCVPixelFormatType_32BGRA,
            attrs as CFDictionary,
            &pb
        )
        #expect(status == kCVReturnSuccess)
        let buffer = try #require(pb)
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        let rowBytes = CVPixelBufferGetBytesPerRow(buffer)
        let base = try #require(CVPixelBufferGetBaseAddress(buffer)).assumingMemoryBound(to: UInt8.self)
        for y in 0..<height {
            for x in 0..<width {
                let (b, g, r, a) = pixel(x, y)
                let idx = y * rowBytes + x * 4
                base[idx] = b
                base[idx + 1] = g
                base[idx + 2] = r
                base[idx + 3] = a
            }
        }
        return buffer
    }
}
