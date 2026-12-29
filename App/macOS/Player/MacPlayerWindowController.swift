#if os(macOS)
import AppKit
import SwiftUI
import DokiCore
import DokiUI
import DokiAppCore

/// Owns the standalone macOS dark cinema `NSWindow` hosting the unified
/// playback preparation + playback stage (Netflix × 映匣 desktop pattern).
@MainActor
final class MacPlayerWindowController: NSObject, NSWindowDelegate {
    static let shared = MacPlayerWindowController()

    private var window: NSWindow?
    private var hostingView: NSHostingView<AnyView>?
    private weak var boundModel: AppModel?
    private var isClosingProgrammatically = false
    private var pendingCloseAfterExitFullScreen = false
    private var fullScreenCloseFallbackTask: Task<Void, Never>?
    private var hiddenForFloating = false
    private var lastReduceMotion = false

    var playerWindow: NSWindow? { window }
    var isPresented: Bool { window != nil }

    func sync(
        model: AppModel,
        hasRequest: Bool,
        pureBlack: Bool,
        effects: DokiVisualEffectsLevel,
        loadingAnimationStyle: DokiLoadingAnimationStyle,
        reduceMotion: Bool
    ) {
        if hasRequest {
            present(
                model: model,
                pureBlack: pureBlack,
                effects: effects,
                loadingAnimationStyle: loadingAnimationStyle,
                reduceMotion: reduceMotion
            )
        } else if window != nil && !hiddenForFloating {
            closeWindow(clearModelState: false)
        }
    }

    func present(
        model: AppModel,
        pureBlack: Bool,
        effects: DokiVisualEffectsLevel,
        loadingAnimationStyle: DokiLoadingAnimationStyle,
        reduceMotion: Bool
    ) {
        boundModel = model
        lastReduceMotion = reduceMotion
        if let window {
            updateWindowTitle(from: model)
            if !hiddenForFloating {
                window.alphaValue = 1.0
                window.makeKeyAndOrderFront(nil)
                NSApp.activate(ignoringOtherApps: true)
            }
            return
        }

        let content = AnyView(
            MacPlayerScreen(
                model: model,
                onCloseWindow: { [weak self] in
                    self?.closeWindow(clearModelState: true)
                },
                onUpdateChromeVisibility: { [weak self] visible, isFullScreen in
                    self?.setTrafficLightsVisible(visible || isFullScreen)
                },
                onUpdateWindowTitle: { [weak self] title in
                    self?.window?.title = title
                },
                onToggleFullScreen: { [weak self] in
                    self?.window?.toggleFullScreen(nil)
                },
                onSetHiddenForFloating: { [weak self] hidden in
                    self?.setHiddenForFloating(hidden)
                }
            )
            .tint(MacSidebarPalette.iconAccent)
            .environment(\.dokiPureBlackDark, pureBlack)
            .environment(\.dokiVisualEffectsLevel, effects)
            .environment(\.dokiLoadingAnimationStyle, loadingAnimationStyle)
            .preferredColorScheme(.dark)
        )

        let screenFrame = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let targetWidth = min(1160, max(900, screenFrame.width * 0.78))
        let targetHeight = min(654, max(506, targetWidth * 9.0 / 16.0))
        let origin = NSPoint(
            x: screenFrame.midX - targetWidth / 2,
            y: screenFrame.midY - targetHeight / 2
        )

        let window = NSWindow(
            contentRect: NSRect(origin: origin, size: NSSize(width: targetWidth, height: targetHeight)),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.identifier = NSUserInterfaceItemIdentifier("doki-mac-player-window")
        window.isMovableByWindowBackground = true
        window.backgroundColor = .black
        window.appearance = NSAppearance(named: .darkAqua)
        window.collectionBehavior = [.fullScreenPrimary]
        window.minSize = NSSize(width: 760, height: 460)
        window.isReleasedWhenClosed = false
        window.delegate = self

        let hosting = NSHostingView(rootView: content)
        hosting.frame = NSRect(origin: .zero, size: NSSize(width: targetWidth, height: targetHeight))
        window.contentView = hosting

        self.hostingView = hosting
        self.window = window
        self.hiddenForFloating = false
        updateWindowTitle(from: model)

        if !reduceMotion && !MacMotion.isAutomatedCapture {
            let finalFrame = window.frame
            let startWidth = (finalFrame.width * 0.965).rounded()
            let startHeight = (finalFrame.height * 0.965).rounded()
            let startFrame = NSRect(
                x: finalFrame.midX - startWidth / 2,
                y: finalFrame.midY - startHeight / 2,
                width: startWidth,
                height: startHeight
            )
            window.setFrame(startFrame, display: false)
            window.alphaValue = 0.0
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.22
                ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
                window.animator().alphaValue = 1.0
                window.animator().setFrame(finalFrame, display: true)
            }
        } else {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    func setHiddenForFloating(_ hidden: Bool) {
        hiddenForFloating = hidden
        guard let window else { return }
        if hidden {
            if !lastReduceMotion && !MacMotion.isAutomatedCapture {
                NSAnimationContext.runAnimationGroup({ ctx in
                    ctx.duration = 0.16
                    ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    window.animator().alphaValue = 0.0
                }, completionHandler: { [weak self, weak window] in
                    Task { @MainActor in
                        guard let self, let window, self.hiddenForFloating else { return }
                        window.orderOut(nil)
                        window.alphaValue = 1.0
                    }
                })
            } else {
                window.orderOut(nil)
            }
        } else {
            if !lastReduceMotion && !MacMotion.isAutomatedCapture {
                window.alphaValue = 0.0
                window.makeKeyAndOrderFront(nil)
                NSApp.activate(ignoringOtherApps: true)
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.18
                    ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    window.animator().alphaValue = 1.0
                }
            } else {
                window.alphaValue = 1.0
                window.makeKeyAndOrderFront(nil)
                NSApp.activate(ignoringOtherApps: true)
            }
        }
    }

    func setTrafficLightsVisible(_ visible: Bool) {
        guard let window else { return }
        let alpha: CGFloat = visible ? 1.0 : 0.0
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.22
            for buttonType: NSWindow.ButtonType in [.closeButton, .miniaturizeButton, .zoomButton] {
                window.standardWindowButton(buttonType)?.animator().alphaValue = alpha
            }
        }
    }

    func closeWindow(clearModelState: Bool) {
        fullScreenCloseFallbackTask?.cancel()
        fullScreenCloseFallbackTask = nil
        guard let window else {
            pendingCloseAfterExitFullScreen = false
            if clearModelState { clearPlaybackState() }
            return
        }
        if clearModelState {
            clearPlaybackState()
        }
        hiddenForFloating = false
        // In macOS fullscreen Spaces, ordering out and destroying `contentView`
        // synchronously in the same turn as `toggleFullScreen(nil)` can wedge
        // AppKit's Space transition. Wait for `windowDidExitFullScreen` (with a
        // 1.2s fallback) before releasing the window.
        if window.styleMask.contains(.fullScreen) {
            pendingCloseAfterExitFullScreen = true
            window.toggleFullScreen(nil)
            fullScreenCloseFallbackTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(1200))
                guard let self, self.pendingCloseAfterExitFullScreen else { return }
                self.finalizeWindowTearDown()
            }
            return
        }
        finalizeWindowTearDown()
    }

    private func finalizeWindowTearDown() {
        fullScreenCloseFallbackTask?.cancel()
        fullScreenCloseFallbackTask = nil
        pendingCloseAfterExitFullScreen = false
        guard let window else { return }
        isClosingProgrammatically = true
        window.orderOut(nil)
        window.contentView = nil
        window.delegate = nil
        self.hostingView = nil
        self.window = nil
        isClosingProgrammatically = false
    }

    private func clearPlaybackState() {
        guard let model = boundModel else { return }
        model.playbackSearchGeneration = UUID()
        model.automaticPlaybackBusy = false
        model.sourceSelection = nil
        model.pendingSourceSelection = nil
        model.pendingResolvedRoute = nil
        model.dismissPlayer()
    }

    private func updateWindowTitle(from model: AppModel) {
        if let route = model.playerRoute {
            let subject = model.playbackSubject(for: route)
            let isMovie = EpisodeDisplayFormatter.isMovieSubject(subject)
            let epLabel = EpisodeDisplayFormatter.shortLabel(sort: route.displaySort, isMovie: isMovie)
            window?.title = "\(route.subjectTitle) · \(epLabel)"
        } else if let selection = model.sourceSelection {
            window?.title = "\(selection.subject.title) · \(model.episodeShortLabel(for: selection.episode, in: selection.subject))"
        } else {
            window?.title = "Doki 影院"
        }
    }

    func windowWillClose(_ notification: Notification) {
        guard !isClosingProgrammatically else { return }
        hiddenForFloating = false
        MacFloatingPlayerController.shared.close()
        window?.contentView = nil
        window?.delegate = nil
        hostingView = nil
        window = nil
        clearPlaybackState()
    }

    func windowDidEnterFullScreen(_ notification: Notification) {
        NotificationCenter.default.post(name: .dokiMacPlayerFullScreenChanged, object: true)
        setTrafficLightsVisible(true)
    }

    func windowDidExitFullScreen(_ notification: Notification) {
        NotificationCenter.default.post(name: .dokiMacPlayerFullScreenChanged, object: false)
        if pendingCloseAfterExitFullScreen {
            finalizeWindowTearDown()
        }
    }
}

extension Notification.Name {
    static let dokiMacPlayerFullScreenChanged = Notification.Name("dokiMacPlayerFullScreenChanged")
}

/// Observes `AppModel` playback/preparation state and coordinates the standalone
/// macOS cinema window without presenting legacy `.sheet` forms.
struct MacPlaybackPresentationModifier: ViewModifier {
    @Bindable var model: AppModel
    @Environment(\.dokiPureBlackDark) private var pureBlack
    @Environment(\.dokiVisualEffectsLevel) private var effects
    @Environment(\.dokiLoadingAnimationStyle) private var loadingAnimationStyle
    @Environment(\.dokiReduceMotion) private var reduceMotion

    private var hasPlaybackRequest: Bool {
        model.sourceSelection != nil
            || model.playerRoute != nil
            || model.pendingResolvedRoute != nil
            || model.pendingSourceSelection != nil
    }

    private var presentationSignature: String {
        [
            model.sourceSelection?.id.uuidString ?? "",
            model.playerRoute?.id.uuidString ?? "",
            model.pendingResolvedRoute?.id.uuidString ?? "",
            model.pendingSourceSelection?.id.uuidString ?? "",
        ].joined(separator: "|")
    }

    func body(content: Content) -> some View {
        content
            .onChange(of: presentationSignature, initial: true) { _, _ in
                if let resolved = model.pendingResolvedRoute, model.sourceSelection == nil {
                    model.pendingResolvedRoute = nil
                    model.playerRoute = resolved
                }
                if let nextSelection = model.pendingSourceSelection, model.playerRoute == nil {
                    model.pendingSourceSelection = nil
                    model.sourceSelection = nextSelection
                }
                MacPlayerWindowController.shared.sync(
                    model: model,
                    hasRequest: hasPlaybackRequest,
                    pureBlack: pureBlack,
                    effects: effects,
                    loadingAnimationStyle: loadingAnimationStyle,
                    reduceMotion: reduceMotion
                )
            }
            .task {
                await runDebugLaunchTasks()
            }
    }

    @MainActor
    private func runDebugLaunchTasks() async {
        #if DEBUG
        await model.prepareDirectLiveProbe()
        if let request = model.pendingSourceSelectionDemo {
            model.pendingSourceSelectionDemo = nil
            try? await Task.sleep(for: .milliseconds(700))
            let subject = request.subjectID.flatMap { model.subject(id: $0) }
                ?? model.catalogSubjects.values.first(where: { $0.isRealCatalog })
            if let subject {
                let episode = model.episodes(for: subject).first
                    ?? Episode(
                        id: "preview-\(subject.id)",
                        bgmEpisodeId: 1,
                        subjectID: subject.id,
                        number: 1,
                        sort: 1,
                        title: "第 1 话",
                        synopsis: "",
                        durationSeconds: 1440,
                        airDate: nil,
                        availability: .unavailable
                    )
                model.sourceSelection = DirectSourceSelection(
                    subject: subject,
                    episode: episode,
                    startAt: nil,
                    autoStart: !request.manual
                )
            }
        }
        guard let request = model.pendingDemoPlayer else { return }
        model.pendingDemoPlayer = nil
        try? await Task.sleep(for: .milliseconds(700))
        guard let subject = model.subject(id: request.subjectID),
              let episode = model.episodes(for: subject).first(where: {
                  $0.number == request.episodeNumber
              }) else { return }
        model.presentPlayer(for: subject, episode: episode, startAt: request.startAt)
        #endif
    }
}

extension View {
    func macPlaybackPresentation(model: AppModel) -> some View {
        modifier(MacPlaybackPresentationModifier(model: model))
    }
}
#endif
