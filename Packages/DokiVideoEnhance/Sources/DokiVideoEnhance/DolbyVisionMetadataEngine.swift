import CoreMedia
import CoreVideo
import Foundation
#if canImport(VideoToolbox)
import VideoToolbox
#endif

/// Describes the detected dynamic range & color specification of a video stream or pixel buffer.
public enum VideoDynamicRangeFormat: Equatable, Hashable, Sendable {
    case sdr8Bit
    case sdr10Bit
    case hdr10
    case hlg
    case dolbyVision(profile: Int?)

    public var isHDR: Bool {
        switch self {
        case .sdr8Bit, .sdr10Bit: false
        case .hdr10, .hlg, .dolbyVision: true
        }
    }

    public var badgeTitle: String {
        switch self {
        case .sdr8Bit: "SDR 8-bit"
        case .sdr10Bit: "SDR 10-bit"
        case .hdr10: "HDR10"
        case .hlg: "HLG HDR"
        case .dolbyVision(let profile):
            if let profile {
                "Dolby Vision P\(profile)"
            } else {
                "Dolby Vision"
            }
        }
    }

    public var compactBadge: String? {
        switch self {
        case .sdr8Bit: nil
        case .sdr10Bit: "10-bit"
        case .hdr10: "HDR10"
        case .hlg: "HLG"
        case .dolbyVision: "Dolby Vision"
        }
    }
}

/// Inspects `CMFormatDescription` and `CVPixelBuffer` attachments for accurate HDR / Dolby Vision detection.
public enum HDRFormatInspector {
    public static func inspect(formatDescription: CMFormatDescription) -> VideoDynamicRangeFormat {
        let subType = CMFormatDescriptionGetMediaSubType(formatDescription)
        if subType == kCMVideoCodecType_DolbyVisionHEVC
            || subType == FourCharCode(0x64766865) // 'dvhe'
            || subType == FourCharCode(0x64766131) // 'dva1'
            || subType == FourCharCode(0x64766176) // 'dvav'
        {
            return .dolbyVision(profile: parseDolbyVisionProfile(from: formatDescription))
        }

        // Check `dvvC` / `dvcC` / `dvwC` sample description extension boxes for Profile 8.1/8.4 streams
        // packaged under standard `hvc1`/`hev1` fourCC.
        if let profile = parseDolbyVisionProfile(from: formatDescription) {
            return .dolbyVision(profile: profile)
        }

        if let transfer = CMFormatDescriptionGetExtension(
            formatDescription,
            extensionKey: kCMFormatDescriptionExtension_TransferFunction
        ) as? String {
            if transfer == (kCMFormatDescriptionTransferFunction_SMPTE_ST_2084_PQ as String) {
                return .hdr10
            }
            if transfer == (kCMFormatDescriptionTransferFunction_ITU_R_2100_HLG as String) {
                return .hlg
            }
        }

        if let bits = CMFormatDescriptionGetExtension(
            formatDescription,
            extensionKey: kCMFormatDescriptionExtension_BitsPerComponent
        ) as? NSNumber, bits.intValue >= 10 {
            return .sdr10Bit
        }
        return .sdr8Bit
    }

    public static func inspect(pixelBuffer: CVPixelBuffer) -> VideoDynamicRangeFormat {
        if let attachment = CVBufferCopyAttachment(pixelBuffer, kCVImageBufferTransferFunctionKey, nil) {
            let tf = attachment as! CFString
            if CFEqual(tf, kCVImageBufferTransferFunction_SMPTE_ST_2084_PQ) {
                return .hdr10
            }
            if CFEqual(tf, kCVImageBufferTransferFunction_ITU_R_2100_HLG) {
                return .hlg
            }
        }
        let fmt = CVPixelBufferGetPixelFormatType(pixelBuffer)
        let is10Bit = fmt == kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange
            || fmt == kCVPixelFormatType_420YpCbCr10BiPlanarFullRange
            || fmt == kCVPixelFormatType_422YpCbCr10BiPlanarVideoRange
            || fmt == kCVPixelFormatType_444YpCbCr10BiPlanarVideoRange
        return is10Bit ? .sdr10Bit : .sdr8Bit
    }

    /// Parses the 7-bit `dv_profile` from ISO/IEC 14496-15 `dvcC` / `dvvC` / `dvwC` boxes inside `SampleDescriptionExtensionAtoms`.
    private static func parseDolbyVisionProfile(from formatDescription: CMFormatDescription) -> Int? {
        guard let atoms = CMFormatDescriptionGetExtension(
            formatDescription,
            extensionKey: kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms
        ) as? [String: Any] else {
            return nil
        }
        for key in ["dvvC", "dvcC", "dvwC"] {
            if let data = atoms[key] as? Data, data.count >= 4 {
                // Byte 0: dv_version_major, Byte 1: dv_version_minor
                // Byte 2: [dv_profile (7 bits)][dv_level_msb (1 bit)]
                let profile = Int((data[2] >> 1) & 0x7F)
                return profile > 0 ? profile : nil
            }
        }
        return nil
    }
}

/// Generates and attaches real-time per-frame Dolby Vision Profile 8.4 dynamic metadata
/// onto 10-bit BT.2020 HLG `CVPixelBuffer` (`IOSurface`) via Apple's public
/// `VTHDRPerFrameMetadataGenerationSession` API (macOS 15+, iOS 18+, tvOS 18+).
public final class DolbyVisionMetadataEngine: @unchecked Sendable {
    public static var isAvailable: Bool {
        #if canImport(VideoToolbox) && !targetEnvironment(simulator)
        if #available(macOS 15.0, iOS 18.0, tvOS 18.0, *) {
            return true
        }
        #endif
        return false
    }

    private let lock = NSLock()
    #if canImport(VideoToolbox) && !targetEnvironment(simulator)
    private var sessionStorage: VTHDRPerFrameMetadataGenerationSession?
    #endif
    private var configuredFPS: Float = 0
    private var failed: Bool = false
    public private(set) var lastAttachSucceeded: Bool = false

    public init() {}

    /// Analyzes the 10-bit HLG `CVPixelBuffer` and attaches Dolby Vision per-frame dynamic metadata
    /// directly onto the pixel buffer and its backing `IOSurface`.
    @discardableResult
    public func attachDolbyVisionMetadata(
        to pixelBuffer: CVPixelBuffer,
        framesPerSecond: Float,
        sceneChange: Bool
    ) -> Bool {
        #if canImport(VideoToolbox) && !targetEnvironment(simulator)
        guard #available(macOS 15.0, iOS 18.0, tvOS 18.0, *) else { return false }
        let safeFPS = max(12.0, min(120.0, framesPerSecond.isFinite ? framesPerSecond : 24.0))

        lock.lock()
        defer { lock.unlock() }

        if failed {
            lastAttachSucceeded = false
            return false
        }

        if sessionStorage == nil || abs(configuredFPS - safeFPS) > 1.5 {
            do {
                sessionStorage = try VTHDRPerFrameMetadataGenerationSession(
                    framesPerSecond: safeFPS,
                    hdrFormats: [.dolbyVision]
                )
                configuredFPS = safeFPS
            } catch {
                failed = true
                sessionStorage = nil
                lastAttachSucceeded = false
                return false
            }
        }

        guard let session = sessionStorage else {
            lastAttachSucceeded = false
            return false
        }
        do {
            try session.attachMetadata(to: pixelBuffer, sceneChange: sceneChange)
            lastAttachSucceeded = true
            return true
        } catch {
            lastAttachSucceeded = false
            return false
        }
        #else
        return false
        #endif
    }

    public func reset() {
        lock.lock()
        defer { lock.unlock() }
        #if canImport(VideoToolbox) && !targetEnvironment(simulator)
        sessionStorage = nil
        #endif
        configuredFPS = 0
        failed = false
        lastAttachSucceeded = false
    }
}
