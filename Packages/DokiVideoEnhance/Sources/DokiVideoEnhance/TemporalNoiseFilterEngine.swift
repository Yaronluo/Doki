import CoreMedia
import CoreVideo
import Foundation
import Metal
#if canImport(VideoToolbox)
import VideoToolbox
#endif

/// Hardware temporal noise filter powered by Apple OS 26+ `VTTemporalNoiseFilterConfiguration`.
/// Available on macOS 26+ and iOS 26+ real hardware (clean no-op fallback on tvOS/Simulator).
/// Uses adjacent frame history to clean compressed streaming mosquito noise & blockiness
/// in `.retroRestore` without blurring crisp anime line art.
public final class TemporalNoiseFilterEngine: @unchecked Sendable {
    public static var isSupportedOnCurrentDevice: Bool {
        #if !targetEnvironment(simulator) && (os(macOS) || os(iOS)) && canImport(VideoToolbox)
        if #available(macOS 26.0, iOS 26.0, *) {
            return VTTemporalNoiseFilterConfiguration.isSupported
        }
        #endif
        return false
    }

    #if !targetEnvironment(simulator) && (os(macOS) || os(iOS)) && canImport(VideoToolbox)
    private let lock = NSLock()
    private var processorStorage: AnyObject?
    private var outputPool: CVPixelBufferPool?
    private var configuredWidth: Int = 0
    private var configuredHeight: Int = 0
    private var previousFrameCountNeeded: Int = 0
    private var frameHistory: [CVPixelBuffer] = []
    private var sessionReady: Bool = false
    private var sessionWarming: Bool = false
    private var failedForDimensions: Bool = false
    private var pendingDiscontinuity: Bool = true
    #endif

    public init() {}

    public var isActiveForCurrentDimensions: Bool {
        #if !targetEnvironment(simulator) && (os(macOS) || os(iOS)) && canImport(VideoToolbox)
        lock.lock()
        defer { lock.unlock() }
        return sessionReady && !failedForDimensions
        #else
        return false
        #endif
    }

    public func markDiscontinuity() {
        #if !targetEnvironment(simulator) && (os(macOS) || os(iOS)) && canImport(VideoToolbox)
        lock.lock()
        pendingDiscontinuity = true
        frameHistory.removeAll(keepingCapacity: true)
        lock.unlock()
        #endif
    }

    /// Runs hardware temporal denoising on `pixelBuffer` into `commandBuffer`.
    /// Returns the denoised `CVPixelBuffer`, or `nil` while warming up / unsupported so callers
    /// seamlessly feed the original `pixelBuffer` to downstream ArtCNN_DS.
    public func encodeDenoiseIfReady(
        pixelBuffer: CVPixelBuffer,
        commandBuffer: any MTLCommandBuffer,
        strength: Float = 0.45,
        sceneChange: Bool = false
    ) -> CVPixelBuffer? {
        #if !targetEnvironment(simulator) && (os(macOS) || os(iOS)) && canImport(VideoToolbox)
        guard #available(macOS 26.0, iOS 26.0, *) else { return nil }
        guard VTTemporalNoiseFilterConfiguration.isSupported else { return nil }

        let width = CVPixelBufferGetWidth(pixelBuffer)
        let height = CVPixelBufferGetHeight(pixelBuffer)
        guard width >= 64, height >= 64 else { return nil }

        lock.lock()
        if configuredWidth != width || configuredHeight != height {
            configuredWidth = width
            configuredHeight = height
            sessionReady = false
            failedForDimensions = false
            outputPool = nil
            frameHistory.removeAll(keepingCapacity: false)
            pendingDiscontinuity = true
            if let old = processorStorage as? VTFrameProcessor {
                old.endSession()
            }
            processorStorage = nil
        }

        if failedForDimensions {
            lock.unlock()
            return nil
        }

        if !sessionReady {
            if !sessionWarming {
                sessionWarming = true
                lock.unlock()
                warmUpAsync(width: width, height: height, pixelFormat: CVPixelBufferGetPixelFormatType(pixelBuffer))
            } else {
                lock.unlock()
            }
            return nil
        }

        guard let processor = processorStorage as? VTFrameProcessor,
              let pool = outputPool
        else {
            lock.unlock()
            return nil
        }

        let discontinuity = pendingDiscontinuity || sceneChange
        if discontinuity {
            frameHistory.removeAll(keepingCapacity: true)
            pendingDiscontinuity = false
        }
        let prevBuffers = Array(frameHistory.suffix(max(0, previousFrameCountNeeded)))
        frameHistory.append(pixelBuffer)
        let cap = max(1, previousFrameCountNeeded + 1)
        if frameHistory.count > cap {
            frameHistory.removeFirst(frameHistory.count - cap)
        }
        lock.unlock()

        var outBuf: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &outBuf) == kCVReturnSuccess,
              let destBuffer = outBuf
        else { return nil }

        let pts = CMTime.zero
        guard let srcFrame = VTFrameProcessorFrame(buffer: pixelBuffer, presentationTimeStamp: pts),
              let dstFrame = VTFrameProcessorFrame(buffer: destBuffer, presentationTimeStamp: pts)
        else { return nil }

        let prevFrames = prevBuffers.compactMap { VTFrameProcessorFrame(buffer: $0, presentationTimeStamp: pts) }
        guard let params = VTTemporalNoiseFilterParameters(
            sourceFrame: srcFrame,
            nextFrames: [],
            previousFrames: prevFrames,
            destinationFrame: dstFrame,
            filterStrength: min(max(strength, 0.05), 0.90),
            hasDiscontinuity: discontinuity || prevFrames.isEmpty
        ) else {
            return nil
        }

        processor.process(with: commandBuffer, parameters: params)
        return destBuffer
        #else
        return nil
        #endif
    }

    public func invalidate() {
        #if !targetEnvironment(simulator) && (os(macOS) || os(iOS)) && canImport(VideoToolbox)
        lock.lock()
        defer { lock.unlock() }
        if #available(macOS 26.0, iOS 26.0, *),
           let processor = processorStorage as? VTFrameProcessor {
            processor.endSession()
        }
        processorStorage = nil
        outputPool = nil
        frameHistory.removeAll(keepingCapacity: false)
        configuredWidth = 0
        configuredHeight = 0
        previousFrameCountNeeded = 0
        sessionReady = false
        sessionWarming = false
        failedForDimensions = false
        pendingDiscontinuity = true
        #endif
    }

    #if !targetEnvironment(simulator) && (os(macOS) || os(iOS)) && canImport(VideoToolbox)
    @available(macOS 26.0, iOS 26.0, *)
    private func warmUpAsync(width: Int, height: Int, pixelFormat: OSType) {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            let supportedFormats = VTTemporalNoiseFilterConfiguration.supportedSourcePixelFormats
            let resolvedFormat = supportedFormats.contains(pixelFormat) ? pixelFormat : (supportedFormats.first ?? kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange)
            guard let config = VTTemporalNoiseFilterConfiguration(
                frameWidth: width,
                frameHeight: height,
                sourcePixelFormat: resolvedFormat
            ) else {
                self.lock.lock()
                if self.configuredWidth == width && self.configuredHeight == height {
                    self.failedForDimensions = true
                    self.sessionWarming = false
                }
                self.lock.unlock()
                return
            }

            let processor = VTFrameProcessor()
            do {
                try processor.startSession(configuration: config)
            } catch {
                self.lock.lock()
                if self.configuredWidth == width && self.configuredHeight == height {
                    self.failedForDimensions = true
                    self.sessionWarming = false
                }
                self.lock.unlock()
                return
            }

            var attrs = config.destinationPixelBufferAttributes
            attrs[kCVPixelBufferWidthKey as String] = width
            attrs[kCVPixelBufferHeightKey as String] = height
            attrs[kCVPixelBufferMetalCompatibilityKey as String] = true

            var pool: CVPixelBufferPool?
            let status = CVPixelBufferPoolCreate(kCFAllocatorDefault, nil, attrs as CFDictionary, &pool)

            self.lock.lock()
            defer { self.lock.unlock() }
            guard self.configuredWidth == width && self.configuredHeight == height else {
                processor.endSession()
                return
            }
            self.sessionWarming = false
            if status == kCVReturnSuccess, let pool {
                self.processorStorage = processor
                self.outputPool = pool
                self.previousFrameCountNeeded = config.previousFrameCount ?? 1
                self.sessionReady = true
            } else {
                processor.endSession()
                self.failedForDimensions = true
            }
        }
    }
    #endif
}
