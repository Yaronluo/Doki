#if os(macOS)
import SwiftUI
import AppKit
import Observation
import DokiCore
import DokiUI
import DokiAI
import DokiAppCore

/// Shared draft holder lifted into `MacPlayerScreen` so closing/reopening the AI drawer
/// within the same episode preserves unsent prompts and staged frames.
@MainActor
@Observable
final class MacPlayerAICompanionDraftState {
    var inputText: String = ""
    var stagedAttachment: AIImageAttachment?
    var stagedThumbnail: NSImage?
    var captureFeedback: String?

    func clearStaged() {
        stagedAttachment = nil
        stagedThumbnail = nil
        captureFeedback = nil
    }
}

private struct MacPlayerAIImageLightboxItem: Identifiable {
    let id = UUID()
    let image: NSImage
    let caption: String?
}

/// Dark cinema right-side companion drawer inside `MacPlayerScreen` (parity with
/// `IOSPlayerAICompanionDrawer`): single-row avatar header with native overflow menu
/// (watch-along toggle / recap / new topic / AI settings), feathered message stream
/// sliced by current anime, collapsible thinking/tool header, horizontal mini entity
/// poster cards with non-disruptive in-player actions, and floating capsule composer
/// with one-click live frame shutter.
struct MacPlayerAICompanionDrawer: View {
    @Bindable var model: AppModel
    @Bindable var draft: MacPlayerAICompanionDraftState
    let subject: Subject
    let episode: Episode
    let allEpisodes: [Episode]
    let episodeLabel: String
    let currentTimeSecondsProvider: () -> Int
    let reduceTransparency: Bool
    let onCaptureFrame: () async -> CGImage?
    var onSeekToTime: ((Int) -> Void)? = nil
    let onOpenAISettings: () -> Void
    let onClose: () -> Void

    @Environment(\.dokiReduceMotion) private var reduceMotion

    @State private var isCapturingFrame = false
    @State private var isAutoFollowEnabled = true
    @State private var isNearBottom = true
    @State private var isAwayFromBottom = false
    @State private var scrollPhase: ScrollPhase = .idle
    @State private var scrollToBottomTrigger = 0
    @State private var lightboxItem: MacPlayerAIImageLightboxItem?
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

    private var slicedMessages: [AIMessageRecord] {
        ai.playerMessages(forSubjectID: subject.id)
    }

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider().overlay(Color.white.opacity(0.10))

            if !ai.isActiveProviderReady {
                unconfiguredState
            } else if slicedMessages.isEmpty {
                emptyQuickPromptsState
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
            }

            if let thumb = draft.stagedThumbnail {
                stagedFramePreviewBar(thumb)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 6)
            }

            composerBar
        }
        .sheet(item: $lightboxItem) { item in
            MacAIImageLightboxSheet(image: item.image, caption: item.caption) {
                lightboxItem = nil
            }
        }
        .onAppear {
            ai.openPlayerConversation(context: playerContext)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("mac-player-ai-drawer")
    }

    // MARK: - Single-Row Header

    private var headerBar: some View {
        HStack(spacing: 10) {
            ZStack {
                SharedAIAvatar(persona: ai.activePersona, size: 30)
                SharedAIAvatarAuraRing(size: 28, isActive: ai.isStreaming)
            }

            VStack(alignment: .leading, spacing: 1) {
                Text(ai.activePersona.name)
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text("\(episodeLabel) · 陪看中")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.white.opacity(0.60))
                    .lineLimit(1)
            }

            Spacer(minLength: 6)

            Menu {
                Toggle("陪看微吐槽气泡", isOn: Binding(
                    get: { ai.watchAlongBubblesEnabled },
                    set: { ai.watchAlongBubblesEnabled = $0 }
                ))

                if ai.activeProfile.providerKind != .appleFoundation {
                    Toggle("深度思考", isOn: Binding(
                        get: { ai.activeProfile.thinkingEnabled },
                        set: { enabled in ai.updateActiveProfile { $0.thinkingEnabled = enabled } }
                    ))
                }

                Button {
                    triggerEpisodeRecap()
                } label: {
                    Label("前情回顾（防剧透）", systemImage: "clock.arrow.circlepath")
                }
                .disabled(!ai.isActiveProviderReady || ai.isStreaming)

                Button {
                    _ = ai.startNewTopic(
                        label: "陪看 · \(episodeLabel)",
                        kind: .playerWatchAlong,
                        context: playerContext
                    )
                } label: {
                    Label("开启新话题", systemImage: "plus.bubble")
                }

                Divider()

                Button {
                    onOpenAISettings()
                } label: {
                    Label("看板娘设置…", systemImage: "gearshape")
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(.white.opacity(0.82))
                    .frame(width: 28, height: 28)
                    .contentShape(Circle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("陪看选项")
            .accessibilityIdentifier("mac-player-ai-menu")

            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .bold))
            }
            .buttonStyle(MacCinemaIconButtonStyle(size: 28, reduceTransparency: reduceTransparency))
            .help("关闭陪看抽屉 (Esc)")
        }
        .padding(.horizontal, 14)
        .padding(.top, 14)
        .padding(.bottom, 10)
    }

    // MARK: - Unconfigured & Empty States

    private var unconfiguredState: some View {
        VStack(spacing: 12) {
            SharedAIAvatar(persona: ai.activePersona, size: 52)
            Text("尚未配置 AI 模型")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
            Text("配置模型后即可边看番边向 \(ai.activePersona.name) 提问、截帧问画面或开启微吐槽。")
                .font(.caption)
                .foregroundStyle(.white.opacity(0.65))
                .multilineTextAlignment(.center)
            Button("前往看板娘设置") {
                onOpenAISettings()
            }
            .buttonStyle(.borderedProminent)
            .tint(SharedAITheme.accent)
            .controlSize(.small)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptyQuickPromptsState: some View {
        let quickChips: [(icon: String, tint: Color, title: String, action: () -> Void)] = [
            ("camera.viewfinder", SharedAITheme.accent, "截当前画面问这是谁 / 什么梗", { Task { await captureCurrentFrame(autoSendPrompt: "帮我看看当前播放画面里的人物、场景或细节（注意防剧透）") } }),
            ("clock.arrow.circlepath", Color(dokiHex: "5B8CFF"), "前情回顾（防后续剧透）", { triggerEpisodeRecap() }),
            ("mic.fill", Color(dokiHex: "9B8CFF"), "这集声优和制作看点", { sendPlayerPrompt("无剧透聊聊《\(subject.title)》\(episodeLabel) 的主要声优、演出或制作看点") }),
            ("sparkles", MacDesignTokens.rating(for: .dark), "聊聊这集观感", { sendPlayerPrompt("我现在看到《\(subject.title)》\(episodeLabel)，无剧透陪我聊聊目前为止的剧情氛围") })
        ]

        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 5) {
                    Text("陪你一起看《\(subject.title)》")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.white)
                    Text("已自动锁定当前集数与进度，绝不剧透后续剧情。点左下角快门可直接截帧提问。")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.64))
                        .lineSpacing(3)
                }

                VStack(spacing: 8) {
                    ForEach(Array(quickChips.enumerated()), id: \.offset) { _, item in
                        MacPlayerAIQuickChipRow(
                            icon: item.icon,
                            tint: item.tint,
                            title: item.title,
                            action: item.action
                        )
                    }
                }
            }
            .padding(14)
        }
    }

    // MARK: - Feathered Compact Message Stream

    private struct PlayerScrollSnapshot: Equatable {
        let isNearBottom: Bool
        let isAwayFromBottom: Bool
    }

    private var compactMessageList: some View {
        let currentSlice = slicedMessages
        let lastID = currentSlice.last?.id
        return ScrollViewReader { proxy in
            ZStack(alignment: .bottomTrailing) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(currentSlice) { msg in
                            MacPlayerAICompactMessageRow(
                                model: model,
                                message: msg,
                                activeStream: (msg.id == lastID && msg.state == .streaming) ? ai.activeStream : nil,
                                reduceMotion: reduceMotion,
                                onPreviewImage: { img, cap in
                                    lightboxItem = MacPlayerAIImageLightboxItem(image: img, caption: cap)
                                },
                                onAskFollowUp: { prompt in
                                    sendPlayerPrompt(prompt)
                                },
                                onSeekToTime: onSeekToTime,
                                onDelete: {
                                    ai.deleteMessage(msg.id)
                                },
                                onRetry: { ai.retryLastMessage() }
                            )
                            .id(msg.id)
                        }

                        Color.clear
                            .frame(height: 8)
                            .id("mac-player-ai-bottom")
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                }
                .defaultScrollAnchor(.bottom, for: .initialOffset)
                .mask {
                    VStack(spacing: 0) {
                        LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom)
                            .frame(height: 8)
                        Rectangle().fill(.black)
                        LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
                            .frame(height: 8)
                    }
                }
                .onScrollPhaseChange { _, newPhase in
                    scrollPhase = newPhase
                    if newPhase == .interacting {
                        isAutoFollowEnabled = false
                    } else if newPhase == .idle && isNearBottom {
                        isAutoFollowEnabled = true
                    }
                }
                .onScrollGeometryChange(for: PlayerScrollSnapshot.self) { geo in
                    let visibleHeight = geo.containerSize.height - geo.contentInsets.top - geo.contentInsets.bottom
                    let maxOffset = max(0, geo.contentSize.height - visibleHeight)
                    let adjustedOffset = geo.contentOffset.y + geo.contentInsets.top
                    let dist = max(0, maxOffset - adjustedOffset)
                    return PlayerScrollSnapshot(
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
                        }
                    } else if scrollPhase == .idle && newSnap.isNearBottom {
                        isAutoFollowEnabled = true
                    }
                }
                .onAppear {
                    proxy.scrollTo("mac-player-ai-bottom", anchor: .bottom)
                }
                .onChange(of: currentSlice.count) { _, _ in
                    if isAutoFollowEnabled && scrollPhase == .idle {
                        proxy.scrollTo("mac-player-ai-bottom", anchor: .bottom)
                    }
                }
                .onChange(of: scrollToBottomTrigger) { _, _ in
                    isAutoFollowEnabled = true
                    isAwayFromBottom = false
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                        proxy.scrollTo("mac-player-ai-bottom", anchor: .bottom)
                    }
                }
                .background {
                    MacPlayerStreamAutoFollowObserver(activeStream: ai.activeStream) {
                        if ai.isStreaming && isAutoFollowEnabled && scrollPhase == .idle {
                            proxy.scrollTo("mac-player-ai-bottom", anchor: .bottom)
                        }
                    }
                }

                if isAwayFromBottom {
                    Button {
                        scrollToBottomTrigger &+= 1
                    } label: {
                        Image(systemName: "arrow.down")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.white)
                            .frame(width: 28, height: 28)
                            .background(Circle().fill(Color.black.opacity(0.72)))
                            .overlay(Circle().strokeBorder(Color.white.opacity(0.24), lineWidth: 0.7))
                    }
                    .buttonStyle(.plain)
                    .padding(.trailing, 12)
                    .padding(.bottom, 10)
                    .help("回到底部")
                }
            }
        }
    }

    // MARK: - Staged Frame Preview & Composer

    private func stagedFramePreviewBar(_ thumb: NSImage) -> some View {
        HStack(spacing: 8) {
            Button {
                lightboxItem = MacPlayerAIImageLightboxItem(image: thumb, caption: draft.stagedAttachment?.caption)
            } label: {
                Image(nsImage: thumb)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 56, height: 34)
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 1) {
                Text("已截取当前播放帧")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.white)
                Text(draft.stagedAttachment?.caption ?? episodeLabel)
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.60))
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            Button {
                draft.clearStaged()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.65))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
    }

    private var composerBar: some View {
        HStack(alignment: .bottom, spacing: 7) {
            Button {
                Task { await captureCurrentFrame(autoSendPrompt: nil) }
            } label: {
                if isCapturingFrame {
                    ProgressView()
                        .controlSize(.mini)
                        .tint(.white)
                        .frame(width: 28, height: 28)
                } else {
                    Image(systemName: "camera.viewfinder")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(draft.stagedAttachment != nil ? SharedAITheme.accent : .white.opacity(0.84))
                        .frame(width: 28, height: 28)
                        .background(Color.white.opacity(0.10), in: Circle())
                }
            }
            .buttonStyle(.plain)
            .disabled(isCapturingFrame || !ai.isActiveProviderReady)
            .help("截取当前画面提问")
            .accessibilityIdentifier("mac-player-ai-capture-frame")

            TextField(
                ai.isActiveProviderReady ? "边看边聊（Enter 发送）…" : "请先配置模型…",
                text: $draft.inputText,
                axis: .vertical
            )
            .textFieldStyle(.plain)
            .font(.subheadline)
            .foregroundStyle(.white)
            .lineLimit(1...4)
            .focused($inputFocused)
            .disabled(!ai.isActiveProviderReady)
            .onKeyPress(keys: [.return]) { press in
                if press.modifiers.contains(.shift) { return .ignored }
                if let textInput = NSApp.keyWindow?.firstResponder as? NSTextInputClient,
                   textInput.hasMarkedText() {
                    return .ignored
                }
                submitDraft()
                return .handled
            }
            .padding(.vertical, 4)
            .accessibilityIdentifier("mac-player-ai-input")

            if ai.isStreaming {
                Button {
                    ai.stopStreaming()
                } label: {
                    Image(systemName: "stop.fill")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 26, height: 26)
                        .background(Color.red.opacity(0.85), in: Circle())
                }
                .buttonStyle(.plain)
            } else {
                let canSend = ai.isActiveProviderReady
                    && (!draft.inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || draft.stagedAttachment != nil)
                Button {
                    submitDraft()
                } label: {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(canSend ? Color.white : Color.white.opacity(0.35))
                        .frame(width: 26, height: 26)
                        .background(
                            canSend ? AnyShapeStyle(SharedAITheme.sparkleGradient) : AnyShapeStyle(Color.white.opacity(0.12)),
                            in: Circle()
                        )
                }
                .buttonStyle(MacCardTapButtonStyle(pressedScale: 0.90, pressedOpacity: 0.90))
                .disabled(!canSend)
                .accessibilityIdentifier("mac-player-ai-send")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(Color.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(
                    inputFocused ? SharedAITheme.accent.opacity(0.55) : Color.white.opacity(0.14),
                    lineWidth: inputFocused ? 1 : 0.75
                )
        }
        .padding(.horizontal, 12)
        .padding(.top, 6)
        .padding(.bottom, 12)
    }

    // MARK: - Actions

    private func submitDraft() {
        let trimmed = draft.inputText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty || draft.stagedAttachment != nil else { return }
        let attachment = draft.stagedAttachment
        draft.inputText = ""
        draft.clearStaged()
        sendPlayerPrompt(trimmed.isEmpty ? "帮我看看当前截取的这一帧画面" : trimmed, attachment: attachment)
    }

    private func sendPlayerPrompt(_ prompt: String, attachment: AIImageAttachment? = nil) {
        isAutoFollowEnabled = true
        ai.sendMessage(
            prompt,
            pageContext: playerContext,
            imageAttachment: attachment
        )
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

    private func captureCurrentFrame(autoSendPrompt: String?) async {
        guard !isCapturingFrame else { return }
        isCapturingFrame = true
        draft.captureFeedback = nil
        defer { isCapturingFrame = false }

        guard let cgImage = await onCaptureFrame() else {
            draft.captureFeedback = "当前播放流暂未出帧，请稍候重试。"
            return
        }
        let sec = currentTimeSecondsProvider()
        let caption = "\(episodeLabel) · \(String(format: "%02d:%02d", max(0, sec / 60), max(0, sec % 60)))"
        let profile = ai.activeProfile
        let willUseVision = profile.currentModelDescriptor.supportsVision || profile.providerKind == .deepseek
        guard let attachment = await SharedAIImageCodec.prepareAttachment(
            from: cgImage,
            maxLongEdge: 1024,
            detail: "high",
            caption: caption,
            needsOCRFallback: !willUseVision
        ) else {
            draft.captureFeedback = "画面编码失败，请重试。"
            return
        }
        let nsImage = NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))

        if let autoSendPrompt, !ai.confirmBeforeSendingScreenshot {
            sendPlayerPrompt(autoSendPrompt, attachment: attachment)
        } else {
            draft.stagedAttachment = attachment
            draft.stagedThumbnail = nsImage
            if let autoSendPrompt, draft.inputText.isEmpty {
                draft.inputText = autoSendPrompt
            }
            inputFocused = true
        }
    }
}

private struct MacPlayerStreamAutoFollowObserver: View {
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

// MARK: - Compact Player Message Row & Mini Entity Poster Rail

private struct MacPlayerAICompactMessageRow: View {
    @Bindable var model: AppModel
    let message: AIMessageRecord
    let activeStream: AIActiveStreamState?
    let reduceMotion: Bool
    let onPreviewImage: (NSImage, String?) -> Void
    let onAskFollowUp: (String) -> Void
    var onSeekToTime: ((Int) -> Void)? = nil
    let onDelete: () -> Void
    let onRetry: () -> Void

    @State private var isReasoningExpanded = false
    @State private var isHoveringRow = false
    @State private var copiedRecently = false

    private var isActiveStreamRow: Bool {
        activeStream?.messageID == message.id && message.state == .streaming
    }

    private var liveText: String {
        if isActiveStreamRow, let activeStream { return activeStream.content }
        return message.visibleText
    }

    private var liveReasoning: String {
        if isActiveStreamRow, let activeStream { return activeStream.reasoningContent }
        return message.reasoningContent ?? ""
    }

    private var liveToolNotes: [String] {
        if isActiveStreamRow, let activeStream { return activeStream.toolStatusNotes }
        return message.toolStatusNotes
    }

    private var liveToolTraces: [AIToolTraceRecord] {
        if isActiveStreamRow, let activeStream { return activeStream.toolTraces }
        return message.toolTraces
    }

    private var liveActiveTool: String? {
        if isActiveStreamRow, let activeStream { return activeStream.activeToolStatus }
        return nil
    }

    var body: some View {
        if message.isTopicDivider {
            HStack(spacing: 8) {
                Rectangle().fill(Color.white.opacity(0.12)).frame(height: 0.5)
                Text(message.content)
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.45))
                Rectangle().fill(Color.white.opacity(0.12)).frame(height: 0.5)
            }
            .padding(.vertical, 4)
        } else if message.role == .user {
            HStack(alignment: .center, spacing: 6) {
                Spacer(minLength: 20)
                HStack(spacing: 4) {
                    Button {
                        SharedAIClipboard.copy(message.visibleText)
                        copiedRecently = true
                        Task { @MainActor in
                            try? await Task.sleep(for: .seconds(1.2))
                            copiedRecently = false
                        }
                    } label: {
                        Image(systemName: copiedRecently ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(.white.opacity(copiedRecently ? 0.95 : 0.65))
                            .frame(width: 22, height: 22)
                            .background(Color.white.opacity(0.10), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .help("复制消息")

                    Button(action: onDelete) {
                        Image(systemName: "trash")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(.white.opacity(0.65))
                            .frame(width: 22, height: 22)
                            .background(Color.white.opacity(0.10), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .help("删除消息")
                }
                .opacity(isHoveringRow || copiedRecently ? 1 : 0)
                .allowsHitTesting(isHoveringRow || copiedRecently)

                VStack(alignment: .trailing, spacing: 5) {
                    if let att = message.imageAttachment,
                       let nsImg = SharedAIAttachmentImageCache.image(for: message.id, base64Data: att.base64Data) {
                        Button {
                            onPreviewImage(nsImg, att.caption)
                        } label: {
                            Image(nsImage: nsImg)
                                .resizable()
                                .scaledToFill()
                                .frame(width: 170, height: 96)
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                    if !message.visibleText.isEmpty {
                        Text(message.visibleText)
                            .font(.subheadline)
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(Color(dokiHex: "7B3354").opacity(0.92), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                }
                .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .contextMenu {
                    Button {
                        SharedAIClipboard.copy(message.visibleText)
                    } label: {
                        Label("复制消息", systemImage: "doc.on.doc")
                    }
                    Button(role: .destructive, action: onDelete) {
                        Label("删除消息", systemImage: "trash")
                    }
                }
            }
            .onHover { isHoveringRow = $0 }
        } else if message.role == .assistant {
            VStack(alignment: .leading, spacing: 7) {
                if isActiveStreamRow || !liveReasoning.isEmpty || !liveToolNotes.isEmpty || !liveToolTraces.isEmpty {
                    SharedAIProcessSection(
                        reasoning: liveReasoning,
                        toolStatusNotes: liveToolNotes,
                        toolTraces: liveToolTraces,
                        activeToolStatus: liveActiveTool,
                        isStreaming: isActiveStreamRow,
                        hasVisibleReply: !liveText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                        isExpanded: $isReasoningExpanded,
                        scheme: .dark,
                        reduceMotion: reduceMotion,
                        onDarkPlayerSurface: true
                    )
                }

                if !liveText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    SharedAIMarkdownView(
                        text: liveText,
                        scheme: .dark,
                        style: .compact,
                        expandsToFullWidth: false,
                        onSeekToTime: onSeekToTime
                    )
                }

                if case .failed(let err) = message.state {
                    HStack(spacing: 6) {
                        Text(err).font(.caption2).foregroundStyle(.orange)
                        Button("重试", action: onRetry)
                            .font(.caption2.weight(.semibold))
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                    }
                }

                if !isActiveStreamRow && !message.richCards.isEmpty {
                    compactPlayerCards(message.richCards)
                }

                if !isActiveStreamRow {
                    HStack(spacing: 8) {
                        if !liveText.isEmpty {
                            Button {
                                SharedAIClipboard.copy(liveText)
                                copiedRecently = true
                                Task { @MainActor in
                                    try? await Task.sleep(for: .seconds(1.2))
                                    copiedRecently = false
                                }
                            } label: {
                                Label(copiedRecently ? "已复制" : "复制", systemImage: copiedRecently ? "checkmark" : "doc.on.doc")
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(.white.opacity(copiedRecently ? 0.95 : 0.62))
                            }
                            .buttonStyle(.plain)
                        }
                        Button(action: onDelete) {
                            Label("删除", systemImage: "trash")
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.white.opacity(0.62))
                        }
                        .buttonStyle(.plain)
                        Spacer(minLength: 0)
                    }
                    .padding(.top, 2)
                    .opacity(isHoveringRow || copiedRecently ? 1 : 0.45)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: isHoveringRow || copiedRecently)
                }
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .onHover { isHoveringRow = $0 }
            .contextMenu {
                if !liveText.isEmpty {
                    Button {
                        SharedAIClipboard.copy(liveText)
                    } label: {
                        Label("复制回复", systemImage: "doc.on.doc")
                    }
                }
                Button {
                    onAskFollowUp("针对刚才这段再展开说说（注意不要剧透后续）")
                } label: {
                    Label("继续展开讲讲", systemImage: "text.bubble")
                }
                Divider()
                Button(role: .destructive, action: onDelete) {
                    Label("删除消息", systemImage: "trash")
                }
            }
        }
    }

    @ViewBuilder
    private func compactPlayerCards(_ cards: [AIRichCard]) -> some View {
        let subjects: [AISubjectCardData] = cards.compactMap {
            if case .subject(let d) = $0 { return d }
            return nil
        }
        let credits: [AICreditCardData] = cards.compactMap {
            if case .credit(let d) = $0 { return d }
            return nil
        }
        let studios: [AIStudioCardData] = cards.compactMap {
            if case .studio(let d) = $0 { return d }
            return nil
        }
        let actionProposals: [AIActionProposalCardData] = cards.compactMap {
            if case .actionProposal(let d) = $0 { return d }
            return nil
        }
        let specialties: [AIRichCard] = cards.filter {
            switch $0 {
            case .sourceCandidate, .sourceDoctor, .seriesRoadmap, .castOverlap, .reviewDraft, .watchReport:
                return true
            default:
                return false
            }
        }

        VStack(alignment: .leading, spacing: 8) {
            if !actionProposals.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(actionProposals) { proposal in
                        SharedAIActionProposalCard(
                            model: model,
                            messageID: message.id,
                            proposal: proposal,
                            scheme: .dark,
                            isCompactDark: true
                        )
                    }
                }
            }

            if !credits.isEmpty || !studios.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(credits) { credit in
                            Button {
                                onAskFollowUp("展开说说「\(credit.name)」的代表角色和看点（不剧透当前番）")
                            } label: {
                                HStack(spacing: 7) {
                                    if let raw = credit.avatarURL, let url = URL(string: raw) {
                                        DokiArtworkView(
                                            assetName: nil,
                                            title: credit.name,
                                            accentHex: "FB7299",
                                            contentMode: .fill,
                                            remoteURL: url,
                                            imageAlignment: .top,
                                            pixelLimit: 120,
                                            placeholderStyle: .personBust
                                        )
                                        .frame(width: 28, height: 28)
                                        .clipShape(Circle())
                                    }
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(credit.name)
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(.white)
                                            .lineLimit(1)
                                        if let sub = credit.subtitle, !sub.isEmpty {
                                            Text(sub)
                                                .font(.caption2)
                                                .foregroundStyle(.white.opacity(0.62))
                                                .lineLimit(1)
                                        }
                                    }
                                }
                                .padding(.horizontal, 9)
                                .padding(.vertical, 6)
                                .background(Color.white.opacity(0.10), in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }

                        ForEach(studios) { studio in
                            Button {
                                onAskFollowUp("介绍一下动画厂牌「\(studio.name)」的制作风格和代表作")
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: "building.2.fill")
                                        .font(.caption2)
                                        .foregroundStyle(SharedAITheme.accent)
                                    Text(studio.name)
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.white)
                                        .lineLimit(1)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(Color.white.opacity(0.10), in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }

            if !subjects.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(subjects.prefix(8)) { item in
                            let existing = model.subject(id: item.id)
                            let followed = existing.map { model.hasCollection(for: $0) } ?? false
                            VStack(alignment: .leading, spacing: 5) {
                                ZStack(alignment: .topTrailing) {
                                    if let raw = item.posterURL, let url = URL(string: raw) {
                                        DokiArtworkView(
                                            assetName: nil,
                                            title: item.title,
                                            accentHex: "FB7299",
                                            contentMode: .fill,
                                            remoteURL: url,
                                            pixelLimit: 180,
                                            placeholderStyle: .poster
                                        )
                                        .frame(width: 78, height: 108)
                                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                    } else {
                                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            .fill(Color.white.opacity(0.10))
                                            .frame(width: 78, height: 108)
                                    }
                                    if let existing {
                                        let currentFollow = model.resolvedFollowState(for: existing.id)
                                        Menu {
                                            Button {
                                                model.setFollowState(existing, state: .planned)
                                            } label: {
                                                Label("想看", systemImage: followed && currentFollow == .planned ? "checkmark" : "bookmark")
                                            }
                                            Button {
                                                model.setFollowState(existing, state: .watching)
                                            } label: {
                                                Label("在看", systemImage: followed && currentFollow == .watching ? "checkmark" : "play.circle")
                                            }
                                            Button {
                                                model.setFollowState(existing, state: .completed)
                                            } label: {
                                                Label("已看", systemImage: followed && currentFollow == .completed ? "checkmark" : "checkmark.circle")
                                            }
                                        } label: {
                                            Image(systemName: followed ? "heart.fill" : "plus.circle.fill")
                                                .font(.caption)
                                                .foregroundStyle(followed ? SharedAITheme.accent : .white)
                                                .padding(4)
                                                .background(.black.opacity(0.55), in: Circle())
                                        }
                                        .menuStyle(.button)
                                        .buttonStyle(.plain)
                                        .menuIndicator(.hidden)
                                        .fixedSize()
                                        .padding(4)
                                        .help(followed ? "追番状态：\(currentFollow.title)" : "加入追番清单")
                                    }
                                }
                                Text(item.title)
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.white.opacity(0.92))
                                    .lineLimit(2)
                                    .frame(width: 78, alignment: .leading)
                            }
                            .contentShape(Rectangle())
                            .onTapGesture {
                                onAskFollowUp("简单介绍下《\(item.title)》，和当前这部有什么共同点？")
                            }
                        }
                    }
                }
            }

            if !specialties.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(specialties) { card in
                        compactSpecialtyCard(card)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func compactSpecialtyCard(_ card: AIRichCard) -> some View {
        let info: (icon: String, title: String, subtitle: String?, followUp: String?) = {
            switch card {
            case .seriesRoadmap(let sr):
                let chain = sr.steps.prefix(4).map(\.title).joined(separator: " → ")
                return ("map.fill", "系列路线 · \(sr.seriesTitle)", chain.isEmpty ? nil : chain, nil)
            case .castOverlap(let co):
                let names = co.items.prefix(3).map(\.personName).joined(separator: "、")
                return ("person.2.wave.2.fill", "声优羁绊 · \(co.items.count) 人重合", names.isEmpty ? nil : names, nil)
            case .watchReport(let wr):
                return ("chart.bar.xaxis", wr.periodTitle, "已看 \(wr.completedCount) · 在追 \(wr.watchingCount) · 想看 \(wr.plannedCount)", nil)
            case .sourceDoctor(let sd):
                return ("stethoscope", "片源诊断 · \(sd.subjectTitle)", sd.headline, nil)
            case .sourceCandidate(let sc):
                return ("globe", sc.suggestedName, "实测 \(sc.usableRuleCount) 个可用规则 · \(sc.formatSummary)", nil)
            case .reviewDraft(let rd):
                return ("square.and.pencil", "短评草稿 · 《\(rd.subjectTitle)》", rd.draftText, "帮我把这段短评再润色得更精炼一点")
            default:
                return ("sparkles", "相关卡片", nil, nil)
            }
        }()

        HStack(alignment: .top, spacing: 8) {
            Image(systemName: info.icon)
                .font(.caption.weight(.semibold))
                .foregroundStyle(SharedAITheme.accent)
                .frame(width: 22, height: 22)
                .background(Circle().fill(SharedAITheme.accent.opacity(0.18)))

            VStack(alignment: .leading, spacing: 2) {
                Text(info.title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.92))
                    .lineLimit(1)
                if let sub = info.subtitle, !sub.isEmpty {
                    Text(sub)
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.62))
                        .lineLimit(2)
                }
            }
            Spacer(minLength: 0)
            if case .reviewDraft(let rd) = card {
                Button("复制") {
                    SharedAIClipboard.copy(rd.draftText)
                    model.showToast("已复制短评草稿")
                }
                .font(.caption2.weight(.semibold))
                .buttonStyle(.bordered)
                .controlSize(.mini)
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7.5)
        .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.55)
        }
    }
}

// MARK: - Non-Intrusive Watch-Along Bubble

private struct MacPlayerAIQuickChipRow: View {
    let icon: String
    let tint: Color
    let title: String
    let action: () -> Void

    @Environment(\.dokiReduceMotion) private var reduceMotion
    @State private var hovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        Button(action: action) {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                        .fill(tint.opacity(hovering ? 0.28 : 0.18))
                    Image(systemName: icon)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(tint)
                }
                .frame(width: 26, height: 26)

                Text(title)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.white.opacity(hovering ? 1.0 : 0.92))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)

                Spacer(minLength: 4)

                Image(systemName: "arrow.up.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(hovering ? tint : .white.opacity(0.38))
                    .offset(
                        x: hovering && !reduceMotion ? 1.5 : 0,
                        y: hovering && !reduceMotion ? -1.5 : 0
                    )
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 9)
            .background(Color.white.opacity(hovering ? 0.12 : 0.075), in: shape)
            .overlay {
                shape.strokeBorder(Color.white.opacity(hovering ? 0.20 : 0.10), lineWidth: 0.65)
            }
            .contentShape(shape)
        }
        .buttonStyle(MacCardTapButtonStyle(pressedScale: 0.98, pressedOpacity: 0.92))
        .onHover { inside in
            if reduceMotion {
                hovering = inside
            } else {
                withAnimation(MacMotion.micro) {
                    hovering = inside
                }
            }
        }
    }
}

struct MacPlayerWatchAlongBubble: View {
    let persona: AIPersona
    let text: String
    let reduceTransparency: Bool
    let onTap: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            SharedAIAvatar(persona: persona, size: 28)

            VStack(alignment: .leading, spacing: 2) {
                Text(persona.name)
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(SharedAITheme.accent)
                Text(text)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.white.opacity(0.95))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            }

            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.white.opacity(0.55))
                    .frame(width: 20, height: 20)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .frame(maxWidth: 340, alignment: .leading)
        .macCinemaGlass(in: RoundedRectangle(cornerRadius: 16, style: .continuous), reduceTransparency: reduceTransparency, prominent: true)
        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .onTapGesture(perform: onTap)
        .accessibilityIdentifier("mac-player-watchalong-bubble")
    }
}
#endif
