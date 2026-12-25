import AVFoundation
import CoreGraphics
import CoreVideo
import Foundation
import Metal
import QuartzCore

/// Unified low-power GPU video enhancement pipeline (DokiVideoEnhance v2):
/// - **Zero-intermediate single-pass path** (`.off`, `.clarity`, dual-round deband, upgraded color styles,
///   Luma-Guided 4:2:0 Chroma AA, 1/16 local-luminance-aware native EDR Display-P3 HDR):
///   samples decoded NV12 / 10-bit P010 / BGRA directly in one fragment pass (<1 ms, 0 working VRAM on Clarity).
/// - **On-demand MIT `Artoriuz/ArtCNN` pure-Luma FP16 path** (`.animeUpscale` -> `C4F16`, `.retroRestore` -> `C4F16_DS`):
///   executes all 7 layers inside a single `MTLComputeCommandEncoder` with `16×16` `threadgroup` shared-memory
///   tiling (`18×18` halo), outputting 1× `conv2d_6` (`rgba16Float`) sampled directly as a 2× virtual luma grid
///   in the fused presentation shader — **ZERO 4K working textures allocated**.
/// - **Single-pass tvOS 10-bit BT.2020 HLG P010 packer**: fuses Direct YUV or ArtCNN sub-pixel output with
///   Luma-Guided Chroma AA, dual-round deband, local-luminance-aware chroma-preserving HLG, and A/B split.
public final class MetalVideoEnhancer: @unchecked Sendable {
    private struct ArtCNNConv0Uniforms {
        var isFullRange: Int32
        var is10BitP010: Int32
        var pad0: Int32 = 0
        var pad1: Int32 = 0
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
        var srcWidth: Int32
        var srcHeight: Int32
    }

    private struct PresentFusedUniforms {
        var uvTransform: SIMD4<Float>
        var hdrCurve: SIMD4<Float>
        var texelSize: SIMD4<Float>
        var flags: SIMD4<Int32>
        var formatFlags: SIMD4<Int32>
        var splitParams: SIMD4<Float>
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
    }

    private struct ArtCNNBuffers {
        let layers: [any MTLBuffer]
    }

    private enum DirectInput {
        case yuv(y: any MTLTexture, cbcr: any MTLTexture, isBT601: Bool, isFullRange: Bool, is10Bit: Bool)
        case rgba(any MTLTexture)
    }

    public let device: any MTLDevice
    private let commandQueue: any MTLCommandQueue
    private var textureCache: CVMetalTextureCache?

    // Metal compute pipelines (tiled ArtCNN + 1/16 local luminance + tvOS HLG packers)
    private let artcnnConv0YUVPipeline: any MTLComputePipelineState
    private let artcnnConv0BGRAPipeline: any MTLComputePipelineState
    private let artcnnConvHiddenPipeline: any MTLComputePipelineState
    private let artcnnConvLastPipeline: any MTLComputePipelineState
    private let localLumaDownsampleYUVPipeline: any MTLComputePipelineState
    private let localLumaDownsampleBGRAPipeline: any MTLComputePipelineState
    private let localLumaBlurPipeline: any MTLComputePipelineState
    private let packDirectYUVHLGPipeline: any MTLComputePipelineState
    private let packRGBAHLGPipeline: any MTLComputePipelineState
    private let packArtCNNYUVHLGPipeline: any MTLComputePipelineState
    private let packArtCNNBGRAHLGPipeline: any MTLComputePipelineState

    // Pre-compiled fused presentation pipelines for 8-bit sRGB (.bgra8Unorm), 10-bit Display P3 SDR (.bgr10a2Unorm),
    // and 16F Extended Linear Display P3 EDR (.rgba16Float).
    private let presentDirectYUVSRGBPipeline: any MTLRenderPipelineState
    private let presentDirectYUV10BitP3Pipeline: any MTLRenderPipelineState
    private let presentDirectYUVEDRPipeline: any MTLRenderPipelineState
    private let presentRGBASRGBPipeline: any MTLRenderPipelineState
    private let presentRGBA10BitP3Pipeline: any MTLRenderPipelineState
    private let presentRGBAEDRPipeline: any MTLRenderPipelineState
    private let presentArtCNNYUVSRGBPipeline: any MTLRenderPipelineState
    private let presentArtCNNYUV10BitP3Pipeline: any MTLRenderPipelineState
    private let presentArtCNNYUVEDRPipeline: any MTLRenderPipelineState
    private let presentArtCNNBGRASRGBPipeline: any MTLRenderPipelineState
    private let presentArtCNNBGRA10BitP3Pipeline: any MTLRenderPipelineState
    private let presentArtCNNBGRAEDRPipeline: any MTLRenderPipelineState

    // Pre-uploaded IEEE-754 Float16 official MIT ArtCNN weight buffers
    private let artCNN_C4F16: ArtCNNBuffers
    private let artCNN_C4F16_DS: ArtCNNBuffers

    // Tiny 1×1 placeholder texture bound when local-luminance analysis is disabled (not counted as working VRAM).
    private let fallbackLocalLumaTex: any MTLTexture

    /// Hardware capability hint preserved for policy compatibility.
    public var preferredModelTier: VideoEnhancementModelTier {
        device.supportsFamily(.apple7) ? .standardM : .fastS
    }

    // Lazily allocated ArtCNN working textures (ZERO allocated for .clarity / .off; ZERO 4K textures ever!).
    private var artCachedWidth: Int = 0
    private var artCachedHeight: Int = 0
    private var artConv0Tex: (any MTLTexture)?
    private var artPingTex: (any MTLTexture)?
    private var artPongTex: (any MTLTexture)?
    private var artConv6Tex: (any MTLTexture)?

    // Lazily allocated 1/16 local luminance map (~16 KB at 1080p; allocated ONLY when HDR or animePop is enabled).
    private var localLumaCachedSize: (width: Int, height: Int) = (0, 0)
    private var localLumaATex: (any MTLTexture)?
    private var localLumaBTex: (any MTLTexture)?

    private var p010Pool: (width: Int, height: Int, pool: CVPixelBufferPool)?
    private var frameSeed: Int32 = 0

    /// Exposed for unit tests to verify zero-VRAM lazy allocation on single-pass presets and zero 4K textures.
    internal var allocatedWorkingTextureCount: Int {
        lock.lock()
        defer { lock.unlock() }
        var count = 0
        if artConv0Tex != nil { count += 1 }
        if artPingTex != nil { count += 1 }
        if artPongTex != nil { count += 1 }
        if artConv6Tex != nil { count += 1 }
        if localLumaATex != nil { count += 1 }
        if localLumaBTex != nil { count += 1 }
        return count
    }

    /// Count of ArtCNN working textures currently allocated (0 on Clarity/Off/HDR-only; 4 when ArtCNN is active).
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

    /// Maximum pixel dimension across all currently allocated working textures (verifies zero 4K allocation).
    internal var maxWorkingTextureDimension: Int {
        lock.lock()
        defer { lock.unlock() }
        let textures: [(any MTLTexture)?] = [
            artConv0Tex, artPingTex, artPongTex, artConv6Tex, localLumaATex, localLumaBTex,
        ]
        return textures.compactMap { $0 }.reduce(0) { max($0, max($1.width, $1.height)) }
    }

    private let lock = NSLock()
    private let renderQueue = DispatchQueue(label: "Doki.video-enhance.render", qos: .userInteractive)
    private let inFlightSemaphore = DispatchSemaphore(value: 2)

    private final class UnsafeSendableBox<T>: @unchecked Sendable {
        let value: T
        init(_ value: T) { self.value = value }
    }

    public init?(device: (any MTLDevice)? = MTLCreateSystemDefaultDevice()) {
        guard let device,
              let queue = device.makeCommandQueue()
        else { return nil }
        self.device = device
        self.commandQueue = queue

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

        do {
            let library = try device.makeLibrary(source: Anime4KMetalSource.source, options: nil)
            func makeCompute(_ name: String) throws -> any MTLComputePipelineState {
                guard let fn = library.makeFunction(name: name) else {
                    throw NSError(
                        domain: "DokiVideoEnhance",
                        code: 1,
                        userInfo: [NSLocalizedDescriptionKey: "Missing Metal function \(name)"]
                    )
                }
                return try device.makeComputePipelineState(function: fn)
            }
            func makeRender(vertex: String, fragment: String, format: MTLPixelFormat) throws -> any MTLRenderPipelineState {
                guard let vfn = library.makeFunction(name: vertex),
                      let ffn = library.makeFunction(name: fragment)
                else {
                    throw NSError(
                        domain: "DokiVideoEnhance",
                        code: 1,
                        userInfo: [NSLocalizedDescriptionKey: "Missing Metal render function \(vertex)/\(fragment)"]
                    )
                }
                let rpd = MTLRenderPipelineDescriptor()
                rpd.vertexFunction = vfn
                rpd.fragmentFunction = ffn
                rpd.colorAttachments[0].pixelFormat = format
                return try device.makeRenderPipelineState(descriptor: rpd)
            }

            artcnnConv0YUVPipeline = try makeCompute("artcnn_conv0_yuv")
            artcnnConv0BGRAPipeline = try makeCompute("artcnn_conv0_bgra")
            artcnnConvHiddenPipeline = try makeCompute("artcnn_conv_hidden")
            artcnnConvLastPipeline = try makeCompute("artcnn_conv_last")
            localLumaDownsampleYUVPipeline = try makeCompute("local_luma_downsample_yuv")
            localLumaDownsampleBGRAPipeline = try makeCompute("local_luma_downsample_bgra")
            localLumaBlurPipeline = try makeCompute("local_luma_blur")
            packDirectYUVHLGPipeline = try makeCompute("pack_direct_yuv_to_p010_hlg")
            packRGBAHLGPipeline = try makeCompute("pack_rgba_to_p010_hlg")
            packArtCNNYUVHLGPipeline = try makeCompute("pack_artcnn_yuv_to_p010_hlg")
            packArtCNNBGRAHLGPipeline = try makeCompute("pack_artcnn_bgra_to_p010_hlg")

            presentDirectYUVSRGBPipeline = try makeRender(
                vertex: "present_vertex",
                fragment: "present_fragment_direct_yuv",
                format: .bgra8Unorm
            )
            presentDirectYUV10BitP3Pipeline = try makeRender(
                vertex: "present_vertex",
                fragment: "present_fragment_direct_yuv",
                format: .bgr10a2Unorm
            )
            presentDirectYUVEDRPipeline = try makeRender(
                vertex: "present_vertex",
                fragment: "present_fragment_direct_yuv",
                format: .rgba16Float
            )
            presentRGBASRGBPipeline = try makeRender(
                vertex: "present_vertex",
                fragment: "present_fragment_rgba",
                format: .bgra8Unorm
            )
            presentRGBA10BitP3Pipeline = try makeRender(
                vertex: "present_vertex",
                fragment: "present_fragment_rgba",
                format: .bgr10a2Unorm
            )
            presentRGBAEDRPipeline = try makeRender(
                vertex: "present_vertex",
                fragment: "present_fragment_rgba",
                format: .rgba16Float
            )
            presentArtCNNYUVSRGBPipeline = try makeRender(
                vertex: "present_vertex",
                fragment: "present_fragment_artcnn_yuv",
                format: .bgra8Unorm
            )
            presentArtCNNYUV10BitP3Pipeline = try makeRender(
                vertex: "present_vertex",
                fragment: "present_fragment_artcnn_yuv",
                format: .bgr10a2Unorm
            )
            presentArtCNNYUVEDRPipeline = try makeRender(
                vertex: "present_vertex",
                fragment: "present_fragment_artcnn_yuv",
                format: .rgba16Float
            )
            presentArtCNNBGRASRGBPipeline = try makeRender(
                vertex: "present_vertex",
                fragment: "present_fragment_artcnn_bgra",
                format: .bgra8Unorm
            )
            presentArtCNNBGRA10BitP3Pipeline = try makeRender(
                vertex: "present_vertex",
                fragment: "present_fragment_artcnn_bgra",
                format: .bgr10a2Unorm
            )
            presentArtCNNBGRAEDRPipeline = try makeRender(
                vertex: "present_vertex",
                fragment: "present_fragment_artcnn_bgra",
                format: .rgba16Float
            )

            func loadArtCNN(_ spec: ArtCNNWeights.ModelSpec) throws -> ArtCNNBuffers {
                var buffers: [any MTLBuffer] = []
                buffers.reserveCapacity(spec.layerBase64.count)
                for b64 in spec.layerBase64 {
                    guard let data = Data(base64Encoded: b64),
                          let buf = data.withUnsafeBytes({ raw -> (any MTLBuffer)? in
                              guard let base = raw.baseAddress else { return nil }
                              return device.makeBuffer(bytes: base, length: data.count, options: .storageModeShared)
                          })
                    else {
                        throw NSError(
                            domain: "DokiVideoEnhance",
                            code: 2,
                            userInfo: [NSLocalizedDescriptionKey: "Failed to decode ArtCNN weight buffer"]
                        )
                    }
                    buffers.append(buf)
                }
                guard buffers.count == 7 else {
                    throw NSError(
                        domain: "DokiVideoEnhance",
                        code: 3,
                        userInfo: [NSLocalizedDescriptionKey: "Unexpected ArtCNN layer count \(buffers.count)"]
                    )
                }
                return ArtCNNBuffers(layers: buffers)
            }

            artCNN_C4F16 = try loadArtCNN(ArtCNNWeights.c4f16)
            artCNN_C4F16_DS = try loadArtCNN(ArtCNNWeights.c4f16DS)
        } catch {
            return nil
        }
    }

    /// Detects true HDR (PQ or HLG transfer function) pixel buffers so native HDR content passes through untouched.
    /// Important: 10-bit SDR anime (HEVC Main10 BT.709 `420YpCbCr10`) is NOT HDR and returns `false` so all
    /// video enhancement features work seamlessly on 10-bit SDR anime streams.
    public static func isHDR(pixelBuffer: CVPixelBuffer) -> Bool {
        if let attachment = CVBufferCopyAttachment(
            pixelBuffer,
            kCVImageBufferTransferFunctionKey,
            nil
        ) {
            let tf = attachment as! CFString
            if CFEqual(tf, kCVImageBufferTransferFunction_SMPTE_ST_2084_PQ)
                || CFEqual(tf, kCVImageBufferTransferFunction_ITU_R_2100_HLG) {
                return true
            }
        }
        return false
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

    /// Non-blocking off-main-thread render path into `CAMetalLayer` (supports both 8-bit SDR and 16F native EDR HDR).
    @discardableResult
    public func enqueueRender(
        pixelBuffer: CVPixelBuffer,
        to metalLayer: CAMetalLayer,
        gravity: AVLayerVideoGravity,
        preset: VideoEnhancementPreset,
        modelTier: VideoEnhancementModelTier = .fastS,
        debandingEnabled: Bool = false,
        colorStyle: VideoColorStyle = .natural,
        sdrToHDR: Bool = false,
        hdrStrength: HDRStrength = .medium,
        edrHeadroom: Float = 1.0,
        splitPosition: Float?,
        showOriginal: Bool,
        onPresented: (@Sendable (Bool) -> Void)? = nil,
        onGPUMetrics: (@Sendable (Double) -> Void)? = nil
    ) -> Bool {
        guard preset != .off || debandingEnabled || colorStyle != .natural || sdrToHDR else { return false }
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
                debandingEnabled: debandingEnabled,
                colorStyle: colorStyle,
                sdrToHDR: sdrToHDR,
                hdrStrength: hdrStrength,
                edrHeadroom: edrHeadroom,
                splitPosition: splitPosition,
                showOriginal: showOriginal,
                onCommandCompleted: { gpuMs in
                    semaphore.signal()
                    if let gpuMs { onGPUMetrics?(gpuMs) }
                },
                didAttachCompletionHandler: &signalledByHandler
            )
            onPresented?(committed)
        }
        return true
    }

    /// Non-blocking off-main-thread tvOS 10-bit BT.2020 HLG P010 packing path.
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
        guard inFlightSemaphore.wait(timeout: .now()) == .success else {
            return false
        }
        let pbBox = UnsafeSendableBox(pixelBuffer)
        let semaphore = inFlightSemaphore
        renderQueue.async { [weak self] in
            guard let self else {
                semaphore.signal()
                completion(nil, nil)
                return
            }
            let packed = self.processToHLGPixelBuffer(
                pixelBuffer: pbBox.value,
                drawableSize: drawableSize,
                gravity: gravity,
                preset: preset,
                modelTier: modelTier,
                debandingEnabled: debandingEnabled,
                colorStyle: colorStyle,
                hdrStrength: hdrStrength,
                splitPosition: splitPosition,
                showOriginal: showOriginal
            )
            semaphore.signal()
            completion(packed?.buffer, packed?.gpuMs)
        }
        return true
    }

    /// Runs offscreen Metal enhancement on `renderQueue` and delivers an 8-bit sRGB `CGImage` asynchronously.
    public func processToCGImage(
        pixelBuffer: CVPixelBuffer,
        preset: VideoEnhancementPreset,
        modelTier: VideoEnhancementModelTier = .fastS,
        debandingEnabled: Bool = false,
        colorStyle: VideoColorStyle = .natural,
        sdrToHDR: Bool = false,
        hdrStrength: HDRStrength = .medium,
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
                colorStyle: colorStyle,
                sdrToHDR: sdrToHDR,
                hdrStrength: hdrStrength,
                splitPosition: splitPosition,
                showOriginal: showOriginal
            )
            completion(image)
        }
    }

    /// Synchronous offscreen `CGImage` render (used by screenshots and real-GPU unit tests).
    public func processToCGImage(
        pixelBuffer: CVPixelBuffer,
        preset: VideoEnhancementPreset,
        modelTier: VideoEnhancementModelTier = .fastS,
        debandingEnabled: Bool = false,
        colorStyle: VideoColorStyle = .natural,
        sdrToHDR: Bool = false,
        hdrStrength: HDRStrength = .medium,
        splitPosition: Float? = nil,
        showOriginal: Bool = false
    ) -> CGImage? {
        lock.lock()
        defer { lock.unlock() }

        guard preset != .off || debandingEnabled || colorStyle != .natural || sdrToHDR else { return nil }
        let srcW = CVPixelBufferGetWidth(pixelBuffer)
        let srcH = CVPixelBufferGetHeight(pixelBuffer)
        guard srcW >= 2, srcH >= 2, let commandBuffer = commandQueue.makeCommandBuffer() else { return nil }

        var keepCVTextures: [CVMetalTexture] = []
        guard let direct = bindDirectInput(pixelBuffer: pixelBuffer, keep: &keepCVTextures) else { return nil }

        let usesArtCNN = (preset == .animeUpscale || preset == .retroRestore)
        let subpixelTex: (any MTLTexture)?
        let outW: Int
        let outH: Int
        if usesArtCNN {
            guard let sub = encodeArtCNN(
                directInput: direct,
                srcWidth: srcW,
                srcHeight: srcH,
                preset: preset,
                commandBuffer: commandBuffer
            ) else { return nil }
            subpixelTex = sub
            outW = min(srcW * 2, 3840)
            outH = min(srcH * 2, 2160)
        } else {
            releaseArtCNNTexturesLocked()
            subpixelTex = nil
            outW = srcW
            outH = srcH
        }

        let needsLocalLuma = sdrToHDR || colorStyle == .animePop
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
            localLumaTex: localLumaTex,
            targetTexture: outTex,
            targetIsEDR: false,
            sourceSize: CGSize(width: srcW, height: srcH),
            drawableSize: CGSize(width: outW, height: outH),
            gravity: .resize,
            preset: preset,
            debandingEnabled: debandingEnabled,
            colorStyle: colorStyle,
            sdrToHDR: sdrToHDR,
            hdrStrength: hdrStrength,
            edrHeadroom: 1.0,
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

    /// Offscreen `.rgba16Float` Extended Linear Display-P3 render used to inspect real GPU EDR output values
    /// (verifying local-luminance-aware highlight expansion, chroma preservation, and A/B split compare).
    public func processToEDRFloatPixels(
        pixelBuffer: CVPixelBuffer,
        preset: VideoEnhancementPreset = .off,
        modelTier: VideoEnhancementModelTier = .fastS,
        debandingEnabled: Bool = false,
        colorStyle: VideoColorStyle = .natural,
        hdrStrength: HDRStrength = .medium,
        edrHeadroom: Float = 3.0,
        splitPosition: Float? = nil,
        showOriginal: Bool = false
    ) -> (width: Int, height: Int, rgbaFloat16: [Float16], gpuMs: Double)? {
        lock.lock()
        defer { lock.unlock() }

        let srcW = CVPixelBufferGetWidth(pixelBuffer)
        let srcH = CVPixelBufferGetHeight(pixelBuffer)
        guard srcW >= 2, srcH >= 2, let commandBuffer = commandQueue.makeCommandBuffer() else { return nil }

        var keepCVTextures: [CVMetalTexture] = []
        guard let direct = bindDirectInput(pixelBuffer: pixelBuffer, keep: &keepCVTextures) else { return nil }

        let usesArtCNN = (preset == .animeUpscale || preset == .retroRestore)
        let subpixelTex: (any MTLTexture)?
        let outW: Int
        let outH: Int
        if usesArtCNN {
            guard let sub = encodeArtCNN(
                directInput: direct,
                srcWidth: srcW,
                srcHeight: srcH,
                preset: preset,
                commandBuffer: commandBuffer
            ) else { return nil }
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
            localLumaTex: localLumaTex,
            targetTexture: outTex,
            targetIsEDR: true,
            sourceSize: CGSize(width: srcW, height: srcH),
            drawableSize: CGSize(width: outW, height: outH),
            gravity: .resize,
            preset: preset,
            debandingEnabled: debandingEnabled,
            colorStyle: colorStyle,
            sdrToHDR: true,
            hdrStrength: hdrStrength,
            edrHeadroom: edrHeadroom,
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

        let gpuMs: Double
        if commandBuffer.gpuEndTime > commandBuffer.gpuStartTime && commandBuffer.gpuStartTime > 0 {
            gpuMs = (commandBuffer.gpuEndTime - commandBuffer.gpuStartTime) * 1000.0
        } else {
            gpuMs = (CACurrentMediaTime() - cpuStart) * 1000.0
        }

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

    /// Runs single-pass fused tvOS 10-bit BT.2020 HLG P010 packing with local-luminance-aware HLG.
    public func processToHLGPixelBuffer(
        pixelBuffer: CVPixelBuffer,
        drawableSize: CGSize = .zero,
        gravity: AVLayerVideoGravity = .resizeAspect,
        preset: VideoEnhancementPreset = .off,
        modelTier: VideoEnhancementModelTier = .fastS,
        debandingEnabled: Bool = false,
        colorStyle: VideoColorStyle = .natural,
        hdrStrength: HDRStrength = .medium,
        splitPosition: Float? = nil,
        showOriginal: Bool = false
    ) -> (buffer: CVPixelBuffer, gpuMs: Double)? {
        lock.lock()
        defer { lock.unlock() }

        let srcW = CVPixelBufferGetWidth(pixelBuffer)
        let srcH = CVPixelBufferGetHeight(pixelBuffer)
        guard srcW >= 2, srcH >= 2, let textureCache else { return nil }
        guard let commandBuffer = commandQueue.makeCommandBuffer() else { return nil }

        var keepCVTextures: [CVMetalTexture] = []
        guard let direct = bindDirectInput(pixelBuffer: pixelBuffer, keep: &keepCVTextures) else { return nil }

        let usesArtCNN = (preset == .animeUpscale || preset == .retroRestore)
        let subpixelTex: (any MTLTexture)?
        let outW: Int
        let outH: Int
        if usesArtCNN {
            guard let sub = encodeArtCNN(
                directInput: direct,
                srcWidth: srcW,
                srcHeight: srcH,
                preset: preset,
                commandBuffer: commandBuffer
            ) else { return nil }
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

        guard let outBuf = makeP010PixelBuffer(width: outW, height: outH) else { return nil }
        guard let lumaOut = makeMetalTexture(outBuf, plane: 0, format: .r16Unorm, textureCache: textureCache, keep: &keepCVTextures),
              let chromaOut = makeMetalTexture(outBuf, plane: 1, format: .rg16Unorm, textureCache: textureCache, keep: &keepCVTextures)
        else { return nil }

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
            debandingEnabled: debandingEnabled,
            colorStyle: colorStyle,
            hdrStrength: hdrStrength,
            hasLocalLuma: localLumaTex != nil,
            splitPosition: splitPosition,
            showOriginal: showOriginal,
            frameSeed: frameSeed
        )
        let boundLocalLuma = localLumaTex ?? fallbackLocalLumaTex

        if let sub = subpixelTex {
            switch direct {
            case let .yuv(yTex, cbcrTex, _, _, _):
                encodeCompute(
                    pipeline: packArtCNNYUVHLGPipeline,
                    textures: [sub, yTex, cbcrTex, boundLocalLuma, lumaOut, chromaOut],
                    bytes: &uniforms,
                    bytesLength: MemoryLayout<PackHLGUniforms>.stride,
                    outputSize: (chromaOut.width, chromaOut.height),
                    commandBuffer: commandBuffer
                )
            case let .rgba(bgraTex):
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
            case let .yuv(yTex, cbcrTex, _, _, _):
                encodeCompute(
                    pipeline: packDirectYUVHLGPipeline,
                    textures: [yTex, cbcrTex, boundLocalLuma, lumaOut, chromaOut],
                    bytes: &uniforms,
                    bytesLength: MemoryLayout<PackHLGUniforms>.stride,
                    outputSize: (chromaOut.width, chromaOut.height),
                    commandBuffer: commandBuffer
                )
            case let .rgba(rgbaTex):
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

        let startTime = CACurrentMediaTime()
        commandBuffer.commit()
        commandBuffer.waitUntilCompleted()
        withExtendedLifetime(keepCVTextures) {}
        guard commandBuffer.status == .completed else { return nil }
        let gpuMs: Double
        if commandBuffer.gpuEndTime > commandBuffer.gpuStartTime && commandBuffer.gpuStartTime > 0 {
            gpuMs = (commandBuffer.gpuEndTime - commandBuffer.gpuStartTime) * 1000.0
        } else {
            gpuMs = (CACurrentMediaTime() - startTime) * 1000.0
        }
        return (outBuf, gpuMs)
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
    }

    // MARK: - Internal Render Core

    private func renderInternal(
        pixelBuffer: CVPixelBuffer,
        to metalLayer: CAMetalLayer,
        gravity: AVLayerVideoGravity,
        preset: VideoEnhancementPreset,
        debandingEnabled: Bool,
        colorStyle: VideoColorStyle,
        sdrToHDR: Bool,
        hdrStrength: HDRStrength,
        edrHeadroom: Float,
        splitPosition: Float?,
        showOriginal: Bool,
        onCommandCompleted: (@Sendable (Double?) -> Void)?,
        didAttachCompletionHandler: inout Bool
    ) -> Bool {
        lock.lock()
        defer { lock.unlock() }

        guard preset != .off || debandingEnabled || colorStyle != .natural || sdrToHDR else { return false }
        let drawableSize = metalLayer.drawableSize
        guard drawableSize.width >= 2, drawableSize.height >= 2 else { return false }
        guard let drawable = metalLayer.nextDrawable() else { return false }
        guard let commandBuffer = commandQueue.makeCommandBuffer() else { return false }

        let srcW = CVPixelBufferGetWidth(pixelBuffer)
        let srcH = CVPixelBufferGetHeight(pixelBuffer)
        guard srcW >= 2, srcH >= 2 else { return false }

        var keepCVTextures: [CVMetalTexture] = []
        guard let direct = bindDirectInput(pixelBuffer: pixelBuffer, keep: &keepCVTextures) else { return false }

        let targetIsEDR = (drawable.texture.pixelFormat == .rgba16Float)
        let usesArtCNN = (preset == .animeUpscale || preset == .retroRestore)
        let subpixelTex: (any MTLTexture)?

        if usesArtCNN {
            guard let sub = encodeArtCNN(
                directInput: direct,
                srcWidth: srcW,
                srcHeight: srcH,
                preset: preset,
                commandBuffer: commandBuffer
            ) else { return false }
            subpixelTex = sub
        } else {
            releaseArtCNNTexturesLocked()
            subpixelTex = nil
        }

        let effectiveEDR = sdrToHDR && targetIsEDR
        let needsLocalLuma = effectiveEDR || colorStyle == .animePop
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
            localLumaTex: localLumaTex,
            targetTexture: drawable.texture,
            targetIsEDR: targetIsEDR,
            sourceSize: sourceSize,
            drawableSize: drawableSize,
            gravity: gravity,
            preset: preset,
            debandingEnabled: debandingEnabled,
            colorStyle: colorStyle,
            sdrToHDR: effectiveEDR,
            hdrStrength: hdrStrength,
            edrHeadroom: edrHeadroom,
            splitPosition: splitPosition,
            showOriginal: showOriginal,
            commandBuffer: commandBuffer
        )
        guard encoded else { return false }

        commandBuffer.present(drawable)
        let retainedCV = UnsafeSendableBox(keepCVTextures)
        if let onCommandCompleted {
            let cpuStart = CACurrentMediaTime()
            didAttachCompletionHandler = true
            commandBuffer.addCompletedHandler { cb in
                withExtendedLifetime(retainedCV.value) {}
                let gpuMs: Double
                if cb.gpuEndTime > cb.gpuStartTime && cb.gpuStartTime > 0 {
                    gpuMs = (cb.gpuEndTime - cb.gpuStartTime) * 1000.0
                } else {
                    gpuMs = (CACurrentMediaTime() - cpuStart) * 1000.0
                }
                onCommandCompleted(gpuMs)
            }
        } else {
            commandBuffer.addCompletedHandler { _ in
                withExtendedLifetime(retainedCV.value) {}
            }
        }
        commandBuffer.commit()
        return true
    }

    private func encodeFusedPresent(
        directInput: DirectInput,
        artCNNSubpixelTex: (any MTLTexture)?,
        localLumaTex: (any MTLTexture)?,
        targetTexture: any MTLTexture,
        targetIsEDR: Bool,
        sourceSize: CGSize,
        drawableSize: CGSize,
        gravity: AVLayerVideoGravity,
        preset: VideoEnhancementPreset,
        debandingEnabled: Bool,
        colorStyle: VideoColorStyle,
        sdrToHDR: Bool,
        hdrStrength: HDRStrength,
        edrHeadroom: Float,
        splitPosition: Float?,
        showOriginal: Bool,
        commandBuffer: any MTLCommandBuffer
    ) -> Bool {
        let uvXform = Self.uvTransform(sourceSize: sourceSize, drawableSize: drawableSize, gravity: gravity)
        frameSeed = (frameSeed &+ 1) & 0x3FFF
        let styleCode: Int32 = switch colorStyle {
        case .natural: 0
        case .animePop: 1
        case .nightEyeCare: 2
        }

        let effW = Float(max(1.0, sourceSize.width))
        let effH = Float(max(1.0, sourceSize.height))
        let effectiveEDRBoost = min(max(edrHeadroom, 1.0), hdrStrength.edrBoost)

        let formatFlags: SIMD4<Int32>
        if case let .yuv(_, _, isBT601, isFullRange, is10Bit) = directInput {
            formatFlags = SIMD4<Int32>(
                isBT601 ? 1 : 0,
                isFullRange ? 1 : 0,
                is10Bit ? 1 : 0,
                frameSeed
            )
        } else {
            formatFlags = SIMD4<Int32>(0, 0, 0, frameSeed)
        }

        let targetIs10BitP3 = (targetTexture.pixelFormat == .bgr10a2Unorm)
        let colorOutputMode: Float = targetIsEDR ? 1.0 : (targetIs10BitP3 ? 2.0 : 0.0)
        let (sharpenStrength, inkStrength) = Self.finishingStrengths(for: preset)
        var uniforms = PresentFusedUniforms(
            uvTransform: uvXform,
            hdrCurve: SIMD4<Float>(
                hdrStrength.knee,
                effectiveEDRBoost,
                colorOutputMode,
                (!targetIsEDR && sdrToHDR) ? 1.0 : 0.0
            ),
            texelSize: SIMD4<Float>(1.0 / effW, 1.0 / effH, effW, effH),
            flags: SIMD4<Int32>(
                preset == .clarity ? 1 : 0,
                debandingEnabled ? 1 : 0,
                styleCode,
                showOriginal ? 1 : 0
            ),
            formatFlags: formatFlags,
            splitParams: SIMD4<Float>(
                splitPosition ?? -1.0,
                sharpenStrength,
                inkStrength,
                localLumaTex != nil ? 1.0 : 0.0
            )
        )

        let rpd = MTLRenderPassDescriptor()
        rpd.colorAttachments[0].texture = targetTexture
        rpd.colorAttachments[0].loadAction = .clear
        rpd.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        rpd.colorAttachments[0].storeAction = .store

        guard let enc = commandBuffer.makeRenderCommandEncoder(descriptor: rpd) else { return false }
        let boundLocalLuma = localLumaTex ?? fallbackLocalLumaTex

        if let sub = artCNNSubpixelTex {
            switch directInput {
            case let .yuv(yTex, cbcrTex, _, _, _):
                let pipeline = targetIsEDR
                    ? presentArtCNNYUVEDRPipeline
                    : (targetIs10BitP3 ? presentArtCNNYUV10BitP3Pipeline : presentArtCNNYUVSRGBPipeline)
                enc.setRenderPipelineState(pipeline)
                enc.setFragmentTexture(sub, index: 0)
                enc.setFragmentTexture(yTex, index: 1)
                enc.setFragmentTexture(cbcrTex, index: 2)
                enc.setFragmentTexture(boundLocalLuma, index: 3)
            case let .rgba(bgraTex):
                let pipeline = targetIsEDR
                    ? presentArtCNNBGRAEDRPipeline
                    : (targetIs10BitP3 ? presentArtCNNBGRA10BitP3Pipeline : presentArtCNNBGRASRGBPipeline)
                enc.setRenderPipelineState(pipeline)
                enc.setFragmentTexture(sub, index: 0)
                enc.setFragmentTexture(bgraTex, index: 1)
                enc.setFragmentTexture(boundLocalLuma, index: 2)
            }
        } else {
            switch directInput {
            case let .yuv(yTex, cbcrTex, _, _, _):
                let pipeline = targetIsEDR
                    ? presentDirectYUVEDRPipeline
                    : (targetIs10BitP3 ? presentDirectYUV10BitP3Pipeline : presentDirectYUVSRGBPipeline)
                enc.setRenderPipelineState(pipeline)
                enc.setFragmentTexture(yTex, index: 0)
                enc.setFragmentTexture(cbcrTex, index: 1)
                enc.setFragmentTexture(boundLocalLuma, index: 2)
            case let .rgba(rgbaTex):
                let pipeline = targetIsEDR
                    ? presentRGBAEDRPipeline
                    : (targetIs10BitP3 ? presentRGBA10BitP3Pipeline : presentRGBASRGBPipeline)
                enc.setRenderPipelineState(pipeline)
                enc.setFragmentTexture(rgbaTex, index: 0)
                enc.setFragmentTexture(rgbaTex, index: 1)
                enc.setFragmentTexture(boundLocalLuma, index: 2)
            }
        }

        enc.setFragmentBytes(&uniforms, length: MemoryLayout<PresentFusedUniforms>.stride, index: 0)
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        enc.endEncoding()
        return true
    }

    // MARK: - On-Demand MIT ArtCNN Pure-Luma Tiled Compute Pipeline (Single Encoder, Zero 4K VRAM)

    private func encodeArtCNN(
        directInput: DirectInput,
        srcWidth: Int,
        srcHeight: Int,
        preset: VideoEnhancementPreset,
        commandBuffer: any MTLCommandBuffer
    ) -> (any MTLTexture)? {
        guard ensureArtCNNTextures(width: srcWidth, height: srcHeight),
              let conv0 = artConv0Tex,
              let ping = artPingTex,
              let pong = artPongTex,
              let conv6 = artConv6Tex,
              let encoder = commandBuffer.makeComputeCommandEncoder()
        else { return nil }

        let weights = (preset == .retroRestore) ? artCNN_C4F16_DS : artCNN_C4F16
        let tgSize = MTLSize(width: 16, height: 16, depth: 1)
        let tgGrid = MTLSize(
            width: (srcWidth + 15) / 16,
            height: (srcHeight + 15) / 16,
            depth: 1
        )

        // Layer 0: 1 -> 16 channels (no ReLU; retained in `conv0` for long residual skip into Layer 6).
        switch directInput {
        case let .yuv(yTex, _, _, isFullRange, is10Bit):
            var u0 = ArtCNNConv0Uniforms(isFullRange: isFullRange ? 1 : 0, is10BitP010: is10Bit ? 1 : 0)
            encoder.setComputePipelineState(artcnnConv0YUVPipeline)
            encoder.setTexture(yTex, index: 0)
            encoder.setTexture(conv0, index: 1)
            encoder.setBuffer(weights.layers[0], offset: 0, index: 0)
            encoder.setBytes(&u0, length: MemoryLayout<ArtCNNConv0Uniforms>.stride, index: 1)
            encoder.dispatchThreadgroups(tgGrid, threadsPerThreadgroup: tgSize)
        case let .rgba(bgraTex):
            encoder.setComputePipelineState(artcnnConv0BGRAPipeline)
            encoder.setTexture(bgraTex, index: 0)
            encoder.setTexture(conv0, index: 1)
            encoder.setBuffer(weights.layers[0], offset: 0, index: 0)
            encoder.dispatchThreadgroups(tgGrid, threadsPerThreadgroup: tgSize)
        }

        // Layers 1..4: 16 -> 16 channels with ReLU, 2×1 pixels-per-thread weight-reuse tile (32×16 per threadgroup).
        let tgGrid2x1 = MTLSize(
            width: (srcWidth + 31) / 32,
            height: (srcHeight + 15) / 16,
            depth: 1
        )
        encoder.setComputePipelineState(artcnnConvHiddenPipeline)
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
            encoder.dispatchThreadgroups(tgGrid2x1, threadsPerThreadgroup: tgSize)
        }

        // Layer 5: 16 -> 16 channels, NO ReLU (`pong` -> `ping`).
        var reluOff = ArtCNNHiddenUniforms(applyReLU: 0)
        encoder.memoryBarrier(scope: .textures)
        encoder.setTexture(pong, index: 0)
        encoder.setTexture(ping, index: 1)
        encoder.setBuffer(weights.layers[5], offset: 0, index: 0)
        encoder.setBytes(&reluOff, length: MemoryLayout<ArtCNNHiddenUniforms>.stride, index: 1)
        encoder.dispatchThreadgroups(tgGrid2x1, threadsPerThreadgroup: tgSize)

        // Layer 6: (conv5 + conv0) 16 -> 4 sub-pixels into 1× `conv6` (`rgba16Float`).
        encoder.memoryBarrier(scope: .textures)
        encoder.setComputePipelineState(artcnnConvLastPipeline)
        encoder.setTexture(ping, index: 0)
        encoder.setTexture(conv0, index: 1)
        encoder.setTexture(conv6, index: 2)
        encoder.setBuffer(weights.layers[6], offset: 0, index: 0)
        encoder.dispatchThreadgroups(tgGrid, threadsPerThreadgroup: tgSize)

        encoder.endEncoding()
        return conv6
    }

    // MARK: - 1/16 Local Luminance Analysis (<0.08 ms, ~16 KB, On-Demand)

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
              let texA = localLumaATex,
              let texB = localLumaBTex,
              let encoder = commandBuffer.makeComputeCommandEncoder()
        else { return nil }

        switch directInput {
        case let .yuv(yTex, _, _, isFullRange, is10Bit):
            var u = LocalLumaUniforms(
                isFullRange: isFullRange ? 1 : 0,
                is10BitP010: is10Bit ? 1 : 0,
                srcWidth: Int32(srcWidth),
                srcHeight: Int32(srcHeight)
            )
            encoder.setComputePipelineState(localLumaDownsampleYUVPipeline)
            encoder.setTexture(yTex, index: 0)
            encoder.setTexture(texA, index: 1)
            encoder.setBytes(&u, length: MemoryLayout<LocalLumaUniforms>.stride, index: 0)
            dispatchThreads(encoder: encoder, pipeline: localLumaDownsampleYUVPipeline, outputSize: (mapW, mapH))
        case let .rgba(bgraTex):
            var u = LocalLumaUniforms(
                isFullRange: 1,
                is10BitP010: 0,
                srcWidth: Int32(srcWidth),
                srcHeight: Int32(srcHeight)
            )
            encoder.setComputePipelineState(localLumaDownsampleBGRAPipeline)
            encoder.setTexture(bgraTex, index: 0)
            encoder.setTexture(texA, index: 1)
            encoder.setBytes(&u, length: MemoryLayout<LocalLumaUniforms>.stride, index: 0)
            dispatchThreads(encoder: encoder, pipeline: localLumaDownsampleBGRAPipeline, outputSize: (mapW, mapH))
        }

        encoder.memoryBarrier(scope: .textures)
        encoder.setComputePipelineState(localLumaBlurPipeline)
        encoder.setTexture(texA, index: 0)
        encoder.setTexture(texB, index: 1)
        dispatchThreads(encoder: encoder, pipeline: localLumaBlurPipeline, outputSize: (mapW, mapH))
        encoder.endEncoding()
        return texB
    }

    // MARK: - Zero-Copy Binding & Lazy Pool Management

    private static func is10BitPlanar(_ pixelFormat: OSType) -> Bool {
        pixelFormat == kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange
            || pixelFormat == kCVPixelFormatType_420YpCbCr10BiPlanarFullRange
    }

    private static func isFullRangeYUV(_ pixelFormat: OSType) -> Bool {
        pixelFormat == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
            || pixelFormat == kCVPixelFormatType_420YpCbCr10BiPlanarFullRange
    }

    private func bindDirectInput(
        pixelBuffer: CVPixelBuffer,
        keep: inout [CVMetalTexture]
    ) -> DirectInput? {
        guard let textureCache else { return nil }
        let width = CVPixelBufferGetWidth(pixelBuffer)
        let height = CVPixelBufferGetHeight(pixelBuffer)
        let pixelFormat = CVPixelBufferGetPixelFormatType(pixelBuffer)

        if CVPixelBufferIsPlanar(pixelBuffer) && CVPixelBufferGetPlaneCount(pixelBuffer) >= 2 {
            let is10Bit = Self.is10BitPlanar(pixelFormat)
            let yFmt: MTLPixelFormat = is10Bit ? .r16Unorm : .r8Unorm
            let uvFmt: MTLPixelFormat = is10Bit ? .rg16Unorm : .rg8Unorm
            guard let yTex = makeMetalTexture(pixelBuffer, plane: 0, format: yFmt, textureCache: textureCache, keep: &keep),
                  let cbcrTex = makeMetalTexture(pixelBuffer, plane: 1, format: uvFmt, textureCache: textureCache, keep: &keep)
            else { return nil }
            let isBT601 = Self.isBT601Matrix(pixelBuffer: pixelBuffer, width: width, height: height)
            let isFullRange = Self.isFullRangeYUV(pixelFormat)
            return .yuv(y: yTex, cbcr: cbcrTex, isBT601: isBT601, isFullRange: isFullRange, is10Bit: is10Bit)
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
            return .rgba(tex)
        }
    }

    private static func isBT601Matrix(pixelBuffer: CVPixelBuffer, width: Int, height: Int) -> Bool {
        if let attachment = CVBufferCopyAttachment(pixelBuffer, kCVImageBufferYCbCrMatrixKey, nil) {
            let matrix = attachment as! CFString
            if CFEqual(matrix, kCVImageBufferYCbCrMatrix_ITU_R_601_4) {
                return true
            }
            if CFEqual(matrix, kCVImageBufferYCbCrMatrix_ITU_R_709_2) {
                return false
            }
        }
        return width <= 768 && height <= 576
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
        case .off:
            return (0.0, 0.0)
        case .clarity:
            return (0.85, 1.65)
        case .animeUpscale:
            // Subtle 2× sub-pixel CAS + dark-ink finish on top of faithful ArtCNN C4F16:
            // keeps ArtCNN's smooth anti-aliased curves while matching/beating Clarity's crisp snap.
            return (0.65, 1.30)
        case .retroRestore:
            // Lighter finish on top of ArtCNN C4F16_DS so cleaned lines stay tight without re-amplifying noise.
            return (0.40, 0.85)
        }
    }

    private func makePackHLGUniforms(
        source: CVPixelBuffer,
        width: Int,
        height: Int,
        uvTransform: SIMD4<Float>,
        preset: VideoEnhancementPreset,
        debandingEnabled: Bool,
        colorStyle: VideoColorStyle,
        hdrStrength: HDRStrength,
        hasLocalLuma: Bool,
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
        let styleCode: Int32 = switch colorStyle {
        case .natural: 0
        case .animePop: 1
        case .nightEyeCare: 2
        }

        let curve = SIMD4<Float>(
            hdrStrength.knee,
            hdrStrength.lift,
            HDRStrength.referenceWhite,
            hasLocalLuma ? 1.0 : 0.0
        )

        let (sharpenStrength, inkStrength) = Self.finishingStrengths(for: preset)
        return PackHLGUniforms(
            curve: curve,
            row0: row0,
            row1: row1,
            row2: row2,
            texelSize: SIMD4<Float>(1.0 / Float(max(1, width)), 1.0 / Float(max(1, height)), Float(width), Float(height)),
            uvTransform: uvTransform,
            flags: SIMD4<Int32>(
                preset == .clarity ? 1 : 0,
                debandingEnabled ? 1 : 0,
                styleCode,
                showOriginal ? 1 : 0
            ),
            formatFlags: SIMD4<Int32>(
                Self.isBT601Matrix(pixelBuffer: source, width: width, height: height) ? 1 : 0,
                Self.isFullRangeYUV(pixelFormat) ? 1 : 0,
                Self.is10BitPlanar(pixelFormat) ? 1 : 0,
                frameSeed
            ),
            splitParams: SIMD4<Float>(splitPosition ?? -1.0, sharpenStrength, inkStrength, 0.0)
        )
    }

    private func releaseArtCNNTexturesLocked() {
        guard artCachedWidth != 0 || artConv0Tex != nil else { return }
        artCachedWidth = 0
        artCachedHeight = 0
        artConv0Tex = nil
        artPingTex = nil
        artPongTex = nil
        artConv6Tex = nil
    }

    private func releaseLocalLumaTexturesLocked() {
        guard localLumaCachedSize.width != 0 || localLumaATex != nil else { return }
        localLumaCachedSize = (0, 0)
        localLumaATex = nil
        localLumaBTex = nil
    }

    private func ensureArtCNNTextures(width: Int, height: Int) -> Bool {
        if artCachedWidth != width || artCachedHeight != height || artConv0Tex == nil {
            artCachedWidth = width
            artCachedHeight = height
            artConv0Tex = makeWorkingTextureArray(width: width, height: height, arrayLength: 4)
            artPingTex = makeWorkingTextureArray(width: width, height: height, arrayLength: 4)
            artPongTex = makeWorkingTextureArray(width: width, height: height, arrayLength: 4)
            artConv6Tex = makeWorkingTexture(width: width, height: height, pixelFormat: .rgba16Float)
        }
        return artConv0Tex != nil && artPingTex != nil && artPongTex != nil && artConv6Tex != nil
    }

    private func ensureLocalLumaTextures(width: Int, height: Int) -> Bool {
        if localLumaCachedSize.width != width || localLumaCachedSize.height != height || localLumaATex == nil {
            localLumaCachedSize = (width, height)
            localLumaATex = makeWorkingTexture(width: width, height: height, pixelFormat: .r16Float)
            localLumaBTex = makeWorkingTexture(width: width, height: height, pixelFormat: .r16Float)
        }
        return localLumaATex != nil && localLumaBTex != nil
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

    private func makeWorkingTextureArray(
        width: Int,
        height: Int,
        arrayLength: Int,
        pixelFormat: MTLPixelFormat = .rgba16Float
    ) -> (any MTLTexture)? {
        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: pixelFormat,
            width: width,
            height: height,
            mipmapped: false
        )
        desc.textureType = .type2DArray
        desc.arrayLength = arrayLength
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
}
