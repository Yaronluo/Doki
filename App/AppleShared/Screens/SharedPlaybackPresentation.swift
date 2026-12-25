#if os(iOS)
import SwiftUI
import DokiCore
import DokiUI
import DokiAppCore
import UIKit

typealias IOSClosePlayback = (@escaping () -> Void) -> Void

/// Presents the unified iOS full-screen player cover (preparation + playback)
/// and honors DEBUG `--demo-route player`.
private struct IOSPlaybackPresentationModifier: ViewModifier {
    @Bindable var model: AppModel
    var suppressPresentation: Bool = false
    var unifiedPlayer: (@escaping IOSClosePlayback) -> AnyView
    @Environment(\.dokiPureBlackDark) private var pureBlack
    @Environment(\.dokiVisualEffectsLevel) private var effects
    @Environment(\.dokiLoadingAnimationStyle) private var loadingAnimationStyle
    @Environment(\.dokiReduceMotion) private var reduceMotion

    private var iosHasRequest: Bool {
        !suppressPresentation && (
            model.sourceSelection != nil || model.playerRoute != nil
            || model.pendingResolvedRoute != nil || model.pendingSourceSelection != nil
        )
    }

    func body(content: Content) -> some View {
        content
            .background {
                IOSPlaybackPresenter(
                    requested: iosHasRequest,
                    animated: !reduceMotion,
                    hasRequest: { iosHasRequest }
                ) { close in
                    unifiedPlayer(close)
                        .environment(\.dokiPureBlackDark, pureBlack)
                        .environment(\.dokiVisualEffectsLevel, effects)
                        .environment(\.dokiLoadingAnimationStyle, loadingAnimationStyle)
                }
                .frame(width: 0, height: 0)
                .accessibilityHidden(true)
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

/// UIKit owns the full-screen dissolve. The anchor stays in the current tab
/// hierarchy so SwiftUI keeps the original navigation and scrolling state.
private struct IOSPlaybackPresenter<Player: View>: UIViewControllerRepresentable {
    let requested: Bool
    let animated: Bool
    let hasRequest: () -> Bool
    @ViewBuilder let player: (@escaping IOSClosePlayback) -> Player

    func makeUIViewController(context: Context) -> Controller { Controller() }

    func updateUIViewController(_ controller: Controller, context: Context) {
        controller.animated = animated
        controller.hasRequest = hasRequest
        controller.makePlayer = { AnyView(player($0)) }
        if requested { controller.schedulePresentation() }
    }

    @MainActor
    final class Controller: UIViewController {
        var animated = true
        var hasRequest: (() -> Bool)?
        var makePlayer: ((@escaping IOSClosePlayback) -> AnyView)?
        private var presentedPlayer: UIHostingController<AnyView>?
        private var presentationScheduled = false
        private var isPresenting = false
        private var dismissalCleanup: (() -> Void)?

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            schedulePresentation()
        }

        func schedulePresentation() {
            guard !presentationScheduled, presentedPlayer == nil else { return }
            presentationScheduled = true
            Task { @MainActor [weak self] in
                guard let self else { return }
                presentationScheduled = false
                presentIfRequested()
            }
        }

        private func presentIfRequested() {
            guard hasRequest?() == true, presentedPlayer == nil,
                  let makePlayer, var presenter = view.window?.rootViewController else { return }
            while let next = presenter.presentedViewController { presenter = next }
            if let coordinator = presenter.transitionCoordinator,
               presenter.isBeingDismissed || presenter.isBeingPresented {
                if coordinator.animate(alongsideTransition: nil, completion: { [weak self] _ in
                    self?.schedulePresentation()
                }) { return }
            }
            guard !presenter.isBeingDismissed, presenter.viewIfLoaded?.window != nil else { return }

            let host = UIHostingController(rootView: AnyView(
                makePlayer { [weak self] cleanup in
                    guard let self, presentedPlayer != nil else {
                        cleanup()
                        return
                    }
                    dismissalCleanup = cleanup
                    dismissWhenReady()
                }
                .environment(\.colorScheme, .dark)
            ))
            host.overrideUserInterfaceStyle = .dark
            host.modalPresentationStyle = .fullScreen
            host.modalTransitionStyle = .crossDissolve
            host.isModalInPresentation = true
            host.view.backgroundColor = .black
            presentedPlayer = host
            isPresenting = true
            presenter.present(host, animated: animated) { [weak self] in
                self?.isPresenting = false
                self?.dismissWhenReady()
            }
        }

        private func dismissWhenReady() {
            guard !isPresenting, let host = presentedPlayer, let cleanup = dismissalCleanup else { return }
            dismissalCleanup = nil
            host.dismiss(animated: animated) {
                cleanup()
                IOSPlayerOrientation.release()
                self.presentedPlayer = nil
                self.schedulePresentation()
            }
        }
    }
}

extension View {
    func iosPlaybackPresentation(
        model: AppModel,
        suppressPresentation: Bool = false,
        @ViewBuilder player: @escaping (@escaping IOSClosePlayback) -> some View
    ) -> some View {
        modifier(
            IOSPlaybackPresentationModifier(
                model: model,
                suppressPresentation: suppressPresentation,
                unifiedPlayer: { close in AnyView(player(close)) }
            )
        )
    }
}
#endif
