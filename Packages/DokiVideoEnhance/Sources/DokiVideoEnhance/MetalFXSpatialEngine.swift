import Foundation
import Metal
#if canImport(MetalFX)
import MetalFX
#endif

/// Native Apple `MTLFXSpatialScaler` edge-directed upscaling engine.
/// Available on macOS 13+, iOS 16+, and tvOS 27.2+.
/// Ideal for 3D CG anime, realistic anime movies, and fallback when `VTLowLatencySuperResolutionScaler`
/// does not support the current source dimensions or Simulator runtime.
public final class MetalFXSpatialEngine: @unchecked Sendable {
    public static func isSupported(on device: any MTLDevice) -> Bool {
        #if canImport(MetalFX)
        if #available(macOS 13.0, iOS 16.0, tvOS 27.2, *) {
            return MTLFXSpatialScalerDescriptor.supportsDevice(device)
        }
        #endif
        return false
    }

    private let device: any MTLDevice
    private let lock = NSLock()
    private var scalerStorage: AnyObject?
    private var inputTex: (any MTLTexture)?
    private var outputTex: (any MTLTexture)?
    private var cachedInputSize: (Int, Int) = (0, 0)
    private var cachedOutputSize: (Int, Int) = (0, 0)

    public init(device: any MTLDevice) {
        self.device = device
    }

    /// Returns a private `rgba16Float` input texture ready to receive the converted source frame
    /// and a private `rgba16Float` output texture sized to `outputSize`, then encodes MetalFX spatial scaling.
    public func prepareInputTexture(
        inputWidth: Int,
        inputHeight: Int,
        outputWidth: Int,
        outputHeight: Int
    ) -> (input: any MTLTexture, output: any MTLTexture)? {
        #if canImport(MetalFX)
        guard #available(macOS 13.0, iOS 16.0, tvOS 27.2, *) else { return nil }
        guard MTLFXSpatialScalerDescriptor.supportsDevice(device) else { return nil }
        guard inputWidth >= 16, inputHeight >= 16,
              outputWidth >= inputWidth, outputHeight >= inputHeight,
              outputWidth <= 3840, outputHeight <= 2160
        else { return nil }

        lock.lock()
        defer { lock.unlock() }

        if cachedInputSize != (inputWidth, inputHeight)
            || cachedOutputSize != (outputWidth, outputHeight)
            || scalerStorage == nil
            || inputTex == nil
            || outputTex == nil {
            let desc = MTLFXSpatialScalerDescriptor()
            desc.inputWidth = inputWidth
            desc.inputHeight = inputHeight
            desc.outputWidth = outputWidth
            desc.outputHeight = outputHeight
            desc.colorTextureFormat = .rgba16Float
            desc.outputTextureFormat = .rgba16Float
            desc.colorProcessingMode = .perceptual
            guard let scaler = desc.makeSpatialScaler(device: device) else {
                releaseLocked()
                return nil
            }

            let inDesc = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: .rgba16Float,
                width: inputWidth,
                height: inputHeight,
                mipmapped: false
            )
            inDesc.usage = scaler.colorTextureUsage.union([.shaderWrite, .shaderRead])
            inDesc.storageMode = .private

            let outDesc = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: .rgba16Float,
                width: outputWidth,
                height: outputHeight,
                mipmapped: false
            )
            outDesc.usage = scaler.outputTextureUsage.union([.shaderRead])
            outDesc.storageMode = .private

            guard let inT = device.makeTexture(descriptor: inDesc),
                  let outT = device.makeTexture(descriptor: outDesc)
            else {
                releaseLocked()
                return nil
            }
            scaler.colorTexture = inT
            scaler.outputTexture = outT
            scaler.inputContentWidth = inputWidth
            scaler.inputContentHeight = inputHeight
            scalerStorage = scaler
            inputTex = inT
            outputTex = outT
            cachedInputSize = (inputWidth, inputHeight)
            cachedOutputSize = (outputWidth, outputHeight)
        }

        guard let inputTex, let outputTex else { return nil }
        return (inputTex, outputTex)
        #else
        return nil
        #endif
    }

    public func encode(commandBuffer: any MTLCommandBuffer) -> (any MTLTexture)? {
        #if canImport(MetalFX)
        guard #available(macOS 13.0, iOS 16.0, tvOS 27.2, *) else { return nil }
        lock.lock()
        defer { lock.unlock() }
        guard let scaler = scalerStorage as? any MTLFXSpatialScaler,
              let outputTex
        else { return nil }
        scaler.encode(commandBuffer: commandBuffer)
        return outputTex
        #else
        return nil
        #endif
    }

    public func releasePools() {
        lock.lock()
        defer { lock.unlock() }
        releaseLocked()
    }

    private func releaseLocked() {
        scalerStorage = nil
        inputTex = nil
        outputTex = nil
        cachedInputSize = (0, 0)
        cachedOutputSize = (0, 0)
    }
}
