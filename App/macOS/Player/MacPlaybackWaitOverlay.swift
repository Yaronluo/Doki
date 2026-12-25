#if os(macOS)
import SwiftUI
import DokiCore
import DokiUI
import DokiAppCore

/// Immersive dark blurred-artwork preparation, auto-search & recovery stage embedded
/// directly inside `MacPlayerScreen` (replaces the legacy white `Form` sheet on macOS).
struct MacPlaybackWaitOverlay: View {
    @Bindable var model: AppModel
    let selection: DirectSourceSelection?
    let subject: Subject?
    let subjectTitle: String
    let episodeID: String
    let episodeLine: String
    let isFirstFrameLoading: Bool
    let statusText: String
    let isFullScreen: Bool
    let isDrawerOpen: Bool
    let onCancel: () -> Void
    let onRetryAuto: () -> Void
    let onOpenManualSources: () -> Void
    let onSwitchToAuto: () -> Void
    let onEditKeyword: () -> Void
    var onOpenSourceSettings: (() -> Void)? = nil

    @Environment(\.dokiReduceMotion) private var reduceMotion
    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    @State private var startedAt = Date()
    @State private var secondaryDelayElapsed = false

    private var isManualMode: Bool {
        selection?.autoStart == false
    }

    private var searchError: String? {
        guard selection != nil, !isManualMode else { return nil }
        return model.automaticPlaybackError
    }

    private var enabledRuleCount: Int {
        model.onlineRules.filter { $0.supported && model.isOnlineRuleEnabled($0.id) }.count
    }

    private var checkedSourceCount: Int {
        guard !episodeID.isEmpty else { return 0 }
        let prefix = "\(episodeID)|"
        return model.sourceSearchOutcomes.keys.filter { $0.hasPrefix(prefix) }.count
    }

    var body: some View {
        ZStack {
            backdropLayer

            VStack(spacing: 0) {
                topBar
                Spacer(minLength: 24)
                centerStage
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("playback-preparation-state")
                Spacer(minLength: 36)
            }
            .padding(.bottom, 20)
            .ignoresSafeArea(edges: .top)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .environment(\.colorScheme, .dark)
        .task(id: subject.map { "\($0.id)|\(model.wideArtworkTriggerKey(for: $0.id))" } ?? "") {
            guard let subject else { return }
            await model.prepareWideArtwork(subject.id)
        }
        .onChange(of: "\(selection?.id.uuidString ?? "")-\(episodeID)-\(isFirstFrameLoading)") { _, _ in
            startedAt = Date()
        }
        .task(id: startedAt) {
            let remaining = 2.5 - Date.now.timeIntervalSince(startedAt)
            if remaining <= 0 {
                secondaryDelayElapsed = true
                return
            }
            secondaryDelayElapsed = false
            try? await Task.sleep(for: .seconds(remaining))
            guard !Task.isCancelled else { return }
            secondaryDelayElapsed = true
        }
    }

    @ViewBuilder
    private var backdropLayer: some View {
        let wideURL = subject.flatMap { model.wideArtworkState(for: $0).previewURL }
        ZStack {
            Color(red: 0.04, green: 0.04, blue: 0.05)

            if !reduceTransparency, let subject,
               wideURL != nil || subject.backdropAsset != nil || subject.preferredHeroPosterURL != nil || subject.preferredCardPosterURL != nil || subject.posterAsset != nil {
                DokiBlurredArtworkView(
                    assetName: subject.backdropAsset ?? subject.posterAsset,
                    title: subject.title,
                    accentHex: subject.accentHex,
                    remoteURL: wideURL ?? subject.preferredHeroPosterURL ?? subject.preferredCardPosterURL,
                    pixelLimit: 120,
                    blurRadius: 16
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
                .overlay(
                    RadialGradient(
                        colors: [Color.black.opacity(0.45), Color.black.opacity(0.80)],
                        center: .center,
                        startRadius: 100,
                        endRadius: 680
                    )
                )
            } else {
                LinearGradient(
                    colors: [Color(white: 0.12), Color(white: 0.04)],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }

            if searchError == nil && !isManualMode {
                DokiPrismFieldView(
                    accentHex: subject?.accentHex ?? "FB7299",
                    opacity: 0.55
                )
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }

    private var topBar: some View {
        HStack(spacing: 12) {
            Spacer()

            Button(action: onOpenManualSources) {
                Label(isDrawerOpen ? "收起选源" : "手动选源", systemImage: "arrow.triangle.2.circlepath")
            }
            .buttonStyle(MacCinemaPillButtonStyle(emphasis: .glass, height: 32, horizontalPadding: 13, reduceTransparency: reduceTransparency))
            .accessibilityIdentifier("prep-toggle-manual")
        }
        .frame(height: 32)
        .padding(.leading, MacPlayerCinemaLogic.trafficLightLeadingInset(isFullScreen: isFullScreen))
        .padding(.trailing, 18)
        .padding(.top, isFullScreen ? 14 : 2)
    }

    private var centerStageKey: String {
        if searchError != nil { return "error" }
        if isManualMode { return "manual" }
        return "searching"
    }

    @ViewBuilder
    private var centerStage: some View {
        ZStack {
            if let error = searchError {
                failureStage(error: error)
                    .transition(reduceMotion ? .identity : .opacity.combined(with: .scale(scale: 0.97)))
            } else if isManualMode {
                manualStage
                    .transition(reduceMotion ? .identity : .opacity.combined(with: .scale(scale: 0.97)))
            } else {
                searchingStage
                    .transition(reduceMotion ? .identity : .opacity.combined(with: .scale(scale: 0.97)))
            }
        }
        .animation(reduceMotion ? nil : MacMotion.smooth, value: centerStageKey)
    }

    private var posterThumbnail: some View {
        Group {
            if let subject {
                DokiArtworkView(
                    assetName: subject.posterAsset,
                    title: subject.title,
                    accentHex: subject.accentHex,
                    remoteURL: subject.preferredCardPosterURL ?? subject.preferredHeroPosterURL,
                    retainWhileLoading: true,
                    pixelLimit: 320
                )
            } else {
                ZStack {
                    Color.white.opacity(0.08)
                    Image(systemName: "film.stack")
                        .font(.system(size: 28, weight: .light))
                        .foregroundStyle(.white.opacity(0.45))
                }
            }
        }
        .frame(width: 108, height: 162)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.white.opacity(0.18), lineWidth: 0.75)
        }
        .shadow(color: .black.opacity(0.45), radius: 18, y: 8)
    }

    private var searchingStage: some View {
        VStack(spacing: 22) {
            HStack(alignment: .center, spacing: 22) {
                posterThumbnail

                VStack(alignment: .leading, spacing: 8) {
                    Text(subjectTitle)
                        .font(.system(size: 22, weight: .bold))
                        .foregroundStyle(.white)
                        .lineLimit(2)

                    if !episodeLine.isEmpty {
                        Text(episodeLine)
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(.white.opacity(0.72))
                            .lineLimit(2)
                    }

                    let showSecondary = secondaryDelayElapsed || checkedSourceCount > 0
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 9) {
                            DokiPrismMiniIndicator(size: 20)
                            Text(progressHeadline)
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(.white.opacity(0.94))
                                .lineLimit(1)
                                .contentTransition(.opacity)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .macCinemaGlass(in: Capsule(), reduceTransparency: reduceTransparency, prominent: true)
                        .animation(reduceMotion ? nil : MacMotion.smooth, value: progressHeadline)

                        if showSecondary {
                            Text(secondaryCaption)
                                .font(.system(size: 12))
                                .foregroundStyle(.white.opacity(0.60))
                                .lineLimit(2)
                                .transition(reduceMotion ? .identity : .opacity.combined(with: .move(edge: .bottom)))
                        }
                    }
                    .animation(reduceMotion ? nil : MacMotion.smooth, value: showSecondary)
                    .padding(.top, 4)
                }
                .frame(maxWidth: 380, alignment: .leading)
            }
            .padding(24)
            .macCinemaGlass(
                in: RoundedRectangle(cornerRadius: 20, style: .continuous),
                reduceTransparency: reduceTransparency
            )

            Button("取消", action: onCancel)
                .buttonStyle(MacCinemaPillButtonStyle(emphasis: .glass, height: 32, horizontalPadding: 18, reduceTransparency: reduceTransparency))
                .keyboardShortcut(.cancelAction)
                .accessibilityIdentifier("prep-cancel")
        }
        .padding(.horizontal, 28)
    }

    private func failureStage(error: String) -> some View {
        let confirmEpisode = selection.map { model.playbackNeedsEpisodeConfirmation($0.episode) } ?? false
        return VStack(spacing: 18) {
            HStack(alignment: .center, spacing: 18) {
                posterThumbnail
                    .scaleEffect(0.84)
                    .frame(width: 92, height: 138)

                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 16))
                            .foregroundStyle(.orange)
                        Text(confirmEpisode ? "请确认本集对应的片源分集" : "暂时无法自动起播")
                            .font(.system(size: 18, weight: .bold))
                            .foregroundStyle(.white)
                    }

                    Text("\(subjectTitle)\(episodeLine.isEmpty ? "" : " · \(episodeLine)")")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.white.opacity(0.68))
                        .lineLimit(1)

                    Text(error)
                        .font(.system(size: 13))
                        .foregroundStyle(.white.opacity(0.82))
                        .lineLimit(4)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: 360, alignment: .leading)
            }

            HStack(spacing: 10) {
                if model.onlineRules.isEmpty, let onOpenSourceSettings {
                    Button(action: onOpenSourceSettings) {
                        Label("前往添加片源订阅", systemImage: "link.badge.plus")
                    }
                    .buttonStyle(MacCinemaPillButtonStyle(emphasis: .primaryWhite, height: 34, horizontalPadding: 16, reduceTransparency: reduceTransparency))
                    .accessibilityIdentifier("prep-add-subscription")
                } else {
                    if !confirmEpisode {
                        Button(action: onRetryAuto) {
                            Label("重新查找", systemImage: "arrow.clockwise")
                        }
                        .buttonStyle(MacCinemaPillButtonStyle(emphasis: .primaryWhite, height: 34, horizontalPadding: 16, reduceTransparency: reduceTransparency))
                        .accessibilityIdentifier("prep-retry")
                    }

                    Button(action: onOpenManualSources) {
                        Label(confirmEpisode ? "确认集数与片源" : "手动选源", systemImage: "list.bullet")
                    }
                    .buttonStyle(MacCinemaPillButtonStyle(emphasis: confirmEpisode ? .primaryWhite : .glass, height: 34, horizontalPadding: 16, reduceTransparency: reduceTransparency))
                    .accessibilityIdentifier("prep-manual-menu")

                    Button(action: onEditKeyword) {
                        Label("改搜索词", systemImage: "magnifyingglass")
                    }
                    .buttonStyle(MacCinemaPillButtonStyle(emphasis: .glass, height: 34, horizontalPadding: 14, reduceTransparency: reduceTransparency))
                    .accessibilityIdentifier("prep-edit-keyword")
                }

                Button("关闭", action: onCancel)
                    .buttonStyle(MacCinemaPillButtonStyle(emphasis: .glass, height: 34, horizontalPadding: 14, reduceTransparency: reduceTransparency))
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("prep-cancel")
            }
        }
        .padding(24)
        .macCinemaGlass(
            in: RoundedRectangle(cornerRadius: 20, style: .continuous),
            reduceTransparency: reduceTransparency,
            prominent: true
        )
        .padding(.horizontal, 28)
    }

    private var manualStage: some View {
        VStack(spacing: 16) {
            Image(systemName: "play.tv")
                .font(.system(size: 32, weight: .light))
                .foregroundStyle(.white.opacity(0.88))

            Text("在右侧选择播放片源")
                .font(.system(size: 18, weight: .bold))
                .foregroundStyle(.white)

            Text("\(subjectTitle)\(episodeLine.isEmpty ? "" : " · \(episodeLine)")")
                .font(.system(size: 13))
                .foregroundStyle(.white.opacity(0.68))
                .lineLimit(1)

            HStack(spacing: 10) {
                if !isDrawerOpen {
                    Button(action: onOpenManualSources) {
                        Label("打开选源列表", systemImage: "sidebar.right")
                    }
                    .buttonStyle(MacCinemaPillButtonStyle(emphasis: .primaryWhite, height: 34, horizontalPadding: 16, reduceTransparency: reduceTransparency))
                }

                Button(action: onSwitchToAuto) {
                    Label("自动查找", systemImage: "sparkles")
                }
                .buttonStyle(MacCinemaPillButtonStyle(emphasis: .glass, height: 34, horizontalPadding: 15, reduceTransparency: reduceTransparency))
                .accessibilityIdentifier("prep-auto-find")

                Button("取消", action: onCancel)
                    .buttonStyle(MacCinemaPillButtonStyle(emphasis: .glass, height: 34, horizontalPadding: 15, reduceTransparency: reduceTransparency))
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("prep-cancel")
            }
            .padding(.top, 4)
        }
        .padding(28)
        .macCinemaGlass(
            in: RoundedRectangle(cornerRadius: 20, style: .continuous),
            reduceTransparency: reduceTransparency
        )
        .padding(.horizontal, 28)
    }

    private var progressHeadline: String {
        if checkedSourceCount > 0 && enabledRuleCount > 0 && !isFirstFrameLoading {
            return "\(statusText)（\(min(checkedSourceCount, enabledRuleCount))/\(enabledRuleCount) 站）"
        }
        return statusText
    }

    private var secondaryCaption: String {
        if isFirstFrameLoading {
            return "正在缓冲视频首帧 · 若较慢可点右上角「手动选源」换线"
        }
        if checkedSourceCount > 0 {
            return "已并发探测 \(checkedSourceCount) 个站点 · 也可点右上角手动挑选线路"
        }
        return "正在多站并发匹配可用线路 · 随时可点右上角手动选源"
    }
}
#endif
