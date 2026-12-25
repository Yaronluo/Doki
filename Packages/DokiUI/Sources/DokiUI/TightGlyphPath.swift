import CoreText
import SwiftUI
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// Exact CoreText ink-tight vector glyph geometry for editorial numerals (e.g.
/// Netflix-style TOP 10 rank numbers). Unlike `SwiftUI.Text`, the returned path
/// strips invisible font ascender/descender padding so `.bottom` alignment sits
/// pixel-flush with the bottom edge of an adjacent poster.
public enum DokiTightGlyph {
    public struct Geometry: @unchecked Sendable {
        public let cgPath: CGPath
        public let size: CGSize
    }

    private struct CacheKey: Hashable {
        let text: String
        let fontSizeTenths: Int
        let trackingTenths: Int
    }

    private final class Cache: @unchecked Sendable {
        static let shared = Cache()
        private let lock = NSLock()
        private var entries: [CacheKey: Geometry] = [:]

        func get(_ key: CacheKey) -> Geometry? {
            lock.withLock { entries[key] }
        }

        func set(_ key: CacheKey, value: Geometry) {
            lock.withLock { entries[key] = value }
        }
    }

    public static func geometry(
        for text: String,
        fontSize: CGFloat,
        tracking: CGFloat = 0
    ) -> Geometry {
        let key = CacheKey(
            text: text,
            fontSizeTenths: Int((fontSize * 10).rounded()),
            trackingTenths: Int((tracking * 10).rounded())
        )
        if let hit = Cache.shared.get(key) { return hit }

        let ctFont = makeRoundedBlackCTFont(size: fontSize)
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): ctFont,
            NSAttributedString.Key(kCTKernAttributeName as String): tracking
        ]
        let attr = NSAttributedString(string: text, attributes: attributes)
        let line = CTLineCreateWithAttributedString(attr)
        let runs = CTLineGetGlyphRuns(line) as NSArray

        let combined = CGMutablePath()
        for case let runObj in runs {
            let run = runObj as! CTRun
            let glyphCount = CTRunGetGlyphCount(run)
            guard glyphCount > 0 else { continue }
            var glyphs = [CGGlyph](repeating: 0, count: glyphCount)
            var positions = [CGPoint](repeating: .zero, count: glyphCount)
            CTRunGetGlyphs(run, CFRange(location: 0, length: glyphCount), &glyphs)
            CTRunGetPositions(run, CFRange(location: 0, length: glyphCount), &positions)

            let runAttrs = CTRunGetAttributes(run) as NSDictionary
            let runFont = (runAttrs[kCTFontAttributeName as String] as! CTFont?) ?? ctFont

            for idx in 0..<glyphCount {
                var transform = CGAffineTransform(translationX: positions[idx].x, y: positions[idx].y)
                if let glyphPath = CTFontCreatePathForGlyph(runFont, glyphs[idx], &transform) {
                    combined.addPath(glyphPath)
                }
            }
        }

        let bounds = combined.boundingBoxOfPath
        guard !bounds.isEmpty, bounds.width.isFinite, bounds.height.isFinite else {
            let empty = Geometry(cgPath: CGPath(rect: .zero, transform: nil), size: .zero)
            Cache.shared.set(key, value: empty)
            return empty
        }

        // Convert from CoreText Y-up to SwiftUI Y-down with exact tight ink origin (0, 0).
        var flip = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: -bounds.minX, ty: bounds.maxY)
        let finalPath = combined.copy(using: &flip) ?? combined
        let result = Geometry(cgPath: finalPath, size: bounds.size)
        Cache.shared.set(key, value: result)
        return result
    }

    private static func makeRoundedBlackCTFont(size: CGFloat) -> CTFont {
        #if canImport(UIKit)
        let base = UIFont.systemFont(ofSize: size, weight: .black)
        let descriptor = base.fontDescriptor.withDesign(.rounded) ?? base.fontDescriptor
        return UIFont(descriptor: descriptor, size: size) as CTFont
        #elseif canImport(AppKit)
        let base = NSFont.systemFont(ofSize: size, weight: .black)
        let descriptor = base.fontDescriptor.withDesign(.rounded) ?? base.fontDescriptor
        return (NSFont(descriptor: descriptor, size: size) ?? base) as CTFont
        #endif
    }
}

/// Tight ink-bounded SwiftUI `Shape` wrapping `DokiTightGlyph`.
public struct DokiTightNumeralShape: Shape {
    public let geometry: DokiTightGlyph.Geometry

    public init(geometry: DokiTightGlyph.Geometry) {
        self.geometry = geometry
    }

    public func path(in rect: CGRect) -> Path {
        Path(geometry.cgPath)
    }
}
