import CoreMedia
import CoreVideo
import Foundation
import Metal
#if canImport(VideoToolbox)
import VideoToolbox
#endif

/// Native Apple Silicon VideoToolbox low-latency ML super-resolution engine
/// (`VTLowLatencySuperResolutionScaler`, OS 26+ real devices across macOS/iOS/tvOS).
/// Encodes directly into the active `MTLCommandBuffer` for zero-copy GPU chaining.
/// Falls back cleanly to `nil` on Simulator, unsupported dimensions, or during async warmup
/// so `MetalVideoEnhancer` transparently uses `MetalFXSpatialEngine` or ArtCNN.
public final class AppleLowLatencySREngine: @unchecked Sendable {
    public static var isSupportedOnCurrentDevice: Bool {
        #if !targetEnvironment(simulator) && canImport(VideoToolbox)
        if #available(macOS 26.0, iOS 26.0, tvOS 26.0, *) {
            return VTLowLatencySuperResolutionScalerConfiguration.isSupported
        }
        #endif
        return false
    }

    #if !targetEnvironment(simulator) && canImport(VideoToolbox)
    private let lock = NSLock()
    private var processorStorage: AnyObject?
    private var configuredWidth: Int = 0
    private var configuredHeight: Int = 0
    private var configuredScale: Float = 0
    private var outputPool: CVPixelBufferPool?
    private var sessionReady: Bool = false
    private var sessionWarming: Bool = false
    private var failedForCurrentDimensions: Bool = false
    #endif

    public init() {}

    public var activeScaleFactor: Float {
        #if !targetEnvironment(simulator) && canImport(VideoToolbox)
        lock.lock()
        defer { lock.unlock() }
        return sessionReady ? configuredScale : 0
        #else
        return 0
        #endif
    }

    /// Encodes `VTLowLatencySuperResolutionScaler` directly into an existing `MTLCommandBuffer`.
    /// Returns `nil` while warming up or when the source dimensions/device aren't supported,
    /// allowing immediate zero-glitch fallback to `MetalFXSpatialEngine` or ArtCNN.
    public func encodeUpscaleIfReady(
        pixelBuffer: CVPixelBuffer,
        commandBuffer: any MTLCommandBuffer,
        targetScale: Float = 2.0
    ) -> CVPixelBuffer? {
        #if !targetEnvironment(simulator) && canImport(VideoToolbox)
        guard #available(macOS 26.0, iOS 26.0, tvOS 26.0, *) else { return nil }
        guard VTLowLatencySuperResolutionScalerConfiguration.isSupported else { return nil }

        let width = CVPixelBufferGetWidth(pixelBuffer)
        let height = CVPixelBufferGetHeight(pixelBuffer)
        guard width > 0, height > 0 else { return nil }

        lock.lock()
        let needsReconfigure = (configuredWidth != width || configuredHeight != height)
        if needsReconfigure {
            configuredWidth = width
            configuredHeight = height
            configuredScale = 0
            sessionReady = false
            failedForCurrentDimensions = false
            outputPool = nil
            if let old = processorStorage as? VTFrameProcessor {
                old.endSession()
            }
            processorStorage = nil
        }

        if failedForCurrentDimensions {
            lock.unlock()
            return nil
        }

        if !sessionReady {
            if !sessionWarming {
                sessionWarming = true
                lock.unlock()
                warmUpSessionAsync(width: width, height: height, requestedScale: targetScale)
            } else {
                lock.unlock()
            }
            return nil
        }

        guard let processor = processorStorage as? VTFrameProcessor,
              let pool = outputPool else {
            lock.unlock()
            return nil
        }
        lock.unlock()

        var outBuffer: CVPixelBuffer?
        let status = CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &outBuffer)
        guard status == kCVReturnSuccess, let destinationBuffer = outBuffer else { return nil }

        let pts = CMTime.zero
        guard let sourceFrame = VTFrameProcessorFrame(buffer: pixelBuffer, presentationTimeStamp: pts),
              let destFrame = VTFrameProcessorFrame(buffer: destinationBuffer, presentationTimeStamp: pts)
        else {
            return nil
        }

        let params = VTLowLatencySuperResolutionScalerParameters(
            sourceFrame: sourceFrame,
            destinationFrame: destFrame
        )
        processor.process(with: commandBuffer, parameters: params)
        return destinationBuffer
        #else
        return nil
        #endif
    }

    public func invalidate() {
        #if !targetEnvironment(simulator) && canImport(VideoToolbox)
        lock.lock()
        defer { lock.unlock() }
        if #available(macOS 26.0, iOS 26.0, tvOS 26.0, *),
           let processor = processorStorage as? VTFrameProcessor {
            processor.endSession()
        }
        processorStorage = nil
        outputPool = nil
        configuredWidth = 0
        configuredHeight = 0
        configuredScale = 0
        sessionReady = false
        sessionWarming = false
        failedForCurrentDimensions = false
        #endif
    }

    #if !targetEnvironment(simulator) && canImport(VideoToolbox)
    @available(macOS 26.0, iOS 26.0, tvOS 26.0, *)
    private func warmUpSessionAsync(width: Int, height: Int, requestedScale: Float) {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            let supported = VTLowLatencySuperResolutionScalerConfiguration.supportedScaleFactors(
                frameWidth: width,
                frameHeight: height
            )
            // Respect OS 27+ pixel count & dimension ceilings when available.
            let eligible = supported.filter { scale in
                if #available(macOS 27.0, iOS 27.0, tvOS 27.0, *) {
                    if let maxDim = VTLowLatencySuperResolutionScalerConfiguration.maximumDimension(forSpatialScaleFactor: scale),
                       maxDim > 0 && max(width, height) > maxDim { return false }
                    if let maxPixels = VTLowLatencySuperResolutionScalerConfiguration.maximumPixelCount(forSpatialScaleFactor: scale),
                       maxPixels > 0 && (width * height) > maxPixels { return false }
                }
                return scale > 1.0
            }
            let chosen = eligible.filter { $0 <= requestedScale }.max() ?? eligible.min()
            guard let scale = chosen, scale > 1.0 else {
                self.lock.lock()
                if self.configuredWidth == width && self.configuredHeight == height {
                    self.failedForCurrentDimensions = true
                    self.sessionWarming = false
                }
                self.lock.unlock()
                return
            }

            let config = VTLowLatencySuperResolutionScalerConfiguration(
                frameWidth: width,
                frameHeight: height,
                scaleFactor: scale
            )
            let processor = VTFrameProcessor()
            do {
                try processor.startSession(configuration: config)
            } catch {
                self.lock.lock()
                if self.configuredWidth == width && self.configuredHeight == height {
                    self.failedForCurrentDimensions = true
                    self.sessionWarming = false
                }
                self.lock.unlock()
                return
            }

            let outW = Int((Float(width) * scale).rounded())
            let outH = Int((Float(height) * scale).rounded())
            var attrs = config.destinationPixelBufferAttributes
            attrs[kCVPixelBufferWidthKey as String] = outW
            attrs[kCVPixelBufferHeightKey as String] = outH
            attrs[kCVPixelBufferMetalCompatibilityKey as String] = true

            var pool: CVPixelBufferPool?
            let poolStatus = CVPixelBufferPoolCreate(
                kCFAllocatorDefault,
                nil,
                attrs as CFDictionary,
                &pool
            )

            self.lock.lock()
            defer { self.lock.unlock() }
            guard self.configuredWidth == width && self.configuredHeight == height else {
                processor.endSession()
                return
            }
            self.sessionWarming = false
            if poolStatus == kCVReturnSuccess, let pool {
                self.processorStorage = processor
                self.outputPool = pool
                self.configuredScale = scale
                self.sessionReady = true
            } else {
                processor.endSession()
                self.failedForCurrentDimensions = true
            }
        }
    }
    #endif
}
