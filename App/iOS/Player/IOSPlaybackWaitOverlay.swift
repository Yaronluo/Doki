#if os(iOS)
import SwiftUI
import UIKit
import DokiCore
import DokiUI
import DokiAppCore

/// Pure-SwiftUI backdrop for the iOS playback wait stage. Kept separate from
/// the interactive chrome so it can safely pass through `dokiPrismLeave`'s
/// `.layerEffect` without any `UIViewRepresentable` in the subtree.
struct IOSPlaybackWaitBackdrop: View {
    let subject: Subject?
    let hasRetainedFrame: Bool
    let selection: DirectSourceSelection?
    let automaticPlaybackError: String?

    private var isManualMode: Bool {
        selection?.autoStart == false
    }

    private var searchError: String? {
        guard selection != nil, !isManualMode else { return nil }
        return automaticPlaybackError
    }

    var body: some View {
        ZStack {
            if hasRetainedFrame {
                LinearGradient(colors: [.black.opacity(0.65), .clear], startPoint: .top, endPoint: .bottom)
                    .frame(height: 110)
                    .frame(maxHeight: .infinity, alignment: .top)
            } else {
                Color(dokiHex: "0A0A0C")

                if let subject,
                   subject.preferredHeroPosterURL != nil || subject.preferredCardPosterURL != nil || subject.posterAsset != nil {
                    DokiArtworkView(
                        assetName: subject.posterAsset,
                        title: subject.title,
                        accentHex: subject.accentHex,
                        remoteURL: subject.preferredHeroPosterURL ?? subject.preferredCardPosterURL,
                        retainWhileLoading: true,
                        pixelLimit: 600
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipped()
                    .blur(radius: 38, opaque: true)
                    .scaleEffect(1.12)
                    .overlay(Color.black.opacity(0.46))
                } else {
                    LinearGradient(
                        colors: [Color(white: 0.14), Color(white: 0.05)],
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
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }
}

/// Immersive dark blurred-artwork waiting & source-recovery stage embedded directly inside `IOSPlayerScreen`.
/// Replaces the disjointed white `Form` sheet on iPhone 17 while preserving 3-level native `PlayerSourceMenu`.
struct IOSPlaybackWaitOverlay: View {
    @Bindable var model: AppModel
    let selection: DirectSourceSelection?
    let subject: Subject?
    let subjectTitle: String
    let episodeID: String
    let episodeLine: String
    let isFirstFrameLoading: Bool
    let hasRetainedFrame: Bool
    let statusText: String
    let sourceMenuStatus: String?
    let sourceMenu: UIMenu
    let sourceMenuRevision: Int
    var onMenuVisibilityChanged: ((ObjectIdentifier, Bool) -> Void)? = nil
    let horizontalSafeInset: CGFloat
    let topSafeInset: CGFloat
    let onClose: () -> Void
    let onRetryAuto: () -> Void
    let onSwitchToAuto: () -> Void
    let onEditKeyword: () -> Void
    var onOpenSourceSettings: (() -> Void)? = nil
    var includesBackdrop: Bool = true

    @Environment(\.dokiReduceMotion) private var reduceMotion
    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    @State private var startedAt = Date()

    private var isManualMode: Bool {
        selection?.autoStart == false
    }

    private var searchError: String? {
        guard selection != nil, !isManualMode else { return nil }
        return model.automaticPlaybackError
    }

    private var checkedSourceCount: Int {
        guard !episodeID.isEmpty else { return 0 }
        let prefix = "\(episodeID)|"
        return model.sourceSearchOutcomes.keys.filter { $0.hasPrefix(prefix) }.count
    }

    var body: some View {
        ZStack {
            if includesBackdrop {
                IOSPlaybackWaitBackdrop(
                    subject: subject,
                    hasRetainedFrame: hasRetainedFrame,
                    selection: selection,
                    automaticPlaybackError: model.automaticPlaybackError
                )
            }

            VStack(spacing: 0) {
                topBar
                Spacer(minLength: 16)
                centerContent
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("playback-preparation-state")
                Spacer(minLength: 24)
            }
            .padding(.horizontal, horizontalSafeInset)
            .padding(.top, topSafeInset)
            .padding(.bottom, 20)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .environment(\.colorScheme, .dark)
        .onChange(of: "\(selection?.id.uuidString ?? "")-\(episodeID)-\(isFirstFrameLoading)") { _, _ in
            startedAt = Date()
        }
    }

    private var topBar: some View {
        HStack(spacing: 12) {
            Button(action: onClose) {
                Image(systemName: "chevron.backward")
                    .font(.system(size: 16, weight: .bold))
            }
            .buttonStyle(IOSPlayerCircleButtonStyle(size: 40))
            .accessibilityIdentifier("prep-cancel")
            .accessibilityLabel("取消并返回")

            VStack(alignment: .leading, spacing: 2) {
                Text(subjectTitle)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                if !episodeLine.isEmpty {
                    Text(episodeLine)
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.74))
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 8)

            IOSGlassMenuButton(
                title: "手动选源",
                systemImage: "arrow.triangle.2.circlepath",
                menu: sourceMenu,
                revision: sourceMenuRevision,
                style: .standalonePill,
                accessibilityLabelText: "手动选源",
                accessibilityID: "prep-toggle-manual",
                reduceTransparency: reduceTransparency,
                onMenuVisibilityChanged: onMenuVisibilityChanged
            )
        }
        .padding(.top, 8)
    }

    @ViewBuilder
    private var centerContent: some View {
        if hasRetainedFrame {
            HStack(spacing: 9) {
                DokiPrismMiniIndicator(size: 20)
                Text("正在切集").font(.caption.weight(.semibold))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .iosPlayerGlassSurface(in: Capsule(), interactive: false, reduceTransparency: reduceTransparency)
            .accessibilityIdentifier("ios-player-episode-handoff")
        } else if let error = searchError {
            let confirmEpisode = selection.map { model.playbackNeedsEpisodeConfirmation($0.episode) } ?? false
            VStack(spacing: 14) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 30))
                    .foregroundStyle(.orange)

                Text(confirmEpisode ? "请确认本集对应的片源分集" : "暂时无法自动起播")
                    .font(.headline.weight(.bold))
                    .foregroundStyle(.white)

                Text(error)
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.76))
                    .multilineTextAlignment(.center)
                    .lineLimit(4)
                    .frame(maxWidth: 420)

                HStack(spacing: 10) {
                    if model.onlineRules.isEmpty, let onOpenSourceSettings {
                        Button(action: onOpenSourceSettings) {
                            Label("前往添加片源订阅", systemImage: "link.badge.plus")
                        }
                        .buttonStyle(IOSPlayerPillButtonStyle(height: 38, horizontalPadding: 16))
                        .accessibilityIdentifier("prep-add-subscription")
                    } else {
                        if !confirmEpisode {
                            Button(action: onRetryAuto) {
                                Label("重新查找", systemImage: "arrow.clockwise")
                            }
                            .buttonStyle(IOSPlayerPillButtonStyle(height: 38, horizontalPadding: 14))
                            .accessibilityIdentifier("prep-retry")
                        }

                        IOSGlassMenuButton(
                            title: confirmEpisode ? "确认集数" : "手动选源",
                            systemImage: confirmEpisode ? "list.number" : "arrow.triangle.2.circlepath",
                            menu: sourceMenu,
                            revision: sourceMenuRevision,
                            style: .standalonePill,
                            accessibilityLabelText: confirmEpisode ? "确认集数" : "手动选择线路",
                            accessibilityID: "prep-manual-menu",
                            reduceTransparency: reduceTransparency,
                            onMenuVisibilityChanged: onMenuVisibilityChanged
                        )

                        Button(action: onEditKeyword) {
                            Label("改搜索词", systemImage: "magnifyingglass")
                        }
                        .buttonStyle(IOSPlayerPillButtonStyle(height: 38, horizontalPadding: 14))
                        .accessibilityIdentifier("prep-edit-keyword")
                    }
                }
                .padding(.top, 4)
            }
            .padding(.horizontal, 24)
        } else if isManualMode {
            VStack(spacing: 14) {
                Image(systemName: "play.tv")
                    .font(.system(size: 30, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.92))

                Text("选择播放片源")
                    .font(.headline.weight(.bold))
                    .foregroundStyle(.white)

                Text(sourceMenuStatus ?? "请点击「手动选源」选择站点与线路")
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.74))
                    .multilineTextAlignment(.center)
                    .lineLimit(3)
                    .frame(maxWidth: 420)

                HStack(spacing: 10) {
                    IOSGlassMenuButton(
                        title: "选择片源",
                        systemImage: "list.bullet",
                        menu: sourceMenu,
                        revision: sourceMenuRevision,
                        style: .standalonePill,
                        accessibilityLabelText: "选择片源",
                        accessibilityID: "prep-manual-menu",
                        reduceTransparency: reduceTransparency,
                        onMenuVisibilityChanged: onMenuVisibilityChanged
                    )

                    Button(action: onSwitchToAuto) {
                        Label("自动查找", systemImage: "sparkles")
                    }
                    .buttonStyle(IOSPlayerPillButtonStyle(height: 38, horizontalPadding: 14))
                    .accessibilityIdentifier("prep-auto-find")

                    Button(action: onEditKeyword) {
                        Label("改搜索词", systemImage: "magnifyingglass")
                    }
                    .buttonStyle(IOSPlayerPillButtonStyle(height: 38, horizontalPadding: 14))
                    .accessibilityIdentifier("prep-edit-keyword")
                }
                .padding(.top, 4)
            }
            .padding(.horizontal, 24)
        } else {
            IOSWaitStatusPill(
                statusText: statusText,
                secondaryCaption: secondaryCaption,
                startedAt: startedAt,
                reduceMotion: reduceMotion,
                reduceTransparency: reduceTransparency
            )
            .padding(.horizontal, 24)
        }
    }

    private var secondaryCaption: String {
        if checkedSourceCount > 0 {
            return "已检索 \(checkedSourceCount) 个片源 · 也可点右上角手动选源"
        }
        if isFirstFrameLoading {
            return "正在缓冲视频首帧 · 如较慢可点右上角换源"
        }
        return "正在多站并发匹配 · 也可点右上角手动选源"
    }
}

private struct IOSWaitStatusPill: View {
    let statusText: String
    let secondaryCaption: String
    let startedAt: Date
    let reduceMotion: Bool
    let reduceTransparency: Bool

    @State private var showSecondary = false

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                DokiPrismMiniIndicator(size: 20)
                Text(statusText)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .id(statusText)
                    .transition(reduceMotion ? AnyTransition.identity : AnyTransition.opacity)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 11)
            .iosPlayerGlassSurface(in: Capsule(), interactive: false, reduceTransparency: reduceTransparency)
            .animation(reduceMotion ? nil : .smooth(duration: 0.35), value: statusText)

            if showSecondary {
                Text(secondaryCaption)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.68))
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .frame(maxWidth: 420)
                    .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.3), value: showSecondary)
        .task(id: startedAt) {
            let remaining = 2.5 - Date.now.timeIntervalSince(startedAt)
            if remaining <= 0 {
                showSecondary = true
                return
            }
            showSecondary = false
            try? await Task.sleep(for: .seconds(remaining))
            guard !Task.isCancelled else { return }
            showSecondary = true
        }
    }
}

#endif
