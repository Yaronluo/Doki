#if os(iOS)
import SwiftUI
import UIKit
import Observation
import DokiCore
import DokiUI
import DokiAI
import DokiAppCore

/// Shared draft holder lifted into `IOSPlayerScreen` so rotating between portrait sheet and
/// landscape docked drawer preserves unsent prompts and staged screenshots.
@MainActor
@Observable
final class IOSPlayerAICompanionDraftState {
    var inputText: String = ""
    var stagedAttachment: AIImageAttachment?
    var stagedThumbnail: UIImage?
    var captureFeedback: String?

    func clearStaged() {
        stagedAttachment = nil
        stagedThumbnail = nil
        captureFeedback = nil
    }
}

private struct IOSPlayerAIImageLightboxItem: Identifiable {
    let id = UUID()
    let image: UIImage
    let caption: String?
}

/// Right-side dark Liquid Glass companion drawer (landscape) or sheet content (portrait)
/// inside `IOSPlayerScreen`: single-row avatar header with native overflow menu, feathered
/// message stream, collapsible thinking/tool header, integrated horizontal entity poster
/// cards with non-disruptive in-player actions, and floating capsule composer with shutter.
struct IOSPlayerAICompanionDrawer: View {
    @Bindable var model: AppModel
    @Bindable var draft: IOSPlayerAICompanionDraftState
    let subject: Subject
    let episode: Episode
    let allEpisodes: [Episode]
    let episodeLabel: String
    let currentTimeSecondsProvider: () -> Int
    let isDockedLandscape: Bool
    let containerWidth: CGFloat
    let trailingSafeInset: CGFloat
    let onCaptureFrame: () async -> CGImage?
    let onDismiss: () -> Void

    init(
        model: AppModel,
        draft: IOSPlayerAICompanionDraftState = IOSPlayerAICompanionDraftState(),
        subject: Subject,
        episode: Episode,
        allEpisodes: [Episode],
        episodeLabel: String,
        currentTimeSeconds: Int = 0,
        currentTimeSecondsProvider: (() -> Int)? = nil,
        isDockedLandscape: Bool,
        containerWidth: CGFloat,
        trailingSafeInset: CGFloat,
        onCaptureFrame: @escaping () async -> CGImage?,
        onDismiss: @escaping () -> Void
    ) {
        self.model = model
        self.draft = draft
        self.subject = subject
        self.episode = episode
        self.allEpisodes = allEpisodes
        self.episodeLabel = episodeLabel
        self.currentTimeSecondsProvider = currentTimeSecondsProvider ?? { currentTimeSeconds }
        self.isDockedLandscape = isDockedLandscape
        self.containerWidth = containerWidth
        self.trailingSafeInset = trailingSafeInset
        self.onCaptureFrame = onCaptureFrame
        self.onDismiss = onDismiss
    }

    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    @Environment(\.dokiReduceMotion) private var reduceMotion

    @State private var isCapturingFrame = false
    @State private var captureFlashVisible = false
    @State private var captureHapticTrigger = 0
    @State private var dragOffset: CGFloat = 0
    @State private var isAutoFollowEnabled = true
    @State private var scrollPhase: ScrollPhase = .idle
    @State private var isNearBottom = true
    @State private var isAwayFromBottom = false
    @State private var pendingAutoScrollTask: Task<Void, Never>?
    @State private var lastAutoScrollAt: ContinuousClock.Instant = .now
    @State private var lightboxItem: IOSPlayerAIImageLightboxItem?
    @FocusState private var inputFocused: Bool

    private var ai: AICompanionModel { model.ai }

    private var playerContext: AIPageContext {
        .player(
            subjectID: subject.id,
            subjectTitle: subject.title,
            episodeID: episode.id,
            episodeLabel: episodeLabel,
            episodeTitle: episode.title,
            episodeSort: episode.sort,
            currentTimeSeconds: currentTimeSecondsProvider()
        )
    }

    private var drawerWidth: CGFloat {
        min(max(containerWidth * 0.44, 332), 404)
    }

    var body: some View {
        Group {
            if isDockedLandscape {
                ZStack(alignment: .trailing) {
                    Color.black.opacity(0.24)
                        .ignoresSafeArea()
                        .contentShape(Rectangle())
                        .onTapGesture(perform: onDismiss)
                        .accessibilityHidden(true)

                    drawerContent
                        .frame(width: drawerWidth)
                        .padding(.top, 10)
                        .padding(.bottom, 10)
                        .padding(.trailing, max(10, trailingSafeInset))
                        .offset(x: dragOffset)
                        .gesture(
                            DragGesture(minimumDistance: 18, coordinateSpace: .local)
                                .onChanged { value in
                                    guard value.translation.width > 0,
                                          abs(value.translation.width) > abs(value.translation.height) * 1.2 else { return }
                                    dragOffset = value.translation.width
                                }
                                .onEnded { value in
                                    if dragOffset > 80 || (dragOffset > 0 && value.predictedEndTranslation.width > 220) {
                                        onDismiss()
                                    } else if reduceMotion {
                                        dragOffset = 0
                                    } else {
                                        withAnimation(.snappy(duration: 0.22)) {
                                            dragOffset = 0
                                        }
                                    }
                                }
                        )
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                }
                .environment(\.colorScheme, .dark)
                .accessibilityIdentifier("ios-player-ai-drawer")
            } else {
                drawerContent
                    .environment(\.colorScheme, .dark)
                    .accessibilityIdentifier("ios-player-ai-sheet")
            }
        }
        .fullScreenCover(item: $lightboxItem) { item in
            IOSAIImageLightboxView(image: item.image, caption: item.caption) {
                lightboxItem = nil
            }
        }
    }

    private var drawerShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: isDockedLandscape ? 24 : 0, style: .continuous)
    }

    private var drawerContent: some View {
        VStack(spacing: 0) {
            headerBar

            if !ai.isActiveProviderReady {
                unconfiguredState
            } else {
                compactMessageList
            }

            if let captureFeedback = draft.captureFeedback {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                    Text(captureFeedback)
                        .font(.caption2)
                        .foregroundStyle(.orange)
                        .lineLimit(2)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 4)
                .transition(.opacity)
            }

            if let thumb = draft.stagedThumbnail {
                stagedFramePreviewBar(thumb)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 6)
                    .transition(
                        reduceMotion
                            ? .opacity
                            : .move(edge: .bottom).combined(with: .opacity).combined(with: .scale(scale: 0.96, anchor: .bottom))
                    )
            }

            composerBar
        }
        .animation(IOSAIMotion.animation(.snappy, reduceMotion: reduceMotion), value: draft.stagedThumbnail != nil)
        .animation(IOSAIMotion.animation(.snappy, reduceMotion: reduceMotion), value: draft.captureFeedback != nil)
        .overlay {
            if captureFlashVisible && !reduceMotion {
                drawerShape
                    .strokeBorder(Color.white.opacity(0.75), lineWidth: 2)
                    .background(drawerShape.fill(Color.white.opacity(0.14)))
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }
        }
        .sensoryFeedback(.impact(flexibility: .rigid, intensity: 0.55), trigger: captureHapticTrigger)
        .clipShape(drawerShape)
        .background {
            if isDockedLandscape {
                ZStack {
                    drawerShape
                        .fill(.clear)
                        .iosPlayerGlassSurface(
                            in: drawerShape,
                            interactive: false,
                            reduceTransparency: reduceTransparency
                        )
                    if !reduceTransparency {
                        drawerShape
                            .fill(Color.black.opacity(0.34))
                    }
                }
            } else {
                Color(dokiHex: "111114").ignoresSafeArea()
            }
        }
        .overlay {
            if isDockedLandscape {
                drawerShape
                    .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.6)
            }
        }
        .shadow(
            color: isDockedLandscape ? .black.opacity(0.32) : .clear,
            radius: isDockedLandscape ? 20 : 0,
            y: isDockedLandscape ? 8 : 0
        )
        .onAppear {
            ai.reloadForCurrentScopeIfNeeded()
        }
    }

    // MARK: - Single-Row Header

    private var headerSubtitle: String {
        "\(episodeLabel) · \(subject.title)"
    }

    private var headerBar: some View {
        HStack(spacing: 10) {
            ZStack {
                IOSAIAvatarAuraRing(size: 32, isActive: ai.isStreaming)
                IOSAIAvatar(persona: ai.activePersona, size: 32)
            }
            .frame(width: 34, height: 34)

            VStack(alignment: .leading, spacing: 1.5) {
                HStack(spacing: 6) {
                    Text(ai.activePersona.name)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)

                    if ai.watchAlongBubblesEnabled {
                        HStack(spacing: 3) {
                            Circle()
                                .fill(IOSPalette.accent)
                                .frame(width: 5, height: 5)
                            Text("微吐槽")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(.white.opacity(0.76))
                        }
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.white.opacity(0.10)))
                        .accessibilityLabel("陪看微吐槽已开启")
                    }
                }

                Text(headerSubtitle)
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.58))
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            Menu {
                Toggle(isOn: Binding(
                    get: { ai.watchAlongBubblesEnabled },
                    set: { enabled in
                        withAnimation(IOSAIMotion.animation(.snappy, reduceMotion: reduceMotion)) {
                            ai.watchAlongBubblesEnabled = enabled
                        }
                    }
                )) {
                    Label("陪看微吐槽", systemImage: "bubble.left.and.text.bubble.right")
                }
                .accessibilityIdentifier("ios-player-ai-watchalong-toggle")

                Button {
                    triggerEpisodeRecap()
                } label: {
                    Label("无剧透前情回顾", systemImage: "book.closed")
                }
                .disabled(!ai.isActiveProviderReady || ai.isStreaming)
                .accessibilityIdentifier("ios-player-ai-recap-button")

                Divider()

                Button {
                    ai.startNewTopic(
                        label: "新陪看 · \(episodeLabel)",
                        kind: .playerWatchAlong,
                        context: playerContext
                    )
                } label: {
                    Label("开启新陪看话题", systemImage: "plus.bubble")
                }
                .disabled(!scopedMessages.contains(where: { !$0.isTopicDivider }) || ai.isStreaming)
                .accessibilityIdentifier("ios-player-ai-new-topic-button")
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.88))
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(Color.white.opacity(0.11)))
            }
            .tint(.white)
            .sensoryFeedback(.selection, trigger: ai.watchAlongBubblesEnabled)
            .accessibilityLabel("更多陪看功能")
            .accessibilityIdentifier("ios-player-ai-more-menu")

            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.white.opacity(0.88))
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(Color.white.opacity(0.11)))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("关闭陪看抽屉")
        }
        .padding(.horizontal, 14)
        .padding(.top, isDockedLandscape ? 11 : 14)
        .padding(.bottom, 8)
    }

    // MARK: - Unconfigured & Empty States

    private var unconfiguredState: some View {
        VStack(spacing: 10) {
            Spacer()
            IOSAIAvatar(persona: ai.activePersona, size: 46)
            Text("尚未配置看板娘模型")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
            Text("请先在「设置 → 看板娘」填入 DeepSeek 或其他模型 API Key。")
                .font(.caption)
                .foregroundStyle(.white.opacity(0.62))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptyWelcomeSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("边看边聊，点左下取景器可随时截当前画面认角色、译日文或识梗。")
                .font(.footnote)
                .foregroundStyle(.white.opacity(0.68))
                .lineSpacing(3.5)

            HStack(spacing: 8) {
                Button {
                    Task { await captureAndStageOrSend() }
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: "viewfinder")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(IOSPalette.accent)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("截帧问 AI")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.white)
                            Text("识角色 · 译画面")
                                .font(.system(size: 10))
                                .foregroundStyle(.white.opacity(0.58))
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 11)
                    .padding(.vertical, 9)
                    .background(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(IOSPalette.accent.opacity(0.16))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(IOSPalette.accent.opacity(0.32), lineWidth: 0.6)
                    )
                }
                .buttonStyle(IOSAIPressableStyle(pressedScale: 0.96))
                .disabled(isCapturingFrame || !ai.isActiveProviderReady || ai.isStreaming)

                Button {
                    triggerEpisodeRecap()
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: "book.closed")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white.opacity(0.84))
                        VStack(alignment: .leading, spacing: 1) {
                            Text("前情回顾")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.white)
                            Text("无剧透速览")
                                .font(.system(size: 10))
                                .foregroundStyle(.white.opacity(0.58))
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 11)
                    .padding(.vertical, 9)
                    .background(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(Color.white.opacity(0.08))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.6)
                    )
                }
                .buttonStyle(IOSAIPressableStyle(pressedScale: 0.96))
                .disabled(!ai.isActiveProviderReady || ai.isStreaming)
            }

            VStack(spacing: 6) {
                ForEach(playerContext.quickPrompts(allowingProgress: ai.allowProgressContext), id: \.self) { q in
                    Button {
                        sendFollowUpPrompt(q)
                    } label: {
                        HStack(spacing: 8) {
                            Text(q)
                                .font(.footnote)
                                .foregroundStyle(.white.opacity(0.88))
                                .multilineTextAlignment(.leading)
                            Spacer(minLength: 4)
                            Image(systemName: "arrow.up.right")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.42))
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(Color.white.opacity(0.06))
                        )
                    }
                    .buttonStyle(IOSAIPressableStyle(pressedScale: 0.98))
                }
            }
        }
        .padding(.top, 2)
    }

    // MARK: - Compact Message Stream

    private var scopedMessages: [AIMessageRecord] {
        if ai.unifiedTimelineEnabled {
            return ai.playerMessages(forSubjectID: subject.id)
        }
        return ai.messages
    }

    private struct DrawerScrollSnapshot: Equatable {
        let isNearBottom: Bool
        let isAwayFromBottom: Bool
    }

    private var compactMessageList: some View {
        let currentSlice = scopedMessages
        let hasSubstantive = currentSlice.contains(where: { !$0.isTopicDivider })
        return ScrollViewReader { proxy in
            ZStack(alignment: .bottomTrailing) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        if !hasSubstantive {
                            emptyWelcomeSection
                        } else {
                            let lastID = currentSlice.last?.id
                            let hasRecentUserImage = currentSlice.last(where: { $0.role == .user })?.imageAttachment != nil
                            ForEach(Array(currentSlice.enumerated()), id: \.element.id) { index, msg in
                                if msg.isTopicDivider {
                                    playerTopicDividerRow(msg)
                                        .id(msg.id)
                                } else {
                                    let prevMsg = index > 0 ? currentSlice[index - 1] : nil
                                    let showSpeakerHeader = msg.role == .assistant && (
                                        prevMsg == nil
                                        || prevMsg?.role != .assistant
                                        || prevMsg?.isTopicDivider == true
                                        || prevMsg?.personaID != msg.personaID
                                    )
                                    let speaker = ai.persona(for: msg.personaID)
                                    IOSPlayerCompactMessageRow(
                                        model: model,
                                        message: msg,
                                        speakerPersona: speaker,
                                        showSpeakerHeader: showSpeakerHeader,
                                        currentSubjectID: subject.id,
                                        activeStream: (msg.id == lastID && msg.state == .streaming) ? ai.activeStream : nil,
                                        fallbackActiveToolStatus: (msg.id == lastID && msg.state == .streaming) ? ai.activeToolStatus : nil,
                                        hasRecentUserImage: hasRecentUserImage,
                                        canRetry: msg.id == lastID && !ai.isStreaming,
                                        onRetry: {
                                            isAutoFollowEnabled = true
                                            ai.retryLastMessage()
                                        },
                                        onSendFollowUp: { prompt in
                                            sendFollowUpPrompt(prompt)
                                        },
                                        onPreviewImage: { image, caption in
                                            lightboxItem = IOSPlayerAIImageLightboxItem(image: image, caption: caption)
                                        }
                                    )
                                    .id(msg.id)
                                }
                            }
                        }
                        Color.clear.frame(height: 8).id("player-ai-bottom")
                    }
                    .padding(.horizontal, 13)
                    .padding(.top, 10)
                    .padding(.bottom, 10)
                }
                .mask(
                    VStack(spacing: 0) {
                        LinearGradient(
                            colors: [.clear, .black],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                        .frame(height: 8)
                        Color.black
                        LinearGradient(
                            colors: [.black, .clear],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                        .frame(height: 8)
                    }
                )
                .scrollDismissesKeyboard(.interactively)
                .onAppear {
                    isAutoFollowEnabled = true
                    if hasSubstantive {
                        proxy.scrollTo("player-ai-bottom", anchor: .bottom)
                    }
                }
                .onScrollPhaseChange { _, newPhase in
                    scrollPhase = newPhase
                    if newPhase == .interacting {
                        isAutoFollowEnabled = false
                        pendingAutoScrollTask?.cancel()
                        pendingAutoScrollTask = nil
                    } else if newPhase == .idle && isNearBottom {
                        isAutoFollowEnabled = true
                    }
                }
                .onScrollGeometryChange(for: DrawerScrollSnapshot.self) { geo in
                    let visibleHeight = geo.containerSize.height - geo.contentInsets.top - geo.contentInsets.bottom
                    let maxOffset = max(0, geo.contentSize.height - visibleHeight)
                    let adjustedOffset = geo.contentOffset.y + geo.contentInsets.top
                    let dist = max(0, maxOffset - adjustedOffset)
                    return DrawerScrollSnapshot(
                        isNearBottom: dist <= 24,
                        isAwayFromBottom: dist > 120
                    )
                } action: { _, newSnap in
                    isNearBottom = newSnap.isNearBottom
                    if newSnap.isAwayFromBottom != isAwayFromBottom {
                        isAwayFromBottom = newSnap.isAwayFromBottom
                    }
                    if scrollPhase == .interacting || scrollPhase == .decelerating {
                        if !newSnap.isNearBottom {
                            isAutoFollowEnabled = false
                            pendingAutoScrollTask?.cancel()
                            pendingAutoScrollTask = nil
                        }
                    } else if scrollPhase == .idle && newSnap.isNearBottom {
                        isAutoFollowEnabled = true
                    }
                }
                .onDisappear {
                    pendingAutoScrollTask?.cancel()
                    pendingAutoScrollTask = nil
                }
                .onChange(of: currentSlice.count) { _, _ in
                    if isAutoFollowEnabled && scrollPhase == .idle {
                        proxy.scrollTo("player-ai-bottom", anchor: .bottom)
                    }
                }
                .background {
                    IOSPlayerStreamFollowObserver(activeStream: ai.activeStream) {
                        if ai.isStreaming {
                            scheduleDrawerAutoFollowScroll(proxy)
                        }
                    }
                }

                if isAwayFromBottom && (!isAutoFollowEnabled || scrollPhase == .idle) {
                    Button {
                        isAutoFollowEnabled = true
                        withAnimation(.easeOut(duration: 0.2)) {
                            proxy.scrollTo("player-ai-bottom", anchor: .bottom)
                        }
                    } label: {
                        Image(systemName: "arrow.down")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.white)
                            .frame(width: 30, height: 30)
                            .background(Circle().fill(Color.black.opacity(0.68)))
                            .overlay(Circle().strokeBorder(Color.white.opacity(0.22), lineWidth: 0.7))
                    }
                    .buttonStyle(IOSAIPressableStyle(pressedScale: 0.90))
                    .padding(.trailing, 12)
                    .padding(.bottom, 10)
                    .accessibilityLabel("回到底部")
                }
            }
        }
    }

    private func scheduleDrawerAutoFollowScroll(_ proxy: ScrollViewProxy) {
        guard isAutoFollowEnabled,
              scrollPhase != .interacting,
              scrollPhase != .decelerating else { return }
        let elapsed = ContinuousClock.now - lastAutoScrollAt
        if elapsed >= .milliseconds(90) {
            pendingAutoScrollTask?.cancel()
            pendingAutoScrollTask = nil
            lastAutoScrollAt = .now
            proxy.scrollTo("player-ai-bottom", anchor: .bottom)
            return
        }
        if pendingAutoScrollTask == nil {
            pendingAutoScrollTask = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(90))
                guard !Task.isCancelled else { return }
                pendingAutoScrollTask = nil
                guard isAutoFollowEnabled,
                      scrollPhase != .interacting,
                      scrollPhase != .decelerating else { return }
                lastAutoScrollAt = .now
                proxy.scrollTo("player-ai-bottom", anchor: .bottom)
            }
        }
    }

    private func triggerEpisodeRecap() {
        isAutoFollowEnabled = true
        ai.sendEpisodeRecap(
            subject: subject,
            currentEpisode: episode,
            allEpisodes: allEpisodes,
            pageContext: playerContext
        )
    }

    private func sendFollowUpPrompt(_ prompt: String) {
        guard ai.isActiveProviderReady, !ai.isStreaming else { return }
        isAutoFollowEnabled = true
        ai.sendMessage(prompt, pageContext: playerContext)
    }

    @ViewBuilder
    private func playerTopicDividerRow(_ message: AIMessageRecord) -> some View {
        let label = message.contextEpisodeLabel ?? message.content
        HStack(spacing: 8) {
            Rectangle()
                .fill(Color.white.opacity(0.12))
                .frame(height: 0.5)
            Text(label)
                .font(.caption2.weight(.medium))
                .foregroundStyle(.white.opacity(0.55))
                .lineLimit(1)
                .padding(.horizontal, 8)
                .padding(.vertical, 2.5)
                .background(Capsule(style: .continuous).fill(Color.white.opacity(0.07)))
            Rectangle()
                .fill(Color.white.opacity(0.12))
                .frame(height: 0.5)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }

    // MARK: - Staged Frame Preview & Floating Capsule Composer

    private func stagedFramePreviewBar(_ thumb: UIImage) -> some View {
        HStack(spacing: 10) {
            Button {
                lightboxItem = IOSPlayerAIImageLightboxItem(
                    image: thumb,
                    caption: draft.stagedAttachment?.caption
                )
            } label: {
                Image(uiImage: thumb)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 68, height: 38)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.16), lineWidth: 0.6)
                    )
            }
            .buttonStyle(.plain)
            .accessibilityLabel("放大查看已截取画面")

            VStack(alignment: .leading, spacing: 2) {
                Text("已截取当前画面")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                Text(draft.stagedAttachment?.ocrFallbackText != nil ? "离线 OCR 已就绪 · 输入问题发送" : "输入想问的问题，或直接点发送识屏")
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.62))
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            Button {
                draft.clearStaged()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.52))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("移除截取画面")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.white.opacity(reduceTransparency ? 0.14 : 0.09))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.white.opacity(0.12), lineWidth: 0.6)
        )
    }

    private var composerBar: some View {
        let canSend = ai.isActiveProviderReady
            && (!draft.inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || draft.stagedAttachment != nil)
        let captureDisabled = isCapturingFrame || !ai.isActiveProviderReady || ai.isStreaming

        return HStack(alignment: .bottom, spacing: 8) {
            Button {
                Task { await captureAndStageOrSend() }
            } label: {
                Group {
                    if isCapturingFrame {
                        ProgressView().controlSize(.mini).tint(IOSPalette.accent)
                    } else {
                        Image(systemName: "viewfinder")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(captureDisabled ? .white.opacity(0.34) : IOSPalette.accent)
                    }
                }
                .frame(width: 32, height: 32)
                .background(
                    Circle().fill(
                        captureDisabled
                            ? Color.white.opacity(0.06)
                            : IOSPalette.accent.opacity(0.18)
                    )
                )
                .overlay(
                    Circle().strokeBorder(
                        captureDisabled ? Color.clear : IOSPalette.accent.opacity(0.35),
                        lineWidth: 0.6
                    )
                )
            }
            .buttonStyle(IOSAIPressableStyle(pressedScale: 0.90))
            .disabled(captureDisabled)
            .accessibilityLabel("截帧问 AI")
            .accessibilityIdentifier("ios-player-ai-capture-button")

            TextField(
                draft.stagedAttachment != nil ? "关于这一帧想问什么？" : "问问\(ai.activePersona.name)…",
                text: $draft.inputText,
                axis: .vertical
            )
            .font(.subheadline)
            .foregroundStyle(.white)
            .tint(IOSPalette.accent)
            .lineLimit(1...3)
            .focused($inputFocused)
            .disabled(!ai.isActiveProviderReady)
            .padding(.vertical, 5)

            if ai.isStreaming {
                Button {
                    ai.stopStreaming()
                } label: {
                    Image(systemName: "stop.fill")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.black)
                        .frame(width: 32, height: 32)
                        .background(Circle().fill(.white))
                }
                .buttonStyle(IOSAIPressableStyle(pressedScale: 0.88))
                .accessibilityLabel("停止生成")
                .transition(.scale(scale: 0.8).combined(with: .opacity))
            } else {
                Button {
                    let text = draft.inputText.trimmingCharacters(in: .whitespacesAndNewlines)
                    let attachment = draft.stagedAttachment
                    inputFocused = false
                    withAnimation(IOSAIMotion.animation(.snappy, reduceMotion: reduceMotion)) {
                        draft.inputText = ""
                        draft.clearStaged()
                    }
                    let finalPrompt = text.isEmpty && attachment != nil
                        ? "帮我看看当前这一帧画面：认一下角色、场景或画面里的日文/细节"
                        : text
                    isAutoFollowEnabled = true
                    ai.sendMessage(finalPrompt, pageContext: playerContext, imageAttachment: attachment)
                } label: {
                    Image(systemName: "arrow.up")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(canSend ? .white : .white.opacity(0.36))
                        .frame(width: 32, height: 32)
                        .background(Circle().fill(canSend ? IOSPalette.accent : Color.white.opacity(0.11)))
                }
                .buttonStyle(IOSAIPressableStyle(pressedScale: 0.88))
                .disabled(!canSend)
                .accessibilityLabel("发送")
                .transition(.scale(scale: 0.8).combined(with: .opacity))
            }
        }
        .animation(IOSAIMotion.animation(.snappy, reduceMotion: reduceMotion), value: ai.isStreaming)
        .animation(IOSAIMotion.animation(.snappy, reduceMotion: reduceMotion), value: canSend)
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(Color.white.opacity(reduceTransparency ? 0.14 : 0.10))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.6)
        )
        .padding(.horizontal, 12)
        .padding(.top, 4)
        .padding(.bottom, isDockedLandscape ? 10 : 12)
    }

    private func captureAndStageOrSend() async {
        isCapturingFrame = true
        draft.captureFeedback = nil
        defer { isCapturingFrame = false }

        guard let cgImage = await onCaptureFrame() else {
            draft.captureFeedback = "暂未获取到当前视频帧，请待画面出图后再试。"
            return
        }

        let profile = ai.activeProfile
        let willUseVision = profile.currentModelDescriptor.supportsVision || profile.providerKind == .deepseek
        let currentSec = currentTimeSecondsProvider()
        let caption = "《\(subject.title)》\(episodeLabel) \(String(format: "%02d:%02d", currentSec / 60, currentSec % 60))"
        guard let attachment = await IOSPlayerFrameBridge.prepareAttachment(
            from: cgImage,
            caption: caption,
            needsOCRFallback: !willUseVision
        ) else {
            draft.captureFeedback = "画面压缩失败，请重试。"
            return
        }

        if ai.confirmBeforeSendingScreenshot {
            captureHapticTrigger &+= 1
            if !reduceMotion {
                withAnimation(.easeOut(duration: 0.10)) {
                    captureFlashVisible = true
                }
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(120))
                    withAnimation(.easeOut(duration: 0.22)) {
                        captureFlashVisible = false
                    }
                }
            }
            withAnimation(IOSAIMotion.animation(.snappy, reduceMotion: reduceMotion)) {
                draft.stagedAttachment = attachment
                draft.stagedThumbnail = UIImage(cgImage: cgImage)
            }
        } else {
            captureHapticTrigger &+= 1
            isAutoFollowEnabled = true
            ai.sendMessage(
                "帮我看看当前这一帧画面：认一下角色、场景或画面里的日文/细节",
                pageContext: playerContext,
                imageAttachment: attachment
            )
        }
    }
}

private struct IOSPlayerStreamFollowObserver: View {
    let activeStream: AIActiveStreamState
    let onAdvance: () -> Void

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onChange(of: activeStream.textUpdateTick) { _, _ in
                onAdvance()
            }
    }
}

// MARK: - Compact Message Row

private struct IOSPlayerCompactMessageRow: View {
    @Bindable var model: AppModel
    let message: AIMessageRecord
    let speakerPersona: AIPersona
    let showSpeakerHeader: Bool
    let currentSubjectID: String
    let activeStream: AIActiveStreamState?
    let fallbackActiveToolStatus: String?
    let hasRecentUserImage: Bool
    let canRetry: Bool
    let onRetry: () -> Void
    let onSendFollowUp: (String) -> Void
    let onPreviewImage: (UIImage, String?) -> Void

    @Environment(\.dokiReduceTransparency) private var reduceTransparency
    @Environment(\.dokiReduceMotion) private var reduceMotion
    @State private var isProcessExpanded = false

    private var isLiveStreamBound: Bool {
        message.state == .streaming && activeStream?.messageID == message.id
    }

    private var liveVisibleText: String {
        if isLiveStreamBound, let stream = activeStream {
            return stream.content
        }
        return message.visibleText
    }

    private var liveReasoningText: String {
        if isLiveStreamBound, let stream = activeStream {
            return stream.reasoningContent
        }
        return message.reasoningContent ?? ""
    }

    private var liveToolNotes: [String] {
        if isLiveStreamBound, let stream = activeStream, !stream.toolStatusNotes.isEmpty {
            return stream.toolStatusNotes
        }
        return message.toolStatusNotes
    }

    private var liveActiveToolStatus: String? {
        guard message.state == .streaming else { return nil }
        if isLiveStreamBound, let stream = activeStream {
            return stream.activeToolStatus ?? fallbackActiveToolStatus
        }
        return fallbackActiveToolStatus
    }

    var body: some View {
        if message.role == .user {
            userMessageBody
        } else {
            assistantMessageBody
        }
    }

    private var userMessageBody: some View {
        HStack {
            Spacer(minLength: 42)
            VStack(alignment: .trailing, spacing: 6) {
                if let att = message.imageAttachment,
                   let img = IOSPlayerAttachmentImageCache.image(for: message.id, base64Data: att.base64Data) {
                    Button {
                        onPreviewImage(img, att.caption)
                    } label: {
                        Image(uiImage: img)
                            .resizable()
                            .scaledToFill()
                            .frame(width: 164, height: 92)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .strokeBorder(Color.white.opacity(0.16), lineWidth: 0.6)
                            )
                    }
                    .buttonStyle(IOSAIPressableStyle(pressedScale: 0.97))
                    .accessibilityLabel("放大查看已发送截帧")
                }

                Text(message.visibleText)
                    .font(.subheadline)
                    .foregroundStyle(IOSAIChatStyle.userBubbleText(scheme: .dark))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8.5)
                    .background(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(IOSAIChatStyle.userBubbleFill(scheme: .dark, reduceTransparency: reduceTransparency))
                    )
                    .contextMenu {
                        Button {
                            UIPasteboard.general.string = message.visibleText
                        } label: {
                            Label("复制内容", systemImage: "doc.on.doc")
                        }
                    }
            }
        }
    }

    private var assistantMessageBody: some View {
        let visibleText = liveVisibleText
        let reasoning = liveReasoningText
        let toolNotes = liveToolNotes
        let activeTool = liveActiveToolStatus
        let showsProcessHeader = !reasoning.isEmpty
            || !toolNotes.isEmpty
            || activeTool != nil
            || (message.state == .streaming && visibleText.isEmpty)

        return VStack(alignment: .leading, spacing: 7) {
            if showSpeakerHeader {
                HStack(spacing: 6) {
                    IOSAIAvatar(persona: speakerPersona, size: 18)
                    Text(speakerPersona.name)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.68))
                }
                .padding(.leading, 2)
            }

            if showsProcessHeader {
                IOSPlayerCompactProcessHeader(
                    reasoning: reasoning,
                    toolStatusNotes: toolNotes,
                    activeToolStatus: activeTool,
                    isStreaming: message.state == .streaming,
                    hasVisibleReply: !visibleText.isEmpty,
                    hasRecentUserImage: hasRecentUserImage,
                    isExpanded: $isProcessExpanded,
                    reduceMotion: reduceMotion
                )
            }

            if !visibleText.isEmpty {
                IOSAIMarkdownView(
                    text: visibleText,
                    scheme: .dark,
                    style: .compact,
                    expandsToFullWidth: !message.richCards.isEmpty || visibleText.count > 24
                )
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(Color.white.opacity(reduceTransparency ? 0.13 : 0.085))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.5)
                )
                .contextMenu {
                    Button {
                        UIPasteboard.general.string = visibleText
                    } label: {
                        Label("复制回复", systemImage: "doc.on.doc")
                    }
                    Button {
                        onSendFollowUp("能针对刚才这段再展开细说一下吗？")
                    } label: {
                        Label("继续展开讲讲", systemImage: "text.bubble")
                    }
                }
            }

            if message.state != .streaming && !message.richCards.isEmpty {
                IOSPlayerCompactRichCards(
                    model: model,
                    cards: message.richCards,
                    currentSubjectID: currentSubjectID,
                    reduceTransparency: reduceTransparency,
                    onSendFollowUp: onSendFollowUp
                )
                .iosAIRichCardsEntrance()
            }

            if case .failed(let err) = message.state {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.circle.fill")
                        .font(.caption2)
                        .foregroundStyle(.red)
                    Text(err)
                        .font(.caption2)
                        .foregroundStyle(.red.opacity(0.92))
                        .lineLimit(2)
                    if canRetry {
                        Button("重试", action: onRetry)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(IOSPalette.accent)
                            .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 4)
            }
        }
    }
}

// MARK: - Collapsible Thinking & Tool Process Header

private struct IOSPlayerCompactProcessHeader: View {
    let reasoning: String
    let toolStatusNotes: [String]
    let activeToolStatus: String?
    let isStreaming: Bool
    let hasVisibleReply: Bool
    let hasRecentUserImage: Bool
    @Binding var isExpanded: Bool
    let reduceMotion: Bool

    private var hasReasoning: Bool { !reasoning.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var hasExpandableDetails: Bool { hasReasoning || !toolStatusNotes.isEmpty }
    private var isActive: Bool { isStreaming && (activeToolStatus != nil || !hasVisibleReply) }

    private var summaryTitle: String {
        let toolCount = toolStatusNotes.count
        if let activeToolStatus, !activeToolStatus.isEmpty {
            return toolCount > 0 ? "\(activeToolStatus)（已完成 \(toolCount) 项）" : activeToolStatus
        }
        if isStreaming && !hasVisibleReply {
            if hasReasoning {
                return toolCount > 0 ? "思考中 · 已查 \(toolCount) 项" : "深度思考中…"
            }
            if toolCount > 0 {
                return "正在整理回复 · 已查 \(toolCount) 项"
            }
            return hasRecentUserImage ? "正在看图分析…" : "正在思考…"
        }
        if hasReasoning && toolCount > 0 {
            return "已思考 · 查了 \(toolCount) 项资料"
        }
        if hasReasoning {
            return "已深度思考"
        }
        return "查了 \(toolCount) 项资料"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if hasExpandableDetails {
                Button {
                    withAnimation(IOSAIMotion.animation(.snappy, reduceMotion: reduceMotion)) {
                        isExpanded.toggle()
                    }
                } label: {
                    headerPill(showChevron: true)
                }
                .buttonStyle(IOSAIPressableStyle(pressedScale: 0.98))
                .accessibilityIdentifier("ios-player-ai-process-toggle")
            } else {
                headerPill(showChevron: false)
            }

            if isExpanded && hasExpandableDetails {
                VStack(alignment: .leading, spacing: 7) {
                    if !toolStatusNotes.isEmpty || activeToolStatus != nil {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(Array(toolStatusNotes.enumerated()), id: \.offset) { _, note in
                                HStack(alignment: .firstTextBaseline, spacing: 6) {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 8.5, weight: .bold))
                                        .foregroundStyle(IOSPalette.accent)
                                        .frame(width: 10)
                                    Text(note)
                                        .font(.caption2)
                                        .foregroundStyle(.white.opacity(0.68))
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                            if let activeToolStatus, !activeToolStatus.isEmpty {
                                HStack(alignment: .center, spacing: 6) {
                                    IOSAIProcessPulseDot(tint: IOSPalette.accent, size: 5)
                                        .frame(width: 10)
                                    Text(activeToolStatus)
                                        .font(.caption2.weight(.medium))
                                        .foregroundStyle(.white.opacity(0.84))
                                }
                            }
                        }
                    }

                    if hasReasoning {
                        if !toolStatusNotes.isEmpty || activeToolStatus != nil {
                            Rectangle()
                                .fill(Color.white.opacity(0.08))
                                .frame(height: 0.5)
                        }
                        ScrollView {
                            Text(reasoning)
                                .font(.caption2)
                                .foregroundStyle(.white.opacity(0.62))
                                .lineSpacing(3)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(maxHeight: 112)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.white.opacity(0.055))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.08), lineWidth: 0.5)
                )
                .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .top)))
            }
        }
    }

    private func headerPill(showChevron: Bool) -> some View {
        HStack(spacing: 6) {
            if isActive {
                IOSAIProcessPulseDot(tint: IOSPalette.accent, size: 5.5)
            } else {
                Image(systemName: hasReasoning ? "sparkles" : "checkmark.circle")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(hasReasoning ? .white.opacity(0.58) : IOSPalette.accent)
            }

            if isActive {
                IOSAIShimmerText(
                    text: summaryTitle,
                    font: .caption2.weight(.medium),
                    baseColor: .white.opacity(0.70)
                )
                .lineLimit(1)
            } else {
                Text(summaryTitle)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.white.opacity(0.62))
                    .lineLimit(1)
            }

            if showChevron {
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.42))
                    .rotationEffect(.degrees(isExpanded ? 180 : 0))
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 4.5)
        .background(Capsule().fill(Color.white.opacity(0.065)))
    }
}

// MARK: - Integrated Compact Entity Cards (Poster Rail + In-Player Actions)

private struct IOSPlayerCompactRichCards: View {
    @Bindable var model: AppModel
    let cards: [AIRichCard]
    let currentSubjectID: String
    let reduceTransparency: Bool
    let onSendFollowUp: (String) -> Void

    private struct SubjectGroup: Identifiable {
        let section: AISubjectCardSection
        let label: String?
        let cards: [AISubjectCardData]
        var id: String { section.rawValue + "|" + (label ?? "") }
    }

    private enum CompactPanel: Identifiable {
        case integratedCredit(AICreditCardData, SubjectGroup)
        case integratedStudio(AIStudioCardData, SubjectGroup)
        case credits([AICreditCardData])
        case studios([AIStudioCardData])
        case subjects(SubjectGroup)
        case specialty(AIRichCard)

        var id: String {
            switch self {
            case .integratedCredit(let c, let g): "ic:\(c.id):\(g.id)"
            case .integratedStudio(let st, let g): "is:\(st.id):\(g.id)"
            case .credits: "credits"
            case .studios: "studios"
            case .subjects(let g): "subjects:\(g.id)"
            case .specialty(let c): "spec:\(c.id)"
            }
        }
    }

    private var orderedPanels: [CompactPanel] {
        let creditCards: [AICreditCardData] = cards.compactMap {
            if case .credit(let c) = $0 { return c }
            return nil
        }
        let studioCards: [AIStudioCardData] = cards.compactMap {
            if case .studio(let s) = $0 { return s }
            return nil
        }
        let subjectCards: [AISubjectCardData] = cards.compactMap {
            if case .subject(let s) = $0 { return s }
            return nil
        }

        var groupOrder: [String] = []
        var groupBuckets: [String: (AISubjectCardSection, String?, [AISubjectCardData])] = [:]
        for s in subjectCards {
            let section = s.section ?? .related
            let label = s.groupLabel?.trimmingCharacters(in: .whitespacesAndNewlines)
            let key = section.rawValue + "|" + (label?.isEmpty == false ? label! : "")
            if groupBuckets[key] == nil {
                groupOrder.append(key)
                groupBuckets[key] = (section, label?.isEmpty == false ? label : nil, [])
            }
            groupBuckets[key]?.2.append(s)
        }
        let groups: [SubjectGroup] = groupOrder.compactMap { key in
            guard let b = groupBuckets[key] else { return nil }
            return SubjectGroup(section: b.0, label: b.1, cards: b.2)
        }
        let groupsByID = Dictionary(uniqueKeysWithValues: groups.map { ($0.id, $0) })

        let soleCredit = creditCards.count == 1 ? creditCards.first : nil
        let soleCreditGroup: SubjectGroup? = {
            guard let credit = soleCredit else { return nil }
            let creditKey = SubjectSearch.key(credit.name)
            return groups.first { g in
                g.section == .credit && (g.label == nil || SubjectSearch.key(g.label ?? "") == creditKey)
            } ?? (groups.count == 1 ? groups.first : nil)
        }()

        let soleStudio = studioCards.count == 1 ? studioCards.first : nil
        let soleStudioGroup: SubjectGroup? = {
            guard let studio = soleStudio else { return nil }
            let studioKey = SubjectSearch.key(studio.name)
            return groups.first { g in
                g.section == .studio && (g.label == nil || SubjectSearch.key(g.label ?? "") == studioKey)
            } ?? (groups.count == 1 && soleCredit == nil ? groups.first : nil)
        }()

        var result: [CompactPanel] = []
        var emittedCredit = false
        var emittedStudio = false
        var emittedSubjects = Set<String>()

        for card in cards {
            switch card {
            case .credit:
                guard !emittedCredit, !creditCards.isEmpty else { continue }
                emittedCredit = true
                if let credit = soleCredit, let group = soleCreditGroup {
                    emittedSubjects.insert(group.id)
                    result.append(.integratedCredit(credit, group))
                } else {
                    result.append(.credits(creditCards))
                }
            case .studio:
                guard !emittedStudio, !studioCards.isEmpty else { continue }
                emittedStudio = true
                if let studio = soleStudio, let group = soleStudioGroup {
                    emittedSubjects.insert(group.id)
                    result.append(.integratedStudio(studio, group))
                } else {
                    result.append(.studios(studioCards))
                }
            case .subject(let s):
                let section = s.section ?? .related
                let label = s.groupLabel?.trimmingCharacters(in: .whitespacesAndNewlines)
                let key = section.rawValue + "|" + (label?.isEmpty == false ? label! : "")
                if emittedSubjects.insert(key).inserted, let group = groupsByID[key] {
                    result.append(.subjects(group))
                }
            default:
                result.append(.specialty(card))
            }
        }
        return result
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(orderedPanels) { panel in
                switch panel {
                case .integratedCredit(let credit, let group):
                    integratedCreditCard(credit: credit, group: group)
                case .integratedStudio(let studio, let group):
                    integratedStudioCard(studio: studio, group: group)
                case .credits(let credits):
                    creditChipsRail(credits)
                case .studios(let studios):
                    studioChipsRail(studios)
                case .subjects(let group):
                    standaloneSubjectsPanel(group)
                case .specialty(let card):
                    specialtyCompactCard(card)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("ios-player-ai-compact-cards")
    }

    // MARK: - Integrated Archive Cards

    private func integratedCreditCard(credit: AICreditCardData, group: SubjectGroup) -> some View {
        let prioritized = prioritizeSubjects(group.cards)
        return VStack(alignment: .leading, spacing: 8) {
            Menu {
                Button {
                    onSendFollowUp("再多给我聊聊\(credit.isCharacter ? "角色" : "影人/声优")「\(credit.name)」的代表作和亮点")
                } label: {
                    Label("深入聊聊 \(credit.name)", systemImage: "text.bubble")
                }
                Button {
                    UIPasteboard.general.string = credit.name
                } label: {
                    Label("复制名称", systemImage: "doc.on.doc")
                }
            } label: {
                HStack(spacing: 9) {
                    compactArtwork(
                        urlString: credit.avatarURL,
                        fallbackIcon: credit.isCharacter ? "person.fill" : "mic.fill",
                        alignment: .top,
                        placeholder: .personBust
                    )
                    .frame(width: 32, height: 32)
                    .clipShape(Circle())
                    .overlay(Circle().strokeBorder(Color.white.opacity(0.14), lineWidth: 0.5))

                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 5) {
                            Text(credit.name)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                            Text(credit.isCharacter ? "角色" : "影人")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(IOSPalette.accent)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Capsule().fill(IOSPalette.accent.opacity(0.16)))
                        }
                        if let subtitle = credit.subtitle, !subtitle.isEmpty {
                            Text(subtitle)
                                .font(.caption2)
                                .foregroundStyle(.white.opacity(0.58))
                                .lineLimit(1)
                        } else {
                            Text("相关作品 · \(prioritized.count) 部")
                                .font(.caption2)
                                .foregroundStyle(.white.opacity(0.55))
                        }
                    }

                    Spacer(minLength: 4)

                    Image(systemName: "ellipsis")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.42))
                }
                .padding(.horizontal, 10)
                .padding(.top, 9)
                .contentShape(Rectangle())
            }
            .tint(.white)

            miniPosterRail(prioritized)
                .padding(.bottom, 9)
        }
        .background(cardSurface)
        .overlay(cardBorder)
        .accessibilityIdentifier("ios-player-ai-integrated-credit-card")
    }

    private func integratedStudioCard(studio: AIStudioCardData, group: SubjectGroup) -> some View {
        let prioritized = prioritizeSubjects(group.cards)
        return VStack(alignment: .leading, spacing: 8) {
            Menu {
                Button {
                    onSendFollowUp("再给我介绍一下「\(studio.name)」这家厂牌的风格和必看作品")
                } label: {
                    Label("深入聊聊 \(studio.name)", systemImage: "text.bubble")
                }
                Button {
                    UIPasteboard.general.string = studio.name
                } label: {
                    Label("复制厂牌名", systemImage: "doc.on.doc")
                }
            } label: {
                HStack(spacing: 9) {
                    compactArtwork(
                        urlString: studio.artworkURL,
                        fallbackIcon: "building.2.fill",
                        alignment: .center,
                        placeholder: .poster
                    )
                    .frame(width: 32, height: 32)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.12), lineWidth: 0.5)
                    )

                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 5) {
                            Text(studio.name)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                            Text("厂牌")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(IOSPalette.accent)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Capsule().fill(IOSPalette.accent.opacity(0.16)))
                        }
                        Text(studio.subtitle?.isEmpty == false ? studio.subtitle! : "代表作品 · \(prioritized.count) 部")
                            .font(.caption2)
                            .foregroundStyle(.white.opacity(0.58))
                            .lineLimit(1)
                    }

                    Spacer(minLength: 4)

                    Image(systemName: "ellipsis")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.42))
                }
                .padding(.horizontal, 10)
                .padding(.top, 9)
                .contentShape(Rectangle())
            }
            .tint(.white)

            miniPosterRail(prioritized)
                .padding(.bottom, 9)
        }
        .background(cardSurface)
        .overlay(cardBorder)
        .accessibilityIdentifier("ios-player-ai-integrated-studio-card")
    }

    private func standaloneSubjectsPanel(_ group: SubjectGroup) -> some View {
        let prioritized = prioritizeSubjects(group.cards)
        let title = group.cards.compactMap(\.listHeadline).first(where: { !$0.isEmpty })
            ?? (group.section == .search && group.cards.count <= 2 ? "相关作品" : group.section.title)
        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Text(title)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.68))
                Spacer(minLength: 4)
                Text("\(prioritized.count) 部")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.white.opacity(0.46))
            }
            .padding(.horizontal, 10)
            .padding(.top, 8)

            miniPosterRail(prioritized)
                .padding(.bottom, 9)
        }
        .background(cardSurface)
        .overlay(cardBorder)
    }

    // MARK: - Horizontal Mini Poster Rail

    private func prioritizeSubjects(_ items: [AISubjectCardData]) -> [AISubjectCardData] {
        // Put other notable works first when multiple cards are present so the user sees
        // fresh recommendations immediately, while keeping the currently playing title tagged.
        guard items.count > 1 else { return items }
        let others = items.filter { $0.id != currentSubjectID }
        let current = items.filter { $0.id == currentSubjectID }
        return others + current
    }

    private func miniPosterRail(_ items: [AISubjectCardData]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(items.prefix(6)) { item in
                    miniSubjectTile(item)
                }
            }
            .padding(.horizontal, 10)
        }
    }

    private func miniSubjectTile(_ item: AISubjectCardData) -> some View {
        let subject = model.subject(id: item.id)
        let isFollowed = subject.map { model.hasCollection(for: $0) } ?? false
        let followState = subject.map { model.resolvedFollowState(for: $0.id) }
        let isCurrent = item.id == currentSubjectID

        return Menu {
            Button {
                onSendFollowUp("简单给我介绍一下《\(item.title)》讲什么、值不值得看（别剧透）")
            } label: {
                Label("无剧透安利这部番", systemImage: "sparkles")
            }

            if let subject {
                Section("追番状态") {
                    ForEach([Subject.FollowState.planned, .watching, .completed], id: \.rawValue) { state in
                        Button {
                            model.setFollowState(subject, state: state)
                        } label: {
                            if isFollowed && followState == state {
                                Label(state.title, systemImage: "checkmark")
                            } else {
                                Text("标记为「\(state.title)」")
                            }
                        }
                    }
                }
            }

            Button {
                UIPasteboard.general.string = item.title
            } label: {
                Label("复制番名", systemImage: "doc.on.doc")
            }
        } label: {
            HStack(spacing: 8) {
                compactArtwork(
                    urlString: item.posterURL,
                    fallbackIcon: "tv",
                    alignment: .center,
                    placeholder: .poster
                )
                .frame(width: 36, height: 50)
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.5)
                )

                VStack(alignment: .leading, spacing: 3) {
                    Text(item.title)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.94))
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)

                    HStack(spacing: 5) {
                        if let rating = item.rating, rating > 0 {
                            HStack(spacing: 2) {
                                Image(systemName: "star.fill")
                                    .font(.system(size: 8.5))
                                    .foregroundStyle(IOSPalette.ratingGold)
                                Text(String(format: "%.1f", rating))
                                    .font(.caption2.monospacedDigit().weight(.semibold))
                                    .foregroundStyle(.white.opacity(0.84))
                            }
                        }

                        if isCurrent {
                            Text("正在看")
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(IOSPalette.accent)
                                .padding(.horizontal, 4.5)
                                .padding(.vertical, 1)
                                .background(Capsule().fill(IOSPalette.accent.opacity(0.18)))
                        } else if isFollowed, let followState {
                            Text(followState.title)
                                .font(.system(size: 9.5, weight: .medium))
                                .foregroundStyle(IOSPalette.accent.opacity(0.92))
                        } else if let year = item.year, year > 0 {
                            Text(String(year))
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.white.opacity(0.52))
                        }
                    }
                }

                Spacer(minLength: 0)
            }
            .padding(6.5)
            .frame(width: 168, height: 63, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(Color.white.opacity(reduceTransparency ? 0.10 : 0.065))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(
                        isCurrent ? IOSPalette.accent.opacity(0.32) : Color.white.opacity(0.08),
                        lineWidth: 0.6
                    )
            )
        }
        .tint(.white)
        .accessibilityLabel("作品 \(item.title)")
    }

    // MARK: - Standalone Credit / Studio Chips & Specialty Cards

    private func creditChipsRail(_ credits: [AICreditCardData]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(credits.prefix(6)) { credit in
                    Menu {
                        Button {
                            onSendFollowUp("介绍一下\(credit.isCharacter ? "角色" : "影人/声优")「\(credit.name)」")
                        } label: {
                            Label("聊聊 \(credit.name)", systemImage: "text.bubble")
                        }
                        Button {
                            UIPasteboard.general.string = credit.name
                        } label: {
                            Label("复制名称", systemImage: "doc.on.doc")
                        }
                    } label: {
                        HStack(spacing: 8) {
                            compactArtwork(
                                urlString: credit.avatarURL,
                                fallbackIcon: credit.isCharacter ? "person.fill" : "mic.fill",
                                alignment: .top,
                                placeholder: .personBust
                            )
                            .frame(width: 30, height: 30)
                            .clipShape(Circle())

                            VStack(alignment: .leading, spacing: 1) {
                                Text(credit.name)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.white)
                                    .lineLimit(1)
                                Text(credit.subtitle?.isEmpty == false ? credit.subtitle! : (credit.isCharacter ? "角色" : "影人/声优"))
                                    .font(.caption2)
                                    .foregroundStyle(.white.opacity(0.56))
                                    .lineLimit(1)
                            }
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 7)
                        .background(cardSurface)
                        .overlay(cardBorder)
                    }
                    .tint(.white)
                }
            }
        }
    }

    private func studioChipsRail(_ studios: [AIStudioCardData]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(studios.prefix(6)) { studio in
                    Menu {
                        Button {
                            onSendFollowUp("介绍一下动画厂牌「\(studio.name)」的代表作品")
                        } label: {
                            Label("聊聊 \(studio.name)", systemImage: "text.bubble")
                        }
                        Button {
                            UIPasteboard.general.string = studio.name
                        } label: {
                            Label("复制厂牌名", systemImage: "doc.on.doc")
                        }
                    } label: {
                        HStack(spacing: 8) {
                            compactArtwork(
                                urlString: studio.artworkURL,
                                fallbackIcon: "building.2.fill",
                                alignment: .center,
                                placeholder: .poster
                            )
                            .frame(width: 28, height: 28)
                            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))

                            VStack(alignment: .leading, spacing: 1) {
                                Text(studio.name)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.white)
                                    .lineLimit(1)
                                Text(studio.subtitle?.isEmpty == false ? studio.subtitle! : "动画厂牌")
                                    .font(.caption2)
                                    .foregroundStyle(.white.opacity(0.56))
                                    .lineLimit(1)
                            }
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 7)
                        .background(cardSurface)
                        .overlay(cardBorder)
                    }
                    .tint(.white)
                }
            }
        }
    }

    @ViewBuilder
    private func specialtyCompactCard(_ card: AIRichCard) -> some View {
        let info: (icon: String, title: String, subtitle: String?) = {
            switch card {
            case .sourceCandidate(let sc):
                return ("antenna.radiowaves.left.and.right", "片源订阅 · \(sc.suggestedName)", "\(sc.usableRuleCount) 站可用 · 可在主看板娘页一键订阅")
            case .sourceDoctor(let sd):
                return ("stethoscope", "片源医生 · \(sd.headline)", sd.detail)
            case .seriesRoadmap(let rm):
                return ("list.number", "系列路线图 · 《\(rm.seriesTitle)》", "共 \(rm.steps.count) 部 · \(rm.steps.prefix(2).map(\.title).joined(separator: " → "))")
            case .castOverlap(let co):
                return ("person.2.fill", "声优/Staff 羁绊 · \(co.items.count) 位", co.items.prefix(3).map(\.personName).joined(separator: "、"))
            case .reviewDraft(let rd):
                return ("square.and.pencil", "短评草稿 · 《\(rd.subjectTitle)》", rd.draftText)
            case .watchReport(let wr):
                return ("chart.bar.fill", wr.periodTitle, wr.headline)
            default:
                return ("sparkles", "相关卡片", nil)
            }
        }()

        HStack(alignment: .top, spacing: 9) {
            Image(systemName: info.icon)
                .font(.caption.weight(.semibold))
                .foregroundStyle(IOSPalette.accent)
                .frame(width: 24, height: 24)
                .background(Circle().fill(IOSPalette.accent.opacity(0.16)))

            VStack(alignment: .leading, spacing: 2) {
                Text(info.title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.92))
                    .lineLimit(1)
                if let subtitle = info.subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.58))
                        .lineLimit(2)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8.5)
        .background(cardSurface)
        .overlay(cardBorder)
    }

    // MARK: - Helpers

    private var cardSurface: some View {
        RoundedRectangle(cornerRadius: 14, style: .continuous)
            .fill(Color.white.opacity(reduceTransparency ? 0.11 : 0.065))
    }

    private var cardBorder: some View {
        RoundedRectangle(cornerRadius: 14, style: .continuous)
            .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.55)
    }

    @ViewBuilder
    private func compactArtwork(
        urlString: String?,
        fallbackIcon: String,
        alignment: Alignment,
        placeholder: DokiArtworkView.PlaceholderStyle
    ) -> some View {
        if let urlString, let url = URL(string: urlString) {
            DokiArtworkView(
                assetName: nil,
                title: "",
                accentHex: "FB7299",
                contentMode: .fill,
                remoteURL: url,
                imageAlignment: alignment,
                pixelLimit: 140,
                placeholderStyle: placeholder
            )
        } else {
            ZStack {
                Color.white.opacity(0.09)
                Image(systemName: fallbackIcon)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.58))
            }
        }
    }
}

/// Subtle, non-blocking watch-along reaction pill floated near top-trailing safe area
/// when the user explicitly turns on「陪看微吐槽」. Completely independent of danmaku!
struct IOSPlayerWatchAlongBubble: View {
    let cue: AIWatchAlongCue
    let onDismiss: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "sparkles")
                .font(.caption2.weight(.bold))
                .foregroundStyle(IOSPalette.accent)
            VStack(alignment: .leading, spacing: 1) {
                Text(cue.personaName)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.68))
                Text(cue.text)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.white)
                    .lineLimit(2)
            }
            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.white.opacity(0.55))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().fill(Color.black.opacity(0.45)).allowsHitTesting(false))
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.16), lineWidth: 0.7))
        .shadow(color: .black.opacity(0.32), radius: 10, y: 3)
        .environment(\.colorScheme, .dark)
        .accessibilityIdentifier("ios-player-watchalong-bubble")
    }
}
#endif
