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

/// Right-side dark liquid-glass companion drawer (landscape) or sheet content (portrait)
/// inside `IOSPlayerScreen`: supports Screenshot Vision Q&A (with optional preview confirmation
/// & Vision OCR fallback), Spoiler-Free Episode Recap, and toggleable Watch-Along Cues.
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
    @State private var isAutoFollowEnabled = true
    @State private var scrollPhase: ScrollPhase = .idle
    @State private var isNearBottom = true
    @State private var isAwayFromBottom = false
    @State private var pendingAutoScrollTask: Task<Void, Never>?
    @State private var lastAutoScrollAt: ContinuousClock.Instant = .now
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
        min(max(containerWidth * 0.44, 330), 420)
    }

    var body: some View {
        if isDockedLandscape {
            ZStack(alignment: .trailing) {
                Color.black.opacity(0.28)
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture(perform: onDismiss)

                drawerContent
                    .frame(width: drawerWidth)
                    .padding(.trailing, max(10, trailingSafeInset))
                    .padding(.vertical, 12)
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

    private var drawerContent: some View {
        VStack(spacing: 0) {
            headerBar
            Divider().overlay(Color.white.opacity(0.10))
            if !(isDockedLandscape && inputFocused) {
                quickActionStrip
                    .transition(
                        reduceMotion
                            ? .opacity
                            : .move(edge: .top).combined(with: .opacity)
                    )
                Divider().overlay(Color.white.opacity(0.08))
            }

            if !ai.isActiveProviderReady {
                VStack(spacing: 10) {
                    Spacer()
                    Image(systemName: "sparkles")
                        .font(.title2)
                        .foregroundStyle(IOSPalette.accent)
                    Text("尚未配置看板娘模型")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                    Text("请先在「设置 → 看板娘」填入 DeepSeek 或其他模型 API Key。")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.66))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 20)
                    Spacer()
                }
            } else {
                compactMessageList
            }

            if let captureFeedback = draft.captureFeedback {
                Text(captureFeedback)
                    .font(.caption2)
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 14)
                    .padding(.bottom, 4)
                    .transition(.opacity)
            }

            if let thumb = draft.stagedThumbnail {
                stagedFramePreviewBar(thumb)
                    .transition(
                        reduceMotion
                            ? .opacity
                            : .move(edge: .bottom).combined(with: .opacity).combined(with: .scale(scale: 0.96, anchor: .bottom))
                    )
            }

            composerBar
        }
        .animation(IOSAIMotion.animation(.snappy, reduceMotion: reduceMotion), value: isDockedLandscape && inputFocused)
        .animation(IOSAIMotion.animation(.snappy, reduceMotion: reduceMotion), value: draft.stagedThumbnail != nil)
        .animation(IOSAIMotion.animation(.snappy, reduceMotion: reduceMotion), value: draft.captureFeedback != nil)
        .overlay {
            if captureFlashVisible && !reduceMotion {
                RoundedRectangle(cornerRadius: isDockedLandscape ? 22 : 0, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.75), lineWidth: 2)
                    .background(
                        RoundedRectangle(cornerRadius: isDockedLandscape ? 22 : 0, style: .continuous)
                            .fill(Color.white.opacity(0.14))
                    )
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }
        }
        .sensoryFeedback(.impact(flexibility: .rigid, intensity: 0.55), trigger: captureHapticTrigger)
        .background {
            let shape = RoundedRectangle(cornerRadius: isDockedLandscape ? 22 : 0, style: .continuous)
            if reduceTransparency {
                shape.fill(Color(white: 0.10))
            } else {
                shape.fill(.ultraThinMaterial)
                    .overlay(shape.fill(Color.black.opacity(0.55)))
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: isDockedLandscape ? 22 : 0, style: .continuous))
        .overlay {
            if isDockedLandscape {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.8)
            }
        }
        .onAppear {
            ai.reloadForCurrentScopeIfNeeded()
        }
    }

    // MARK: - Header

    private var headerSubtitle: String {
        "《\(subject.title)》\(episodeLabel)"
    }

    private var headerBar: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Image(systemName: "sparkles")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(IOSPalette.accent)
                    Text("\(ai.activePersona.name) · 陪看助手")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                }
                Text(headerSubtitle)
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.62))
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            Button {
                ai.startNewTopic(
                    label: "新陪看 · \(episodeLabel)",
                    kind: .playerWatchAlong,
                    context: playerContext
                )
            } label: {
                Image(systemName: "plus.bubble")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.82))
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(Color.white.opacity(0.10)))
            }
            .buttonStyle(.plain)
            .disabled(!scopedMessages.contains(where: { !$0.isTopicDivider }) || ai.isStreaming)
            .accessibilityLabel("开启新陪看话题")
            .accessibilityIdentifier("ios-player-ai-new-topic-button")

            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.white.opacity(0.82))
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(Color.white.opacity(0.10)))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("关闭陪看抽屉")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }

    // MARK: - Quick Companion Actions

    private var quickActionStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 7) {
                Button {
                    Task { await captureAndStageOrSend() }
                } label: {
                    HStack(spacing: 4) {
                        if isCapturingFrame {
                            ProgressView().controlSize(.mini).tint(.white)
                        } else {
                            Image(systemName: "viewfinder")
                                .font(.caption.weight(.semibold))
                        }
                        Text("截帧问 AI")
                            .font(.caption.weight(.semibold))
                            .lineLimit(1)
                    }
                    .fixedSize(horizontal: true, vertical: false)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6.5)
                    .background(Capsule().fill(IOSPalette.accent))
                }
                .buttonStyle(IOSAIPressableStyle(pressedScale: 0.94))
                .disabled(isCapturingFrame || !ai.isActiveProviderReady || ai.isStreaming)
                .accessibilityIdentifier("ios-player-ai-capture-button")

                Button {
                    isAutoFollowEnabled = true
                    ai.sendEpisodeRecap(
                        subject: subject,
                        currentEpisode: episode,
                        allEpisodes: allEpisodes,
                        pageContext: playerContext
                    )
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "book.closed")
                            .font(.caption2.weight(.semibold))
                        Text("前情回顾")
                            .font(.caption.weight(.medium))
                            .lineLimit(1)
                    }
                    .fixedSize(horizontal: true, vertical: false)
                    .foregroundStyle(.white.opacity(0.92))
                    .padding(.horizontal, 9.5)
                    .padding(.vertical, 6.5)
                    .background(Capsule().fill(Color.white.opacity(0.12)))
                }
                .buttonStyle(IOSAIPressableStyle(pressedScale: 0.94))
                .disabled(!ai.isActiveProviderReady || ai.isStreaming)
                .accessibilityIdentifier("ios-player-ai-recap-button")

                Button {
                    withAnimation(IOSAIMotion.animation(.snappy, reduceMotion: reduceMotion)) {
                        ai.watchAlongBubblesEnabled.toggle()
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: ai.watchAlongBubblesEnabled ? "bubble.left.and.text.bubble.right.fill" : "bubble.left.and.text.bubble.right")
                            .font(.caption2.weight(.semibold))
                            .contentTransition(.symbolEffect(.replace))
                        Text(ai.watchAlongBubblesEnabled ? "微吐槽·开" : "陪看气泡")
                            .font(.caption.weight(.medium))
                            .lineLimit(1)
                    }
                    .fixedSize(horizontal: true, vertical: false)
                    .foregroundStyle(ai.watchAlongBubblesEnabled ? .white : .white.opacity(0.84))
                    .padding(.horizontal, 9.5)
                    .padding(.vertical, 6.5)
                    .background(
                        Capsule()
                            .fill(ai.watchAlongBubblesEnabled ? Color.green.opacity(0.32) : Color.white.opacity(0.12))
                    )
                    .overlay {
                        if ai.watchAlongBubblesEnabled {
                            Capsule().strokeBorder(Color.green.opacity(0.6), lineWidth: 0.7)
                        }
                    }
                }
                .buttonStyle(IOSAIPressableStyle(pressedScale: 0.94))
                .sensoryFeedback(.selection, trigger: ai.watchAlongBubblesEnabled)
                .accessibilityIdentifier("ios-player-ai-watchalong-toggle")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
        }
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
                    VStack(alignment: .leading, spacing: 14) {
                        if !hasSubstantive {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("随时点「截帧问 AI」认角色、看懂画面日文或识梗，也可以直接提问。")
                                    .font(.caption)
                                    .foregroundStyle(.white.opacity(0.68))
                                    .lineSpacing(3)

                                ForEach(playerContext.quickPrompts(allowingProgress: ai.allowProgressContext), id: \.self) { q in
                                    Button {
                                        isAutoFollowEnabled = true
                                        ai.sendMessage(q, pageContext: playerContext)
                                    } label: {
                                        HStack {
                                            Text(q)
                                                .font(.caption.weight(.medium))
                                                .foregroundStyle(.white.opacity(0.92))
                                                .multilineTextAlignment(.leading)
                                            Spacer(minLength: 4)
                                            Image(systemName: "arrow.up.right")
                                                .font(.caption2)
                                                .foregroundStyle(.white.opacity(0.5))
                                        }
                                        .padding(.horizontal, 11)
                                        .padding(.vertical, 9)
                                        .background(
                                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                                .fill(Color.white.opacity(0.08))
                                        )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        } else {
                            let lastID = currentSlice.last?.id
                            let hasRecentUserImage = currentSlice.last(where: { $0.role == .user })?.imageAttachment != nil
                            ForEach(currentSlice) { msg in
                                if msg.isTopicDivider {
                                    playerTopicDividerRow(msg)
                                        .id(msg.id)
                                } else {
                                    IOSPlayerCompactMessageRow(
                                        message: msg,
                                        speakerName: ai.persona(for: msg.personaID).name,
                                        activeStream: (msg.id == lastID && msg.state == .streaming) ? ai.activeStream : nil,
                                        fallbackActiveToolStatus: (msg.id == lastID && msg.state == .streaming) ? ai.activeToolStatus : nil,
                                        hasRecentUserImage: hasRecentUserImage,
                                        canRetry: msg.id == lastID && !ai.isStreaming,
                                        onRetry: {
                                            isAutoFollowEnabled = true
                                            ai.retryLastMessage()
                                        },
                                        compactRichCardSummary: { cards in
                                            compactRichCardSummary(cards)
                                        }
                                    )
                                    .id(msg.id)
                                }
                            }
                        }
                        Color.clear.frame(height: 8).id("player-ai-bottom")
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                }
                .scrollDismissesKeyboard(.interactively)
                .onAppear {
                    isAutoFollowEnabled = true
                    proxy.scrollTo("player-ai-bottom", anchor: .bottom)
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
                            .frame(width: 32, height: 32)
                            .background(Circle().fill(Color.black.opacity(0.65)))
                            .overlay(Circle().strokeBorder(Color.white.opacity(0.22), lineWidth: 0.8))
                    }
                    .buttonStyle(.plain)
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

    @ViewBuilder
    private func playerTopicDividerRow(_ message: AIMessageRecord) -> some View {
        let label = message.contextEpisodeLabel ?? message.content
        HStack(spacing: 8) {
            Rectangle()
                .fill(Color.white.opacity(0.14))
                .frame(height: 0.5)
            Text(label)
                .font(.caption2.weight(.medium))
                .foregroundStyle(.white.opacity(0.62))
                .lineLimit(1)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(
                    Capsule(style: .continuous)
                        .fill(Color.white.opacity(0.08))
                )
            Rectangle()
                .fill(Color.white.opacity(0.14))
                .frame(height: 0.5)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func compactRichCardSummary(_ cards: [AIRichCard]) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            ForEach(cards.prefix(4)) { card in
                HStack(spacing: 6) {
                    Image(systemName: compactCardIcon(card))
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(IOSPalette.accent)
                    Text(compactCardTitle(card))
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.white.opacity(0.86))
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(Color.white.opacity(0.08))
                )
            }
        }
    }

    private func compactCardIcon(_ card: AIRichCard) -> String {
        switch card {
        case .subject: return "tv"
        case .studio: return "building.2.fill"
        case .credit: return "person.fill"
        case .sourceCandidate: return "antenna.radiowaves.left.and.right"
        case .sourceDoctor: return "stethoscope"
        case .seriesRoadmap: return "list.number"
        case .castOverlap: return "person.2.fill"
        case .reviewDraft: return "square.and.pencil"
        case .watchReport: return "chart.bar.fill"
        }
    }

    private func compactCardTitle(_ card: AIRichCard) -> String {
        switch card {
        case .subject(let s):
            let ratingText = s.rating.map { String(format: " · ★%.1f", $0) } ?? ""
            return "《\(s.title)》\(ratingText)"
        case .studio(let st):
            return "厂牌 · \(st.name)"
        case .credit(let c):
            return "\(c.isCharacter ? "角色" : "影人") · \(c.name)"
        case .sourceCandidate(let sc):
            return "片源订阅 · \(sc.suggestedName)（\(sc.usableRuleCount) 站）"
        case .sourceDoctor(let sd):
            return "片源医生 · \(sd.headline)"
        case .seriesRoadmap(let rm):
            return "系列路线图 · 《\(rm.seriesTitle)》（\(rm.steps.count) 部）"
        case .castOverlap(let co):
            return "声优/Staff 羁绊 · \(co.items.count) 位"
        case .reviewDraft(let rd):
            return "短评草稿 · 《\(rd.subjectTitle)》"
        case .watchReport(let wr):
            return wr.periodTitle
        }
    }

    // MARK: - Staged Frame Preview & Composer

    private func stagedFramePreviewBar(_ thumb: UIImage) -> some View {
        HStack(spacing: 10) {
            Image(uiImage: thumb)
                .resizable()
                .scaledToFill()
                .frame(width: 64, height: 36)
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                Text("已截取当前画面")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                Text(draft.stagedAttachment?.ocrFallbackText != nil ? "离线 OCR 已就绪 · 输入问题发送" : "输入想问的问题，或直接点发送识屏")
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.65))
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            Button {
                draft.clearStaged()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(.white.opacity(0.55))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color.white.opacity(0.08))
    }

    private var composerBar: some View {
        let canSend = ai.isActiveProviderReady
            && (!draft.inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || draft.stagedAttachment != nil)

        return HStack(spacing: 8) {
            TextField(
                draft.stagedAttachment != nil ? "关于这一帧想问什么？（可留空直接发送）" : "问问\(ai.activePersona.name)…",
                text: $draft.inputText,
                axis: .vertical
            )
            .font(.footnote)
            .foregroundStyle(.white)
            .lineLimit(1...3)
            .focused($inputFocused)
            .disabled(!ai.isActiveProviderReady)

            if ai.isStreaming {
                Button {
                    ai.stopStreaming()
                } label: {
                    Image(systemName: "stop.fill")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.black)
                        .frame(width: 30, height: 30)
                        .background(Circle().fill(.white))
                }
                .buttonStyle(IOSAIPressableStyle(pressedScale: 0.88))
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
                        .foregroundStyle(canSend ? .white : .white.opacity(0.4))
                        .frame(width: 30, height: 30)
                        .background(Circle().fill(canSend ? IOSPalette.accent : Color.white.opacity(0.12)))
                }
                .buttonStyle(IOSAIPressableStyle(pressedScale: 0.88))
                .disabled(!canSend)
                .transition(.scale(scale: 0.8).combined(with: .opacity))
            }
        }
        .animation(IOSAIMotion.animation(.snappy, reduceMotion: reduceMotion), value: ai.isStreaming)
        .animation(IOSAIMotion.animation(.snappy, reduceMotion: reduceMotion), value: canSend)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .padding(.bottom, isDockedLandscape ? 0 : 8)
        .background(Color.white.opacity(0.07))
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

private struct IOSPlayerCompactMessageRow<CardSummary: View>: View {
    let message: AIMessageRecord
    let speakerName: String
    let activeStream: AIActiveStreamState?
    let fallbackActiveToolStatus: String?
    let hasRecentUserImage: Bool
    let canRetry: Bool
    let onRetry: () -> Void
    let compactRichCardSummary: ([AIRichCard]) -> CardSummary

    private var isLiveStreamBound: Bool {
        message.state == .streaming && activeStream?.messageID == message.id
    }

    private var liveVisibleText: String {
        if isLiveStreamBound, let stream = activeStream {
            return stream.content
        }
        return message.visibleText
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
            HStack {
                Spacer(minLength: 36)
                VStack(alignment: .trailing, spacing: 6) {
                    if let att = message.imageAttachment,
                       let img = IOSPlayerAttachmentImageCache.image(for: message.id, base64Data: att.base64Data) {
                        Image(uiImage: img)
                            .resizable()
                            .scaledToFill()
                            .frame(width: 156, height: 88)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    Text(message.visibleText)
                        .font(.footnote)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(
                            RoundedRectangle(cornerRadius: 15, style: .continuous)
                                .fill(IOSPalette.accent)
                        )
                }
            }
        } else {
            let visibleText = liveVisibleText
            let activeTool = liveActiveToolStatus

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 5) {
                    Text(speakerName)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.75))
                    if let tool = activeTool {
                        Text("· \(tool)")
                            .font(.caption2)
                            .foregroundStyle(IOSPalette.accent)
                            .lineLimit(1)
                    }
                }

                if !visibleText.isEmpty {
                    IOSAIMarkdownView(text: visibleText, scheme: .dark, style: .compact)
                } else if message.state == .streaming {
                    IOSAIAnimatedToolStatusLabel(
                        status: activeTool ?? (hasRecentUserImage ? "正在看图分析…" : "正在思考…"),
                        font: .caption2,
                        dotTint: IOSPalette.accent,
                        textColor: .white.opacity(0.72)
                    )
                }

                if message.state != .streaming && !message.richCards.isEmpty {
                    compactRichCardSummary(message.richCards)
                        .iosAIRichCardsEntrance()
                }

                if case .failed(let err) = message.state {
                    HStack(spacing: 8) {
                        Text(err)
                            .font(.caption2)
                            .foregroundStyle(.red)
                        if canRetry {
                            Button("重试", action: onRetry)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(IOSPalette.accent)
                                .buttonStyle(.plain)
                        }
                    }
                }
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
