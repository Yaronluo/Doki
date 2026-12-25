import Foundation
import CoreGraphics

/// Evaluates rendered title-logo luminance and APCA-inspired contrast against
/// typical dark hero backdrops so dark transparent logos stay legible without
/// heavy permanent boxes (#26).
public enum TitleLogoContrastAnalyzer {
    public struct Evaluation: Sendable, Equatable {
        /// Estimated perceived luminance in `[0, 1]` using OKLab L^3 approximation.
        public let relativeLuminance: Double
        /// Approximate APCA-style contrast magnitude against dark hero scrim (~L 0.10).
        public let darkBackdropContrast: Double
        /// Approximate APCA-style contrast magnitude against light backdrop (~L 0.78).
        public let lightBackdropContrast: Double

        public var needsSoftLightBackingOnDark: Bool {
            relativeLuminance < 0.24 || darkBackdropContrast < 38
        }

        public var needsSoftDarkBackingOnLight: Bool {
            relativeLuminance > 0.74 || lightBackdropContrast < 38
        }
    }

    private final class EvaluationBox {
        let evaluation: Evaluation
        init(_ evaluation: Evaluation) { self.evaluation = evaluation }
    }

    private final class EvaluationCache: @unchecked Sendable {
        private let lock = NSLock()
        private let map = NSMapTable<AnyObject, EvaluationBox>.weakToStrongObjects()

        func get(_ key: AnyObject) -> Evaluation? {
            lock.withLock { map.object(forKey: key)?.evaluation }
        }

        func set(_ evaluation: Evaluation, for key: AnyObject) {
            lock.withLock { map.setObject(EvaluationBox(evaluation), forKey: key) }
        }
    }

    private static let cache = EvaluationCache()

    public static func evaluate(_ image: PlatformImage) -> Evaluation {
        if let cached = cache.get(image) {
            return cached
        }
        guard let cgImage = image.dokiCGImage else {
            return Evaluation(relativeLuminance: 0.9, darkBackdropContrast: 75, lightBackdropContrast: 45)
        }
        if let cached = cache.get(cgImage) {
            cache.set(cached, for: image)
            return cached
        }
        let sampleSize = 24
        let width = sampleSize
        let height = sampleSize
        var buffer = [UInt8](repeating: 0, count: width * height * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: &buffer,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return Evaluation(relativeLuminance: 0.9, darkBackdropContrast: 75, lightBackdropContrast: 45)
        }
        ctx.interpolationQuality = .low
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))

        var weightedLuminance = 0.0
        var alphaWeight = 0.0
        for index in stride(from: 0, to: buffer.count, by: 4) {
            let alpha = Double(buffer[index + 3]) / 255.0
            guard alpha > 0.08 else { continue }
            // Un-premultiply before sRGB -> linear luminance + OKLab L estimate.
            let r = min(1, Double(buffer[index]) / 255.0 / alpha)
            let g = min(1, Double(buffer[index + 1]) / 255.0 / alpha)
            let b = min(1, Double(buffer[index + 2]) / 255.0 / alpha)
            let lr = linearize(r), lg = linearize(g), lb = linearize(b)
            let y = 0.2126729 * lr + 0.7151522 * lg + 0.0721750 * lb
            let l = cbrt(max(0, y))
            weightedLuminance += l * alpha
            alphaWeight += alpha
        }

        guard alphaWeight > 0.01 else {
            return Evaluation(relativeLuminance: 0.85, darkBackdropContrast: 70, lightBackdropContrast: 45)
        }
        let avgL = weightedLuminance / alphaWeight
        let darkContrast = apcaMagnitude(foregroundY: pow(avgL, 3), backgroundY: 0.025)
        let lightContrast = apcaMagnitude(foregroundY: pow(avgL, 3), backgroundY: 0.56)
        let result = Evaluation(
            relativeLuminance: avgL,
            darkBackdropContrast: darkContrast,
            lightBackdropContrast: lightContrast
        )
        cache.set(result, for: cgImage)
        cache.set(result, for: image)
        return result
    }

    private static func linearize(_ channel: Double) -> Double {
        channel <= 0.04045 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
    }

    private static func apcaMagnitude(foregroundY: Double, backgroundY: Double) -> Double {
        let fg = pow(max(0, foregroundY), 0.56)
        let bg = pow(max(0, backgroundY), 0.56)
        return abs(bg - fg) * 114.0
    }
}
