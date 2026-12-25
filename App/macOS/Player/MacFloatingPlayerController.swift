#if os(macOS)
import AppKit
import AVFoundation
import AVKit
import SwiftUI
import DokiCore
import DokiDanmaku
import DokiAppCore

/// Borderless always-on-top 16:9 floating mini-player for macOS with live
/// `MacDanmakuOverlayHost`, hover transport bar, and 4-corner magnetic snap.
@MainActor
final class MacFloatingPlayerController: NSObject, NSWindowDelegate {
    static let shared = MacFloatingPlayerController()

    private var panel: NSPanel?
    private var hostingView: NSHostingView<AnyView>?
    private(set) var isPresented = false
    private var onReturnAction: (() -> Void)?

    var floatingPanel: NSPanel? { panel }

    func present(
        player: AVPlayer,
        title: String,
        timeline: @escaping () -> DanmakuTimeline?,
        preferences: @escaping () -> DanmakuPreferences,
        reduceMotion: Bool,
        isActive: @escaping () -> Bool,
        playbackRate: @escaping () -> Double,
        mediaTime: @escaping () -> Double,
        model: AppModel? = nil,
        playerModel: PlayerViewModel? = nil,
        skipIntroSeconds: (() -> Int?)? = nil,
        onTogglePlayPause: @escaping () -> Void,
        onSkipIntro: @escaping () -> Void,
        onToggleDanmaku: @escaping () -> Void,
        onReturnToMain: @escaping () -> Void,
        onClosePlayback: (() -> Void)? = nil
    ) {
        onReturnAction = onReturnToMain
        let content: AnyView
        if let model, let playerModel {
            content = AnyView(ObservedFloatingPanelContent(
                model: model,
                playerModel: playerModel,
                player: player,
                title: title,
                timeline: timeline,
                preferences: preferences,
                reduceMotion: reduceMotion,
                playbackRate: playbackRate,
                mediaTime: mediaTime,
                onTogglePlayPause: onTogglePlayPause,
                onSkipIntro: onSkipIntro,
                onToggleDanmaku: onToggleDanmaku,
                onReturnToMain: { [weak self] in
                    self?.close()
                    onReturnToMain()
                },
                onClose: { [weak self] in
                    self?.close()
                    onClosePlayback?()
                }
            ))
        } else {
            content = AnyView(FloatingPanelContent(
                player: player,
                title: title,
                timeline: timeline,
                preferences: preferences,
                reduceMotion: reduceMotion,
                isActive: isActive,
                playbackRate: playbackRate,
                mediaTime: mediaTime,
                skipIntroSeconds: skipIntroSeconds,
                onTogglePlayPause: onTogglePlayPause,
                onSkipIntro: onSkipIntro,
                onToggleDanmaku: onToggleDanmaku,
                onReturnToMain: { [weak self] in
                    self?.close()
                    onReturnToMain()
                },
                onClose: { [weak self] in
                    self?.close()
                    onClosePlayback?()
                }
            ))
        }

        if let panel, let hostingView {
            hostingView.rootView = content
            panel.title = title
            panel.makeKeyAndOrderFront(nil)
            isPresented = true
            return
        }

        let hosting = NSHostingView(rootView: content)
        hosting.frame = NSRect(x: 0, y: 0, width: 480, height: 270)
        self.hostingView = hosting

        let visible = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 760)
        let origin = NSPoint(x: visible.maxX - 496, y: visible.minY + 24)
        let panel = NSPanel(
            contentRect: NSRect(origin: origin, size: NSSize(width: 480, height: 270)),
            styleMask: [.borderless, .resizable, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.title = title
        panel.level = .floating
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .black
        panel.hasShadow = true
        panel.isMovableByWindowBackground = true
        panel.aspectRatio = NSSize(width: 16, height: 9)
        panel.minSize = NSSize(width: 320, height: 180)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentView = hosting
        panel.delegate = self
        if !reduceMotion && !MacMotion.isAutomatedCapture {
            panel.alphaValue = 0.0
            panel.makeKeyAndOrderFront(nil)
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.18
                ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
                panel.animator().alphaValue = 1.0
            }
        } else {
            panel.makeKeyAndOrderFront(nil)
        }
        self.panel = panel
        isPresented = true
    }

    func refresh(
        player: AVPlayer,
        title: String,
        timeline: @escaping () -> DanmakuTimeline?,
        preferences: @escaping () -> DanmakuPreferences,
        reduceMotion: Bool,
        isActive: @escaping () -> Bool,
        playbackRate: @escaping () -> Double,
        mediaTime: @escaping () -> Double,
        onTogglePlayPause: @escaping () -> Void,
        onSkipIntro: @escaping () -> Void,
        onToggleDanmaku: @escaping () -> Void,
        onReturnToMain: @escaping () -> Void
    ) {
        guard isPresented else { return }
        present(
            player: player,
            title: title,
            timeline: timeline,
            preferences: preferences,
            reduceMotion: reduceMotion,
            isActive: isActive,
            playbackRate: playbackRate,
            mediaTime: mediaTime,
            onTogglePlayPause: onTogglePlayPause,
            onSkipIntro: onSkipIntro,
            onToggleDanmaku: onToggleDanmaku,
            onReturnToMain: onReturnToMain
        )
    }

    func close() {
        panel?.orderOut(nil)
        hostingView = nil
        panel = nil
        isPresented = false
    }

    /// Snap to the nearest visible screen corner within a 24pt magnetic threshold.
    static func snappedOrigin(frame: NSRect, visibleFrame: NSRect, threshold: CGFloat = 24) -> NSPoint? {
        var x = frame.origin.x
        var y = frame.origin.y
        var snapped = false
        if abs(frame.minX - visibleFrame.minX) <= threshold {
            x = visibleFrame.minX + 12
            snapped = true
        } else if abs(frame.maxX - visibleFrame.maxX) <= threshold {
            x = visibleFrame.maxX - frame.width - 12
            snapped = true
        }
        if abs(frame.minY - visibleFrame.minY) <= threshold {
            y = visibleFrame.minY + 12
            snapped = true
        } else if abs(frame.maxY - visibleFrame.maxY) <= threshold {
            y = visibleFrame.maxY - frame.height - 12
            snapped = true
        }
        return snapped ? NSPoint(x: x, y: y) : nil
    }

    func windowDidMove(_ notification: Notification) {
        // Snap only after mouse drag ends so dragging near screen edges never jitters.
        guard NSEvent.pressedMouseButtons == 0,
              let panel,
              let visible = panel.screen?.visibleFrame ?? NSScreen.main?.visibleFrame else { return }
        if let origin = Self.snappedOrigin(frame: panel.frame, visibleFrame: visible) {
            if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                panel.setFrameOrigin(origin)
            } else {
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.18
                    ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
                    panel.animator().setFrameOrigin(origin)
                }
            }
        }
    }
}

private struct ObservedFloatingPanelContent: View {
    @Bindable var model: AppModel
    @Bindable var playerModel: PlayerViewModel
    let player: AVPlayer
    let title: String
    let timeline: () -> DanmakuTimeline?
    let preferences: () -> DanmakuPreferences
    let reduceMotion: Bool
    let playbackRate: () -> Double
    let mediaTime: () -> Double
    let onTogglePlayPause: () -> Void
    let onSkipIntro: () -> Void
    let onToggleDanmaku: () -> Void
    let onReturnToMain: () -> Void
    let onClose: () -> Void

    var body: some View {
        let _ = model.danmakuRevision
        let _ = model.danmakuPreferences
        let _ = playerModel.phase
        let _ = playerModel.hasPresentedVideo
        let _ = playerModel.isExternalPlaybackActive
        FloatingPanelContent(
            player: player,
            title: model.playerRoute.map {
                let isMovie = EpisodeDisplayFormatter.isMovieSubject(model.playbackSubject(for: $0))
                return "\($0.subjectTitle) · \(EpisodeDisplayFormatter.shortLabel(sort: $0.displaySort, isMovie: isMovie))"
            } ?? title,
            timeline: timeline,
            preferences: preferences,
            reduceMotion: reduceMotion,
            isActive: {
                playerModel.phase == .playing
                    && playerModel.hasPresentedVideo
                    && !playerModel.isExternalPlaybackActive
            },
            playbackRate: playbackRate,
            mediaTime: mediaTime,
            skipIntroSeconds: { model.playbackPreferences.skipIntroSeconds },
            onTogglePlayPause: onTogglePlayPause,
            onSkipIntro: onSkipIntro,
            onToggleDanmaku: onToggleDanmaku,
            onReturnToMain: onReturnToMain,
            onClose: onClose
        )
    }
}

private struct FloatingPanelContent: View {
    let player: AVPlayer
    let title: String
    let timeline: () -> DanmakuTimeline?
    let preferences: () -> DanmakuPreferences
    let reduceMotion: Bool
    let isActive: () -> Bool
    let playbackRate: () -> Double
    let mediaTime: () -> Double
    var skipIntroSeconds: (() -> Int?)? = nil
    let onTogglePlayPause: () -> Void
    let onSkipIntro: () -> Void
    let onToggleDanmaku: () -> Void
    let onReturnToMain: () -> Void
    let onClose: () -> Void

    @State private var hovered = false
    @State private var lastClickAt: Date = .distantPast
    @State private var pendingSingleClickTask: Task<Void, Never>?
    @State private var volumeHUDText: String?
    @State private var volumeHUDTask: Task<Void, Never>?

    var body: some View {
        let prefs = preferences()
        let active = isActive()
        ZStack {
            FloatingAVPlayerRepresentable(
                player: player,
                onCanvasClick: { clickCount in
                    if clickCount >= 2 {
                        pendingSingleClickTask?.cancel()
                        pendingSingleClickTask = nil
                        lastClickAt = .distantPast
                        onReturnToMain()
                        return
                    }
                    let now = Date()
                    if now.timeIntervalSince(lastClickAt) <= MacPlayerGestureLogic.doubleClickDisambiguationDelay {
                        pendingSingleClickTask?.cancel()
                        pendingSingleClickTask = nil
                        lastClickAt = .distantPast
                        onReturnToMain()
                        return
                    }
                    lastClickAt = now
                    pendingSingleClickTask?.cancel()
                    pendingSingleClickTask = Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(Int(MacPlayerGestureLogic.doubleClickDisambiguationDelay * 1000)))
                        guard !Task.isCancelled else { return }
                        onTogglePlayPause()
                    }
                },
                onScrollVolume: { delta in
                    let next = min(max(0, player.volume + delta), 1)
                    player.volume = next
                    player.isMuted = next < 0.01
                    volumeHUDText = next < 0.01 ? "已静音" : "音量 \(Int((next * 100).rounded()))%"
                    volumeHUDTask?.cancel()
                    volumeHUDTask = Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(900))
                        guard !Task.isCancelled else { return }
                        volumeHUDText = nil
                    }
                }
            )
            if let tl = timeline() {
                MacDanmakuOverlayHost(
                    timeline: tl,
                    preferences: prefs,
                    reduceMotion: reduceMotion,
                    isActive: active,
                    playbackRate: playbackRate(),
                    mediaTime: mediaTime
                )
                .allowsHitTesting(false)
            }
            if let volumeHUDText {
                Text(volumeHUDText)
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(.black.opacity(0.68), in: Capsule())
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }
            if hovered {
                VStack(spacing: 0) {
                    HStack(spacing: 8) {
                        Text(title)
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.94))
                            .lineLimit(1)
                            .shadow(color: .black.opacity(0.55), radius: 3, y: 1)
                        Spacer(minLength: 8)
                        MacCinemaGlassGroup(height: 26, horizontalPadding: 3, spacing: 2, reduceTransparency: false) {
                            Button(action: onReturnToMain) {
                                Image(systemName: "arrow.down.right.and.arrow.up.left")
                                    .font(.system(size: 11, weight: .semibold))
                            }
                            .buttonStyle(MacCinemaIconButtonStyle(size: 22, showsGlassBackground: false))
                            .help("返回主窗口")

                            Button(action: onClose) {
                                Image(systemName: "xmark")
                                    .font(.system(size: 10.5, weight: .bold))
                            }
                            .buttonStyle(MacCinemaIconButtonStyle(size: 22, showsGlassBackground: false))
                            .help("关闭播放器")
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.top, 8)
                    .padding(.bottom, 12)
                    .background(
                        LinearGradient(
                            colors: [Color.black.opacity(0.68), Color.clear],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )

                    Spacer()

                    MacCinemaGlassGroup(height: 32, horizontalPadding: 6, spacing: 4, reduceTransparency: false) {
                        Button(action: onTogglePlayPause) {
                            Image(systemName: active ? "pause.fill" : "play.fill")
                                .font(.system(size: 12.5, weight: .bold))
                                .contentTransition(.symbolEffect(.replace))
                        }
                        .buttonStyle(MacCinemaIconButtonStyle(size: 26, showsGlassBackground: false))

                        if let skip = skipIntroSeconds?() {
                            MacCinemaGroupDivider(height: 12)
                            Button("+\(skip)s", action: onSkipIntro)
                                .font(.system(size: 11, weight: .semibold).monospacedDigit())
                                .buttonStyle(MacCinemaIslandButtonStyle(height: 24, horizontalPadding: 7))
                        }

                        MacCinemaGroupDivider(height: 12)

                        Button(action: onToggleDanmaku) {
                            Image(systemName: prefs.enabled ? "captions.bubble.fill" : "captions.bubble")
                                .font(.system(size: 12, weight: .semibold))
                                .contentTransition(.symbolEffect(.replace))
                        }
                        .buttonStyle(MacCinemaIconButtonStyle(size: 26, isActive: prefs.enabled, showsGlassBackground: false))
                    }
                    .padding(.bottom, 10)
                }
                .transition(.opacity)
            }
        }
        .background(Color.black)
        .onHover { inside in
            if reduceMotion {
                hovered = inside
            } else {
                withAnimation(MacMotion.micro) {
                    hovered = inside
                }
            }
        }
        .accessibilityIdentifier("mac-floating-player-root")
    }
}

private struct FloatingAVPlayerRepresentable: NSViewRepresentable {
    let player: AVPlayer
    var onCanvasClick: ((Int) -> Void)? = nil
    var onScrollVolume: ((Float) -> Void)? = nil

    func makeNSView(context: Context) -> FloatingScrollAVPlayerView {
        let view = FloatingScrollAVPlayerView()
        view.controlsStyle = .none
        view.videoGravity = .resizeAspect
        view.player = player
        view.onCanvasClick = onCanvasClick
        view.onScrollVolume = onScrollVolume
        return view
    }

    func updateNSView(_ nsView: FloatingScrollAVPlayerView, context: Context) {
        if nsView.player !== player {
            nsView.player = player
        }
        nsView.onCanvasClick = onCanvasClick
        nsView.onScrollVolume = onScrollVolume
    }
}

private final class FloatingScrollAVPlayerView: AVPlayerView {
    var onCanvasClick: ((Int) -> Void)?
    var onScrollVolume: ((Float) -> Void)?
    private var mouseDownLocation: NSPoint?

    override func mouseDown(with event: NSEvent) {
        mouseDownLocation = event.locationInWindow
        super.mouseDown(with: event)
    }

    override func mouseUp(with event: NSEvent) {
        defer { mouseDownLocation = nil }
        if let start = mouseDownLocation {
            let end = event.locationInWindow
            if hypot(end.x - start.x, end.y - start.y) < 4 {
                onCanvasClick?(event.clickCount)
            }
        }
        super.mouseUp(with: event)
    }

    override func scrollWheel(with event: NSEvent) {
        guard event.momentumPhase == [] else { return }
        let natural = event.isDirectionInvertedFromDevice
        let normalizedY = natural ? -event.scrollingDeltaY : event.scrollingDeltaY
        let delta: Float = event.hasPreciseScrollingDeltas
            ? Float(normalizedY) * 0.004
            : Float(normalizedY) * 0.05
        if abs(delta) > 0.0005 {
            onScrollVolume?(delta)
        }
    }
}
#endif
