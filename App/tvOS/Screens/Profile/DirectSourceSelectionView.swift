import SwiftUI
import DokiCore
import DokiUI
import DokiAppCore

struct DirectSourceSelectionView: View {
    @Bindable var model: AppModel
    let selection: DirectSourceSelection
    @Environment(\.dismiss) private var dismiss
    @State private var manual: Bool
    @State private var retry = 0
    @State private var sourceMenu = PlayerSourceMenu()
    @State private var keywordDraft: String
    @State private var keywordSheet = false
    @State private var keywordCompletion: ((String) -> Void)?

    init(model: AppModel, selection: DirectSourceSelection) {
        self.model = model
        self.selection = selection
        _manual = State(initialValue: !selection.autoStart)
        _keywordDraft = State(initialValue: selection.subject.title)
    }

    var body: some View {
        ZStack {
            GlassBackdrop(
                subject: selection.subject,
                wideState: model.wideArtworkState(for: selection.subject)
            )

            if !manual && model.automaticPlaybackError == nil {
                DokiPrismFieldView(
                    accentHex: selection.subject.accentHex,
                    opacity: 0.55
                )
            }

            VStack(spacing: 22) {
                if manual {
                    Text("手动选源")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(.white.opacity(0.62))
                    Text("选择播放片源")
                        .font(.system(size: 36, weight: .semibold))
                        .foregroundStyle(.white)
                    if let status = sourceMenu.status {
                        Text(status.replacingOccurrences(of: "换源菜单", with: "片源菜单"))
                            .font(.system(size: 23))
                            .foregroundStyle(.white.opacity(0.78))
                            .multilineTextAlignment(.center)
                    }
                } else if let message = model.automaticPlaybackError {
                    Text("片源准备")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(.white.opacity(0.62))
                    Text(model.playbackNeedsEpisodeConfirmation(selection.episode) ? "请确认本集对应的片源分集" : "暂时无法播放")
                        .font(.system(size: 36, weight: .semibold))
                        .foregroundStyle(.white)
                    Text(message)
                        .font(.system(size: 23))
                        .foregroundStyle(.white.opacity(0.78))
                        .multilineTextAlignment(.center)
                        .lineLimit(5)
                        .fixedSize(horizontal: false, vertical: true)
                    if model.onlineRules.isEmpty {
                        Button("前往添加片源订阅") {
                            model.openSourceSettings()
                            dismiss()
                        }
                        .buttonStyle(.borderedProminent)
                        .accessibilityIdentifier("tv-prep-add-subscription")
                        .padding(.top, 8)
                    }
                } else {
                    DokiPrismMiniIndicator(size: 34)
                    Text(model.automaticPlaybackStatus)
                        .font(.system(size: 26, weight: .medium))
                        .foregroundStyle(.white.opacity(0.88))
                        .multilineTextAlignment(.center)
                }
            }
            .frame(maxWidth: 780)
            .shadow(color: .black.opacity(0.45), radius: 14, y: 4)
            .environment(\.colorScheme, .dark)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("playback-preparation-state")
        }
        .overlay(alignment: .topLeading) {
            VStack(alignment: .leading, spacing: 10) {
                Text(selection.subject.title)
                    .font(.system(size: 36, weight: .semibold)).lineLimit(2)
                Text("第 \(selection.episode.sort.formatted()) 话")
                    .font(.system(size: 24)).foregroundStyle(.secondary)
            }
            .padding(72)
            .frame(maxWidth: 1000, alignment: .leading)
        }
        .overlay(alignment: .bottomTrailing) {
            PlaybackOptionsButton(
                menu: optionsMenu,
                revision: optionsMenuRevision,
                onOpen: {
                    model.playbackSearchGeneration = UUID()
                    model.automaticPlaybackBusy = false
                    manual = true
                    model.ensureSourceAuditStarted(subject: selection.subject, episode: selection.episode, allowNetwork: true, prioritize: true)
                },
                onDismiss: {
                    sourceMenu.cancelResolveIfNeeded()
                    if manual || model.automaticPlaybackError != nil {
                        model.ensureSourceAuditStarted(subject: selection.subject, episode: selection.episode, allowNetwork: true, prioritize: true)
                    }
                },
                onExit: {
                    model.sourceSelection = nil
                    dismiss()
                }
            )
            .fixedSize()
            .padding(72)
        }
        .sheet(isPresented: $keywordSheet) {
            NavigationStack {
                Form {
                    Section("作品名或站点上的写法") {
                        TextField("搜索词", text: $keywordDraft)
                            .accessibilityIdentifier("playback-keyword-field")
                    }
                    Section {
                        Button("搜索") {
                            let value = keywordDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                            keywordCompletion?(value)
                            keywordCompletion = nil
                            keywordSheet = false
                        }
                        Button("取消", role: .cancel) {
                            keywordCompletion = nil
                            keywordSheet = false
                        }
                    }
                }
                .navigationTitle("搜索词")
            }
        }
        .onExitCommand {
            model.sourceSelection = nil
            dismiss()
        }
        .toolbar(.hidden, for: .navigationBar)
        .environment(\.colorScheme, .dark)
        .task(id: [selection.subject.id, model.wideArtworkTriggerKey(for: selection.subject.id)]) {
            await model.prepareWideArtwork(selection.subject.id)
        }
        .task(id: "\(manual)-\(retry)") {
            if manual {
                if model.onlineRules.isEmpty { await model.loadOnlineRules() }
                model.ensureSourceAuditStarted(subject: selection.subject, episode: selection.episode, allowNetwork: true, prioritize: true)
            } else {
                if retry > 0 { await model.playbackCoordinator.refresh(model.onlineRules) }
                guard !Task.isCancelled else { return }
                await model.automaticallyFindPlayback(selection)
            }
        }
        .onChange(of: model.automaticPlaybackError != nil) { _, hasError in
            if hasError {
                model.ensureSourceAuditStarted(subject: selection.subject, episode: selection.episode, allowNetwork: true, prioritize: true)
            }
        }
        .onDisappear {
            sourceMenu.cancel()
            model.playbackSearchGeneration = UUID()
            model.automaticPlaybackBusy = false
            if model.pendingResolvedRoute == nil {
                model.pauseSourceAudit()
            }
        }
    }

    private var optionsMenuRevision: Int {
        var hasher = Hasher()
        hasher.combine(sourceMenu.revision)
        hasher.combine(model.sourceQualityRevision)
        hasher.combine(manual)
        hasher.combine(model.automaticPlaybackError != nil)
        hasher.combine(model.onlineRules.map(\.id))
        return hasher.finalize()
    }

    private var optionsMenu: UIMenu {
        let sources = sourceMenu.menu(model: model, subject: selection.subject, episode: selection.episode,
                                      currentSourceID: "",
                                      keepsMenuPresented: true,
                                      keepsMenuPresentedOnResolve: true,
                                      onManualSelection: {
            // Explicit manual intent wins before starting the chosen site's task.
            model.pauseSourceAudit()
            model.playbackSearchGeneration = UUID()
            model.automaticPlaybackBusy = false
            manual = true
        }, onRequestKeywordEdit: { initial, completion in
            keywordDraft = initial
            keywordCompletion = completion
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { keywordSheet = true }
        }) { route in
            model.pendingResolvedRoute = route
            model.sourceSelection = nil
            dismiss()
        }
        var children: [UIMenuElement] = []
        if manual || model.automaticPlaybackError != nil {
            let retryAction = UIAction(
                title: "重新查找",
                image: UIImage(systemName: "arrow.clockwise"),
                identifier: .init("doki.preparation.retry")
            ) { _ in
                sourceMenu.reset()
                manual = false
                retry += 1
            }
            children.append(UIMenu(
                title: "播放",
                identifier: .init("doki.preparation.play"),
                options: .displayInline,
                children: [retryAction]
            ))
        }
        children.append(contentsOf: sources.children)
        return UIMenu(
            title: "",
            identifier: .init("doki.preparation.options"),
            children: children
        )
    }
}

/// This page has no media item yet. Use UIKit's real popup menu rather than
/// fabricating AVKit transport controls or painting a replacement panel.
private struct PlaybackOptionsButton: UIViewRepresentable {
    let menu: UIMenu
    let revision: Int
    let onOpen: () -> Void
    let onDismiss: () -> Void
    let onExit: () -> Void

    func makeUIView(context: Context) -> PreparationOptionsControl {
        var configuration = UIButton.Configuration.glass()
        configuration.title = "片源"
        configuration.image = UIImage(systemName: "antenna.radiowaves.left.and.right")
        configuration.imagePadding = 12
        let button = PreparationOptionsControl(configuration: configuration)
        button.onExit = onExit
        button.onMenuEnded = onDismiss
        button.addAction(UIAction { _ in onOpen() }, for: .menuActionTriggered)
        button.tintColor = .white
        button.showsMenuAsPrimaryAction = true
        button.preferredMenuElementOrder = .fixed
        button.accessibilityIdentifier = "playback-manual-selection"
        button.menu = menu
        button.presentedRevision = revision
        return button
    }

    func updateUIView(_ button: PreparationOptionsControl, context: Context) {
        button.onExit = onExit
        button.onMenuEnded = onDismiss
        // Assigning UIButton.menu while it is open collapses UIKit's nested
        // submenu stack back to the root menu. Defer assignment until dismissed
        // and update the currently visible submenu by matching identifiers.
        if button.isMenuOpen {
            button.pendingMenu = menu
            if button.presentedRevision != revision {
                button.presentedRevision = revision
                button.contextMenuInteraction?.updateVisibleMenu { visible in
                    PlayerMenuPresenter.refreshedMenu(visible, from: menu)
                }
            }
        } else {
            button.pendingMenu = nil
            button.menu = menu
            button.presentedRevision = revision
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: PreparationOptionsControl, context: Context) -> CGSize? {
        uiView.intrinsicContentSize
    }
}

/// A UIKit control owns the native popup's responder chain. Once the popup is
/// closed, forward Menu to the preparation page rather than swallowing it.
final class PreparationOptionsControl: UIButton {
    var onExit: (() -> Void)?
    var onMenuEnded: (() -> Void)?
    var presentedRevision: Int?
    var pendingMenu: UIMenu?
    private var isMenuPresenting = false

    var isMenuOpen: Bool { isHeld || isMenuPresenting }

    override func contextMenuInteraction(
        _ interaction: UIContextMenuInteraction,
        willDisplayMenuFor configuration: UIContextMenuConfiguration,
        animator: (any UIContextMenuInteractionAnimating)?
    ) {
        isMenuPresenting = true
        super.contextMenuInteraction(interaction, willDisplayMenuFor: configuration, animator: animator)
    }

    override func contextMenuInteraction(
        _ interaction: UIContextMenuInteraction,
        willEndFor configuration: UIContextMenuConfiguration,
        animator: (any UIContextMenuInteractionAnimating)?
    ) {
        isMenuPresenting = false
        super.contextMenuInteraction(interaction, willEndFor: configuration, animator: animator)
        let finish = { @MainActor [weak self] in
            guard let self else { return }
            if !self.isMenuOpen, let pending = self.pendingMenu {
                self.menu = pending
                self.pendingMenu = nil
            }
            self.onMenuEnded?()
        }
        if let animator {
            animator.addCompletion { MainActor.assumeIsolated { finish() } }
        } else {
            finish()
        }
    }

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        if !isMenuOpen, presses.contains(where: { $0.type == .menu }) {
            onExit?()
            return
        }
        super.pressesBegan(presses, with: event)
    }
}
