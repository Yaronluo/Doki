#if os(macOS)
import AppKit
import AVFoundation
import AVKit
import SwiftUI
import DokiCore
import DokiDanmaku
import DokiUI
import DokiAppCore
import DokiPlayback

/// Pure layout & visibility rules for the macOS cinema player, exposed for unit tests.
enum MacPlayerCinemaLogic {
    static let brandAccent = Color(red: 0.984, green: 0.447, blue: 0.600) // #FB7299

    static func trafficLightLeadingInset(isFullScreen: Bool) -> CGFloat {
        isFullScreen ? 20 : 88
    }

    /// Top inset reserved for danmaku tracks in windowed mode so scrolling comments
    /// do not collide with the macOS traffic lights and single-row top HUD bar.
    static func danmakuTopSafeInset(isFullScreen: Bool) -> CGFloat {
        isFullScreen ? 0 : 28
    }

    static func drawerWidth(for containerWidth: CGFloat) -> CGFloat {
        containerWidth >= 980 ? 368 : 320
    }

    /// Shows the floating Netflix-style "跳过片头" pill during the intro window
    /// (first 3.5 minutes) when a skip duration is configured and the user hasn't dismissed it.
    static func shouldShowSkipIntro(
        currentTime: Double,
        duration: Double,
        skipSeconds: Int?,
        dismissed: Bool,
        hasPresentedVideo: Bool
    ) -> Bool {
        guard hasPresentedVideo, !dismissed, let skip = skipSeconds, skip > 0 else { return false }
        guard currentTime.isFinite else { return false }
        let upperBound = min(210.0, max(120.0, duration * 0.28))
        if duration > 0 && currentTime + Double(skip) >= duration - 20 {
            return false
        }
        return currentTime >= 0 && currentTime <= upperBound
    }

    /// Shows the floating "下一话" card in the last 18 seconds (for episodes > 2 min)
    /// or immediately when playback finishes.
    static func shouldShowUpNext(
        currentTime: Double,
        duration: Double,
        phase: PlaybackPhase,
        hasNextEpisode: Bool,
        dismissed: Bool
    ) -> Bool {
        guard hasNextEpisode, !dismissed else { return false }
        if phase == .ended { return true }
        guard phase == .playing || phase == .paused, duration >= 120, currentTime.isFinite else { return false }
        return (duration - currentTime) <= 18 && (duration - currentTime) > 0
    }

    static func formatTime(_ seconds: Double) -> String {
        guard seconds.isFinite else { return "0:00" }
        let total = Int(max(0, seconds.rounded(.down)))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, secs)
        }
        return String(format: "%d:%02d", minutes, secs)
    }

    /// A route that is not the one already installed is a new episode/source and
    /// must use its own resume point. Only reloading the installed route
    /// (retry/proxy fallback) may inherit the live player clock.
    static func playbackStartPosition(
        routeID: UUID,
        loadedRouteID: UUID?,
        routeStartAt: Double,
        phase: PlaybackPhase,
        livePosition: Double
    ) -> Double {
        let candidate = routeID == loadedRouteID && phase != .idle ? livePosition : routeStartAt
        return candidate.isFinite ? max(0, candidate) : 0
    }

    /// True when the primary transport control represents an active play intent
    /// (playing, or buffering/preparing/seeking while `playWhenReady` is true),
    /// so the user sees a Pause icon and can pause cleanly mid-buffer.
    static func shouldShowPauseControl(phase: PlaybackPhase, playWhenReady: Bool) -> Bool {
        switch phase {
        case .playing:
            return true
        case .buffering, .preparing, .seeking:
            return playWhenReady
        case .paused, .ended, .failed, .cancelled, .idle:
            return false
        }
    }

    /// Brief mid-playback buffering already presents a centered spinner pill;
    /// forcing the full top/bottom HUD + traffic lights open obscures subtitles.
    static func shouldForceChromeVisible(phase: PlaybackPhase) -> Bool {
        switch phase {
        case .playing, .seeking, .buffering:
            return false
        case .idle, .preparing, .paused, .ended, .failed, .cancelled:
            return true
        }
    }

    /// Deduplicates redundant movie titles in the player top subtitle line
    /// (e.g. subject `"你的名字。"` + episodeLine `"正片 · 你的名字"` -> `"正片"`).
    static func playerSubtitleLine(subjectTitle: String, episodeLine: String, isMovie: Bool) -> String {
        let trimmed = episodeLine.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isMovie, trimmed.hasPrefix("正片 · ") else { return trimmed }
        let suffix = String(trimmed.dropFirst("正片 · ".count))
        let normalize: (String) -> String = { raw in
            let half = raw.applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? raw
            return half
                .lowercased()
                .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters))
                .replacingOccurrences(of: #"\s+"#, with: "", options: .regularExpression)
        }
        let normSubject = normalize(subjectTitle)
        let normSuffix = normalize(suffix)
        if !normSubject.isEmpty && normSubject == normSuffix {
            return "正片"
        }
        return trimmed
    }

    /// Computes a clamped horizontal center for the seek bar hover preview bubble
    /// without leaving wide dead zones at the left/right edges when no thumbnail is shown.
    static func seekBarPreviewCenterX(targetX: CGFloat, trackWidth: CGFloat, hasThumbnail: Bool) -> CGFloat {
        let halfWidth: CGFloat = hasThumbnail ? 76 : 36
        let clampedHalf = min(halfWidth, max(0, trackWidth * 0.5))
        return min(max(clampedHalf, targetX), max(clampedHalf, trackWidth - clampedHalf))
    }

    /// Clamps the seek bar thumb's leading offset inside `[0, trackWidth - thumbDiameter]`.
    static func seekBarThumbOffsetX(playedRatio: Double, trackWidth: CGFloat, thumbDiameter: CGFloat) -> CGFloat {
        let safeRatio = playedRatio.isFinite ? min(max(0, playedRatio), 1) : 0
        let raw = CGFloat(safeRatio) * trackWidth - thumbDiameter * 0.5
        return min(max(0, raw), max(0, trackWidth - thumbDiameter))
    }
}

enum MacPlayerVideoFill: String, CaseIterable {
    case fit
    case fill

    var title: String {
        switch self {
        case .fit: "适应画面"
        case .fill: "铺满画面"
        }
    }

    var gravity: AVLayerVideoGravity {
        switch self {
        case .fit: .resizeAspect
        case .fill: .resizeAspectFill
        }
    }
}

enum MacPlayerDrawer: Equatable {
    case episodes
    case sources
    case danmaku
    case ai
}

/// Unified dark cinema glass surface respecting `dokiReduceTransparency`.
extension View {
    @ViewBuilder
    func macCinemaGlass<S: InsettableShape>(
        in shape: S,
        reduceTransparency: Bool,
        prominent: Bool = false
    ) -> some View {
        if reduceTransparency {
            self
                .background(
                    shape.fill(prominent ? Color(white: 0.16).opacity(0.96) : Color(white: 0.10).opacity(0.94))
                )
                .overlay {
                    shape.strokeBorder(Color.white.opacity(prominent ? 0.24 : 0.16), lineWidth: 1)
                }
        } else {
            // Use a sleek translucent dark cinema fill over live AVPlayerView
            // instead of live `.ultraThinMaterial` to avoid per-frame WindowServer
            // backdrop blur compositing on fanless M2 Macs.
            self
                .background(
                    shape.fill(Color(red: 0.08, green: 0.08, blue: 0.11).opacity(prominent ? 0.86 : 0.74))
                )
                .overlay {
                    shape.strokeBorder(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(prominent ? 0.26 : 0.19),
                                Color.white.opacity(prominent ? 0.11 : 0.08),
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 0.75
                    )
                }
        }
    }
}

/// Groups multiple macOS player controls inside one continuous dark cinema glass capsule,
/// creating balanced top-right and split bottom floating islands while leaving center subtitles unobstructed.
struct MacCinemaGlassGroup<Content: View>: View {
    var height: CGFloat = 36
    var horizontalPadding: CGFloat = 5
    var spacing: CGFloat = 2
    var reduceTransparency: Bool = false
    var prominent: Bool = false
    @ViewBuilder let content: () -> Content

    var body: some View {
        HStack(spacing: spacing) {
            content()
        }
        .padding(.horizontal, horizontalPadding)
        .frame(height: height)
        .macCinemaGlass(in: Capsule(), reduceTransparency: reduceTransparency, prominent: prominent)
        .shadow(color: .black.opacity(0.28), radius: 10, y: 3)
    }
}

/// Subtle vertical hairline separator inside a `MacCinemaGlassGroup`.
struct MacCinemaGroupDivider: View {
    var height: CGFloat = 14

    var body: some View {
        Rectangle()
            .fill(Color.white.opacity(0.14))
            .frame(width: 0.75, height: height)
            .padding(.horizontal, 2)
    }
}

/// Interactive hover capsule label for native `NSMenu` triggers placed inside a `MacCinemaGlassGroup`.
struct MacCinemaIslandMenuLabel<Content: View>: View {
    var isHighlighted: Bool = false
    var height: CGFloat = 28
    var horizontalPadding: CGFloat = 9
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @State private var hovered = false
    @ViewBuilder let content: () -> Content

    var body: some View {
        content()
            .padding(.horizontal, horizontalPadding)
            .frame(height: height)
            .background {
                if isHighlighted {
                    Capsule()
                        .fill(MacPlayerCinemaLogic.brandAccent.opacity(hovered ? 0.24 : 0.16))
                } else if hovered {
                    Capsule()
                        .fill(Color.white.opacity(0.14))
                }
            }
            .contentShape(Capsule())
            .animation(reduceMotion ? nil : MacMotion.micro, value: hovered)
            .onHover { hovered = $0 }
    }
}

/// Clean circular or compact dark glass icon button with smooth hover brighten.
struct MacCinemaIconButtonStyle: ButtonStyle {
    var size: CGFloat = 32
    var isActive: Bool = false
    var reduceTransparency: Bool = false
    var showsGlassBackground: Bool = true
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @State private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13.5, weight: .semibold))
            .foregroundStyle(isActive ? MacPlayerCinemaLogic.brandAccent : .white.opacity(hovered ? 1.0 : 0.90))
            .frame(width: size, height: size)
            .background {
                if showsGlassBackground {
                    Circle()
                        .fill(
                            reduceTransparency
                                ? Color(white: hovered ? 0.22 : 0.14).opacity(0.94)
                                : Color.white.opacity(configuration.isPressed ? 0.24 : (hovered ? 0.18 : 0.10))
                        )
                        .overlay(
                            Circle()
                                .strokeBorder(Color.white.opacity(hovered ? 0.26 : 0.14), lineWidth: 0.75)
                        )
                } else if hovered || configuration.isPressed {
                    Circle()
                        .fill(Color.white.opacity(configuration.isPressed ? 0.22 : 0.14))
                }
            }
            .contentShape(Circle())
            .scaleEffect(reduceMotion ? 1.0 : (configuration.isPressed ? 0.92 : (hovered ? 1.03 : 1.0)))
            .animation(reduceMotion ? nil : MacMotion.micro, value: hovered)
            .animation(reduceMotion ? nil : MacMotion.press, value: configuration.isPressed)
            .onHover { hovered = $0 }
    }
}

/// Borderless capsule button for icon+text actions nested inside `MacCinemaGlassGroup`.
struct MacCinemaIslandButtonStyle: ButtonStyle {
    var isActive: Bool = false
    var height: CGFloat = 28
    var horizontalPadding: CGFloat = 9
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @State private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(isActive ? MacPlayerCinemaLogic.brandAccent : .white.opacity(hovered ? 1.0 : 0.90))
            .padding(.horizontal, horizontalPadding)
            .frame(height: height)
            .background {
                if hovered || configuration.isPressed {
                    Capsule()
                        .fill(Color.white.opacity(configuration.isPressed ? 0.22 : 0.14))
                }
            }
            .contentShape(Capsule())
            .scaleEffect(reduceMotion ? 1.0 : (configuration.isPressed ? 0.95 : 1.0))
            .animation(reduceMotion ? nil : MacMotion.micro, value: hovered)
            .animation(reduceMotion ? nil : MacMotion.press, value: configuration.isPressed)
            .onHover { hovered = $0 }
    }
}

/// Unified dark cinema glass pill button (or high-contrast white primary CTA).
struct MacCinemaPillButtonStyle: ButtonStyle {
    enum Emphasis {
        case glass
        case primaryWhite
    }

    var emphasis: Emphasis = .glass
    var height: CGFloat = 34
    var horizontalPadding: CGFloat = 14
    var reduceTransparency: Bool = false
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @State private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(emphasis == .primaryWhite ? Color.black : Color.white.opacity(hovered ? 1.0 : 0.92))
            .padding(.horizontal, horizontalPadding)
            .frame(height: height)
            .background {
                switch emphasis {
                case .primaryWhite:
                    Capsule()
                        .fill(Color.white.opacity(configuration.isPressed ? 0.82 : (hovered ? 0.96 : 0.90)))
                case .glass:
                    if reduceTransparency {
                        Capsule()
                            .fill(Color(white: hovered ? 0.22 : 0.14).opacity(0.95))
                            .overlay(Capsule().strokeBorder(Color.white.opacity(hovered ? 0.28 : 0.16), lineWidth: 1))
                    } else {
                        Capsule()
                            .fill(Color(red: 0.11, green: 0.11, blue: 0.14).opacity(configuration.isPressed ? 0.90 : (hovered ? 0.84 : 0.76)))
                            .overlay(Capsule().strokeBorder(Color.white.opacity(hovered ? 0.28 : 0.15), lineWidth: 0.75))
                    }
                }
            }
            .contentShape(Capsule())
            .scaleEffect(reduceMotion ? 1.0 : (configuration.isPressed ? 0.965 : (hovered ? 1.015 : 1.0)))
            .animation(reduceMotion ? nil : MacMotion.micro, value: hovered)
            .animation(reduceMotion ? nil : MacMotion.press, value: configuration.isPressed)
            .onHover { hovered = $0 }
    }
}

/// Pops up a genuine native AppKit `NSMenu` anchored directly below or above any custom SwiftUI button label.
/// Eliminates legacy gray `NSPopUpButton` bezels while keeping 100% native macOS menu ergonomics.
struct MacNativeMenuAnchor<Label: View>: View {
    enum Placement {
        case below
        case above
    }

    let makeMenu: () -> NSMenu
    var placement: Placement = .below
    var onWillOpen: (() -> Void)? = nil
    var onDidClose: (() -> Void)? = nil
    @ViewBuilder let label: () -> Label

    @State private var anchorView: NSView?
    @State private var delegateHolder = MenuDelegateHolder()

    final class MenuDelegateHolder: NSObject, NSMenuDelegate {
        var onWillOpen: (() -> Void)?
        var onDidClose: (() -> Void)?

        func menuWillOpen(_ menu: NSMenu) {
            onWillOpen?()
        }

        func menuDidClose(_ menu: NSMenu) {
            onDidClose?()
        }
    }

    var body: some View {
        Button {
            guard let anchorView else { return }
            let menu = makeMenu()
            delegateHolder.onWillOpen = onWillOpen
            delegateHolder.onDidClose = onDidClose
            menu.delegate = delegateHolder
            menu.appearance = NSAppearance(named: .darkAqua)
            let point: NSPoint
            switch placement {
            case .below:
                // Default NSView coordinates are non-flipped (+Y up), so `y = -6`
                // opens the menu downward directly underneath the anchor button.
                point = NSPoint(x: 0, y: anchorView.isFlipped ? anchorView.bounds.height + 6 : -6)
            case .above:
                let menuHeight = menu.size.height
                if anchorView.isFlipped {
                    point = NSPoint(x: 0, y: menuHeight > 0 ? -(menuHeight + 6) : -6)
                } else {
                    point = NSPoint(x: 0, y: anchorView.bounds.height + 6 + menuHeight)
                }
            }
            menu.popUp(positioning: nil, at: point, in: anchorView)
        } label: {
            label()
        }
        .buttonStyle(.plain)
        .background(AnchorViewFinder { view in
            if anchorView !== view {
                anchorView = view
            }
        })
    }

    private struct AnchorViewFinder: NSViewRepresentable {
        let onResolve: (NSView) -> Void
        func makeNSView(context: Context) -> NSView {
            let v = NSView()
            DispatchQueue.main.async { onResolve(v) }
            return v
        }
        func updateNSView(_ nsView: NSView, context: Context) {}
    }
}

/// Netflix-grade full-width scrub bar for macOS:
/// - 4pt track expanding smoothly to 7pt on hover/drag
/// - 3-layer bar (base / buffered / #FB7299 played)
/// - Floating hover timestamp bubble tracking pointer position
struct MacCinemaSeekBar: View {
    let currentTime: Double
    let duration: Double
    let bufferedTime: Double
    var skipSegments: [SkipSegment] = []
    var energyCurve: DanmakuEnergyCurve = .empty
    var scrubPreviewImage: CGImage? = nil
    var onPreviewTimeChanged: ((Double?) -> Void)? = nil
    let reduceMotion: Bool
    let reduceTransparency: Bool
    let onScrubStateChanged: (Bool) -> Void
    let onCommitSeek: (Double) -> Void

    @State private var trackWidth: CGFloat = 1
    @State private var isHovering = false
    @State private var hoverX: CGFloat = 0
    @State private var isDragging = false
    @State private var dragTime: Double = 0

    private var safeDuration: Double { max(duration, 1) }

    private var displayedTime: Double {
        let raw = isDragging ? dragTime : currentTime
        return min(max(0, raw), safeDuration)
    }

    private var playedRatio: Double {
        min(max(0, displayedTime / safeDuration), 1)
    }

    private var bufferedRatio: Double {
        min(max(playedRatio, bufferedTime / safeDuration), 1)
    }

    private var active: Bool { isHovering || isDragging }

    private var previewTime: Double {
        let clampedX = min(max(0, hoverX), max(1, trackWidth))
        return Double(clampedX / max(1, trackWidth)) * safeDuration
    }

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            if active && duration > 0 {
                let targetX = isDragging ? CGFloat(playedRatio) * trackWidth : hoverX
                let clampedX = MacPlayerCinemaLogic.seekBarPreviewCenterX(
                    targetX: targetX,
                    trackWidth: trackWidth,
                    hasThumbnail: scrubPreviewImage != nil
                )
                let hoveredTime = isDragging ? dragTime : previewTime
                let segmentBadge = skipSegments.first { hoveredTime >= $0.startTime && hoveredTime <= $0.endTime }?.kind.title
                let labelText = segmentBadge.map { "\(MacPlayerCinemaLogic.formatTime(hoveredTime)) · \($0)" }
                    ?? MacPlayerCinemaLogic.formatTime(hoveredTime)
                VStack(spacing: 5) {
                    if let scrubPreviewImage {
                        Image(decorative: scrubPreviewImage, scale: 1.0)
                            .resizable()
                            .aspectRatio(16 / 9, contentMode: .fill)
                            .frame(width: 144, height: 81)
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .strokeBorder(Color.white.opacity(0.28), lineWidth: 1)
                            )
                            .shadow(color: .black.opacity(0.45), radius: 8, y: 3)
                    }
                    Text(labelText)
                        .font(.system(size: 11, weight: .semibold).monospacedDigit())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .macCinemaGlass(in: Capsule(), reduceTransparency: reduceTransparency, prominent: true)
                }
                .position(x: clampedX, y: scrubPreviewImage == nil ? -12 : -58)
                .allowsHitTesting(false)
                .transition(.opacity)
            }

            if !energyCurve.isEmpty && trackWidth > 12 {
                DanmakuEnergyCurveShape(bins: energyCurve.bins)
                    .fill(
                        LinearGradient(
                            colors: [
                                MacPlayerCinemaLogic.brandAccent.opacity(0.38),
                                MacPlayerCinemaLogic.brandAccent.opacity(0.06),
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .frame(maxWidth: .infinity, minHeight: 13, maxHeight: 13)
                    .offset(y: -(active ? 8 : 5.5))
                    .allowsHitTesting(false)
                    .accessibilityIdentifier("mac-danmaku-energy-curve")
            }

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.white.opacity(0.20))
                    .frame(height: active ? 6 : 3.5)
                    .overlay(alignment: .leading) {
                        Capsule()
                            .fill(Color.white.opacity(0.38))
                            .frame(width: max(0, trackWidth * bufferedRatio))
                    }
                    .overlay(alignment: .leading) {
                        if duration > 0 && !skipSegments.isEmpty {
                            ForEach(skipSegments) { seg in
                                let startFrac = min(max(0, seg.startTime / safeDuration), 1)
                                let endFrac = min(max(startFrac, seg.endTime / safeDuration), 1)
                                let segWidth = max(2, trackWidth * CGFloat(endFrac - startFrac))
                                let color: Color = seg.kind == .outro
                                    ? Color(red: 0.42, green: 0.78, blue: 1.0).opacity(0.76)
                                    : Color(red: 1.0, green: 0.80, blue: 0.30).opacity(0.80)
                                Capsule()
                                    .fill(color)
                                    .frame(width: segWidth)
                                    .offset(x: trackWidth * CGFloat(startFrac))
                            }
                        }
                    }
                    .overlay(alignment: .leading) {
                        Capsule()
                            .fill(MacPlayerCinemaLogic.brandAccent)
                            .frame(width: max(0, trackWidth * playedRatio))
                            .shadow(color: MacPlayerCinemaLogic.brandAccent.opacity(active ? 0.45 : 0.25), radius: active ? 6 : 3)
                    }

                if active {
                    let thumbDiameter: CGFloat = isDragging ? 14 : 12
                    Circle()
                        .fill(.white)
                        .frame(width: thumbDiameter, height: thumbDiameter)
                        .shadow(color: .black.opacity(0.45), radius: 4, y: 1)
                        .offset(x: MacPlayerCinemaLogic.seekBarThumbOffsetX(
                            playedRatio: playedRatio,
                            trackWidth: trackWidth,
                            thumbDiameter: thumbDiameter
                        ))
                        .transition(.opacity)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 24)
            .contentShape(Rectangle())
            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: active)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { trackWidth = max(1, $0) }
            .onContinuousHover { phase in
                switch phase {
                case .active(let location):
                    isHovering = true
                    hoverX = location.x
                    if duration > 0 {
                        onPreviewTimeChanged?(previewTime)
                    }
                case .ended:
                    isHovering = false
                    if !isDragging {
                        onPreviewTimeChanged?(nil)
                    }
                }
            }
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        guard duration > 0 else { return }
                        let fraction = min(max(0, Double(value.location.x / max(1, trackWidth))), 1)
                        hoverX = value.location.x
                        dragTime = fraction * safeDuration
                        if !isDragging {
                            isDragging = true
                            onScrubStateChanged(true)
                        }
                        onPreviewTimeChanged?(dragTime)
                    }
                    .onEnded { value in
                        guard duration > 0 else {
                            if isDragging {
                                isDragging = false
                                onScrubStateChanged(false)
                            }
                            return
                        }
                        let fraction = min(max(0, Double(value.location.x / max(1, trackWidth))), 1)
                        let target = fraction * safeDuration
                        dragTime = target
                        isDragging = false
                        onScrubStateChanged(false)
                        if !isHovering {
                            onPreviewTimeChanged?(nil)
                        }
                        onCommitSeek(target)
                    }
            )
        }
        .frame(height: 24)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("播放进度")
        .accessibilityValue("\(MacPlayerCinemaLogic.formatTime(displayedTime)) / \(MacPlayerCinemaLogic.formatTime(duration))")
        .accessibilityIdentifier("mac-player-seek-bar")
    }
}

/// Hover-expandable volume mute + horizontal slider control.
struct MacPlayerVolumeControl: View {
    @Binding var volume: Float
    @Binding var isMuted: Bool
    let reduceMotion: Bool
    let onVolumeChanged: (Float, Bool) -> Void

    @State private var hovered = false

    private var iconName: String {
        if isMuted || volume <= 0.01 { return "speaker.slash.fill" }
        if volume < 0.35 { return "speaker.wave.1.fill" }
        if volume < 0.70 { return "speaker.wave.2.fill" }
        return "speaker.wave.3.fill"
    }

    var body: some View {
        HStack(spacing: 6) {
            Button {
                isMuted.toggle()
                onVolumeChanged(volume, isMuted)
            } label: {
                Image(systemName: iconName)
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(MacCinemaIconButtonStyle(size: 32, showsGlassBackground: false))
            .help(isMuted ? "取消静音 (M)" : "静音 (M)")
            .accessibilityIdentifier("mac-player-volume-mute")

            if hovered {
                Slider(
                    value: Binding(
                        get: { Double(isMuted ? 0 : volume) },
                        set: { newValue in
                            let clamped = Float(min(max(0, newValue), 1))
                            volume = clamped
                            isMuted = clamped <= 0.001
                            onVolumeChanged(clamped, isMuted)
                        }
                    ),
                    in: 0...1
                )
                .controlSize(.mini)
                .tint(MacPlayerCinemaLogic.brandAccent)
                .frame(width: 72)
                .transition(.move(edge: .leading).combined(with: .opacity))
            }
        }
        .padding(.trailing, hovered ? 6 : 0)
        .animation(reduceMotion ? nil : MacMotion.micro, value: hovered)
        .onHover { hovered = $0 }
    }
}

/// Compact danmaku toggle + drawer settings controls designed to sit cleanly
/// inside the bottom-right `MacCinemaGlassGroup` (leaving center subtitles unobstructed).
struct MacDanmakuInlineCapsule: View {
    @Bindable var model: AppModel
    let isDanmakuDrawerOpen: Bool
    var compact: Bool = false
    let reduceTransparency: Bool
    let onToggleEnabled: () -> Void
    let onToggleDanmakuDrawer: () -> Void

    var body: some View {
        HStack(spacing: 2) {
            Button(action: onToggleEnabled) {
                HStack(spacing: 5) {
                    Image(systemName: model.danmakuPreferences.enabled ? "captions.bubble.fill" : "captions.bubble")
                        .font(.system(size: 13, weight: .semibold))
                        .contentTransition(.symbolEffect(.replace))
                        .foregroundStyle(model.danmakuPreferences.enabled ? MacPlayerCinemaLogic.brandAccent : .white.opacity(0.62))
                    if !compact {
                        Text("弹幕")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(model.danmakuPreferences.enabled ? .white.opacity(0.94) : .white.opacity(0.56))
                    }
                }
            }
            .buttonStyle(MacCinemaIslandButtonStyle(isActive: model.danmakuPreferences.enabled, height: 28, horizontalPadding: compact ? 7 : 9))
            .help(model.danmakuPreferences.enabled ? "关闭弹幕 (D)" : "开启弹幕 (D)")
            .accessibilityIdentifier("mac-player-danmaku-toggle")

            Button(action: onToggleDanmakuDrawer) {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 12.5, weight: .semibold))
            }
            .buttonStyle(MacCinemaIconButtonStyle(size: 28, isActive: isDanmakuDrawerOpen, showsGlassBackground: false))
            .help("弹幕显示、时间与匹配设置")
            .accessibilityIdentifier("mac-player-danmaku-menu")
        }
    }
}

/// Native macOS AirPlay (`AVRoutePickerView`) button with unified island hover feedback.
struct MacAirPlayRoutePicker: View {
    let player: AVPlayer
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @State private var hovered = false

    var body: some View {
        MacAirPlayRoutePickerRepresentable(player: player)
            .frame(width: 28, height: 28)
            .background {
                if hovered {
                    Circle().fill(Color.white.opacity(0.14))
                }
            }
            .contentShape(Circle())
            .animation(reduceMotion ? nil : MacMotion.micro, value: hovered)
            .onHover { hovered = $0 }
    }
}

private struct MacAirPlayRoutePickerRepresentable: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.isRoutePickerButtonBordered = false
        view.player = player
        view.setRoutePickerButtonColor(.white.withAlphaComponent(0.90), for: .normal)
        view.setRoutePickerButtonColor(.white, for: .normalHighlighted)
        view.setRoutePickerButtonColor(NSColor(red: 0.984, green: 0.447, blue: 0.600, alpha: 1), for: .active)
        view.setRoutePickerButtonColor(NSColor(red: 0.984, green: 0.447, blue: 0.600, alpha: 1), for: .activeHighlighted)
        return view
    }

    func updateNSView(_ nsView: AVRoutePickerView, context: Context) {
        if nsView.player !== player {
            nsView.player = player
        }
    }
}
#endif
