import CoreGraphics

/// Geometry for the vertical danmaku bands. Kept outside UIKit so the
/// "display area too low" regression can be tested without a simulator.
///
/// Top/bottom fixed comments and scrolling comments use independent tracks but
/// share the same vertical space, matching common danmaku players (including
/// Animeko/izuko): a fixed top comment can overlap the scrolling track at the
/// same y. Reserving a permanent fixed lane above the scroll band produced an
/// empty strip even when no fixed comment was on screen; that reservation is
/// deliberately gone. The view draws fixed comments above scrolling ones.
public struct DanmakuLaneLayout: Equatable, Sendable {
    /// Minimal top padding below the video edge for overscan. The player title
    /// chrome auto-hides during playback in the companion branch, so no large
    /// title safe area is reserved here.
    public static let topInset: CGFloat = 12
    /// Minimum bottom overscan. When `avoidsSubtitleArea` is enabled, the bottom
    /// band also reserves room for native subtitles so comments stay clear of them.
    public static let bottomInset: CGFloat = 24
    public static let minimalBottomInset: CGFloat = 12
    public static let subtitleInsetFraction: CGFloat = 0.12
    /// Minimum stacked fixed lanes per side on compact viewports.
    public static let fixedLanesPerSide = 3
    /// Upper bound for stacked fixed lanes on larger displays so bursts of top
    /// or bottom comments are not discarded prematurely.
    public static let maxFixedLanesPerSide = 6

    public let scrollTop: CGFloat
    public let scrollBottom: CGFloat
    /// Bottom of the usable band above the bottom inset.
    public let contentBottom: CGFloat
    public let laneCount: Int
    public let topFixedLaneCount: Int
    public let bottomFixedLaneCount: Int
    public let avoidsSubtitleArea: Bool

    public init(height: CGFloat, lineHeight: CGFloat,
                area: DanmakuPreferences.Area,
                showsTop: Bool, showsBottom: Bool,
                avoidsSubtitleArea: Bool = true) {
        let line = max(1, lineHeight)
        self.avoidsSubtitleArea = avoidsSubtitleArea
        scrollTop = Self.topInset
        let bottomMargin = avoidsSubtitleArea
            ? Self.bottomSafeInset(for: height)
            : Self.minimalBottomInset
        contentBottom = max(scrollTop, max(0, height) - bottomMargin)

        // Upper-screen fractions (1/4, 1/3, 1/2, 2/3) measure against the full
        // screen height below the top edge rather than deducting the bottom
        // subtitle band first; `contentBottom` still clamps full-screen / lower bands.
        let fullUsable = max(0, max(0, height) - scrollTop)
        let fraction = area == .full ? 1 : CGFloat(area.normalizedHeight)
        let targetBottom = area == .full ? contentBottom : (scrollTop + fullUsable * fraction)
        scrollBottom = min(contentBottom, targetBottom)
        laneCount = max(1, Int(max(0, scrollBottom - scrollTop) / line))

        let dynamicFixed = min(
            Self.maxFixedLanesPerSide,
            max(Self.fixedLanesPerSide, Int(max(0, contentBottom - scrollTop) / (line * 2.0)))
        )
        topFixedLaneCount = showsTop ? dynamicFixed : 0
        bottomFixedLaneCount = showsBottom ? dynamicFixed : 0
    }

    public func y(forScrollLane lane: Int, lineHeight: CGFloat) -> CGFloat {
        scrollTop + CGFloat(max(0, lane)) * max(1, lineHeight)
    }

    public func y(forTopLane lane: Int, lineHeight: CGFloat) -> CGFloat {
        Self.topInset + CGFloat(max(0, lane)) * max(1, lineHeight)
    }

    public func y(forBottomLane lane: Int, lineHeight: CGFloat, height: CGFloat) -> CGFloat {
        let bottom = min(max(0, height), contentBottom)
        return max(Self.topInset, bottom - CGFloat(max(0, lane) + 1) * max(1, lineHeight) + 2)
    }

    public static func bottomSafeInset(for height: CGFloat) -> CGFloat {
        max(bottomInset, max(0, height) * subtitleInsetFraction)
    }
}
