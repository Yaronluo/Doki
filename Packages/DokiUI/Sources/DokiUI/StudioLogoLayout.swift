import CoreGraphics
import Foundation

/// Pure sizing and cache-state rules shared by studio logo surfaces and tests.
public enum StudioLogoLayout {
    /// Fits a processed studio-logo bitmap into `limit` points.
    ///
    /// `bitmapSize` is in pixels (the processor output is always an unscaled
    /// `UIImage` / `NSImage`). `maxUpscale` caps how far the bitmap may be
    /// enlarged on screen relative to its native pixel density; pass `nil` to
    /// keep the legacy "fill the available span" behaviour. A 169×34 TRIGGER
    /// wordmark, for example, is only 56pt wide natively on a 3× iPhone; with
    /// `maxUpscale: 1.5` it displays at 84pt instead of being blown up to the
    /// full 118pt tile and turning into a hard-edged blur.
    public static func fittedSize(
        bitmapSize: CGSize,
        limit: CGSize,
        displayScale: CGFloat,
        maxUpscale: CGFloat?
    ) -> CGSize {
        let rawW = max(1, bitmapSize.width)
        let rawH = max(1, bitmapSize.height)
        var maxW = max(1, limit.width)
        var maxH = max(1, limit.height)

        if let maxUpscale, maxUpscale > 0, displayScale > 0 {
            // Native point size = pixels / screen scale. Never exceed
            // native × maxUpscale, even when the tile is larger.
            maxW = min(maxW, rawW / displayScale * maxUpscale)
            maxH = min(maxH, rawH / displayScale * maxUpscale)
        }

        let scale = min(maxW / rawW, maxH / rawH)
        return CGSize(
            width: max(1, (rawW * scale).rounded()),
            height: max(1, (rawH * scale).rounded())
        )
    }

    /// A tiny raster that would need more than 1.4× upscaling looks soft on a
    /// 3× phone. The curated flagship studios use high-resolution TMDB
    /// wordmarks instead; for unknown producers with only a 100–230px Bangumi
    /// raster, callers fall back to clean typography instead of drawing an
    /// artificial monogram badge.
    public static func prefersTextFallback(
        bitmapSize: CGSize,
        limit: CGSize,
        displayScale: CGFloat,
        maxUpscale: CGFloat?,
        threshold: CGFloat = 1.4
    ) -> Bool {
        guard let maxUpscale, maxUpscale > 0, displayScale > 0 else { return false }
        let fitted = fittedSize(
            bitmapSize: bitmapSize,
            limit: limit,
            displayScale: displayScale,
            maxUpscale: maxUpscale
        )
        let nativeW = max(1, bitmapSize.width / displayScale)
        let nativeH = max(1, bitmapSize.height / displayScale)
        let factor = max(fitted.width / nativeW, fitted.height / nativeH)
        return factor > threshold
    }
}

/// Load outcome for a studio logo slot. Callers use `.loaded` to decide
/// whether to show a real logo lockup; `.loading` and `.unavailable` fall
/// back to plain typography (or nothing inside compact cards).
public enum StudioLogoLoadPhase: Equatable, Sendable {
    case loading
    case loaded
    case unavailable
}

/// Tracks the phase reported by `DokiStudioLogoView` for the current candidate
/// list so hero headers can switch cleanly between logo lockup and copy.
public struct StudioLogoPhaseTracker: Equatable, Sendable {
    public var key: String
    public var phase: StudioLogoLoadPhase

    public init(key: String = "", phase: StudioLogoLoadPhase = .loading) {
        self.key = key
        self.phase = phase
    }

    public mutating func record(key: String, phase: StudioLogoLoadPhase) {
        self.key = key
        self.phase = phase
    }
}

/// Keeps light and dark processed logos from bleeding across appearance modes.
public enum StudioLogoDisplayState {
    /// True only when the image already on screen belongs to the requested URL
    /// and the current light/dark surface. The view previously checked only the
    /// URL, so a light-processed Aniplex tile could stay white on a dark page
    /// until the dark task happened to finish.
    public static func isCurrent(
        url: URL?,
        displayedURL: URL?,
        displayedDarkSurface: Bool,
        darkSurface: Bool
    ) -> Bool {
        guard let url, displayedURL == url else { return false }
        return displayedDarkSurface == darkSurface
    }
}
