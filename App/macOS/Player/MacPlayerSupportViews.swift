#if os(macOS)
import SwiftUI
import AVKit
import AppKit
import UniformTypeIdentifiers
import DokiCore
import DokiDanmaku
import DokiUI
import DokiAppCore
import DokiPlayback
import DokiVideoEnhance

// MARK: - Supporting Helpers

final class MacActionMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(
        title: String,
        keyEquivalent: String = "",
        modifiers: NSEvent.ModifierFlags = [],
        handler: @escaping () -> Void
    ) {
        self.handler = handler
        super.init(title: title, action: #selector(invoke), keyEquivalent: keyEquivalent)
        self.keyEquivalentModifierMask = modifiers
        self.target = self
    }

    @available(*, unavailable)
    required init(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    @objc private func invoke() {
        handler()
    }
}

struct MacPlayerLifecycleModifier: ViewModifier {
    let onAppearAction: () -> Void
    let onDisappearAction: () -> Void

    func body(content: Content) -> some View {
        content
            .onAppear(perform: onAppearAction)
            .onDisappear(perform: onDisappearAction)
    }
}

struct MacConditionalShortcut: ViewModifier {
    let key: KeyEquivalent
    let enabled: Bool

    func body(content: Content) -> some View {
        if enabled {
            content.keyboardShortcut(key, modifiers: [])
        } else {
            content
        }
    }
}

/// Hardware-accelerated `AVPlayerView` canvas with `controlsStyle = .none` so
/// Doki's unified cinema HUD never collides with a second native control bar.
struct MacAVPlayerView: NSViewRepresentable {
    let player: AVPlayer
    let videoGravity: AVLayerVideoGravity
    let onVideoPresentation: (Bool) -> Void
    var onItemReady: ((AVPlayerItem) -> Void)? = nil

    final class Coordinator: NSObject {
        var onVideoPresentation: (Bool) -> Void
        var onItemReady: ((AVPlayerItem) -> Void)?
        var readyObservation: NSKeyValueObservation?
        weak var lastReadyItem: AVPlayerItem?

        init(onVideoPresentation: @escaping (Bool) -> Void, onItemReady: ((AVPlayerItem) -> Void)? = nil) {
            self.onVideoPresentation = onVideoPresentation
            self.onItemReady = onItemReady
        }

        deinit {
            readyObservation?.invalidate()
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(onVideoPresentation: onVideoPresentation, onItemReady: onItemReady)
    }

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .none
        view.player = player
        view.videoGravity = videoGravity
        context.coordinator.readyObservation = view.observe(\.isReadyForDisplay, options: [.initial, .new]) { playerView, _ in
            Task { @MainActor [weak coordinator = context.coordinator, weak playerView] in
                guard let coordinator, let playerView else { return }
                let ready = playerView.isReadyForDisplay
                let currentItem = playerView.player?.currentItem
                if ready, let currentItem, coordinator.lastReadyItem !== currentItem {
                    coordinator.lastReadyItem = currentItem
                    _ = VideoEnhancementOutputRegistry.ensureVideoOutput(on: currentItem)
                    coordinator.onItemReady?(currentItem)
                    coordinator.onVideoPresentation(true)
                } else if !ready {
                    coordinator.lastReadyItem = nil
                }
            }
        }
        return view
    }

    func updateNSView(_ nsView: AVPlayerView, context: Context) {
        if nsView.player !== player {
            nsView.player = player
        }
        if nsView.videoGravity != videoGravity {
            nsView.videoGravity = videoGravity
        }
        context.coordinator.onVideoPresentation = onVideoPresentation
        context.coordinator.onItemReady = onItemReady
        // Never synchronously invoke `onVideoPresentation(true)` inside `updateNSView`:
        // mutating `@Observable playerModel.firstFrameSeen` during a SwiftUI update pass
        // can re-enter AttributeGraph. The KVO observer dispatches it asynchronously.
    }

    static func dismantleNSView(_ nsView: AVPlayerView, coordinator: Coordinator) {
        coordinator.readyObservation?.invalidate()
        coordinator.readyObservation = nil
        nsView.player = nil
    }
}

struct MacPlayerSeekBarObserver: View {
    let clock: PlaybackClock
    let fallbackDuration: Double
    var skipSegments: [SkipSegment] = []
    var energyCurve: DanmakuEnergyCurve = .empty
    var scrubPreviewImage: CGImage? = nil
    var onPreviewTimeChanged: ((Double?) -> Void)? = nil
    let isActive: Bool
    let reduceMotion: Bool
    let reduceTransparency: Bool
    let onScrubStateChanged: (Bool) -> Void
    let onCommitSeek: (Double) -> Void

    var body: some View {
        let current = isActive ? clock.currentTime : 0
        let total = isActive ? max(clock.duration, fallbackDuration) : fallbackDuration
        let buffered = isActive ? (current + max(0, clock.bufferedSecondsAhead)) : 0
        MacCinemaSeekBar(
            currentTime: current,
            duration: total,
            bufferedTime: buffered,
            skipSegments: skipSegments,
            energyCurve: energyCurve,
            scrubPreviewImage: scrubPreviewImage,
            onPreviewTimeChanged: onPreviewTimeChanged,
            reduceMotion: reduceMotion,
            reduceTransparency: reduceTransparency,
            onScrubStateChanged: onScrubStateChanged,
            onCommitSeek: onCommitSeek
        )
    }
}


enum MacPlayerGestureLogic {
    static let holdFastForwardDelay: TimeInterval = 0.28
    static let holdOriginalCompareDelay: TimeInterval = 0.25
    static let doubleClickDisambiguationDelay: TimeInterval = 0.22
    static let pinchScaleThreshold: CGFloat = 0.14
    static let drawerSwipeDismissThreshold: CGFloat = 48

    enum ScrollAction: Equatable {
        case seekDelta(Double)
        case volumeDelta(Float)
        case dismissDrawer
        case none
    }

    static func classifyScroll(
        deltaX: CGFloat,
        deltaY: CGFloat,
        hasPreciseDeltas: Bool,
        isDrawerOpen: Bool,
        shiftPressed: Bool
    ) -> ScrollAction {
        if isDrawerOpen {
            if hasPreciseDeltas && deltaX > 0 && abs(deltaX) > abs(deltaY) * 1.4 {
                return .dismissDrawer
            }
            return .none
        }
        if !hasPreciseDeltas {
            guard abs(deltaY) > 0.01 else { return .none }
            if shiftPressed {
                return .seekDelta(Double(deltaY) * 2.0)
            }
            return .volumeDelta(Float(deltaY) * 0.04)
        }
        if abs(deltaX) >= abs(deltaY) * 1.3 && abs(deltaX) > 0.25 {
            return .seekDelta(Double(deltaX) * 0.22)
        }
        if abs(deltaY) > abs(deltaX) * 1.15 && abs(deltaY) > 0.25 {
            return .volumeDelta(Float(deltaY) * 0.004)
        }
        return .none
    }

    static func pinchTargetFill(magnification: CGFloat) -> MacPlayerVideoFill? {
        if magnification >= pinchScaleThreshold { return .fill }
        if magnification <= -pinchScaleThreshold { return .fit }
        return nil
    }
}

@MainActor
final class MacPlayerInputMonitorState {
    enum TrackpadAxis { case horizontal, vertical }
    weak var playerWindow: NSWindow?
    var keyMonitor: Any?
    var gestureMonitor: Any?
    var activeHoldFastForwardKeyCode: UInt16?
    var holdFastForwardWork: DispatchWorkItem?
    var isVKeyDown = false
    var didTriggerVHold = false
    var holdOriginalWork: DispatchWorkItem?
    var lockedTrackpadAxis: TrackpadAxis?
    var trackpadSeekStart: Double = 0
    var trackpadSeekAccumSeconds: Double = 0
    var drawerSwipeAccumX: CGFloat = 0
    var magnifyAccum: CGFloat = 0
    var magnifyTriggered = false

    func tearDown() {
        playerWindow = nil
        holdFastForwardWork?.cancel()
        holdFastForwardWork = nil
        activeHoldFastForwardKeyCode = nil
        holdOriginalWork?.cancel()
        holdOriginalWork = nil
        isVKeyDown = false
        didTriggerVHold = false
        lockedTrackpadAxis = nil
        trackpadSeekAccumSeconds = 0
        drawerSwipeAccumX = 0
        magnifyAccum = 0
        magnifyTriggered = false
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
        if let gestureMonitor {
            NSEvent.removeMonitor(gestureMonitor)
            self.gestureMonitor = nil
        }
    }
}

struct MacPlayerWindowResolver: NSViewRepresentable {
    let onResolve: (NSWindow?) -> Void

    func makeNSView(context: Context) -> WindowProbeView {
        let view = WindowProbeView()
        view.onResolve = onResolve
        return view
    }

    func updateNSView(_ nsView: WindowProbeView, context: Context) {
        nsView.onResolve = onResolve
        onResolve(nsView.window)
    }

    final class WindowProbeView: NSView {
        var onResolve: ((NSWindow?) -> Void)?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            onResolve?(window)
        }
    }
}

struct MacPlayerTimeReadout: View {
    let clock: PlaybackClock
    let fallbackDuration: Double
    let isActive: Bool

    var body: some View {
        let current = isActive ? clock.currentTime : 0
        let total = isActive ? max(clock.duration, fallbackDuration) : fallbackDuration
        HStack(spacing: 3) {
            Text(MacPlayerCinemaLogic.formatTime(current))
                .foregroundStyle(.white.opacity(0.94))
            Text("/")
                .foregroundStyle(.white.opacity(0.38))
            Text(MacPlayerCinemaLogic.formatTime(total))
                .foregroundStyle(.white.opacity(0.58))
        }
        .font(.system(size: 11.5, weight: .medium).monospacedDigit())
        .lineLimit(1)
        .fixedSize()
        .padding(.horizontal, 6)
    }
}

/// Isolates 4 Hz `PlaybackClock.currentTime` observation for external `.srt`/`.vtt` subtitles
/// so the root `MacPlayerScreen` view tree never invalidates on every playback tick.
struct MacExternalSubtitleObserver: View {
    let playerModel: PlayerViewModel
    let clock: PlaybackClock
    let bottomPadding: CGFloat

    var body: some View {
        if let extSub = playerModel.activeExternalSubtitleText(at: clock.currentTime) {
            ExternalSubtitleOverlayView(text: extSub, bottomPadding: bottomPadding, fontSize: 22)
        }
    }
}

struct MacPlayerFloatingPromptObserver<
    UpNextContent: View,
    SmartSkipContent: View,
    SkipContent: View,
    ImplicitSaveContent: View
>: View {
    let clock: PlaybackClock
    let phase: PlaybackPhase
    let hasPresentedVideo: Bool
    let showsWaitOverlay: Bool
    let drawerOpen: Bool
    let activeRoute: PlaybackRoute?
    let nextEpisode: Episode?
    let skipCoordinator: PlayerSkipCoordinator
    let preferences: PlaybackPreferences
    let fallbackSkipSeconds: Int?
    let dismissedSkipIntroEpisodeID: String?
    let dismissedUpNextEpisodeID: String?
    let debugForceSkipIntro: Bool
    let debugForceUpNext: Bool
    let isChromeVisible: Bool
    let onAutoAction: (SkipAutoAction) -> Void
    @ViewBuilder let upNextCard: (Episode) -> UpNextContent
    @ViewBuilder let smartSkipView: (ActiveSkipPrompt) -> SmartSkipContent
    @ViewBuilder let skipIntroPill: (Int) -> SkipContent
    @ViewBuilder let implicitSavePill: (Double) -> ImplicitSaveContent

    private var halfSecondTick: Int {
        Int((clock.currentTime * 2).rounded(.down))
    }

    var body: some View {
        let showsUpNext: Bool = {
            if debugForceUpNext && nextEpisode != nil && !showsWaitOverlay && !drawerOpen { return true }
            guard !showsWaitOverlay, !drawerOpen, let route = activeRoute, nextEpisode != nil else { return false }
            return MacPlayerCinemaLogic.shouldShowUpNext(
                currentTime: clock.currentTime,
                duration: max(clock.duration, route.durationSeconds),
                phase: phase,
                hasNextEpisode: true,
                dismissed: dismissedUpNextEpisodeID == route.episodeID
            )
        }()
        let hasSmartPrompt = !showsWaitOverlay && !drawerOpen && skipCoordinator.activePrompt != .none
        let showsFallbackSkip: Bool = {
            if debugForceSkipIntro && !showsWaitOverlay && !drawerOpen { return true }
            guard !showsWaitOverlay, !drawerOpen, !hasSmartPrompt,
                  skipCoordinator.plan.introSegment == nil,
                  let route = activeRoute, fallbackSkipSeconds != nil else { return false }
            return MacPlayerCinemaLogic.shouldShowSkipIntro(
                currentTime: clock.currentTime,
                duration: max(clock.duration, route.durationSeconds),
                skipSeconds: fallbackSkipSeconds,
                dismissed: dismissedSkipIntroEpisodeID == route.episodeID,
                hasPresentedVideo: hasPresentedVideo
            )
        }()

        ZStack(alignment: .bottomTrailing) {
            if showsUpNext, let next = nextEpisode {
                upNextCard(next)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            } else if hasSmartPrompt {
                smartSkipView(skipCoordinator.activePrompt)
                    .transition(.opacity)
            } else if let suggested = skipCoordinator.implicitOffsetSuggestion,
                      !showsWaitOverlay, !drawerOpen {
                implicitSavePill(suggested)
                    .transition(.opacity)
            } else if showsFallbackSkip, let skip = fallbackSkipSeconds {
                skipIntroPill(skip)
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
        .padding(.trailing, 20)
        .padding(.bottom, isChromeVisible ? 98 : 26)
        .onChange(of: halfSecondTick) { _, _ in
            guard !showsWaitOverlay, hasPresentedVideo, let route = activeRoute else { return }
            let total = max(clock.duration, route.durationSeconds)
            let nextTitle = nextEpisode.map { "第 \($0.number) 话 · \($0.title)" }
            if let action = skipCoordinator.tick(
                currentTime: clock.currentTime,
                duration: total,
                isPlaying: phase == .playing,
                preferences: preferences,
                hasNextEpisode: nextEpisode != nil,
                nextEpisodeTitle: nextTitle
            ) {
                // Defer skip execution out of SwiftUI's synchronous `onChange` transaction
                // so seeking or transitioning episodes never re-enters view graph updates.
                Task { @MainActor in
                    onAutoAction(action)
                }
            }
        }
    }
}

/// Pure AppKit stepper embedded inside `NSMenuItem.view` so clicks redraw synchronously
/// during `NSEventTrackingRunLoopMode` without waiting for the menu to dismiss.
@MainActor
final class MacNativeMenuStepperView: NSView {
    private var currentValue: Int
    private let range: ClosedRange<Int>
    private let formatter: (Int) -> String
    private let onStep: (Int) -> Int

    private let valueLabel: NSTextField
    private let minus5Button: NSButton
    private let minus1Button: NSButton
    private let plus1Button: NSButton
    private let plus5Button: NSButton

    init(
        initialValue: Int,
        range: ClosedRange<Int>,
        formatter: @escaping (Int) -> String,
        onStep: @escaping (Int) -> Int
    ) {
        self.currentValue = initialValue
        self.range = range
        self.formatter = formatter
        self.onStep = onStep

        self.valueLabel = NSTextField(labelWithString: formatter(initialValue))
        self.minus5Button = NSButton(title: "-5", target: nil, action: nil)
        self.minus1Button = NSButton(title: "-1", target: nil, action: nil)
        self.plus1Button = NSButton(title: "+1", target: nil, action: nil)
        self.plus5Button = NSButton(title: "+5", target: nil, action: nil)

        super.init(frame: NSRect(x: 0, y: 0, width: 256, height: 34))
        autoresizingMask = [.width]

        let buttons: [(NSButton, Int)] = [
            (minus5Button, -5),
            (minus1Button, -1),
            (plus1Button, 1),
            (plus5Button, 5),
        ]
        for (button, delta) in buttons {
            button.bezelStyle = .accessoryBarAction
            button.controlSize = .small
            button.font = .monospacedDigitSystemFont(ofSize: 11.5, weight: .medium)
            button.tag = delta
            button.target = self
            button.action = #selector(handleStep(_:))
            button.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                button.widthAnchor.constraint(greaterThanOrEqualToConstant: 32),
                button.heightAnchor.constraint(equalToConstant: 24),
            ])
        }

        valueLabel.font = .monospacedDigitSystemFont(ofSize: 12.5, weight: .semibold)
        valueLabel.alignment = .center
        valueLabel.textColor = .labelColor
        valueLabel.lineBreakMode = .byClipping
        valueLabel.translatesAutoresizingMaskIntoConstraints = false
        valueLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let stack = NSStackView(views: [minus5Button, minus1Button, valueLabel, plus1Button, plus5Button])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.distribution = .fill
        stack.spacing = 6
        stack.edgeInsets = NSEdgeInsets(top: 4, left: 14, bottom: 4, right: 14)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])

        refreshUI()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    @objc private func handleStep(_ sender: NSButton) {
        currentValue = onStep(sender.tag)
        refreshUI()
    }

    private func refreshUI() {
        valueLabel.stringValue = formatter(currentValue)
        let canDec = currentValue > range.lowerBound
        let canInc = currentValue < range.upperBound
        minus5Button.isEnabled = canDec
        minus1Button.isEnabled = canDec
        plus1Button.isEnabled = canInc
        plus5Button.isEnabled = canInc
        valueLabel.displayIfNeeded()
        displayIfNeeded()
    }
}

struct MacSourceAuditClock: View {
    let clock: PlaybackClock
    let episodeKey: String
    let networkAllowed: () -> Bool
    let onSync: (Bool) -> Void
    @State private var lastEpisodeKey: String?
    @State private var lastAllowed: Bool?

    private var wholeSecond: Int { Int(clock.currentTime.rounded(.down)) }
    private var wholeBuffered: Int { Int(clock.bufferedSecondsAhead.rounded(.down)) }

    private func evaluate(force: Bool = false) {
        let allowed = networkAllowed()
        if lastEpisodeKey != episodeKey {
            lastEpisodeKey = episodeKey
            lastAllowed = nil
        }
        if force || lastAllowed != allowed {
            lastAllowed = allowed
            onSync(allowed)
        }
    }

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .onChange(of: episodeKey) { _, _ in
                evaluate(force: true)
            }
            .onChange(of: wholeSecond) { _, _ in
                evaluate()
            }
            .onChange(of: wholeBuffered) { _, _ in
                evaluate()
            }
    }
}
#endif
