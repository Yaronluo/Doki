import AVFoundation
import CoreGraphics
import CoreVideo
import Foundation
@preconcurrency import Metal
import QuartzCore

/// Unified low-power GPU video enhancement pipeline (DokiVideoEnhance v3):
/// - **Precompiled `.metallib` + `MTLFunctionConstantValues` branch-free specialization + `MTLBinaryArchive` disk cache**.
/// - **Winograd $F(2\times 2, 3\times 3)$ accelerated MIT `Artoriuz/ArtCNN`** pure-Luma FP16 CNNs:
///   `C4F16`/`C4F16_DS` (16ch) & `C4F32`/`C4F32_DS` (32ch, 48k params) in a single compute encoder on a private `MTLHeap`,
///   with **ZERO 4K working texture allocation**.
/// - **Multi-engine hardware routing**: OS 26+ `VTLowLatencySuperResolutionScaler`, `MTLFXSpatialScaler` (macOS/iOS/tvOS 27.2+),
///   OS 26+ `VTTemporalNoiseFilter` (macOS/iOS real hardware), and OS 18+/26+ `VTHDRPerFrameMetadataGenerationSession`
///   (Dolby Vision Profile 8.4 per-frame dynamic metadata on 10-bit HLG P010 output).
/// - **Temporal-stabilized 1/16 local luminance + scene-cut detection + auto-letterbox bar detection + BT.2390/BT.2446A HDR**.
public final class MetalVideoEnhancer: @unchecked Sendable {
    // MARK: - Metal Uniform Mirrors (16-Byte Aligned)

    private struct ArtCNNConv0Uniforms {
        var isFullRange: Int32
        var is10BitP010: Int32
        var hdrTransfer: Int32
        var pad0: Int32 = 0
    }

    private struct ArtCNNHiddenUniforms {
        var applyReLU: Int32
        var pad0: Int32 = 0
        var pad1: Int32 = 0
        var pad2: Int32 = 0
    }

    private struct LocalLumaUniforms {
        var isFullRange: Int32
        var is10BitP010: Int32
        var hdrTransfer: Int32
        var isBT2020: Int32
    }

    private struct TemporalBlurUniforms {
        var hasPrevious: Int32
        var temporalAlpha: Float
        var sceneCutThreshold: Float
        var pad0: Int32 = 0
    }

    internal struct FrameAnalysisStats {
        var avgLinearLuma: Float = 0.25
        var peakLinearLuma: Float = 1.0
        var prevAvgLinearLuma: Float = 0.25
        var sceneChangeFlag: UInt32 = 1
        var topBarDarkRatio: Float = 0
        var bottomBarDarkRatio: Float = 0
        var leftBarDarkRatio: Float = 0
        var rightBarDarkRatio: Float = 0
        var smoothedCropY: Float = 0
        var smoothedCropX: Float = 0
        var pad0: Float = 0
        var pad1: Float = 0
    }

    private struct PresentFusedUniforms {
        var uvTransform: SIMD4<Float>
        var hdrCurve: SIMD4<Float>
        var texelSize: SIMD4<Float>
        var flags: SIMD4<Int32>
        var formatFlags: SIMD4<Int32>
        var splitParams: SIMD4<Float>
        var fineTune0: SIMD4<Float>
        var fineTune1: SIMD4<Float>
    }

    private struct PackHLGUniforms {
        var curve: SIMD4<Float>
        var row0: SIMD4<Float>
        var row1: SIMD4<Float>
        var row2: SIMD4<Float>
        var texelSize: SIMD4<Float>
        var uvTransform: SIMD4<Float>
        var flags: SIMD4<Int32>
        var formatFlags: SIMD4<Int32>
        var splitParams: SIMD4<Float>
        var fineTune0: SIMD4<Float>
        var fineTune1: SIMD4<Float>
    }

    private struct ArtCNNBuffers {
        let layers: [any MTLBuffer]
        let slices: Int
    }

    private enum DirectInput {
        case yuv(y: any MTLTexture, cbcr: any MTLTexture, colorMatrix: Int32, isFullRange: Bool, is10Bit: Bool, hdrTransfer: Int32)
        case rgba(tex: any MTLTexture, hdrTransfer: Int32, isBT2020: Bool)

        var hdrTransfer: Int32 {
            switch self {
            case let .yuv(_, _, _, _, _, t): t
            case let .rgba(_, t, _): t
            }
        }
        var isBT2020: Bool {
            switch self {
            case let .yuv(_, _, m, _, _, _): m == 2
            case let .rgba(_, _, b): b
            }
        }
    }

    private enum PresentVariant: Hashable {
        case directYUV
        case rgba
        case artCNNYUV
        case artCNNBGRA

        var fragmentName: String {
            switch self {
            case .directYUV: "doki_present_direct_yuv"
            case .rgba: "doki_present_rgba"
            case .artCNNYUV: "doki_present_artcnn_yuv"
            case .artCNNBGRA: "doki_present_artcnn_bgra"
            }
        }
    }

    private struct PresentPipelineKey: Hashable {
        let variant: PresentVariant
        let pixelFormat: MTLPixelFormat
        let enableClarity: Bool
        let enableAntiRinging: Bool
        let debandLevel: Int32
        let colorStyle: Int32
        let colorOutputMode: Int32
        let hasLocalLuma: Bool
        let highQualityChroma: Bool
        let hasSplit: Bool
        let hasFineTune: Bool
        let nativeHDRMode: Int32
    }

    /// Snapshot of per-frame GPU runtime diagnostics for Nerd Stats & telemetry.
    public struct RenderFrameStats: Sendable {
        public var gpuMilliseconds: Double
        public var activeEngineLabel: String
        public var detectedPeakNits: Float
        public var sceneChanged: Bool
        public var temporalDenoiseUsed: Bool
        public var dolbyVisionMetadataAttached: Bool
        public var cropY: Float
        public var cropX: Float
    }

    // MARK: - Core Metal State

    public let device: any MTLDevice
    public let isPrecompiledLibrary: Bool
    private let commandQueue: any MTLCommandQueue
    private let library: any MTLLibrary
    private let vertexFunction: any MTLFunction
    private var textureCache: CVMetalTextureCache?
    private var binaryArchive: (any MTLBinaryArchive)?
    private var binaryArchiveURL: URL?
    private var binaryArchiveDirty = false
    private var presentPipelineCache: [PresentPipelineKey: any MTLRenderPipelineState] = [:]

    // Compute pipelines (Winograd ArtCNN F16 & F32, 1/16 temporal analysis, MetalFX pre-convert, HLG/DV8.4 packers)
    private let artcnnConv0YUVF16Pipeline: any MTLComputePipelineState
    private let artcnnConv0BGRAF16Pipeline: any MTLComputePipelineState
    private let artcnnWinogradHiddenF16Pipeline: any MTLComputePipelineState
    private let artcnnConvLastF16Pipeline: any MTLComputePipelineState

    private let artcnnConv0YUVF32Pipeline: any MTLComputePipelineState
    private let artcnnConv0BGRAF32Pipeline: any MTLComputePipelineState
    private let artcnnWinogradHiddenF32Pipeline: any MTLComputePipelineState
    private let artcnnConvLastF32Pipeline: any MTLComputePipelineState

    private let localLumaDownsampleYUVPipeline: any MTLComputePipelineState
    private let localLumaDownsampleBGRAPipeline: any MTLComputePipelineState
    private let frameStatsReducePipeline: any MTLComputePipelineState
    private let localLumaTemporalBlurPipeline: any MTLComputePipelineState
    private let yuvToRGBA16FPipeline: any MTLComputePipelineState

    private let packDirectYUVHLGPipeline: any MTLComputePipelineState
    private let packRGBAHLGPipeline: any MTLComputePipelineState
    private let packArtCNNYUVHLGPipeline: any MTLComputePipelineState
    private let packArtCNNBGRAHLGPipeline: any MTLComputePipelineState

    // Pre-transformed Winograd weight buffers (F16 always loaded; F32 lazily built only when used!)
    private let artCNN_C4F16: ArtCNNBuffers
    private let artCNN_C4F16_DS: ArtCNNBuffers
    private var artCNN_C4F32: ArtCNNBuffers?
    private var artCNN_C4F32_DS: ArtCNNBuffers?

    // Hardware accelerator sub-engines
    public let appleSREngine = AppleLowLatencySREngine()
    public let metalFXEngine: MetalFXSpatialEngine
    public let temporalNoiseFilter = TemporalNoiseFilterEngine()
    public let dolbyVisionEngine = DolbyVisionMetadataEngine()

    // Tiny fallback texture + 64-byte shared frame analysis buffer
    private let fallbackLocalLumaTex: any MTLTexture
    private let frameStatsBuffer: any MTLBuffer

    public var preferredModelTier: VideoEnhancementModelTier {
        device.supportsFamily(.apple7) ? .standardM : .fastS
    }

    public var isMetalFXSupported: Bool {
        MetalFXSpatialEngine.isSupported(on: device)
    }

    // Lazily allocated private MTLHeap + ArtCNN working textures (ZERO allocated for clarity/off; ZERO 4K textures ever!)
    private var artCachedWidth: Int = 0
    private var artCachedHeight: Int = 0
    private var artCachedSlices: Int = 0
    private var artHeap: (any MTLHeap)?
    private var artConv0Tex: (any MTLTexture)?
    private var artPingTex: (any MTLTexture)?
    private var artPongTex: (any MTLTexture)?
    private var artConv6Tex: (any MTLTexture)?

    // Lazily allocated 1/16 local luminance & temporal hysteresis ping-pong (~48 KB at 1080p)
    private var localLumaCachedSize: (width: Int, height: Int) = (0, 0)
    private var localLumaRawTex: (any MTLTexture)?
    private var localLumaCurrTex: (any MTLTexture)?
    private var localLumaPrevTex: (any MTLTexture)?
    private var hasPreviousLocalLuma: Bool = false

    private var p010Pool: (width: Int, height: Int, pool: CVPixelBufferPool)?
    private var frameSeed: Int32 = 0

    // MARK: - Test & Telemetry Inspection Properties

    internal var allocatedWorkingTextureCount: Int {
        lock.lock()
        defer { lock.unlock() }
        var count = 0
        if artConv0Tex != nil { count += 1 }
        if artPingTex != nil { count += 1 }
        if artPongTex != nil { count += 1 }
        if artConv6Tex != nil { count += 1 }
        if localLumaRawTex != nil { count += 1 }
        if localLumaCurrTex != nil { count += 1 }
        if localLumaPrevTex != nil { count += 1 }
        return count
    }

    internal var allocatedArtCNNTextureCount: Int {
        lock.lock()
        defer { lock.unlock() }
        var count = 0
        if artConv0Tex != nil { count += 1 }
        if artPingTex != nil { count += 1 }
        if artPongTex != nil { count += 1 }
        if artConv6Tex != nil { count += 1 }
        return count
    }

    internal var specializedPipelineCacheCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return presentPipelineCache.count
    }

    internal var maxWorkingTextureDimension: Int {
        lock.lock()
        defer { lock.unlock() }
        let textures: [(any MTLTexture)?] = [
            artConv0Tex, artPingTex, artPongTex, artConv6Tex,
            localLumaRawTex, localLumaCurrTex, localLumaPrevTex,
        ]
        return textures.compactMap { $0 }.reduce(0) { max($0, max($1.width, $1.height)) }
    }

    internal var latestFrameStats: FrameAnalysisStats {
        frameStatsBuffer.contents().assumingMemoryBound(to: FrameAnalysisStats.self).pointee
    }

    private let lock = NSLock()
    private let renderQueue = DispatchQueue(label: "Doki.video-enhance.render", qos: .userInteractive)
    private let inFlightSemaphore = DispatchSemaphore(value: 2)

    private final class UnsafeSendableBox<T>: @unchecked Sendable {
        let value: T
        init(_ value: T) { self.value = value }
    }

    // MARK: - Initialization

    public init?(device: (any MTLDevice)? = MTLCreateSystemDefaultDevice()) {
        guard let device,
              let queue = device.makeCommandQueue()
        else { return nil }
        self.device = device
        self.commandQueue = queue
        self.metalFXEngine = MetalFXSpatialEngine(device: device)

        var cache: CVMetalTextureCache?
        guard CVMetalTextureCacheCreate(kCFAllocatorDefault, nil, device, nil, &cache) == kCVReturnSuccess,
              let textureCache = cache
        else { return nil }
        self.textureCache = textureCache

        let fallbackDesc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .r16Float,
            width: 1,
            height: 1,
            mipmapped: false
        )
        fallbackDesc.usage = [.shaderRead]
        fallbackDesc.storageMode = .shared
        guard let fallbackTex = device.makeTexture(descriptor: fallbackDesc) else { return nil }
        var defaultLum = Float16(0.35)
        withUnsafeBytes(of: &defaultLum) { raw in
            guard let base = raw.baseAddress else { return }
            fallbackTex.replace(
                region: MTLRegionMake2D(0, 0, 1, 1),
                mipmapLevel: 0,
                withBytes: base,
                bytesPerRow: MemoryLayout<Float16>.stride
            )
        }
        self.fallbackLocalLumaTex = fallbackTex

        var initialStats = FrameAnalysisStats()
        guard let statsBuf = device.makeBuffer(
            bytes: &initialStats,
            length: MemoryLayout<FrameAnalysisStats>.stride,
            options: .storageModeShared
        ) else { return nil }
        self.frameStatsBuffer = statsBuf

        do {
            let loaded = try Anime4KMetalSource.loadLibrary(device: device)
            self.library = loaded.library
            self.isPrecompiledLibrary = loaded.isPrecompiled

            guard let vfn = loaded.library.makeFunction(name: "doki_present_vertex") else {
                return nil
            }
            self.vertexFunction = vfn

            let (archive, archiveURL) = Self.openBinaryArchive(device: device)
            self.binaryArchive = archive
            self.binaryArchiveURL = archiveURL

            func makeCompute(_ name: String) throws -> any MTLComputePipelineState {
                guard let fn = loaded.library.makeFunction(name: name) else {
                    throw NSError(
                        domain: "DokiVideoEnhance",
                        code: 1,
                        userInfo: [NSLocalizedDescriptionKey: "Missing Metal function \(name)"]
                    )
                }
                let desc = MTLComputePipelineDescriptor()
                desc.computeFunction = fn
                if let archive {
                    desc.binaryArchives = [archive]
                }
                return try device.makeComputePipelineState(descriptor: desc, options: [], reflection: nil)
            }

            artcnnConv0YUVF16Pipeline = try makeCompute("artcnn_conv0_yuv_f16")
            artcnnConv0BGRAF16Pipeline = try makeCompute("artcnn_conv0_bgra_f16")
            artcnnWinogradHiddenF16Pipeline = try makeCompute("artcnn_winograd_hidden_f16")
            artcnnConvLastF16Pipeline = try makeCompute("artcnn_conv_last_f16")

            artcnnConv0YUVF32Pipeline = try makeCompute("artcnn_conv0_yuv_f32")
            artcnnConv0BGRAF32Pipeline = try makeCompute("artcnn_conv0_bgra_f32")
            artcnnWinogradHiddenF32Pipeline = try makeCompute("artcnn_winograd_hidden_f32")
            artcnnConvLastF32Pipeline = try makeCompute("artcnn_conv_last_f32")

            localLumaDownsampleYUVPipeline = try makeCompute("local_luma_downsample_yuv")
            localLumaDownsampleBGRAPipeline = try makeCompute("local_luma_downsample_bgra")
            frameStatsReducePipeline = try makeCompute("frame_stats_reduce")
            localLumaTemporalBlurPipeline = try makeCompute("local_luma_temporal_blur")
            yuvToRGBA16FPipeline = try makeCompute("yuv_to_rgba16f_for_metalfx")

            packDirectYUVHLGPipeline = try makeCompute("pack_direct_yuv_to_p010_hlg")
            packRGBAHLGPipeline = try makeCompute("pack_rgba_to_p010_hlg")
            packArtCNNYUVHLGPipeline = try makeCompute("pack_artcnn_yuv_to_p010_hlg")
            packArtCNNBGRAHLGPipeline = try makeCompute("pack_artcnn_bgra_to_p010_hlg")

            artCNN_C4F16 = try Self.buildWinogradArtCNNBuffers(spec: ArtCNNWeights.c4f16, slices: 4, device: device)
            artCNN_C4F16_DS = try Self.buildWinogradArtCNNBuffers(spec: ArtCNNWeights.c4f16DS, slices: 4, device: device)
        } catch {
            return nil
        }
    }

    // MARK: - Public Static Helpers

    /// Detects true HDR (PQ or HLG transfer function) pixel buffers.
    /// 10-bit SDR anime (HEVC Main10 BT.709 `420YpCbCr10`) returns `false`.
    public static func isHDR(pixelBuffer: CVPixelBuffer) -> Bool {
        HDRFormatInspector.inspect(pixelBuffer: pixelBuffer).isHDR
    }

    /// Computes normalized screen UV -> video UV transform matching `AVLayerVideoGravity`.
    public static func uvTransform(
        sourceSize: CGSize,
        drawableSize: CGSize,
        gravity: AVLayerVideoGravity
    ) -> SIMD4<Float> {
        guard sourceSize.width > 0, sourceSize.height > 0,
              drawableSize.width > 0, drawableSize.height > 0
        else {
            return SIMD4<Float>(1, 1, 0, 0)
        }
        if gravity == .resize {
            return SIMD4<Float>(1, 1, 0, 0)
        }
        let srcAspect = Float(sourceSize.width / sourceSize.height)
        let dstAspect = Float(drawableSize.width / drawableSize.height)
        if abs(srcAspect - dstAspect) < 0.001 {
            return SIMD4<Float>(1, 1, 0, 0)
        }

        let scaleX: Float
        let scaleY: Float
        if gravity == .resizeAspectFill {
            if dstAspect > srcAspect {
                scaleX = 1.0
                scaleY = srcAspect / dstAspect
            } else {
                scaleX = dstAspect / srcAspect
                scaleY = 1.0
            }
        } else {
            if dstAspect > srcAspect {
                scaleX = dstAspect / srcAspect
                scaleY = 1.0
            } else {
                scaleX = 1.0
                scaleY = srcAspect / dstAspect
            }
        }
        let offsetX = (1.0 - scaleX) * 0.5
        let offsetY = (1.0 - scaleY) * 0.5
        return SIMD4<Float>(scaleX, scaleY, offsetX, offsetY)
    }

    public func markTemporalDiscontinuity() {
        lock.lock()
        hasPreviousLocalLuma = false
        let ptr = frameStatsBuffer.contents().assumingMemoryBound(to: FrameAnalysisStats.self)
        ptr.pointee.sceneChangeFlag = 1
        ptr.pointee.smoothedCropY = 0
        ptr.pointee.smoothedCropX = 0
        lock.unlock()
        temporalNoiseFilter.markDiscontinuity()
    }

    public func releasePools() {
        lock.lock()
        defer { lock.unlock() }
        releaseArtCNNTexturesLocked()
        releaseLocalLumaTexturesLocked()
        p010Pool = nil
        if let textureCache {
            CVMetalTextureCacheFlush(textureCache, 0)
        }
        metalFXEngine.releasePools()
        appleSREngine.invalidate()
        temporalNoiseFilter.invalidate()
        dolbyVisionEngine.reset()
        persistBinaryArchiveLocked()
    }

    // MARK: - Non-Blocking Asynchronous Render Entrypoints

    @discardableResult
    public func enqueueRender(
        pixelBuffer: CVPixelBuffer,
        to metalLayer: CAMetalLayer,
        gravity: AVLayerVideoGravity,
        preset: VideoEnhancementPreset,
        engine: VideoEnhancementEngine? = nil,
        modelTier: VideoEnhancementModelTier = .fastS,
        debandingEnabled: Bool = false,
        debandStrength: DebandStrength? = nil,
        colorStyle: VideoColorStyle = .natural,
        sdrToHDR: Bool = false,
        hdrStrength: HDRStrength = .medium,
        edrHeadroom: Float = 1.0,
        antiRingingEnabled: Bool = true,
        chromaMode: ChromaUpscaleMode = .highCovariance,
        autoCropLetterbox: Bool = false,
        fineTune: VideoColorFineTune = .neutral,
        temporalDenoiseEnabled: Bool = false,
        nativeHDRHandling: NativeHDRHandlingMode = .none,
        splitPosition: Float?,
        showOriginal: Bool,
        onPresented: (@Sendable (Bool) -> Void)? = nil,
        onGPUMetrics: (@Sendable (Double) -> Void)? = nil,
        onFrameStats: (@Sendable (RenderFrameStats) -> Void)? = nil
    ) -> Bool {
        let resolvedDeband = debandStrength ?? (debandingEnabled ? .medium : .off)
        guard preset != .off
            || resolvedDeband != .off
            || colorStyle != .natural
            || sdrToHDR
            || autoCropLetterbox
            || !fineTune.isNeutral
            || nativeHDRHandling != .none
        else { return false }

        guard inFlightSemaphore.wait(timeout: .now()) == .success else {
            return false
        }
        let pbBox = UnsafeSendableBox(pixelBuffer)
        let layerBox = UnsafeSendableBox(metalLayer)
        let semaphore = inFlightSemaphore
        renderQueue.async { [weak self] in
            guard let self else {
                semaphore.signal()
                return
            }
            var signalledByHandler = false
            defer {
                if !signalledByHandler {
                    semaphore.signal()
                }
            }
            let committed = self.renderInternal(
                pixelBuffer: pbBox.value,
                to: layerBox.value,
                gravity: gravity,
                preset: preset,
                engine: engine,
                modelTier: modelTier,
                debandStrength: resolvedDeband,
                colorStyle: colorStyle,
                sdrToHDR: sdrToHDR,
                hdrStrength: hdrStrength,
                edrHeadroom: edrHeadroom,
                antiRingingEnabled: antiRingingEnabled,
                chromaMode: chromaMode,
                autoCropLetterbox: autoCropLetterbox,
                fineTune: fineTune,
                temporalDenoiseEnabled: temporalDenoiseEnabled,
                nativeHDRHandling: nativeHDRHandling,
                splitPosition: splitPosition,
                showOriginal: showOriginal,
                onCommandCompleted: { stats in
                    semaphore.signal()
                    onGPUMetrics?(stats.gpuMilliseconds)
                    onFrameStats?(stats)
                },
                didAttachCompletionHandler: &signalledByHandler
            )
            onPresented?(committed)
        }
        return true
    }

    /// Truly non-blocking off-main-thread tvOS 10-bit BT.2020 HLG + Dolby Vision 8.4 dynamic metadata packing path.
    @discardableResult
    public func enqueueHLGPack(
        pixelBuffer: CVPixelBuffer,
        drawableSize: CGSize,
        gravity: AVLayerVideoGravity,
        preset: VideoEnhancementPreset,
        engine: VideoEnhancementEngine? = nil,
        modelTier: VideoEnhancementModelTier = .fastS,
        debandingEnabled: Bool = false,
        debandStrength: DebandStrength? = nil,
        colorStyle: VideoColorStyle = .natural,
        hdrStrength: HDRStrength = .medium,
        antiRingingEnabled: Bool = true,
        chromaMode: ChromaUpscaleMode = .highCovariance,
        fineTune: VideoColorFineTune = .neutral,
        attachDolbyVisionMetadata: Bool = true,
        nominalFPS: Float = 24.0,
        splitPosition: Float? = nil,
        showOriginal: Bool = false,
        completion: @escaping @Sendable (CVPixelBuffer?, Double?, Bool) -> Void
    ) -> Bool {
        guard inFlightSemaphore.wait(timeout: .now()) == .success else {
            return false
        }
        let resolvedDeband = debandStrength ?? (debandingEnabled ? .medium : .off)
        let pbBox = UnsafeSendableBox(pixelBuffer)
        let semaphore = inFlightSemaphore
        renderQueue.async { [weak self] in
            guard let self else {
                semaphore.signal()
                completion(nil, nil, false)
                return
            }
            var signalledByHandler = false
            defer {
                if !signalledByHandler {
                    semaphore.signal()
                }
            }
            let started = self.encodeHLGPixelBufferAsync(
                pixelBuffer: pbBox.value,
                drawableSize: drawableSize,
                gravity: gravity,
                preset: preset,
                engine: engine,
                modelTier: modelTier,
                debandStrength: resolvedDeband,
                colorStyle: colorStyle,
                hdrStrength: hdrStrength,
                antiRingingEnabled: antiRingingEnabled,
                chromaMode: chromaMode,
                fineTune: fineTune,
                attachDolbyVisionMetadata: attachDolbyVisionMetadata,
                nominalFPS: nominalFPS,
                splitPosition: splitPosition,
                showOriginal: showOriginal,
                didAttachCompletionHandler: &signalledByHandler
            ) { packedBuffer, gpuMs, dvAttached in
                semaphore.signal()
                completion(packedBuffer, gpuMs, dvAttached)
            }
            if !started {
                completion(nil, nil, false)
            }
        }
        return true
    }

    /// Backwards-compatible overload preserving existing call signature.
    @discardableResult
    public func enqueueHLGPack(
        pixelBuffer: CVPixelBuffer,
        drawableSize: CGSize,
        gravity: AVLayerVideoGravity,
        preset: VideoEnhancementPreset,
        modelTier: VideoEnhancementModelTier = .fastS,
        debandingEnabled: Bool = false,
        colorStyle: VideoColorStyle = .natural,
        hdrStrength: HDRStrength = .medium,
        splitPosition: Float? = nil,
        showOriginal: Bool = false,
        completion: @escaping @Sendable (CVPixelBuffer?, Double?) -> Void
    ) -> Bool {
        enqueueHLGPack(
            pixelBuffer: pixelBuffer,
            drawableSize: drawableSize,
            gravity: gravity,
            preset: preset,
            engine: nil,
            modelTier: modelTier,
            debandingEnabled: debandingEnabled,
            debandStrength: nil,
            colorStyle: colorStyle,
            hdrStrength: hdrStrength,
            antiRingingEnabled: true,
            chromaMode: .highCovariance,
            fineTune: .neutral,
            attachDolbyVisionMetadata: true,
            nominalFPS: 24.0,
            splitPosition: splitPosition,
            showOriginal: showOriginal
        ) { buffer, gpuMs, _ in
            completion(buffer, gpuMs)
        }
    }

    // MARK: - Synchronous Offscreen Helpers (Screenshots & Real-GPU Unit Tests)

    public func processToCGImage(
        pixelBuffer: CVPixelBuffer,
        preset: VideoEnhancementPreset,
        modelTier: VideoEnhancementModelTier = .fastS,
        debandingEnabled: Bool = false,
        debandStrength: DebandStrength? = nil,
        colorStyle: VideoColorStyle = .natural,
        sdrToHDR: Bool = false,
        hdrStrength: HDRStrength = .medium,
        antiRingingEnabled: Bool = true,
        chromaMode: ChromaUpscaleMode = .highCovariance,
        fineTune: VideoColorFineTune = .neutral,
        nativeHDRHandling: NativeHDRHandlingMode = .none,
        splitPosition: Float? = nil,
        showOriginal: Bool = false,
        completion: @escaping @Sendable (CGImage?) -> Void
    ) {
        let pbBox = UnsafeSendableBox(pixelBuffer)
        renderQueue.async { [weak self] in
            guard let self else {
                completion(nil)
                return
            }
            let image = self.processToCGImage(
                pixelBuffer: pbBox.value,
                preset: preset,
                modelTier: modelTier,
                debandingEnabled: debandingEnabled,
                debandStrength: debandStrength,
                colorStyle: colorStyle,
                sdrToHDR: sdrToHDR,
                hdrStrength: hdrStrength,
                antiRingingEnabled: antiRingingEnabled,
                chromaMode: chromaMode,
                fineTune: fineTune,
                nativeHDRHandling: nativeHDRHandling,
                splitPosition: splitPosition,
                showOriginal: showOriginal
            )
            completion(image)
        }
    }

    public func processToCGImage(
        pixelBuffer: CVPixelBuffer,
        preset: VideoEnhancementPreset,
        modelTier: VideoEnhancementModelTier = .fastS,
        debandingEnabled: Bool = false,
        debandStrength: DebandStrength? = nil,
        colorStyle: VideoColorStyle = .natural,
        sdrToHDR: Bool = false,
        hdrStrength: HDRStrength = .medium,
        antiRingingEnabled: Bool = true,
        chromaMode: ChromaUpscaleMode = .highCovariance,
        fineTune: VideoColorFineTune = .neutral,
        nativeHDRHandling: NativeHDRHandlingMode = .none,
        splitPosition: Float? = nil,
        showOriginal: Bool = false
    ) -> CGImage? {
        lock.lock()
        defer { lock.unlock() }

        let resolvedDeband = debandStrength ?? (debandingEnabled ? .medium : .off)
        guard preset != .off
            || resolvedDeband != .off
            || colorStyle != .natural
            || sdrToHDR
            || !fineTune.isNeutral
            || nativeHDRHandling != .none
        else { return nil }

        let srcW = CVPixelBufferGetWidth(pixelBuffer)
        let srcH = CVPixelBufferGetHeight(pixelBuffer)
        guard srcW >= 2, srcH >= 2, let commandBuffer = commandQueue.makeCommandBuffer() else { return nil }

        var keepCVTextures: [CVMetalTexture] = []
        guard let direct = bindDirectInput(pixelBuffer: pixelBuffer, keep: &keepCVTextures) else { return nil }

        let usesArtCNN = (preset == .animeUpscale || preset == .retroRestore)
        let usesCinemaSR = (preset == .cinemaUpscale)
        let subpixelTex: (any MTLTexture)?
        var metalFXOutTex: (any MTLTexture)?
        let outW: Int
        let outH: Int

        if usesArtCNN {
            guard let sub = encodeArtCNN(
                directInput: direct,
                srcWidth: srcW,
                srcHeight: srcH,
                preset: preset,
                useF32: modelTier == .standardM,
                commandBuffer: commandBuffer
            ) else { return nil }
            subpixelTex = sub
            outW = min(srcW * 2, 3840)
            outH = min(srcH * 2, 2160)
        } else if usesCinemaSR {
            releaseArtCNNTexturesLocked()
            subpixelTex = nil
            outW = min(srcW * 2, 3840)
            outH = min(srcH * 2, 2160)
            metalFXOutTex = encodeMetalFXSpatial(
                directInput: direct,
                srcWidth: srcW,
                srcHeight: srcH,
                outWidth: outW,
                outHeight: outH,
                commandBuffer: commandBuffer
            )
        } else {
            releaseArtCNNTexturesLocked()
            subpixelTex = nil
            outW = srcW
            outH = srcH
        }

        let needsLocalLuma = sdrToHDR || colorStyle == .animePop || nativeHDRHandling != .none
        let localLumaTex = encodeLocalLumaIfNeeded(
            directInput: direct,
            srcWidth: srcW,
            srcHeight: srcH,
            needed: needsLocalLuma,
            commandBuffer: commandBuffer
        )

        let outDesc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm,
            width: outW,
            height: outH,
            mipmapped: false
        )
        outDesc.usage = [.renderTarget, .shaderRead]
        #if os(macOS)
        outDesc.storageMode = .managed
        #else
        outDesc.storageMode = .shared
        #endif
        guard let outTex = device.makeTexture(descriptor: outDesc) else { return nil }

        let encoded = encodeFusedPresent(
            directInput: direct,
            artCNNSubpixelTex: subpixelTex,
            metalFXTex: metalFXOutTex,
            localLumaTex: localLumaTex,
            targetTexture: outTex,
            targetIsEDR: false,
            sourceSize: CGSize(width: srcW, height: srcH),
            drawableSize: CGSize(width: outW, height: outH),
            gravity: .resize,
            preset: preset,
            debandStrength: resolvedDeband,
            colorStyle: colorStyle,
            sdrToHDR: sdrToHDR,
            hdrStrength: hdrStrength,
            edrHeadroom: 1.0,
            antiRingingEnabled: antiRingingEnabled,
            chromaMode: chromaMode,
            autoCropLetterbox: false,
            fineTune: fineTune,
            nativeHDRHandling: nativeHDRHandling,
            splitPosition: splitPosition,
            showOriginal: showOriginal,
            commandBuffer: commandBuffer
        )
        guard encoded else { return nil }

        #if os(macOS)
        if let blit = commandBuffer.makeBlitCommandEncoder() {
            blit.synchronize(resource: outTex)
            blit.endEncoding()
        }
        #endif

        commandBuffer.commit()
        commandBuffer.waitUntilCompleted()
        withExtendedLifetime(keepCVTextures) {}
        guard commandBuffer.status == .completed else { return nil }

        let bytesPerRow = outW * 4
        var raw = Data(count: bytesPerRow * outH)
        raw.withUnsafeMutableBytes { ptr in
            guard let base = ptr.baseAddress else { return }
            outTex.getBytes(
                base,
                bytesPerRow: bytesPerRow,
                from: MTLRegionMake2D(0, 0, outW, outH),
                mipmapLevel: 0
            )
        }

        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        guard let provider = CGDataProvider(data: raw as CFData) else { return nil }
        return CGImage(
            width: outW,
            height: outH,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: CGBitmapInfo(rawValue: bitmapInfo),
            provider: provider,
            decode: nil,
            shouldInterpolate: true,
            intent: .defaultIntent
        )
    }

    /// Offscreen `.rgba16Float` Extended Linear Display-P3 render for real-GPU EDR & benchmark verification.
    public func processToEDRFloatPixels(
        pixelBuffer: CVPixelBuffer,
        preset: VideoEnhancementPreset = .off,
        modelTier: VideoEnhancementModelTier = .fastS,
        debandingEnabled: Bool = false,
        debandStrength: DebandStrength? = nil,
        colorStyle: VideoColorStyle = .natural,
        hdrStrength: HDRStrength = .medium,
        edrHeadroom: Float = 3.0,
        antiRingingEnabled: Bool = true,
        chromaMode: ChromaUpscaleMode = .standard,
        fineTune: VideoColorFineTune = .neutral,
        nativeHDRHandling: NativeHDRHandlingMode = .none,
        splitPosition: Float? = nil,
        showOriginal: Bool = false
    ) -> (width: Int, height: Int, rgbaFloat16: [Float16], gpuMs: Double)? {
        lock.lock()
        defer { lock.unlock() }

        let resolvedDeband = debandStrength ?? (debandingEnabled ? .medium : .off)
        let srcW = CVPixelBufferGetWidth(pixelBuffer)
        let srcH = CVPixelBufferGetHeight(pixelBuffer)
        guard srcW >= 2, srcH >= 2, let commandBuffer = commandQueue.makeCommandBuffer() else { return nil }

        var keepCVTextures: [CVMetalTexture] = []
        guard let direct = bindDirectInput(pixelBuffer: pixelBuffer, keep: &keepCVTextures) else { return nil }

        let usesArtCNN = (preset == .animeUpscale || preset == .retroRestore)
        let subpixelTex: (any MTLTexture)?
        var metalFXOutTex: (any MTLTexture)?
        let outW: Int
        let outH: Int
        if usesArtCNN {
            guard let sub = encodeArtCNN(
                directInput: direct,
                srcWidth: srcW,
                srcHeight: srcH,
                preset: preset,
                useF32: modelTier == .standardM,
                commandBuffer: commandBuffer
            ) else { return nil }
            subpixelTex = sub
            outW = min(srcW * 2, 3840)
            outH = min(srcH * 2, 2160)
        } else if preset == .cinemaUpscale {
            releaseArtCNNTexturesLocked()
            subpixelTex = nil
            outW = min(srcW * 2, 3840)
            outH = min(srcH * 2, 2160)
            metalFXOutTex = encodeMetalFXSpatial(
                directInput: direct,
                srcWidth: srcW,
                srcHeight: srcH,
                outWidth: outW,
                outHeight: outH,
                commandBuffer: commandBuffer
            )
        } else {
            releaseArtCNNTexturesLocked()
            subpixelTex = nil
            outW = srcW
            outH = srcH
        }

        let localLumaTex = encodeLocalLumaIfNeeded(
            directInput: direct,
            srcWidth: srcW,
            srcHeight: srcH,
            needed: true,
            commandBuffer: commandBuffer
        )

        let outDesc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba16Float,
            width: outW,
            height: outH,
            mipmapped: false
        )
        outDesc.usage = [.renderTarget, .shaderRead]
        #if os(macOS)
        outDesc.storageMode = .managed
        #else
        outDesc.storageMode = .shared
        #endif
        guard let outTex = device.makeTexture(descriptor: outDesc) else { return nil }

        let encoded = encodeFusedPresent(
            directInput: direct,
            artCNNSubpixelTex: subpixelTex,
            metalFXTex: metalFXOutTex,
            localLumaTex: localLumaTex,
            targetTexture: outTex,
            targetIsEDR: true,
            sourceSize: CGSize(width: srcW, height: srcH),
            drawableSize: CGSize(width: outW, height: outH),
            gravity: .resize,
            preset: preset,
            debandStrength: resolvedDeband,
            colorStyle: colorStyle,
            sdrToHDR: nativeHDRHandling == .none,
            hdrStrength: hdrStrength,
            edrHeadroom: edrHeadroom,
            antiRingingEnabled: antiRingingEnabled,
            chromaMode: chromaMode,
            autoCropLetterbox: false,
            fineTune: fineTune,
            nativeHDRHandling: nativeHDRHandling,
            splitPosition: splitPosition,
            showOriginal: showOriginal,
            commandBuffer: commandBuffer
        )
        guard encoded else { return nil }

        #if os(macOS)
        if let blit = commandBuffer.makeBlitCommandEncoder() {
            blit.synchronize(resource: outTex)
            blit.endEncoding()
        }
        #endif

        let cpuStart = CACurrentMediaTime()
        commandBuffer.commit()
        commandBuffer.waitUntilCompleted()
        withExtendedLifetime(keepCVTextures) {}
        guard commandBuffer.status == .completed else { return nil }

        let gpuMs = Self.elapsedGPUMs(commandBuffer: commandBuffer, fallbackStart: cpuStart)
        var pixels = [Float16](repeating: 0, count: outW * outH * 4)
        let bytesPerRow = outW * 4 * MemoryLayout<Float16>.stride
        pixels.withUnsafeMutableBytes { ptr in
            guard let base = ptr.baseAddress else { return }
            outTex.getBytes(
                base,
                bytesPerRow: bytesPerRow,
                from: MTLRegionMake2D(0, 0, outW, outH),
                mipmapLevel: 0
            )
        }
        return (outW, outH, pixels, gpuMs)
    }

    /// Synchronous 10-bit BT.2020 HLG + optional Dolby Vision 8.4 metadata packing (for unit tests).
    public func processToHLGPixelBuffer(
        pixelBuffer: CVPixelBuffer,
        drawableSize: CGSize = .zero,
        gravity: AVLayerVideoGravity = .resizeAspect,
        preset: VideoEnhancementPreset = .off,
        modelTier: VideoEnhancementModelTier = .fastS,
        debandingEnabled: Bool = false,
        debandStrength: DebandStrength? = nil,
        colorStyle: VideoColorStyle = .natural,
        hdrStrength: HDRStrength = .medium,
        antiRingingEnabled: Bool = true,
        chromaMode: ChromaUpscaleMode = .standard,
        fineTune: VideoColorFineTune = .neutral,
        attachDolbyVisionMetadata: Bool = true,
        nominalFPS: Float = 24.0,
        splitPosition: Float? = nil,
        showOriginal: Bool = false
    ) -> (buffer: CVPixelBuffer, gpuMs: Double)? {
        let resolvedDeband = debandStrength ?? (debandingEnabled ? .medium : .off)
        let sem = DispatchSemaphore(value: 0)
        final class Box: @unchecked Sendable {
            var result: (CVPixelBuffer, Double)?
        }
        let box = Box()
        var attached = false
        let ok = encodeHLGPixelBufferAsync(
            pixelBuffer: pixelBuffer,
            drawableSize: drawableSize,
            gravity: gravity,
            preset: preset,
            engine: nil,
            modelTier: modelTier,
            debandStrength: resolvedDeband,
            colorStyle: colorStyle,
            hdrStrength: hdrStrength,
            antiRingingEnabled: antiRingingEnabled,
            chromaMode: chromaMode,
            fineTune: fineTune,
            attachDolbyVisionMetadata: attachDolbyVisionMetadata,
            nominalFPS: nominalFPS,
            splitPosition: splitPosition,
            showOriginal: showOriginal,
            didAttachCompletionHandler: &attached
        ) { buf, ms, _ in
            if let buf, let ms {
                box.result = (buf, ms)
            }
            sem.signal()
        }
        guard ok else { return nil }
        sem.wait()
        return box.result
    }

    // MARK: - Internal Asynchronous Render & HLG Cores

    private func renderInternal(
        pixelBuffer: CVPixelBuffer,
        to metalLayer: CAMetalLayer,
        gravity: AVLayerVideoGravity,
        preset: VideoEnhancementPreset,
        engine: VideoEnhancementEngine?,
        modelTier: VideoEnhancementModelTier,
        debandStrength: DebandStrength,
        colorStyle: VideoColorStyle,
        sdrToHDR: Bool,
        hdrStrength: HDRStrength,
        edrHeadroom: Float,
        antiRingingEnabled: Bool,
        chromaMode: ChromaUpscaleMode,
        autoCropLetterbox: Bool,
        fineTune: VideoColorFineTune,
        temporalDenoiseEnabled: Bool,
        nativeHDRHandling: NativeHDRHandlingMode,
        splitPosition: Float?,
        showOriginal: Bool,
        onCommandCompleted: (@Sendable (RenderFrameStats) -> Void)?,
        didAttachCompletionHandler: inout Bool
    ) -> Bool {
        lock.lock()
        defer { lock.unlock() }

        let drawableSize = metalLayer.drawableSize
        guard drawableSize.width >= 2, drawableSize.height >= 2 else { return false }
        guard let drawable = metalLayer.nextDrawable() else { return false }
        guard let commandBuffer = commandQueue.makeCommandBuffer() else { return false }

        // Optional Stage 0: OS 26+ VTTemporalNoiseFilter (macOS/iOS real hardware) before retro restoration.
        var workingPixelBuffer = pixelBuffer
        var didTemporalDenoise = false
        var retainIntermediateBuffers: [CVPixelBuffer] = []
        if temporalDenoiseEnabled && preset == .retroRestore && !showOriginal {
            let prevCut = latestFrameStats.sceneChangeFlag != 0
            if let denoised = temporalNoiseFilter.encodeDenoiseIfReady(
                pixelBuffer: pixelBuffer,
                commandBuffer: commandBuffer,
                strength: 0.45,
                sceneChange: prevCut
            ) {
                workingPixelBuffer = denoised
                retainIntermediateBuffers.append(denoised)
                didTemporalDenoise = true
            }
        }

        // Optional Stage 1A: Apple VTLowLatencySuperResolutionScaler for `.cinemaUpscale`.
        var activeEngineLabel = (engine ?? .fusedMetal).compactTitle
        if preset == .cinemaUpscale && !showOriginal && (engine == nil || engine == .appleLowLatencyML) {
            if let upscaled = appleSREngine.encodeUpscaleIfReady(
                pixelBuffer: workingPixelBuffer,
                commandBuffer: commandBuffer,
                targetScale: 2.0
            ) {
                workingPixelBuffer = upscaled
                retainIntermediateBuffers.append(upscaled)
                activeEngineLabel = VideoEnhancementEngine.appleLowLatencyML.compactTitle
            }
        }

        let srcW = CVPixelBufferGetWidth(workingPixelBuffer)
        let srcH = CVPixelBufferGetHeight(workingPixelBuffer)
        guard srcW >= 2, srcH >= 2 else { return false }

        var keepCVTextures: [CVMetalTexture] = []
        guard let direct = bindDirectInput(pixelBuffer: workingPixelBuffer, keep: &keepCVTextures) else { return false }

        let targetIsEDR = (drawable.texture.pixelFormat == .rgba16Float)
        let usesArtCNN = (preset == .animeUpscale || preset == .retroRestore)
        let subpixelTex: (any MTLTexture)?
        var metalFXOutTex: (any MTLTexture)?

        if usesArtCNN {
            let useF32 = (engine == .artCNN32) || (engine == nil && modelTier == .standardM)
            guard let sub = encodeArtCNN(
                directInput: direct,
                srcWidth: srcW,
                srcHeight: srcH,
                preset: preset,
                useF32: useF32,
                commandBuffer: commandBuffer
            ) else { return false }
            subpixelTex = sub
            activeEngineLabel = useF32 ? "ArtCNN F32" : "ArtCNN F16"
        } else if preset == .cinemaUpscale && retainIntermediateBuffers.isEmpty && !showOriginal {
            releaseArtCNNTexturesLocked()
            subpixelTex = nil
            let targetW = min(max(srcW, Int(drawableSize.width.rounded())), min(srcW * 2, 3840))
            let targetH = min(max(srcH, Int(drawableSize.height.rounded())), min(srcH * 2, 2160))
            if targetW > srcW || targetH > srcH {
                metalFXOutTex = encodeMetalFXSpatial(
                    directInput: direct,
                    srcWidth: srcW,
                    srcHeight: srcH,
                    outWidth: targetW,
                    outHeight: targetH,
                    commandBuffer: commandBuffer
                )
                activeEngineLabel = metalFXOutTex != nil ? "MetalFX" : "Metal 轻锐"
            } else {
                activeEngineLabel = "Metal 轻锐"
            }
        } else {
            releaseArtCNNTexturesLocked()
            subpixelTex = nil
            if preset == .clarity { activeEngineLabel = "Metal 轻锐" }
        }

        let effectiveEDR = sdrToHDR && targetIsEDR && nativeHDRHandling == .none
        let needsLocalLuma = effectiveEDR || colorStyle == .animePop || autoCropLetterbox || nativeHDRHandling != .none
        let localLumaTex = encodeLocalLumaIfNeeded(
            directInput: direct,
            srcWidth: srcW,
            srcHeight: srcH,
            needed: needsLocalLuma,
            commandBuffer: commandBuffer
        )

        let sourceSize = CGSize(width: srcW, height: srcH)
        let encoded = encodeFusedPresent(
            directInput: direct,
            artCNNSubpixelTex: subpixelTex,
            metalFXTex: metalFXOutTex,
            localLumaTex: localLumaTex,
            targetTexture: drawable.texture,
            targetIsEDR: targetIsEDR,
            sourceSize: sourceSize,
            drawableSize: drawableSize,
            gravity: gravity,
            preset: preset,
            debandStrength: debandStrength,
            colorStyle: colorStyle,
            sdrToHDR: effectiveEDR,
            hdrStrength: hdrStrength,
            edrHeadroom: edrHeadroom,
            antiRingingEnabled: antiRingingEnabled,
            chromaMode: chromaMode,
            autoCropLetterbox: autoCropLetterbox,
            fineTune: fineTune,
            nativeHDRHandling: nativeHDRHandling,
            splitPosition: splitPosition,
            showOriginal: showOriginal,
            commandBuffer: commandBuffer
        )
        guard encoded else { return false }

        commandBuffer.present(drawable)
        let retainedCV = UnsafeSendableBox(keepCVTextures)
        let retainedPB = UnsafeSendableBox(retainIntermediateBuffers)
        let statsBufBox = UnsafeSendableBox(frameStatsBuffer)
        let engineLabel = activeEngineLabel
        let tnfUsed = didTemporalDenoise

        if let onCommandCompleted {
            let cpuStart = CACurrentMediaTime()
            didAttachCompletionHandler = true
            commandBuffer.addCompletedHandler { cb in
                withExtendedLifetime(retainedCV.value) {}
                withExtendedLifetime(retainedPB.value) {}
                let gpuMs = Self.elapsedGPUMs(commandBuffer: cb, fallbackStart: cpuStart)
                let frameStats = statsBufBox.value.contents().assumingMemoryBound(to: FrameAnalysisStats.self).pointee
                let out = RenderFrameStats(
                    gpuMilliseconds: gpuMs,
                    activeEngineLabel: engineLabel,
                    detectedPeakNits: max(203.0, frameStats.peakLinearLuma * 1000.0),
                    sceneChanged: frameStats.sceneChangeFlag != 0,
                    temporalDenoiseUsed: tnfUsed,
                    dolbyVisionMetadataAttached: false,
                    cropY: frameStats.smoothedCropY,
                    cropX: frameStats.smoothedCropX
                )
                onCommandCompleted(out)
            }
        } else {
            commandBuffer.addCompletedHandler { _ in
                withExtendedLifetime(retainedCV.value) {}
                withExtendedLifetime(retainedPB.value) {}
            }
        }
        commandBuffer.commit()
        return true
    }

    private func encodeHLGPixelBufferAsync(
        pixelBuffer: CVPixelBuffer,
        drawableSize: CGSize,
        gravity: AVLayerVideoGravity,
        preset: VideoEnhancementPreset,
        engine: VideoEnhancementEngine?,
        modelTier: VideoEnhancementModelTier,
        debandStrength: DebandStrength,
        colorStyle: VideoColorStyle,
        hdrStrength: HDRStrength,
        antiRingingEnabled: Bool,
        chromaMode: ChromaUpscaleMode,
        fineTune: VideoColorFineTune,
        attachDolbyVisionMetadata: Bool,
        nominalFPS: Float,
        splitPosition: Float?,
        showOriginal: Bool,
        didAttachCompletionHandler: inout Bool,
        completion: @escaping @Sendable (CVPixelBuffer?, Double?, Bool) -> Void
    ) -> Bool {
        lock.lock()
        defer { lock.unlock() }

        let srcW = CVPixelBufferGetWidth(pixelBuffer)
        let srcH = CVPixelBufferGetHeight(pixelBuffer)
        guard srcW >= 2, srcH >= 2, let textureCache else { return false }
        guard let commandBuffer = commandQueue.makeCommandBuffer() else { return false }

        var keepCVTextures: [CVMetalTexture] = []
        guard let direct = bindDirectInput(pixelBuffer: pixelBuffer, keep: &keepCVTextures) else { return false }

        let usesArtCNN = (preset == .animeUpscale || preset == .retroRestore)
        let subpixelTex: (any MTLTexture)?
        let outW: Int
        let outH: Int
        if usesArtCNN {
            let useF32 = (engine == .artCNN32) || (engine == nil && modelTier == .standardM)
            guard let sub = encodeArtCNN(
                directInput: direct,
                srcWidth: srcW,
                srcHeight: srcH,
                preset: preset,
                useF32: useF32,
                commandBuffer: commandBuffer
            ) else { return false }
            subpixelTex = sub
            outW = min(srcW * 2, 3840)
            outH = min(srcH * 2, 2160)
        } else {
            releaseArtCNNTexturesLocked()
            subpixelTex = nil
            outW = srcW
            outH = srcH
        }

        let localLumaTex = encodeLocalLumaIfNeeded(
            directInput: direct,
            srcWidth: srcW,
            srcHeight: srcH,
            needed: true,
            commandBuffer: commandBuffer
        )

        guard let outBuf = makeP010PixelBuffer(width: outW, height: outH) else { return false }
        guard let lumaOut = makeMetalTexture(outBuf, plane: 0, format: .r16Unorm, textureCache: textureCache, keep: &keepCVTextures),
              let chromaOut = makeMetalTexture(outBuf, plane: 1, format: .rg16Unorm, textureCache: textureCache, keep: &keepCVTextures)
        else { return false }

        let uvXform = Self.uvTransform(
            sourceSize: CGSize(width: srcW, height: srcH),
            drawableSize: (drawableSize.width > 0 && drawableSize.height > 0) ? drawableSize : CGSize(width: outW, height: outH),
            gravity: gravity
        )
        frameSeed = (frameSeed &+ 1) & 0x3FFF
        var uniforms = makePackHLGUniforms(
            source: pixelBuffer,
            width: outW,
            height: outH,
            uvTransform: uvXform,
            preset: preset,
            debandStrength: debandStrength,
            colorStyle: colorStyle,
            hdrStrength: hdrStrength,
            hasLocalLuma: localLumaTex != nil,
            antiRingingEnabled: antiRingingEnabled,
            chromaMode: chromaMode,
            fineTune: fineTune,
            splitPosition: splitPosition,
            showOriginal: showOriginal,
            frameSeed: frameSeed
        )
        let boundLocalLuma = localLumaTex ?? fallbackLocalLumaTex

        if let sub = subpixelTex {
            switch direct {
            case let .yuv(yTex, cbcrTex, _, _, _, _):
                encodeCompute(
                    pipeline: packArtCNNYUVHLGPipeline,
                    textures: [sub, yTex, cbcrTex, boundLocalLuma, lumaOut, chromaOut],
                    bytes: &uniforms,
                    bytesLength: MemoryLayout<PackHLGUniforms>.stride,
                    outputSize: (chromaOut.width, chromaOut.height),
                    commandBuffer: commandBuffer
                )
            case let .rgba(bgraTex, _, _):
                encodeCompute(
                    pipeline: packArtCNNBGRAHLGPipeline,
                    textures: [sub, bgraTex, boundLocalLuma, lumaOut, chromaOut],
                    bytes: &uniforms,
                    bytesLength: MemoryLayout<PackHLGUniforms>.stride,
                    outputSize: (chromaOut.width, chromaOut.height),
                    commandBuffer: commandBuffer
                )
            }
        } else {
            switch direct {
            case let .yuv(yTex, cbcrTex, _, _, _, _):
                encodeCompute(
                    pipeline: packDirectYUVHLGPipeline,
                    textures: [yTex, cbcrTex, boundLocalLuma, lumaOut, chromaOut],
                    bytes: &uniforms,
                    bytesLength: MemoryLayout<PackHLGUniforms>.stride,
                    outputSize: (chromaOut.width, chromaOut.height),
                    commandBuffer: commandBuffer
                )
            case let .rgba(rgbaTex, _, _):
                encodeCompute(
                    pipeline: packRGBAHLGPipeline,
                    textures: [rgbaTex, rgbaTex, boundLocalLuma, lumaOut, chromaOut],
                    bytes: &uniforms,
                    bytesLength: MemoryLayout<PackHLGUniforms>.stride,
                    outputSize: (chromaOut.width, chromaOut.height),
                    commandBuffer: commandBuffer
                )
            }
        }

        CVBufferRemoveAllAttachments(outBuf)
        CVBufferPropagateAttachments(pixelBuffer, outBuf)
        CVBufferSetAttachment(outBuf, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_2020, .shouldPropagate)
        CVBufferSetAttachment(outBuf, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_2100_HLG, .shouldPropagate)
        CVBufferSetAttachment(outBuf, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_2020, .shouldPropagate)
        CVBufferRemoveAttachment(outBuf, kCVImageBufferGammaLevelKey)
        CVBufferRemoveAttachment(outBuf, kCVImageBufferICCProfileKey)

        let retainedCV = UnsafeSendableBox(keepCVTextures)
        let outBox = UnsafeSendableBox(outBuf)
        let dvEngine = dolbyVisionEngine
        let statsBufBox = UnsafeSendableBox(frameStatsBuffer)
        let cpuStart = CACurrentMediaTime()

        didAttachCompletionHandler = true
        commandBuffer.addCompletedHandler { cb in
            withExtendedLifetime(retainedCV.value) {}
            guard cb.status == .completed else {
                completion(nil, nil, false)
                return
            }
            let gpuMs = Self.elapsedGPUMs(commandBuffer: cb, fallbackStart: cpuStart)
            var dvAttached = false
            if attachDolbyVisionMetadata {
                let stats = statsBufBox.value.contents().assumingMemoryBound(to: FrameAnalysisStats.self).pointee
                let isCut = stats.sceneChangeFlag != 0
                dvAttached = dvEngine.attachDolbyVisionMetadata(
                    to: outBox.value,
                    framesPerSecond: nominalFPS,
                    sceneChange: isCut
                )
            }
            completion(outBox.value, gpuMs, dvAttached)
        }
        commandBuffer.commit()
        return true
    }

    // MARK: - Fused Presentation Encoding with Function-Constant Specialization

    private func encodeFusedPresent(
        directInput: DirectInput,
        artCNNSubpixelTex: (any MTLTexture)?,
        metalFXTex: (any MTLTexture)?,
        localLumaTex: (any MTLTexture)?,
        targetTexture: any MTLTexture,
        targetIsEDR: Bool,
        sourceSize: CGSize,
        drawableSize: CGSize,
        gravity: AVLayerVideoGravity,
        preset: VideoEnhancementPreset,
        debandStrength: DebandStrength,
        colorStyle: VideoColorStyle,
        sdrToHDR: Bool,
        hdrStrength: HDRStrength,
        edrHeadroom: Float,
        antiRingingEnabled: Bool,
        chromaMode: ChromaUpscaleMode,
        autoCropLetterbox: Bool,
        fineTune: VideoColorFineTune,
        nativeHDRHandling: NativeHDRHandlingMode,
        splitPosition: Float?,
        showOriginal: Bool,
        commandBuffer: any MTLCommandBuffer
    ) -> Bool {
        let uvXform = Self.uvTransform(sourceSize: sourceSize, drawableSize: drawableSize, gravity: gravity)
        frameSeed = (frameSeed &+ 1) & 0x3FFF

        let effW = Float(max(1.0, sourceSize.width))
        let effH = Float(max(1.0, sourceSize.height))
        let effectiveEDRBoost = (nativeHDRHandling == .enhanceInHDR)
            ? max(edrHeadroom, 1.0)
            : min(max(edrHeadroom, 1.0), hdrStrength.edrBoost)

        let formatFlags: SIMD4<Int32>
        if case let .yuv(_, _, colorMatrix, isFullRange, is10Bit, _) = directInput {
            formatFlags = SIMD4<Int32>(colorMatrix, isFullRange ? 1 : 0, is10Bit ? 1 : 0, frameSeed)
        } else {
            formatFlags = SIMD4<Int32>(directInput.isBT2020 ? 2 : 0, 0, 0, frameSeed)
        }

        let targetIs10BitP3 = (targetTexture.pixelFormat == .bgr10a2Unorm)
        let colorOutputMode: Int32 = targetIsEDR ? 1 : (targetIs10BitP3 ? 2 : 0)
        let nativeHDRCode: Int32 = switch nativeHDRHandling {
        case .none: 0
        case .dynamicToneMapToSDR: 1
        case .enhanceInHDR: 2
        }
        let (sharpenStrength, inkStrength) = Self.finishingStrengths(for: preset)
        let arStrength: Float = (antiRingingEnabled && preset != .off) ? (preset == .retroRestore ? 0.85 : 0.65) : 0.0

        // Read smoothed auto-letterbox crop scale when enabled (safe 0.75..1.0 clamp).
        var cropScaleY: Float = 1.0
        var cropScaleX: Float = 1.0
        if autoCropLetterbox {
            let st = latestFrameStats
            if st.smoothedCropY > 0.04 {
                cropScaleY = max(0.75, 1.0 - 2.0 * st.smoothedCropY)
            }
            if st.smoothedCropX > 0.04 {
                cropScaleX = max(0.75, 1.0 - 2.0 * st.smoothedCropX)
            }
        }

        var uniforms = PresentFusedUniforms(
            uvTransform: uvXform,
            hdrCurve: SIMD4<Float>(
                hdrStrength.knee,
                effectiveEDRBoost,
                Float(colorOutputMode),
                (!targetIsEDR && sdrToHDR && nativeHDRHandling == .none) ? 1.0 : 0.0
            ),
            texelSize: SIMD4<Float>(1.0 / effW, 1.0 / effH, effW, effH),
            flags: SIMD4<Int32>(
                preset == .clarity ? 1 : 0,
                debandStrength.shaderLevel,
                colorStyle.shaderCode,
                showOriginal ? 1 : 0
            ),
            formatFlags: formatFlags,
            splitParams: SIMD4<Float>(
                splitPosition ?? -1.0,
                sharpenStrength,
                inkStrength,
                Float(directInput.hdrTransfer)
            ),
            fineTune0: SIMD4<Float>(
                Float(fineTune.brightness),
                Float(fineTune.contrast),
                Float(fineTune.saturation),
                Float(fineTune.warmth)
            ),
            fineTune1: SIMD4<Float>(
                Float(fineTune.sharpness),
                arStrength,
                cropScaleY,
                cropScaleX
            )
        )

        let variant: PresentVariant
        if metalFXTex != nil {
            variant = .rgba
        } else if artCNNSubpixelTex != nil {
            switch directInput {
            case .yuv: variant = .artCNNYUV
            case .rgba: variant = .artCNNBGRA
            }
        } else {
            switch directInput {
            case .yuv: variant = .directYUV
            case .rgba: variant = .rgba
            }
        }

        let key = PresentPipelineKey(
            variant: variant,
            pixelFormat: targetTexture.pixelFormat,
            enableClarity: preset == .clarity,
            enableAntiRinging: arStrength > 0.01,
            debandLevel: debandStrength.shaderLevel,
            colorStyle: colorStyle.shaderCode,
            colorOutputMode: colorOutputMode,
            hasLocalLuma: localLumaTex != nil,
            highQualityChroma: chromaMode == .highCovariance,
            hasSplit: splitPosition != nil,
            hasFineTune: !fineTune.isNeutral,
            nativeHDRMode: nativeHDRCode
        )

        guard let pipeline = resolvePresentPipelineLocked(key: key) else { return false }

        let rpd = MTLRenderPassDescriptor()
        rpd.colorAttachments[0].texture = targetTexture
        rpd.colorAttachments[0].loadAction = .clear
        rpd.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        rpd.colorAttachments[0].storeAction = .store

        guard let enc = commandBuffer.makeRenderCommandEncoder(descriptor: rpd) else { return false }
        let boundLocalLuma = localLumaTex ?? fallbackLocalLumaTex
        enc.setRenderPipelineState(pipeline)

        if let mfx = metalFXTex {
            enc.setFragmentTexture(mfx, index: 0)
            if case let .rgba(orig, _, _) = directInput {
                enc.setFragmentTexture(orig, index: 1)
            } else {
                enc.setFragmentTexture(mfx, index: 1)
            }
            enc.setFragmentTexture(boundLocalLuma, index: 2)
        } else if let sub = artCNNSubpixelTex {
            switch directInput {
            case let .yuv(yTex, cbcrTex, _, _, _, _):
                enc.setFragmentTexture(sub, index: 0)
                enc.setFragmentTexture(yTex, index: 1)
                enc.setFragmentTexture(cbcrTex, index: 2)
                enc.setFragmentTexture(boundLocalLuma, index: 3)
            case let .rgba(bgraTex, _, _):
                enc.setFragmentTexture(sub, index: 0)
                enc.setFragmentTexture(bgraTex, index: 1)
                enc.setFragmentTexture(boundLocalLuma, index: 2)
            }
        } else {
            switch directInput {
            case let .yuv(yTex, cbcrTex, _, _, _, _):
                enc.setFragmentTexture(yTex, index: 0)
                enc.setFragmentTexture(cbcrTex, index: 1)
                enc.setFragmentTexture(boundLocalLuma, index: 2)
            case let .rgba(rgbaTex, _, _):
                enc.setFragmentTexture(rgbaTex, index: 0)
                enc.setFragmentTexture(rgbaTex, index: 1)
                enc.setFragmentTexture(boundLocalLuma, index: 2)
            }
        }

        enc.setFragmentBytes(&uniforms, length: MemoryLayout<PresentFusedUniforms>.stride, index: 0)
        enc.setFragmentBuffer(frameStatsBuffer, offset: 0, index: 1)
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        enc.endEncoding()
        return true
    }

    private func resolvePresentPipelineLocked(key: PresentPipelineKey) -> (any MTLRenderPipelineState)? {
        if let cached = presentPipelineCache[key] {
            return cached
        }
        let constants = MTLFunctionConstantValues()
        var c0 = key.enableClarity
        var c1 = key.enableAntiRinging
        var c2 = key.debandLevel
        var c3 = key.colorStyle
        var c4 = key.colorOutputMode
        var c5 = key.hasLocalLuma
        var c6 = key.highQualityChroma
        var c7 = key.hasSplit
        var c8 = key.hasFineTune
        var c9 = key.nativeHDRMode

        constants.setConstantValue(&c0, type: .bool, index: 0)
        constants.setConstantValue(&c1, type: .bool, index: 1)
        constants.setConstantValue(&c2, type: .int, index: 2)
        constants.setConstantValue(&c3, type: .int, index: 3)
        constants.setConstantValue(&c4, type: .int, index: 4)
        constants.setConstantValue(&c5, type: .bool, index: 5)
        constants.setConstantValue(&c6, type: .bool, index: 6)
        constants.setConstantValue(&c7, type: .bool, index: 7)
        constants.setConstantValue(&c8, type: .bool, index: 8)
        constants.setConstantValue(&c9, type: .int, index: 9)

        guard let ffn = try? library.makeFunction(name: key.variant.fragmentName, constantValues: constants) else {
            return nil
        }
        let rpd = MTLRenderPipelineDescriptor()
        rpd.vertexFunction = vertexFunction
        rpd.fragmentFunction = ffn
        rpd.colorAttachments[0].pixelFormat = key.pixelFormat
        if let binaryArchive {
            rpd.binaryArchives = [binaryArchive]
        }

        guard let state = try? device.makeRenderPipelineState(descriptor: rpd) else {
            return nil
        }
        if let binaryArchive {
            try? binaryArchive.addRenderPipelineFunctions(descriptor: rpd)
            binaryArchiveDirty = true
        }
        if presentPipelineCache.count > 64 {
            presentPipelineCache.removeAll(keepingCapacity: true)
        }
        presentPipelineCache[key] = state
        return state
    }

    // MARK: - Winograd F(2x2, 3x3) ArtCNN Compute Pipeline (F16 & F32 on Private MTLHeap)

    private func encodeArtCNN(
        directInput: DirectInput,
        srcWidth: Int,
        srcHeight: Int,
        preset: VideoEnhancementPreset,
        useF32: Bool,
        commandBuffer: any MTLCommandBuffer
    ) -> (any MTLTexture)? {
        let weights: ArtCNNBuffers
        let slices: Int
        if useF32, let f32 = resolveF32WeightsLocked(isRestore: preset == .retroRestore) {
            weights = f32
            slices = 8
        } else {
            weights = (preset == .retroRestore) ? artCNN_C4F16_DS : artCNN_C4F16
            slices = 4
        }

        guard ensureArtCNNTextures(width: srcWidth, height: srcHeight, slices: slices),
              let conv0 = artConv0Tex,
              let ping = artPingTex,
              let pong = artPongTex,
              let conv6 = artConv6Tex,
              let encoder = commandBuffer.makeComputeCommandEncoder()
        else { return nil }

        let tg16 = MTLSize(width: 16, height: 16, depth: 1)
        let tgGrid16 = MTLSize(width: (srcWidth + 15) / 16, height: (srcHeight + 15) / 16, depth: 1)

        // Layer 0: 1 -> 16/32 channels (no ReLU; retained in `conv0` for long residual skip into Layer 6).
        let conv0YUV = (slices == 8) ? artcnnConv0YUVF32Pipeline : artcnnConv0YUVF16Pipeline
        let conv0BGRA = (slices == 8) ? artcnnConv0BGRAF32Pipeline : artcnnConv0BGRAF16Pipeline
        switch directInput {
        case let .yuv(yTex, _, _, isFullRange, is10Bit, hdrTransfer):
            var u0 = ArtCNNConv0Uniforms(isFullRange: isFullRange ? 1 : 0, is10BitP010: is10Bit ? 1 : 0, hdrTransfer: hdrTransfer)
            encoder.setComputePipelineState(conv0YUV)
            encoder.setTexture(yTex, index: 0)
            encoder.setTexture(conv0, index: 1)
            encoder.setBuffer(weights.layers[0], offset: 0, index: 0)
            encoder.setBytes(&u0, length: MemoryLayout<ArtCNNConv0Uniforms>.stride, index: 1)
            encoder.dispatchThreadgroups(tgGrid16, threadsPerThreadgroup: tg16)
        case let .rgba(bgraTex, _, _):
            encoder.setComputePipelineState(conv0BGRA)
            encoder.setTexture(bgraTex, index: 0)
            encoder.setTexture(conv0, index: 1)
            encoder.setBuffer(weights.layers[0], offset: 0, index: 0)
            encoder.dispatchThreadgroups(tgGrid16, threadsPerThreadgroup: tg16)
        }

        // Layers 1..5: Winograd F(2x2, 3x3) — 8x8 threads/tg covering 16x16 output pixels (2.25× fewer MACs!).
        // C4F32 dispatches `depth = 8` (1 output slice per threadgroup) to keep SRAM at 10.3 KB and constant cache at 4 KB.
        let tgWinograd = MTLSize(width: 8, height: 8, depth: 1)
        let tgGridWinograd = MTLSize(width: tgGrid16.width, height: tgGrid16.height, depth: slices == 8 ? 8 : 1)
        let winogradPipeline = (slices == 8) ? artcnnWinogradHiddenF32Pipeline : artcnnWinogradHiddenF16Pipeline
        encoder.setComputePipelineState(winogradPipeline)
        var reluOn = ArtCNNHiddenUniforms(applyReLU: 1)
        let hiddenPairs: [(src: any MTLTexture, dst: any MTLTexture, layer: Int)] = [
            (conv0, ping, 1),
            (ping, pong, 2),
            (pong, ping, 3),
            (ping, pong, 4),
        ]
        for step in hiddenPairs {
            encoder.memoryBarrier(scope: .textures)
            encoder.setTexture(step.src, index: 0)
            encoder.setTexture(step.dst, index: 1)
            encoder.setBuffer(weights.layers[step.layer], offset: 0, index: 0)
            encoder.setBytes(&reluOn, length: MemoryLayout<ArtCNNHiddenUniforms>.stride, index: 1)
            encoder.dispatchThreadgroups(tgGridWinograd, threadsPerThreadgroup: tgWinograd)
        }

        var reluOff = ArtCNNHiddenUniforms(applyReLU: 0)
        encoder.memoryBarrier(scope: .textures)
        encoder.setTexture(pong, index: 0)
        encoder.setTexture(ping, index: 1)
        encoder.setBuffer(weights.layers[5], offset: 0, index: 0)
        encoder.setBytes(&reluOff, length: MemoryLayout<ArtCNNHiddenUniforms>.stride, index: 1)
        encoder.dispatchThreadgroups(tgGridWinograd, threadsPerThreadgroup: tgWinograd)

        // Layer 6: (conv5 + conv0) -> 4 sub-pixels into 1x `conv6` (`rgba16Float`, ZERO 4K VRAM).
        let convLast = (slices == 8) ? artcnnConvLastF32Pipeline : artcnnConvLastF16Pipeline
        encoder.memoryBarrier(scope: .textures)
        encoder.setComputePipelineState(convLast)
        encoder.setTexture(ping, index: 0)
        encoder.setTexture(conv0, index: 1)
        encoder.setTexture(conv6, index: 2)
        encoder.setBuffer(weights.layers[6], offset: 0, index: 0)
        encoder.dispatchThreadgroups(tgGrid16, threadsPerThreadgroup: tg16)

        encoder.endEncoding()
        return conv6
    }

    // MARK: - MetalFX Spatial Upscaling Helper

    private func encodeMetalFXSpatial(
        directInput: DirectInput,
        srcWidth: Int,
        srcHeight: Int,
        outWidth: Int,
        outHeight: Int,
        commandBuffer: any MTLCommandBuffer
    ) -> (any MTLTexture)? {
        guard let pair = metalFXEngine.prepareInputTexture(
            inputWidth: srcWidth,
            inputHeight: srcHeight,
            outputWidth: outWidth,
            outputHeight: outHeight
        ) else { return nil }

        switch directInput {
        case let .yuv(yTex, cbcrTex, colorMatrix, isFullRange, is10Bit, _):
            var u = PresentFusedUniforms(
                uvTransform: SIMD4<Float>(1, 1, 0, 0),
                hdrCurve: .zero,
                texelSize: SIMD4<Float>(1 / Float(srcWidth), 1 / Float(srcHeight), Float(srcWidth), Float(srcHeight)),
                flags: .zero,
                formatFlags: SIMD4<Int32>(colorMatrix, isFullRange ? 1 : 0, is10Bit ? 1 : 0, frameSeed),
                splitParams: .zero,
                fineTune0: .zero,
                fineTune1: .zero
            )
            encodeCompute(
                pipeline: yuvToRGBA16FPipeline,
                textures: [yTex, cbcrTex, pair.input],
                bytes: &u,
                bytesLength: MemoryLayout<PresentFusedUniforms>.stride,
                outputSize: (srcWidth, srcHeight),
                commandBuffer: commandBuffer
            )
        case let .rgba(tex, _, _):
            guard let blit = commandBuffer.makeBlitCommandEncoder() else { return nil }
            let copyW = min(tex.width, pair.input.width)
            let copyH = min(tex.height, pair.input.height)
            if tex.pixelFormat == pair.input.pixelFormat {
                blit.copy(
                    from: tex,
                    sourceSlice: 0,
                    sourceLevel: 0,
                    sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0),
                    sourceSize: MTLSize(width: copyW, height: copyH, depth: 1),
                    to: pair.input,
                    destinationSlice: 0,
                    destinationLevel: 0,
                    destinationOrigin: MTLOrigin(x: 0, y: 0, z: 0)
                )
                blit.endEncoding()
            } else {
                blit.endEncoding()
                // Format mismatch (e.g. bgra8Unorm -> rgba16Float): render copy via minimal pass
                let rpd = MTLRenderPassDescriptor()
                rpd.colorAttachments[0].texture = pair.input
                rpd.colorAttachments[0].loadAction = .dontCare
                rpd.colorAttachments[0].storeAction = .store
                let copyKey = PresentPipelineKey(
                    variant: .rgba,
                    pixelFormat: .rgba16Float,
                    enableClarity: false,
                    enableAntiRinging: false,
                    debandLevel: 0,
                    colorStyle: 0,
                    colorOutputMode: 0,
                    hasLocalLuma: false,
                    highQualityChroma: false,
                    hasSplit: false,
                    hasFineTune: false,
                    nativeHDRMode: 0
                )
                guard let copyPipe = resolvePresentPipelineLocked(key: copyKey),
                      let enc = commandBuffer.makeRenderCommandEncoder(descriptor: rpd)
                else { return nil }
                var u = PresentFusedUniforms(
                    uvTransform: SIMD4<Float>(1, 1, 0, 0),
                    hdrCurve: .zero,
                    texelSize: SIMD4<Float>(1 / Float(srcWidth), 1 / Float(srcHeight), Float(srcWidth), Float(srcHeight)),
                    flags: SIMD4<Int32>(0, 0, 0, 1),
                    formatFlags: .zero,
                    splitParams: SIMD4<Float>(-1, 0, 0, 0),
                    fineTune0: SIMD4<Float>(0, 1, 1, 0),
                    fineTune1: SIMD4<Float>(1, 0, 1, 1)
                )
                enc.setRenderPipelineState(copyPipe)
                enc.setFragmentTexture(tex, index: 0)
                enc.setFragmentTexture(tex, index: 1)
                enc.setFragmentTexture(fallbackLocalLumaTex, index: 2)
                enc.setFragmentBytes(&u, length: MemoryLayout<PresentFusedUniforms>.stride, index: 0)
                enc.setFragmentBuffer(frameStatsBuffer, offset: 0, index: 1)
                enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
                enc.endEncoding()
            }
        }

        return metalFXEngine.encode(commandBuffer: commandBuffer)
    }

    // MARK: - 1/16 Local Luminance + Temporal Hysteresis + Scene-Cut + Letterbox Analysis

    private func encodeLocalLumaIfNeeded(
        directInput: DirectInput,
        srcWidth: Int,
        srcHeight: Int,
        needed: Bool,
        commandBuffer: any MTLCommandBuffer
    ) -> (any MTLTexture)? {
        guard needed else {
            releaseLocalLumaTexturesLocked()
            return nil
        }
        let mapW = max(16, (srcWidth + 15) / 16)
        let mapH = max(16, (srcHeight + 15) / 16)
        guard ensureLocalLumaTextures(width: mapW, height: mapH),
              let rawTex = localLumaRawTex,
              let currTex = localLumaCurrTex,
              let prevTex = localLumaPrevTex,
              let encoder = commandBuffer.makeComputeCommandEncoder()
        else { return nil }

        // Pass 1: 1/16 downsample storing (mean, peak) in rg16Float
        switch directInput {
        case let .yuv(yTex, _, colorMatrix, isFullRange, is10Bit, hdrTransfer):
            var u = LocalLumaUniforms(
                isFullRange: isFullRange ? 1 : 0,
                is10BitP010: is10Bit ? 1 : 0,
                hdrTransfer: hdrTransfer,
                isBT2020: colorMatrix == 2 ? 1 : 0
            )
            encoder.setComputePipelineState(localLumaDownsampleYUVPipeline)
            encoder.setTexture(yTex, index: 0)
            encoder.setTexture(rawTex, index: 1)
            encoder.setBytes(&u, length: MemoryLayout<LocalLumaUniforms>.stride, index: 0)
            dispatchThreads(encoder: encoder, pipeline: localLumaDownsampleYUVPipeline, outputSize: (mapW, mapH))
        case let .rgba(bgraTex, hdrTransfer, isBT2020):
            var u = LocalLumaUniforms(
                isFullRange: 1,
                is10BitP010: 0,
                hdrTransfer: hdrTransfer,
                isBT2020: isBT2020 ? 1 : 0
            )
            encoder.setComputePipelineState(localLumaDownsampleBGRAPipeline)
            encoder.setTexture(bgraTex, index: 0)
            encoder.setTexture(rawTex, index: 1)
            encoder.setBytes(&u, length: MemoryLayout<LocalLumaUniforms>.stride, index: 0)
            dispatchThreads(encoder: encoder, pipeline: localLumaDownsampleBGRAPipeline, outputSize: (mapW, mapH))
        }

        // Pass 2: 64-thread single-threadgroup reduction -> avgLuma, peakLuma, sceneChangeFlag, letterbox bar ratios
        var tUniforms = TemporalBlurUniforms(
            hasPrevious: hasPreviousLocalLuma ? 1 : 0,
            temporalAlpha: 0.16,
            sceneCutThreshold: 0.14
        )
        encoder.memoryBarrier(scope: .textures)
        encoder.setComputePipelineState(frameStatsReducePipeline)
        encoder.setTexture(rawTex, index: 0)
        encoder.setBuffer(frameStatsBuffer, offset: 0, index: 0)
        encoder.setBytes(&tUniforms, length: MemoryLayout<TemporalBlurUniforms>.stride, index: 1)
        encoder.dispatchThreadgroups(MTLSize(width: 1, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: 64, height: 1, depth: 1))

        // Pass 3: Wide tent blur + temporal hysteresis (snaps instantly on scene cuts, smooths steady frames)
        encoder.memoryBarrier(scope: [.textures, .buffers])
        encoder.setComputePipelineState(localLumaTemporalBlurPipeline)
        encoder.setTexture(rawTex, index: 0)
        encoder.setTexture(prevTex, index: 1)
        encoder.setTexture(currTex, index: 2)
        encoder.setBuffer(frameStatsBuffer, offset: 0, index: 0)
        encoder.setBytes(&tUniforms, length: MemoryLayout<TemporalBlurUniforms>.stride, index: 1)
        dispatchThreads(encoder: encoder, pipeline: localLumaTemporalBlurPipeline, outputSize: (mapW, mapH))
        encoder.endEncoding()

        // Swap curr <-> prev for next frame's temporal reference
        localLumaCurrTex = prevTex
        localLumaPrevTex = currTex
        hasPreviousLocalLuma = true
        return currTex
    }

    // MARK: - Winograd F(2x2, 3x3) CPU Pre-Transform & Binary Archive

    private static func buildWinogradArtCNNBuffers(
        spec: ArtCNNWeights.ModelSpec,
        slices: Int,
        device: any MTLDevice
    ) throws -> ArtCNNBuffers {
        guard spec.layerBase64.count == 7 else {
            throw NSError(domain: "DokiVideoEnhance", code: 3, userInfo: [NSLocalizedDescriptionKey: "Unexpected ArtCNN layer count"])
        }
        var buffers: [any MTLBuffer] = []
        buffers.reserveCapacity(7)

        for (idx, b64) in spec.layerBase64.enumerated() {
            guard let rawData = Data(base64Encoded: b64) else {
                throw NSError(domain: "DokiVideoEnhance", code: 2, userInfo: [NSLocalizedDescriptionKey: "Failed to decode ArtCNN layer \(idx)"])
            }
            let payload: Data
            if idx >= 1 && idx <= 5 {
                payload = transformHiddenLayerToWinogradF2x2(rawData: rawData, slices: slices)
            } else {
                payload = rawData
            }
            guard let buf = payload.withUnsafeBytes({ raw -> (any MTLBuffer)? in
                guard let base = raw.baseAddress else { return nil }
                return device.makeBuffer(bytes: base, length: payload.count, options: .storageModeShared)
            }) else {
                throw NSError(domain: "DokiVideoEnhance", code: 4, userInfo: [NSLocalizedDescriptionKey: "Failed to allocate Metal weight buffer"])
            }
            buffers.append(buf)
        }
        return ArtCNNBuffers(layers: buffers, slices: slices)
    }

    /// Transforms direct 3×3 hidden-layer weights `m[o][ic][9]` (`half4x4`) + `bias[slices]` (`half4`)
    /// into Winograd $F(2\times 2, 3\times 3)$ domain `u[o][ic][16]` (`half4x4`) + `bias[slices]` (`half4`)
    /// using exact Float32 `U = G * g * G^T` before rounding back to IEEE-754 Float16.
    internal static func transformHiddenLayerToWinogradF2x2(rawData: Data, slices: Int) -> Data {
        let matrixCountPerPair = 9
        let winogradCountPerPair = 16
        let pairCount = slices * slices
        let expectedWeightBytes = pairCount * matrixCountPerPair * 16 * MemoryLayout<Float16>.stride
        let expectedBiasBytes = slices * 4 * MemoryLayout<Float16>.stride
        guard rawData.count >= expectedWeightBytes + expectedBiasBytes else { return rawData }

        var outFloats = [Float16](repeating: 0, count: pairCount * winogradCountPerPair * 16 + slices * 4)
        rawData.withUnsafeBytes { raw in
            let src = raw.bindMemory(to: Float16.self)
            var g = [Float](repeating: 0, count: 9)
            var t = [Float](repeating: 0, count: 12) // 4x3

            for pair in 0..<pairCount {
                let srcPairBase = pair * 9 * 16
                let dstPairBase = pair * 16 * 16

                for e in 0..<16 {
                    for k in 0..<9 {
                        g[k] = Float(src[srcPairBase + k * 16 + e])
                    }
                    // Row transform: T = G * g (4 rows x 3 cols)
                    for kx in 0..<3 {
                        let g0 = g[0 * 3 + kx]
                        let g1 = g[1 * 3 + kx]
                        let g2 = g[2 * 3 + kx]
                        t[0 * 3 + kx] = g0
                        t[1 * 3 + kx] = 0.5 * (g0 + g1 + g2)
                        t[2 * 3 + kx] = 0.5 * (g0 - g1 + g2)
                        t[3 * 3 + kx] = g2
                    }
                    // Column transform: U = T * G^T (4 rows x 4 cols)
                    for r in 0..<4 {
                        let t0 = t[r * 3 + 0]
                        let t1 = t[r * 3 + 1]
                        let t2 = t[r * 3 + 2]
                        let u0 = t0
                        let u1 = 0.5 * (t0 + t1 + t2)
                        let u2 = 0.5 * (t0 - t1 + t2)
                        let u3 = t2
                        outFloats[dstPairBase + (r * 4 + 0) * 16 + e] = Float16(u0)
                        outFloats[dstPairBase + (r * 4 + 1) * 16 + e] = Float16(u1)
                        outFloats[dstPairBase + (r * 4 + 2) * 16 + e] = Float16(u2)
                        outFloats[dstPairBase + (r * 4 + 3) * 16 + e] = Float16(u3)
                    }
                }
            }

            // Copy biases verbatim
            let srcBiasOffset = pairCount * 9 * 16
            let dstBiasOffset = pairCount * 16 * 16
            for i in 0..<(slices * 4) {
                outFloats[dstBiasOffset + i] = src[srcBiasOffset + i]
            }
        }

        return outFloats.withUnsafeBytes { Data($0) }
    }

    private func resolveF32WeightsLocked(isRestore: Bool) -> ArtCNNBuffers? {
        if isRestore {
            if let existing = artCNN_C4F32_DS { return existing }
            let built = try? Self.buildWinogradArtCNNBuffers(spec: ArtCNNC4F32Weights.c4f32DS, slices: 8, device: device)
            artCNN_C4F32_DS = built
            return built
        } else {
            if let existing = artCNN_C4F32 { return existing }
            let built = try? Self.buildWinogradArtCNNBuffers(spec: ArtCNNC4F32Weights.c4f32, slices: 8, device: device)
            artCNN_C4F32 = built
            return built
        }
    }

    private static func openBinaryArchive(device: any MTLDevice) -> ((any MTLBinaryArchive)?, URL?) {
        guard let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else {
            return (nil, nil)
        }
        let dir = caches.appendingPathComponent("DokiVideoEnhance", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let safeDevice = device.name.replacingOccurrences(of: "[^A-Za-z0-9_-]", with: "_", options: .regularExpression)
        let url = dir.appendingPathComponent("pipelines-v3-\(safeDevice).metallib")
        let desc = MTLBinaryArchiveDescriptor()
        if FileManager.default.fileExists(atPath: url.path) {
            desc.url = url
        }
        if let archive = try? device.makeBinaryArchive(descriptor: desc) {
            return (archive, url)
        }
        desc.url = nil
        return (try? device.makeBinaryArchive(descriptor: desc), url)
    }

    private func persistBinaryArchiveLocked() {
        guard binaryArchiveDirty, let archive = binaryArchive, let url = binaryArchiveURL else { return }
        binaryArchiveDirty = false
        try? archive.serialize(to: url)
    }

    // MARK: - Zero-Copy Binding & Private MTLHeap Management

    private static func is10BitPlanar(_ pixelFormat: OSType) -> Bool {
        pixelFormat == kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange
            || pixelFormat == kCVPixelFormatType_420YpCbCr10BiPlanarFullRange
    }

    private static func isFullRangeYUV(_ pixelFormat: OSType) -> Bool {
        pixelFormat == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
            || pixelFormat == kCVPixelFormatType_420YpCbCr10BiPlanarFullRange
    }

    private static func hdrTransferCode(for pixelBuffer: CVPixelBuffer) -> Int32 {
        switch HDRFormatInspector.inspect(pixelBuffer: pixelBuffer) {
        case .hdr10: 1
        case .hlg: 2
        case .dolbyVision: 1
        case .sdr8Bit, .sdr10Bit: 0
        }
    }

    private static func colorMatrixCode(pixelBuffer: CVPixelBuffer, width: Int, height: Int) -> Int32 {
        if let attachment = CVBufferCopyAttachment(pixelBuffer, kCVImageBufferYCbCrMatrixKey, nil) {
            let matrix = attachment as! CFString
            if CFEqual(matrix, kCVImageBufferYCbCrMatrix_ITU_R_2020) { return 2 }
            if CFEqual(matrix, kCVImageBufferYCbCrMatrix_ITU_R_601_4) { return 1 }
            if CFEqual(matrix, kCVImageBufferYCbCrMatrix_ITU_R_709_2) { return 0 }
        }
        return (width <= 768 && height <= 576) ? 1 : 0
    }

    private func bindDirectInput(
        pixelBuffer: CVPixelBuffer,
        keep: inout [CVMetalTexture]
    ) -> DirectInput? {
        guard let textureCache else { return nil }
        let width = CVPixelBufferGetWidth(pixelBuffer)
        let height = CVPixelBufferGetHeight(pixelBuffer)
        let pixelFormat = CVPixelBufferGetPixelFormatType(pixelBuffer)
        let hdrTransfer = Self.hdrTransferCode(for: pixelBuffer)

        if CVPixelBufferIsPlanar(pixelBuffer) && CVPixelBufferGetPlaneCount(pixelBuffer) >= 2 {
            let is10Bit = Self.is10BitPlanar(pixelFormat)
            let yFmt: MTLPixelFormat = is10Bit ? .r16Unorm : .r8Unorm
            let uvFmt: MTLPixelFormat = is10Bit ? .rg16Unorm : .rg8Unorm
            guard let yTex = makeMetalTexture(pixelBuffer, plane: 0, format: yFmt, textureCache: textureCache, keep: &keep),
                  let cbcrTex = makeMetalTexture(pixelBuffer, plane: 1, format: uvFmt, textureCache: textureCache, keep: &keep)
            else { return nil }
            let colorMatrix = Self.colorMatrixCode(pixelBuffer: pixelBuffer, width: width, height: height)
            let isFullRange = Self.isFullRangeYUV(pixelFormat)
            return .yuv(y: yTex, cbcr: cbcrTex, colorMatrix: colorMatrix, isFullRange: isFullRange, is10Bit: is10Bit, hdrTransfer: hdrTransfer)
        } else {
            var bgraCV: CVMetalTexture?
            let status = CVMetalTextureCacheCreateTextureFromImage(
                kCFAllocatorDefault, textureCache, pixelBuffer, nil,
                .bgra8Unorm, width, height, 0, &bgraCV
            )
            guard status == kCVReturnSuccess, let bgraCV, let tex = CVMetalTextureGetTexture(bgraCV) else {
                return nil
            }
            keep.append(bgraCV)
            let is2020 = Self.colorMatrixCode(pixelBuffer: pixelBuffer, width: width, height: height) == 2
            return .rgba(tex: tex, hdrTransfer: hdrTransfer, isBT2020: is2020)
        }
    }

    private func makeP010PixelBuffer(width: Int, height: Int) -> CVPixelBuffer? {
        if p010Pool?.width != width || p010Pool?.height != height {
            var pool: CVPixelBufferPool?
            let attrs: [String: Any] = [
                kCVPixelBufferWidthKey as String: width,
                kCVPixelBufferHeightKey as String: height,
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange,
                kCVPixelBufferIOSurfacePropertiesKey as String: [String: String](),
                kCVPixelBufferMetalCompatibilityKey as String: true,
            ]
            CVPixelBufferPoolCreate(kCFAllocatorDefault, nil, attrs as CFDictionary, &pool)
            p010Pool = pool.map { (width, height, $0) }
        }
        guard let pool = p010Pool?.pool else { return nil }
        var buf: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &buf)
        return buf
    }

    private func makeMetalTexture(
        _ buffer: CVPixelBuffer,
        plane: Int,
        format: MTLPixelFormat,
        textureCache: CVMetalTextureCache,
        keep: inout [CVMetalTexture]
    ) -> (any MTLTexture)? {
        var cvTex: CVMetalTexture?
        CVMetalTextureCacheCreateTextureFromImage(
            kCFAllocatorDefault,
            textureCache,
            buffer,
            nil,
            format,
            CVPixelBufferGetWidthOfPlane(buffer, plane),
            CVPixelBufferGetHeightOfPlane(buffer, plane),
            plane,
            &cvTex
        )
        guard let cvTex, let tex = CVMetalTextureGetTexture(cvTex) else { return nil }
        keep.append(cvTex)
        return tex
    }

    private static func finishingStrengths(for preset: VideoEnhancementPreset) -> (sharpen: Float, ink: Float) {
        switch preset {
        case .off, .auto:
            return (0.0, 0.0)
        case .clarity:
            return (0.82, 1.45)
        case .animeUpscale:
            return (0.58, 1.15)
        case .retroRestore:
            return (0.38, 0.80)
        case .cinemaUpscale:
            return (0.32, 0.0)
        }
    }

    private func makePackHLGUniforms(
        source: CVPixelBuffer,
        width: Int,
        height: Int,
        uvTransform: SIMD4<Float>,
        preset: VideoEnhancementPreset,
        debandStrength: DebandStrength,
        colorStyle: VideoColorStyle,
        hdrStrength: HDRStrength,
        hasLocalLuma: Bool,
        antiRingingEnabled: Bool,
        chromaMode: ChromaUpscaleMode,
        fineTune: VideoColorFineTune,
        splitPosition: Float?,
        showOriginal: Bool,
        frameSeed: Int32
    ) -> PackHLGUniforms {
        let attachments = CVBufferCopyAttachments(source, .shouldPropagate) as? [String: Any]
        let primaries = attachments?[kCVImageBufferColorPrimariesKey as String] as? String
        let isBT2020 = (primaries == kCVImageBufferColorPrimaries_ITU_R_2020 as String)
        let row0: SIMD4<Float> = isBT2020 ? [1, 0, 0, 0] : [0.6274, 0.3293, 0.0433, 0]
        let row1: SIMD4<Float> = isBT2020 ? [0, 1, 0, 0] : [0.0691, 0.9195, 0.0114, 0]
        let row2: SIMD4<Float> = isBT2020 ? [0, 0, 1, 0] : [0.0164, 0.0880, 0.8956, 0]

        let pixelFormat = CVPixelBufferGetPixelFormatType(source)
        let curve = SIMD4<Float>(
            hdrStrength.knee,
            hdrStrength.lift,
            HDRStrength.referenceWhite,
            hasLocalLuma ? 1.0 : 0.0
        )
        let (sharpenStrength, inkStrength) = Self.finishingStrengths(for: preset)
        let arStrength: Float = (antiRingingEnabled && preset != .off) ? (preset == .retroRestore ? 0.85 : 0.65) : 0.0

        return PackHLGUniforms(
            curve: curve,
            row0: row0,
            row1: row1,
            row2: row2,
            texelSize: SIMD4<Float>(1.0 / Float(max(1, width)), 1.0 / Float(max(1, height)), Float(width), Float(height)),
            uvTransform: uvTransform,
            flags: SIMD4<Int32>(
                preset == .clarity ? 1 : 0,
                debandStrength.shaderLevel,
                colorStyle.shaderCode,
                showOriginal ? 1 : 0
            ),
            formatFlags: SIMD4<Int32>(
                Self.colorMatrixCode(pixelBuffer: source, width: width, height: height),
                Self.isFullRangeYUV(pixelFormat) ? 1 : 0,
                Self.is10BitPlanar(pixelFormat) ? 1 : 0,
                frameSeed
            ),
            splitParams: SIMD4<Float>(splitPosition ?? -1.0, sharpenStrength, inkStrength, Float(Self.hdrTransferCode(for: source))),
            fineTune0: SIMD4<Float>(
                Float(fineTune.brightness),
                Float(fineTune.contrast),
                Float(fineTune.saturation),
                Float(fineTune.warmth)
            ),
            fineTune1: SIMD4<Float>(
                Float(fineTune.sharpness),
                arStrength,
                chromaMode == .highCovariance ? 1.0 : 0.0,
                0.0
            )
        )
    }

    private func releaseArtCNNTexturesLocked() {
        guard artCachedWidth != 0 || artConv0Tex != nil else { return }
        artCachedWidth = 0
        artCachedHeight = 0
        artCachedSlices = 0
        artConv0Tex = nil
        artPingTex = nil
        artPongTex = nil
        artConv6Tex = nil
        artHeap = nil
    }

    private func releaseLocalLumaTexturesLocked() {
        guard localLumaCachedSize.width != 0 || localLumaRawTex != nil else { return }
        localLumaCachedSize = (0, 0)
        localLumaRawTex = nil
        localLumaCurrTex = nil
        localLumaPrevTex = nil
        hasPreviousLocalLuma = false
    }

    private func ensureArtCNNTextures(width: Int, height: Int, slices: Int) -> Bool {
        if artCachedWidth != width || artCachedHeight != height || artCachedSlices != slices || artConv0Tex == nil {
            releaseArtCNNTexturesLocked()
            artCachedWidth = width
            artCachedHeight = height
            artCachedSlices = slices

            let arrDesc = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: .rgba16Float,
                width: width,
                height: height,
                mipmapped: false
            )
            arrDesc.textureType = .type2DArray
            arrDesc.arrayLength = slices
            arrDesc.usage = [.shaderRead, .shaderWrite]
            arrDesc.storageMode = .private

            let subDesc = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: .rgba16Float,
                width: width,
                height: height,
                mipmapped: false
            )
            subDesc.usage = [.shaderRead, .shaderWrite]
            subDesc.storageMode = .private

            // Allocate all 4 private working textures cleanly inside a single MTLHeap to minimize memory fragmentation.
            let arrSizeAlign = device.heapTextureSizeAndAlign(descriptor: arrDesc)
            let subSizeAlign = device.heapTextureSizeAndAlign(descriptor: subDesc)
            let alignedArr = (arrSizeAlign.size + arrSizeAlign.align - 1) & ~(arrSizeAlign.align - 1)
            let alignedSub = (subSizeAlign.size + subSizeAlign.align - 1) & ~(subSizeAlign.align - 1)
            let heapDesc = MTLHeapDescriptor()
            heapDesc.storageMode = .private
            heapDesc.hazardTrackingMode = .tracked
            heapDesc.size = alignedArr * 3 + alignedSub + 65_536

            if let heap = device.makeHeap(descriptor: heapDesc),
               let t0 = heap.makeTexture(descriptor: arrDesc),
               let t1 = heap.makeTexture(descriptor: arrDesc),
               let t2 = heap.makeTexture(descriptor: arrDesc),
               let t6 = heap.makeTexture(descriptor: subDesc) {
                artHeap = heap
                artConv0Tex = t0
                artPingTex = t1
                artPongTex = t2
                artConv6Tex = t6
            } else {
                // Fallback to direct private texture allocation if heap creation is restricted.
                artConv0Tex = device.makeTexture(descriptor: arrDesc)
                artPingTex = device.makeTexture(descriptor: arrDesc)
                artPongTex = device.makeTexture(descriptor: arrDesc)
                artConv6Tex = device.makeTexture(descriptor: subDesc)
            }
        }
        return artConv0Tex != nil && artPingTex != nil && artPongTex != nil && artConv6Tex != nil
    }

    private func ensureLocalLumaTextures(width: Int, height: Int) -> Bool {
        if localLumaCachedSize.width != width || localLumaCachedSize.height != height || localLumaRawTex == nil {
            localLumaCachedSize = (width, height)
            hasPreviousLocalLuma = false
            localLumaRawTex = makeWorkingTexture(width: width, height: height, pixelFormat: .rg16Float)
            localLumaCurrTex = makeWorkingTexture(width: width, height: height, pixelFormat: .r16Float)
            localLumaPrevTex = makeWorkingTexture(width: width, height: height, pixelFormat: .r16Float)
        }
        return localLumaRawTex != nil && localLumaCurrTex != nil && localLumaPrevTex != nil
    }

    private func makeWorkingTexture(
        width: Int,
        height: Int,
        pixelFormat: MTLPixelFormat = .rgba16Float
    ) -> (any MTLTexture)? {
        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: pixelFormat,
            width: width,
            height: height,
            mipmapped: false
        )
        desc.usage = [.shaderRead, .shaderWrite]
        desc.storageMode = .private
        return device.makeTexture(descriptor: desc)
    }

    private func encodeCompute(
        pipeline: any MTLComputePipelineState,
        textures: [any MTLTexture],
        bytes: UnsafeRawPointer? = nil,
        bytesLength: Int = 0,
        outputSize: (Int, Int),
        commandBuffer: any MTLCommandBuffer
    ) {
        guard let encoder = commandBuffer.makeComputeCommandEncoder() else { return }
        encoder.setComputePipelineState(pipeline)
        for (idx, tex) in textures.enumerated() {
            encoder.setTexture(tex, index: idx)
        }
        if let bytes, bytesLength > 0 {
            encoder.setBytes(bytes, length: bytesLength, index: 0)
        }
        dispatchThreads(encoder: encoder, pipeline: pipeline, outputSize: outputSize)
        encoder.endEncoding()
    }

    private func dispatchThreads(
        encoder: any MTLComputeCommandEncoder,
        pipeline: any MTLComputePipelineState,
        outputSize: (Int, Int)
    ) {
        let tgW = max(1, min(16, pipeline.threadExecutionWidth))
        let tgH = max(1, min(16, pipeline.maxTotalThreadsPerThreadgroup / tgW))
        let threadsPerGroup = MTLSize(width: tgW, height: tgH, depth: 1)
        let threadsPerGrid = MTLSize(width: outputSize.0, height: outputSize.1, depth: 1)
        encoder.dispatchThreads(threadsPerGrid, threadsPerThreadgroup: threadsPerGroup)
    }

    private static func elapsedGPUMs(commandBuffer: any MTLCommandBuffer, fallbackStart: TimeInterval) -> Double {
        if commandBuffer.gpuEndTime > commandBuffer.gpuStartTime && commandBuffer.gpuStartTime > 0 {
            return (commandBuffer.gpuEndTime - commandBuffer.gpuStartTime) * 1000.0
        }
        return (CACurrentMediaTime() - fallbackStart) * 1000.0
    }
}
